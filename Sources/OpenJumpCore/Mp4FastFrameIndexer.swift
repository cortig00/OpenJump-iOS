import Foundation

/// In-process ISO BMFF (`ftyp` + `moov`) frame-index fast path.
///
/// Pure Swift, Foundation-only port of the Android
/// `Mp4FastFrameIndexer.kt`. It reads only container headers (the `moov`
/// payload, at most 16 MiB) with positioned reads, so the `data:` entry
/// point never retains more than the caller's buffer and the `fileURL:`
/// entry point never loads the whole video into RAM. Any unsupported layout
/// (fragmented MP4/`moof`, complex edit lists, non-orthogonal transforms,
/// unknown sample entries, truncated/malformed boxes) fails closed with
/// `nil` so a later slice can fall back to `AVAssetReader`.
///
/// The one hard failure kept from Kotlin is a declared sample count above
/// `VideoFrameIndex.maxFrameCount`: like the Kotlin `require` rethrown with
/// its frame-limit message, it throws `VideoFrameIndexError.tooManyFrames`
/// instead of silently falling back, because a fallback scan would hit the
/// same limit. Cancellation errors thrown by `cancellationCheck` propagate
/// unchanged.
public enum Mp4FastFrameIndexer {
    static let maxMoovBytes: Int64 = 16 * 1024 * 1024
    static let maxTopLevelBoxes = 512

    public static func index(
        data: Data,
        cancellationCheck: @escaping () throws -> Void = {}
    ) throws -> VideoFrameIndex? {
        try run(source: DataMp4Source(bytes: [UInt8](data)), cancellationCheck: cancellationCheck)
    }

    public static func index(
        fileURL: URL,
        cancellationCheck: @escaping () throws -> Void = {}
    ) throws -> VideoFrameIndex? {
        // Opening failures (missing/unreadable file) propagate as thrown
        // Foundation errors; malformed content found afterwards is `nil`.
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let endOfFile = try handle.seekToEnd()
        guard endOfFile <= UInt64(Int64.max) else { return nil }
        let source = FileMp4Source(handle: handle, size: Int64(endOfFile))
        return try run(source: source, cancellationCheck: cancellationCheck)
    }

    private static func run(
        source: Mp4ByteSource,
        cancellationCheck: @escaping () throws -> Void
    ) throws -> VideoFrameIndex? {
        let parser = Mp4Parser(source: source, cancellationCheck: cancellationCheck)
        do {
            return try parser.indexTopLevel()
        } catch Mp4ParserPassthrough.cancelled(let underlying) {
            throw underlying
        } catch Mp4ParserPassthrough.tooManyFrames {
            throw VideoFrameIndexError.tooManyFrames
        }
    }
}

// MARK: - Byte sources (positioned reads only)

private enum Mp4ReadError: Error {
    case unexpectedEOF
}

private protocol Mp4ByteSource {
    var size: Int64 { get }
    /// Returns exactly `count` bytes starting at `offset`, or throws
    /// `Mp4ReadError.unexpectedEOF`.
    func readExact(atOffset offset: Int64, count: Int) throws -> [UInt8]
}

private struct DataMp4Source: Mp4ByteSource {
    let bytes: [UInt8]
    var size: Int64 { Int64(bytes.count) }

    func readExact(atOffset offset: Int64, count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0,
              offset <= Int64(bytes.count),
              Int64(count) <= Int64(bytes.count) - offset else {
            throw Mp4ReadError.unexpectedEOF
        }
        let start = Int(offset)
        return Array(bytes[start..<(start + count)])
    }
}

private final class FileMp4Source: Mp4ByteSource {
    let handle: FileHandle
    let size: Int64

    init(handle: FileHandle, size: Int64) {
        self.handle = handle
        self.size = size
    }

    func readExact(atOffset offset: Int64, count: Int) throws -> [UInt8] {
        guard offset >= 0 else { throw Mp4ReadError.unexpectedEOF }
        // Positional access through seek + read on the owned handle; only
        // the requested box payload is ever materialised.
        try handle.seek(toOffset: UInt64(offset))
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            guard let chunk = try handle.read(upToCount: count - result.count),
                  !chunk.isEmpty else {
                throw Mp4ReadError.unexpectedEOF
            }
            result.append(contentsOf: chunk)
        }
        return result
    }
}

// MARK: - Parser

private enum Mp4ParserPassthrough: Error {
    case cancelled(Error)
    case tooManyFrames
}

private struct TopLevelBox {
    let type: UInt32
    let size: Int64
    let payloadOffset: Int64
    let payloadSize: Int64
}

private struct MemoryBox {
    let type: UInt32
    let payloadOffset: Int
    let end: Int
}

private struct ElstEntry {
    let segmentDuration: Int64
    let mediaTime: Int64
    let rateInt: Int
    let rateFrac: Int
}

private struct SttsTable {
    let counts: [Int]
    let deltas: [Int]
    let totalSamples: Int
    let exceededFrameLimit: Bool
}

private struct CttsTable {
    let counts: [Int]
    let offsets: [Int64]
    let totalSamples: Int
}

private struct ParsedSampleEntry {
    let mimeType: String
    let width: Int
    let height: Int
    let avgBitrate: Int?
}

private struct ParsedTrack {
    let handlerType: UInt32
    let rotationDegrees: Int
    let mediaTimescale: Int64
    let mediaDuration: Int64
    let elst: [ElstEntry]?
    let sampleEntry: ParsedSampleEntry?
    let mimeType: String?
    let stts: SttsTable?
    let ctts: CttsTable?
    let totalSampleBytes: Int64
}

private func fourCC(_ value: String) -> UInt32 {
    var result: UInt32 = 0
    for byte in value.utf8 {
        result = (result << 8) | UInt32(byte)
    }
    return result
}

private let boxFtyp = fourCC("ftyp")
private let boxMoov = fourCC("moov")
private let boxMoof = fourCC("moof")
private let boxMvex = fourCC("mvex")
private let boxMvhd = fourCC("mvhd")
private let boxTrak = fourCC("trak")
private let boxTkhd = fourCC("tkhd")
private let boxEdts = fourCC("edts")
private let boxElst = fourCC("elst")
private let boxMdia = fourCC("mdia")
private let boxMdhd = fourCC("mdhd")
private let boxHdlr = fourCC("hdlr")
private let boxMinf = fourCC("minf")
private let boxStbl = fourCC("stbl")
private let boxStsd = fourCC("stsd")
private let boxStts = fourCC("stts")
private let boxCtts = fourCC("ctts")
private let boxStsz = fourCC("stsz")
private let boxBtrt = fourCC("btrt")
private let boxUdta = fourCC("udta")
private let boxMeta = fourCC("meta")
private let boxKeys = fourCC("keys")
private let boxIlst = fourCC("ilst")
private let boxData = fourCC("data")
private let keyNamespaceMdta = fourCC("mdta")
private let handlerVide = fourCC("vide")
private let handlerSoun = fourCC("soun")

private final class Mp4Parser {
    private let source: (any Mp4ByteSource)
    private let cancellationCheck: () throws -> Void

    init(source: any Mp4ByteSource, cancellationCheck: @escaping () throws -> Void) {
        self.source = source
        self.cancellationCheck = cancellationCheck
    }

    private func checkCancellation() throws {
        do {
            try cancellationCheck()
        } catch {
            throw Mp4ParserPassthrough.cancelled(error)
        }
    }

    /// Exact read that fails closed (`nil`) on EOF/IO errors, while letting
    /// cancellation and frame-limit passthroughs propagate.
    private func readExact(atOffset offset: Int64, count: Int) throws -> [UInt8]? {
        do {
            return try source.readExact(atOffset: offset, count: count)
        } catch let passthrough as Mp4ParserPassthrough {
            throw passthrough
        } catch {
            return nil
        }
    }

    // MARK: Top level

    func indexTopLevel() throws -> VideoFrameIndex? {
        let totalSize = source.size
        guard totalSize >= 8 else { return nil }

        var pos: Int64 = 0
        var boxCount = 0
        var sawFtyp = false
        var moovBytes: [UInt8]?

        while totalSize - pos >= 8 && boxCount < Mp4FastFrameIndexer.maxTopLevelBoxes {
            try checkCancellation()
            boxCount += 1
            let headerLength = Int(min(16, totalSize - pos))
            guard let header = try readExact(atOffset: pos, count: headerLength),
                  let box = parseTopLevelBoxHeader(header, available: headerLength, pos: pos, containerEnd: totalSize) else {
                return nil
            }

            if boxCount == 1 {
                guard box.type == boxFtyp else { return nil }
                sawFtyp = true
            }
            switch box.type {
            case boxMoof:
                return nil // Fragmented MP4 requires a full media scan.
            case boxMoov:
                guard sawFtyp, moovBytes == nil else { return nil }
                guard box.payloadSize > 0, box.payloadSize <= Mp4FastFrameIndexer.maxMoovBytes else {
                    return nil
                }
                guard let payload = try readExact(atOffset: box.payloadOffset, count: Int(box.payloadSize)) else {
                    return nil
                }
                moovBytes = payload
            default:
                break
            }
            pos += box.size
        }

        guard pos == totalSize, let moov = moovBytes else { return nil }
        return try parseMoov(moov)
    }

    // MARK: moov

    private func parseMoov(_ moov: [UInt8]) throws -> VideoFrameIndex? {
        var movieTimescale: Int64 = 0
        var captureRate: Double?
        var parsedTracks: [ParsedTrack] = []

        var pos = 0
        while pos + 8 <= moov.count {
            try checkCancellation()
            guard let box = parseMemoryBoxHeader(moov, pos: pos, end: moov.count) else { return nil }
            switch box.type {
            case boxMvex:
                return nil // Fragmented MP4 indicator.
            case boxMvhd:
                guard let timescale = parseMvhdTimescale(moov, start: box.payloadOffset, end: box.end) else {
                    return nil
                }
                movieTimescale = timescale
            case boxMeta:
                captureRate = captureRate
                    ?? parseMetaCaptureFps(moov, start: box.payloadOffset, end: box.end)
            case boxUdta:
                captureRate = captureRate
                    ?? parseUdtaCaptureFps(moov, start: box.payloadOffset, end: box.end)
            case boxTrak:
                guard let track = try parseTrak(moov, start: box.payloadOffset, end: box.end) else {
                    return nil
                }
                parsedTracks.append(track)
            default:
                break
            }
            pos = box.end
        }

        guard movieTimescale > 0, !parsedTracks.isEmpty else { return nil }
        let hasAudio = parsedTracks.contains { $0.handlerType == handlerSoun }
        let videoTrackIndex = selectPreferredVideoTrackIndex(
            mimes: parsedTracks.map { $0.handlerType == handlerVide ? $0.mimeType : nil }
        )
        guard videoTrackIndex >= 0 else { return nil }

        let track = parsedTracks[videoTrackIndex]
        guard let sampleEntry = track.sampleEntry, let stts = track.stts else { return nil }
        guard !stts.exceededFrameLimit, stts.totalSamples <= VideoFrameSafety.maxFrameCount else {
            throw Mp4ParserPassthrough.tooManyFrames
        }
        let totalSamples = stts.totalSamples
        guard totalSamples > 0 else { return nil }
        if let ctts = track.ctts, ctts.totalSamples != totalSamples {
            return nil
        }

        do {
            _ = try VideoFrameSafety.checkedArea(width: sampleEntry.width, height: sampleEntry.height)
        } catch {
            return nil
        }

        guard let editWindow = computeEditWindow(
            track.elst,
            movieTimescale: movieTimescale,
            mediaTimescale: track.mediaTimescale,
            mediaDuration: track.mediaDuration
        ) else {
            return nil
        }
        let editShiftUs = editWindow.shiftUs
        let minMediaTicks = editWindow.minMediaTicks
        let maxOutputPtsUs = editWindow.maxOutputPtsUs

        let editShiftTicks: Int64?
        if let elst = track.elst, !elst.isEmpty {
            if elst.count == 1 {
                let entry = elst[0]
                if entry.mediaTime >= 0, entry.rateInt == 1, entry.rateFrac == 0 {
                    let (shift, overflow) = entry.mediaTime.multipliedReportingOverflow(by: -1)
                    editShiftTicks = overflow ? nil : shift
                } else {
                    editShiftTicks = nil
                }
            } else {
                editShiftTicks = nil
            }
        } else {
            editShiftTicks = 0
        }

        var collector = BoundedTimestampCollector(maximumCount: VideoFrameSafety.maxFrameCount)
        var decodeOrderTracker = DecodeOrderPtsTracker()
        var tickEntries: [(ptsUs: Int64, ticks: Int64)]? = editShiftTicks == nil ? nil : []
        tickEntries?.reserveCapacity(totalSamples)
        var decodeTicks: Int64 = 0
        var sttsIndex = 0
        var sttsRemaining = stts.counts.isEmpty ? 0 : stts.counts[0]
        var cttsIndex = 0
        var cttsRemaining = (track.ctts != nil && !(track.ctts!.counts.isEmpty)) ? track.ctts!.counts[0] : 0

        for sampleIndex in 0..<totalSamples {
            if sampleIndex % 128 == 0 {
                try checkCancellation()
            }
            while sttsRemaining == 0 {
                sttsIndex += 1
                guard sttsIndex < stts.counts.count else { return nil }
                sttsRemaining = stts.counts[sttsIndex]
            }
            let delta = stts.deltas[sttsIndex]
            sttsRemaining -= 1

            var ctsOffset: Int64 = 0
            if let ctts = track.ctts {
                while cttsRemaining == 0 {
                    cttsIndex += 1
                    guard cttsIndex < ctts.counts.count else { return nil }
                    cttsRemaining = ctts.counts[cttsIndex]
                }
                cttsRemaining -= 1
                ctsOffset = ctts.offsets[cttsIndex]
            }

            let (ptsTicks, ticksOverflow) = decodeTicks.addingReportingOverflow(ctsOffset)
            guard !ticksOverflow,
                  let scaledPtsUs = scaleTicksToUs(ptsTicks, timescale: track.mediaTimescale) else {
                return nil
            }
            let (ptsUs, ptsOverflow) = scaledPtsUs.addingReportingOverflow(editShiftUs)
            guard !ptsOverflow else { return nil }
            if ptsTicks >= minMediaTicks && ptsUs >= 0 {
                if let maxOutputPtsUs, ptsUs > maxOutputPtsUs {
                    return nil
                }
                do {
                    try collector.add(ptsUs)
                    try decodeOrderTracker.accept(presentationTimeUs: ptsUs)
                } catch {
                    return nil
                }
                if let shiftTicks = editShiftTicks, tickEntries != nil {
                    let (adjustedTicks, adjustOverflow) = ptsTicks.addingReportingOverflow(shiftTicks)
                    if !adjustOverflow, adjustedTicks >= 0 {
                        tickEntries?.append((ptsUs: ptsUs, ticks: adjustedTicks))
                    } else {
                        tickEntries = nil
                    }
                }
            }
            let (advancedTicks, advanceOverflow) = decodeTicks.addingReportingOverflow(Int64(delta))
            guard !advanceOverflow else { return nil }
            decodeTicks = advancedTicks
        }

        try checkCancellation()
        let frameTimes: [Int64]
        do {
            frameTimes = try collector.sortedUnique()
        } catch {
            return nil
        }

        var resolvedTicks: [Int64]?
        if let rawEntries = tickEntries, rawEntries.count >= frameTimes.count {
            let sorted = rawEntries.sorted {
                $0.ticks == $1.ticks ? $0.ptsUs < $1.ptsUs : $0.ticks < $1.ticks
            }
            var dedupedTicks: [Int64] = []
            dedupedTicks.reserveCapacity(frameTimes.count)
            var matchesAll = true
            for entry in sorted {
                if let prev = dedupedTicks.last, prev == entry.ticks {
                    continue
                }
                let idx = dedupedTicks.count
                guard idx < frameTimes.count, frameTimes[idx] == entry.ptsUs else {
                    matchesAll = false
                    break
                }
                dedupedTicks.append(entry.ticks)
            }
            if matchesAll, dedupedTicks.count == frameTimes.count {
                resolvedTicks = dedupedTicks
            }
        }

        let mediaDurationUs: Int64
        if track.mediaDuration > 0 {
            guard let scaled = scaleTicksToUs(track.mediaDuration, timescale: track.mediaTimescale) else {
                return nil
            }
            mediaDurationUs = scaled
        } else {
            mediaDurationUs = frameTimes[frameTimes.count - 1]
        }

        var bitrate = sampleEntry.avgBitrate
        if bitrate == nil, track.totalSampleBytes > 0, mediaDurationUs > 0 {
            let (numerator, overflow) = track.totalSampleBytes.multipliedReportingOverflow(by: 8_000_000)
            if !overflow {
                let value = numerator / mediaDurationUs
                if value >= 1, value <= Int64(Int.max) {
                    bitrate = Int(value)
                }
            }
        }

        var nominalFps: Double?
        if totalSamples > 1, mediaDurationUs > 0 {
            let candidate = (Double(totalSamples) * 1_000_000.0) / Double(mediaDurationUs)
            if candidate.isFinite, candidate > 0.0 {
                nominalFps = candidate
            }
        }

        do {
            return try VideoFrameIndex(
                frameTimesUs: frameTimes,
                durationUs: mediaDurationUs,
                width: sampleEntry.width,
                height: sampleEntry.height,
                rotationDegrees: track.rotationDegrees,
                mimeType: sampleEntry.mimeType,
                nominalFrameRate: nominalFps,
                metadataCaptureFrameRate: captureRate.flatMap { $0.isFinite && $0 > 0.0 ? $0 : nil },
                averageBitrate: bitrate,
                hasAudio: hasAudio,
                maxBackwardPtsSpanUs: decodeOrderTracker.maxBackwardSpanUs,
                mediaTimescale: track.mediaTimescale,
                frameTimesTicks: resolvedTicks
            )
        } catch {
            return nil
        }
    }

    // MARK: trak

    private func parseTrak(_ buf: [UInt8], start: Int, end: Int) throws -> ParsedTrack? {
        var rotation = 0
        var handlerType: UInt32 = 0
        var mediaTimescale: Int64 = 0
        var mediaDuration: Int64 = 0
        var elst: [ElstEntry]?
        var sampleEntry: ParsedSampleEntry?
        var stts: SttsTable?
        var ctts: CttsTable?
        var totalSampleBytes: Int64 = 0

        var pos = start
        while pos + 8 <= end {
            guard let box = parseMemoryBoxHeader(buf, pos: pos, end: end) else { return nil }
            switch box.type {
            case boxTkhd:
                guard let parsedRotation = parseTkhdRotation(buf, start: box.payloadOffset, end: box.end) else {
                    return nil
                }
                rotation = parsedRotation
            case boxEdts:
                var childPos = box.payloadOffset
                while childPos + 8 <= box.end {
                    guard let child = parseMemoryBoxHeader(buf, pos: childPos, end: box.end) else {
                        return nil
                    }
                    if child.type == boxElst {
                        guard let parsedElst = parseElst(buf, start: child.payloadOffset, end: child.end) else {
                            return nil
                        }
                        elst = parsedElst
                    }
                    childPos = child.end
                }
            case boxMdia:
                var mediaPos = box.payloadOffset
                while mediaPos + 8 <= box.end {
                    guard let mediaChild = parseMemoryBoxHeader(buf, pos: mediaPos, end: box.end) else {
                        return nil
                    }
                    switch mediaChild.type {
                    case boxMdhd:
                        guard let mdhd = parseMdhd(buf, start: mediaChild.payloadOffset, end: mediaChild.end) else {
                            return nil
                        }
                        mediaTimescale = mdhd.timescale
                        mediaDuration = mdhd.duration
                    case boxHdlr:
                        guard mediaChild.end - mediaChild.payloadOffset >= 12 else { return nil }
                        handlerType = readUInt32(buf, offset: mediaChild.payloadOffset + 8)
                    case boxMinf:
                        var minfPos = mediaChild.payloadOffset
                        while minfPos + 8 <= mediaChild.end {
                            guard let minfChild = parseMemoryBoxHeader(buf, pos: minfPos, end: mediaChild.end) else {
                                return nil
                            }
                            if minfChild.type == boxStbl {
                                var tablePos = minfChild.payloadOffset
                                while tablePos + 8 <= minfChild.end {
                                    try checkCancellation()
                                    guard let tableChild = parseMemoryBoxHeader(buf, pos: tablePos, end: minfChild.end) else {
                                        return nil
                                    }
                                    switch tableChild.type {
                                    case boxStsd:
                                        sampleEntry = parseStsd(buf, start: tableChild.payloadOffset, end: tableChild.end)
                                    case boxStts:
                                        stts = try parseStts(buf, start: tableChild.payloadOffset, end: tableChild.end)
                                    case boxCtts:
                                        ctts = parseCtts(buf, start: tableChild.payloadOffset, end: tableChild.end)
                                    case boxStsz:
                                        totalSampleBytes = parseStszTotalBytes(buf, start: tableChild.payloadOffset, end: tableChild.end)
                                    default:
                                        break
                                    }
                                    tablePos = tableChild.end
                                }
                            }
                            minfPos = minfChild.end
                        }
                    default:
                        break
                    }
                    mediaPos = mediaChild.end
                }
            default:
                break
            }
            pos = box.end
        }

        if handlerType == handlerVide, mediaTimescale <= 0 {
            return nil
        }
        return ParsedTrack(
            handlerType: handlerType,
            rotationDegrees: rotation,
            mediaTimescale: mediaTimescale,
            mediaDuration: mediaDuration,
            elst: elst,
            sampleEntry: sampleEntry,
            mimeType: sampleEntry?.mimeType,
            stts: stts,
            ctts: ctts,
            totalSampleBytes: totalSampleBytes
        )
    }

    private func parseMvhdTimescale(_ buf: [UInt8], start: Int, end: Int) -> Int64? {
        guard end - start >= 16 else { return nil }
        let version = buf[start]
        let timescaleOffset: Int
        switch version {
        case 0: timescaleOffset = start + 12
        case 1: timescaleOffset = start + 20
        default: return nil
        }
        guard timescaleOffset + 4 <= end else { return nil }
        let timescale = Int64(readUInt32(buf, offset: timescaleOffset))
        return timescale > 0 ? timescale : nil
    }

    private func parseMdhd(_ buf: [UInt8], start: Int, end: Int) -> (timescale: Int64, duration: Int64)? {
        guard end - start >= 20 else { return nil }
        switch buf[start] {
        case 0:
            guard start + 20 <= end else { return nil }
            let timescale = Int64(readUInt32(buf, offset: start + 12))
            let duration = Int64(readUInt32(buf, offset: start + 16))
            guard timescale > 0 else { return nil }
            return (timescale, duration)
        case 1:
            guard start + 32 <= end else { return nil }
            let timescale = Int64(readUInt32(buf, offset: start + 20))
            let duration = readInt64(buf, offset: start + 24)
            guard timescale > 0, duration >= 0 else { return nil }
            return (timescale, duration)
        default:
            return nil
        }
    }

    private func parseTkhdRotation(_ buf: [UInt8], start: Int, end: Int) -> Int? {
        guard end - start >= 4 else { return nil }
        let matrixOffset: Int
        switch buf[start] {
        case 0: matrixOffset = start + 40
        case 1: matrixOffset = start + 52
        default: return nil
        }
        guard matrixOffset + 36 <= end else { return nil }
        let a = readInt32(buf, offset: matrixOffset)
        let b = readInt32(buf, offset: matrixOffset + 4)
        let u = readInt32(buf, offset: matrixOffset + 8)
        let c = readInt32(buf, offset: matrixOffset + 12)
        let d = readInt32(buf, offset: matrixOffset + 16)
        let v = readInt32(buf, offset: matrixOffset + 20)
        guard u == 0, v == 0 else { return nil }
        switch (a, b, c, d) {
        case let (a, b, c, d) where a > 0 && b == 0 && c == 0 && d > 0:
            return 0
        case let (a, b, c, d) where a == 0 && b > 0 && c < 0 && d == 0:
            return 90
        case let (a, b, c, d) where a < 0 && b == 0 && c == 0 && d < 0:
            return 180
        case let (a, b, c, d) where a == 0 && b < 0 && c > 0 && d == 0:
            return 270
        default:
            return nil
        }
    }

    private func parseElst(_ buf: [UInt8], start: Int, end: Int) -> [ElstEntry]? {
        guard end - start >= 8 else { return nil }
        let version = buf[start]
        let count = readUInt32(buf, offset: start + 4)
        guard count <= 2 else { return nil }
        let entryCount = Int(count)
        let entrySize: Int
        switch version {
        case 1: entrySize = 20
        case 0: entrySize = 12
        default: return nil
        }
        guard start + 8 + entryCount * entrySize <= end else { return nil }

        var entries: [ElstEntry] = []
        var offset = start + 8
        for _ in 0..<entryCount {
            let segmentDuration: Int64
            let mediaTime: Int64
            if version == 1 {
                segmentDuration = readInt64(buf, offset: offset)
                mediaTime = readInt64(buf, offset: offset + 8)
                offset += 16
            } else {
                segmentDuration = Int64(readUInt32(buf, offset: offset))
                mediaTime = Int64(readInt32(buf, offset: offset + 4))
                offset += 8
            }
            let rateInt = Int(readInt16(buf, offset: offset))
            let rateFrac = Int(readUInt16(buf, offset: offset + 2))
            offset += 4
            entries.append(ElstEntry(
                segmentDuration: segmentDuration,
                mediaTime: mediaTime,
                rateInt: rateInt,
                rateFrac: rateFrac
            ))
        }
        return entries
    }

    private struct EditWindow {
        let shiftUs: Int64
        let minMediaTicks: Int64
        let maxOutputPtsUs: Int64?
    }

    private func computeEditWindow(
        _ elst: [ElstEntry]?,
        movieTimescale: Int64,
        mediaTimescale: Int64,
        mediaDuration: Int64
    ) -> EditWindow? {
        guard let elst, !elst.isEmpty else {
            return EditWindow(shiftUs: 0, minMediaTicks: 0, maxOutputPtsUs: nil)
        }
        if elst.count == 1 {
            let entry = elst[0]
            guard entry.mediaTime >= 0, entry.rateInt == 1, entry.rateFrac == 0,
                  let scaled = scaleTicksToUs(entry.mediaTime, timescale: mediaTimescale) else {
                return nil
            }
            var maxPtsUs: Int64?
            if entry.segmentDuration > 0 {
                guard let segUs = scaleTicksToUs(entry.segmentDuration, timescale: movieTimescale) else {
                    return nil
                }
                if mediaDuration > entry.mediaTime,
                   let remUs = scaleTicksToUs(mediaDuration - entry.mediaTime, timescale: mediaTimescale),
                   segUs + 1_000 < remUs {
                    return nil
                }
                maxPtsUs = segUs + 1_000
            }
            let (shift, overflow) = scaled.multipliedReportingOverflow(by: -1)
            return overflow ? nil : EditWindow(shiftUs: shift, minMediaTicks: entry.mediaTime, maxOutputPtsUs: maxPtsUs)
        }
        if elst.count == 2 {
            let empty = elst[0]
            let play = elst[1]
            guard empty.mediaTime == -1, empty.segmentDuration >= 0,
                  play.mediaTime >= 0, play.rateInt == 1, play.rateFrac == 0,
                  let emptyScaled = scaleTicksToUs(empty.segmentDuration, timescale: movieTimescale),
                  let playScaled = scaleTicksToUs(play.mediaTime, timescale: mediaTimescale) else {
                return nil
            }
            var maxPtsUs: Int64?
            if play.segmentDuration > 0 {
                guard let segUs = scaleTicksToUs(play.segmentDuration, timescale: movieTimescale) else {
                    return nil
                }
                if mediaDuration > play.mediaTime,
                   let remUs = scaleTicksToUs(mediaDuration - play.mediaTime, timescale: mediaTimescale),
                   segUs + 1_000 < remUs {
                    return nil
                }
                let (endUs, endOverflow) = emptyScaled.addingReportingOverflow(segUs)
                guard !endOverflow, endUs <= Int64.max - 1_000 else { return nil }
                maxPtsUs = endUs + 1_000
            }
            let (shift, overflow) = emptyScaled.subtractingReportingOverflow(playScaled)
            return overflow ? nil : EditWindow(shiftUs: shift, minMediaTicks: play.mediaTime, maxOutputPtsUs: maxPtsUs)
        }
        return nil
    }

    private func parseStsd(_ buf: [UInt8], start: Int, end: Int) -> ParsedSampleEntry? {
        guard end - start >= 8 else { return nil }
        guard readUInt32(buf, offset: start + 4) == 1 else { return nil }
        guard let entryBox = parseMemoryBoxHeader(buf, pos: start + 8, end: end) else { return nil }
        let mimeType: String
        switch entryBox.type {
        case fourCC("avc1"), fourCC("avc3"):
            mimeType = "video/avc"
        case fourCC("hvc1"), fourCC("hev1"):
            mimeType = "video/hevc"
        case fourCC("dvh1"), fourCC("dvhe"):
            mimeType = "video/dolby-vision"
        case fourCC("vp09"):
            mimeType = "video/x-vnd.on2.vp9"
        case fourCC("av01"):
            mimeType = "video/av01"
        case fourCC("mp4v"):
            mimeType = "video/mp4v-es"
        default:
            return nil
        }
        let payload = entryBox.payloadOffset
        guard entryBox.end - payload >= 78 else { return nil }
        let width = Int(readUInt16(buf, offset: payload + 24))
        let height = Int(readUInt16(buf, offset: payload + 26))
        var avgBitrate: Int?

        var childPos = payload + 78
        while childPos + 8 <= entryBox.end {
            guard let child = parseMemoryBoxHeader(buf, pos: childPos, end: entryBox.end) else { break }
            if child.type == boxBtrt, child.end - child.payloadOffset >= 12 {
                let avg = readUInt32(buf, offset: child.payloadOffset + 8)
                if avg >= 1, Int64(avg) <= Int64(Int.max) {
                    avgBitrate = Int(avg)
                }
            }
            childPos = child.end
        }
        return ParsedSampleEntry(mimeType: mimeType, width: width, height: height, avgBitrate: avgBitrate)
    }

    private func parseStts(_ buf: [UInt8], start: Int, end: Int) throws -> SttsTable? {
        guard end - start >= 8 else { return nil }
        let entryCountLong = readUInt32(buf, offset: start + 4)
        guard entryCountLong > 0, entryCountLong <= UInt32(VideoFrameSafety.maxFrameCount) else {
            return nil
        }
        let entryCount = Int(entryCountLong)
        guard entryCount <= (end - start - 8) / 8 else { return nil }
        var counts: [Int] = []
        var deltas: [Int] = []
        counts.reserveCapacity(entryCount)
        deltas.reserveCapacity(entryCount)
        var total: Int64 = 0
        var offset = start + 8
        for _ in 0..<entryCount {
            let count = readUInt32(buf, offset: offset)
            let delta = readUInt32(buf, offset: offset + 4)
            guard count > 0, count <= UInt32(Int32.max), delta <= UInt32(Int32.max) else { return nil }
            counts.append(Int(count))
            deltas.append(Int(delta))
            total += Int64(count)
            if total > Int64(VideoFrameSafety.maxFrameCount) {
                return SttsTable(counts: [], deltas: [], totalSamples: 0, exceededFrameLimit: true)
            }
            offset += 8
        }
        return SttsTable(counts: counts, deltas: deltas, totalSamples: Int(total), exceededFrameLimit: false)
    }

    private func parseCtts(_ buf: [UInt8], start: Int, end: Int) -> CttsTable? {
        guard end - start >= 8 else { return nil }
        let version = buf[start]
        guard version == 0 || version == 1 else { return nil }
        let entryCountLong = readUInt32(buf, offset: start + 4)
        guard entryCountLong <= UInt32(VideoFrameSafety.maxFrameCount) else { return nil }
        let entryCount = Int(entryCountLong)
        guard entryCount <= (end - start - 8) / 8 else { return nil }
        var counts: [Int] = []
        var offsets: [Int64] = []
        counts.reserveCapacity(entryCount)
        offsets.reserveCapacity(entryCount)
        var total: Int64 = 0
        var offset = start + 8
        for _ in 0..<entryCount {
            let count = readUInt32(buf, offset: offset)
            let sampleOffset: Int64 = version == 0
                ? Int64(readUInt32(buf, offset: offset + 4))
                : Int64(readInt32(buf, offset: offset + 4))
            guard count > 0, count <= UInt32(Int32.max) else { return nil }
            counts.append(Int(count))
            offsets.append(sampleOffset)
            total += Int64(count)
            if total > Int64(VideoFrameSafety.maxFrameCount) {
                return nil
            }
            offset += 8
        }
        return CttsTable(counts: counts, offsets: offsets, totalSamples: Int(total))
    }

    private func parseStszTotalBytes(_ buf: [UInt8], start: Int, end: Int) -> Int64 {
        guard end - start >= 12 else { return 0 }
        let fixedSize = Int64(readUInt32(buf, offset: start + 4))
        let countLong = readUInt32(buf, offset: start + 8)
        guard countLong > 0, countLong <= UInt32(VideoFrameSafety.maxFrameCount) else { return 0 }
        if fixedSize > 0 {
            return fixedSize * Int64(countLong)
        }
        let count = Int(countLong)
        guard count <= (end - start - 12) / 4 else { return 0 }
        var sum: Int64 = 0
        var offset = start + 12
        for _ in 0..<count {
            sum += Int64(readUInt32(buf, offset: offset))
            offset += 4
        }
        return sum
    }

    // MARK: Capture-fps metadata (meta / udta)

    private func parseUdtaCaptureFps(_ buf: [UInt8], start: Int, end: Int) -> Double? {
        var pos = start
        while pos + 8 <= end {
            guard let box = parseMemoryBoxHeader(buf, pos: pos, end: end) else { break }
            if box.type == boxMeta {
                if let fps = parseMetaCaptureFps(buf, start: box.payloadOffset, end: box.end) {
                    return fps
                }
            }
            pos = box.end
        }
        return nil
    }

    private func parseMetaCaptureFps(_ buf: [UInt8], start: Int, end: Int) -> Double? {
        guard end - start >= 12 else { return nil }
        // QuickTime `.mov` sometimes omits the FullBox 4-byte version/flags
        // on `meta`.
        let childStart: Int
        if isMetaChildTag(readUInt32(buf, offset: start + 4)) {
            childStart = start
        } else if end - start >= 16, isMetaChildTag(readUInt32(buf, offset: start + 8)) {
            childStart = start + 4
        } else {
            return nil
        }

        var targetKeyIndex = -1
        var ilstStart = -1
        var ilstEnd = -1
        var pos = childStart
        while pos + 8 <= end {
            guard let box = parseMemoryBoxHeader(buf, pos: pos, end: end) else { break }
            switch box.type {
            case boxKeys:
                targetKeyIndex = findCaptureFpsKeyIndex(buf, start: box.payloadOffset, end: box.end)
            case boxIlst:
                ilstStart = box.payloadOffset
                ilstEnd = box.end
            default:
                break
            }
            pos = box.end
        }
        guard targetKeyIndex > 0, ilstStart >= 0 else { return nil }
        return scanIlstForCaptureFps(buf, ilstStart: ilstStart, ilstEnd: ilstEnd, targetKeyIndex: targetKeyIndex)
    }

    private func scanIlstForCaptureFps(
        _ buf: [UInt8],
        ilstStart: Int,
        ilstEnd: Int,
        targetKeyIndex: Int
    ) -> Double? {
        guard targetKeyIndex > 0, ilstStart >= 0 else { return nil }
        var pos = ilstStart
        while pos + 8 <= ilstEnd {
            guard let item = parseMemoryBoxHeader(buf, pos: pos, end: ilstEnd) else { break }
            if item.type == UInt32(targetKeyIndex) {
                var dataPos = item.payloadOffset
                while dataPos + 8 <= item.end {
                    guard let dataBox = parseMemoryBoxHeader(buf, pos: dataPos, end: item.end) else { break }
                    if dataBox.type == boxData, dataBox.end - dataBox.payloadOffset >= 8 {
                        let typeIndicator = readUInt32(buf, offset: dataBox.payloadOffset) & 0x00FF_FFFF
                        let valueStart = dataBox.payloadOffset + 8
                        let valueLength = dataBox.end - valueStart
                        let parsed: Double?
                        if typeIndicator == 23, valueLength >= 4 {
                            parsed = Double(Float(bitPattern: readUInt32(buf, offset: valueStart)))
                        } else if typeIndicator == 1, valueLength > 0 {
                            let text = String(
                                decoding: buf[valueStart..<(valueStart + valueLength)],
                                as: UTF8.self
                            )
                            parsed = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        } else {
                            parsed = nil
                        }
                        if let parsed, parsed.isFinite, parsed > 0.0 {
                            return parsed
                        }
                    }
                    dataPos = dataBox.end
                }
            }
            pos = item.end
        }
        return nil
    }

    private func findCaptureFpsKeyIndex(_ buf: [UInt8], start: Int, end: Int) -> Int {
        guard end - start >= 8 else { return -1 }
        let count = readUInt32(buf, offset: start + 4)
        guard count > 0, count <= 4096 else { return -1 }
        let expectedKey = Array("com.android.capture.fps".utf8)
        var pos = start + 8
        for index in 1...Int(count) {
            guard pos + 8 <= end else { return -1 }
            let keySize = readUInt32(buf, offset: pos)
            guard keySize >= 8, Int64(pos) + Int64(keySize) <= Int64(end) else { return -1 }
            let namespace = readUInt32(buf, offset: pos + 4)
            let nameLength = Int(keySize) - 8
            if namespace == keyNamespaceMdta, nameLength == expectedKey.count {
                let name = Array(buf[(pos + 8)..<(pos + 8 + nameLength)])
                if name == expectedKey {
                    return index
                }
            }
            pos += Int(keySize)
        }
        return -1
    }

    private func isMetaChildTag(_ tag: UInt32) -> Bool {
        tag == boxHdlr || tag == boxKeys || tag == boxIlst
    }

    // MARK: Helpers

    /// Prefers a backward-compatible video track (e.g. HEVC base layer
    /// alongside Dolby Vision in iPhone HDR clips); falls back to Dolby
    /// Vision only when no other video track exists. Mirrors the Android
    /// `VideoIndexerFallback` selection.
    private func selectPreferredVideoTrackIndex(mimes: [String?]) -> Int {
        var dolbyVisionFallback = -1
        for (index, rawMime) in mimes.enumerated() {
            guard let mime = rawMime?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  mime.hasPrefix("video/") else {
                continue
            }
            if mime == "video/dolby-vision" {
                if dolbyVisionFallback < 0 {
                    dolbyVisionFallback = index
                }
            } else {
                return index
            }
        }
        return dolbyVisionFallback
    }

    /// Exact ticks → µs scaling (Kotlin `scaleTicksToUs`), returning nil on
    /// overflow instead of wrapping.
    private func scaleTicksToUs(_ ticks: Int64, timescale: Int64) -> Int64? {
        guard timescale > 0 else { return nil }
        let (whole, wholeOverflow) = (ticks / timescale).multipliedReportingOverflow(by: 1_000_000)
        guard !wholeOverflow else { return nil }
        let remainderTicks = (ticks % timescale) * 1_000_000
        let (sum, sumOverflow) = whole.addingReportingOverflow(remainderTicks / timescale)
        return sumOverflow ? nil : sum
    }

    private func parseTopLevelBoxHeader(
        _ header: [UInt8],
        available: Int,
        pos: Int64,
        containerEnd: Int64
    ) -> TopLevelBox? {
        guard available >= 8, header.count >= 8 else { return nil }
        let size32 = Int64(readUInt32(header, offset: 0))
        let type = readUInt32(header, offset: 4)
        let headerSize: Int64
        let size: Int64
        switch size32 {
        case 0:
            headerSize = 8
            size = containerEnd - pos
        case 1:
            guard available >= 16, header.count >= 16 else { return nil }
            headerSize = 16
            size = readInt64(header, offset: 8)
        default:
            headerSize = 8
            size = size32
        }
        guard size >= headerSize, size <= containerEnd - pos else { return nil }
        return TopLevelBox(type: type, size: size, payloadOffset: pos + headerSize, payloadSize: size - headerSize)
    }

    private func parseMemoryBoxHeader(_ buf: [UInt8], pos: Int, end: Int) -> MemoryBox? {
        guard pos + 8 <= end, pos >= 0, end <= buf.count else { return nil }
        let size32 = Int64(readUInt32(buf, offset: pos))
        let type = readUInt32(buf, offset: pos + 4)
        let headerSize: Int64
        let size: Int64
        switch size32 {
        case 0:
            headerSize = 8
            size = Int64(end - pos)
        case 1:
            guard pos + 16 <= end else { return nil }
            headerSize = 16
            size = readInt64(buf, offset: pos + 8)
        default:
            headerSize = 8
            size = size32
        }
        guard size >= headerSize, size <= Int64(end - pos) else { return nil }
        return MemoryBox(type: type, payloadOffset: pos + Int(headerSize), end: pos + Int(size))
    }

    // Big-endian reads. Callers bounds-check every offset/kind first; an
    // out-of-range read defensively yields 0 rather than trapping.
    private func readUInt32(_ buf: [UInt8], offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= buf.count else { return 0 }
        return (UInt32(buf[offset]) << 24)
            | (UInt32(buf[offset + 1]) << 16)
            | (UInt32(buf[offset + 2]) << 8)
            | UInt32(buf[offset + 3])
    }

    private func readInt32(_ buf: [UInt8], offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32(buf, offset: offset))
    }

    private func readInt64(_ buf: [UInt8], offset: Int) -> Int64 {
        guard offset >= 0, offset + 8 <= buf.count else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(buf[offset + index])
        }
        return Int64(bitPattern: value)
    }

    private func readUInt16(_ buf: [UInt8], offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= buf.count else { return 0 }
        return (UInt16(buf[offset]) << 8) | UInt16(buf[offset + 1])
    }

    private func readInt16(_ buf: [UInt8], offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16(buf, offset: offset))
    }
}
