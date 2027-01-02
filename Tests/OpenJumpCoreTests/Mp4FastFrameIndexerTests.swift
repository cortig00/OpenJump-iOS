import XCTest
@testable import OpenJumpCore

/// Port of `Mp4FastFrameIndexerTest.kt` synthetic box builders plus the
/// closed-spec cases (ctts v0, VFR stts, all rotations, moof, truncated /
/// giant moov, >512 top-level boxes) and the real demo fixture.
final class Mp4FastFrameIndexerTests: XCTestCase {

    // MARK: - Synthetic containers

    func testIndexes240FpsMp4WithRotationAudioAndCaptureFpsMetadata() throws {
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 240_000),
                captureFpsMetaBox(fps: 240.0),
                videoTrak(
                    rotation: 90,
                    mediaTimescale: 240_000,
                    mediaDuration: 240_000,
                    codec: "avc1",
                    width: 1920,
                    height: 1080,
                    stts: sttsBox((240, 1000)),
                    stsz: stszFixedBox(sampleSize: 2048, sampleCount: 240)
                ),
                audioTrak()
            ),
            box("mdat", [UInt8](repeating: 0, count: 64))
        )

        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameCount, 240)
        XCTAssertEqual(index.frameTimesUs[0], 0)
        XCTAssertEqual(index.frameTimesUs[1], 4_166)
        XCTAssertEqual(index.frameTimesUs[239], 995_833)
        XCTAssertEqual(index.durationUs, 1_000_000)
        XCTAssertEqual(index.rotationDegrees, 90)
        XCTAssertEqual(index.width, 1920)
        XCTAssertEqual(index.height, 1080)
        XCTAssertEqual(index.mimeType, "video/avc")
        XCTAssertTrue(index.hasAudio)
        XCTAssertEqual(index.metadataCaptureFrameRate ?? .nan, 240.0, accuracy: 0.01)
        XCTAssertEqual(index.nominalFrameRate ?? .nan, 240.0, accuracy: 1e-9)
        XCTAssertEqual(index.averageBitrate, 3_932_160) // 2048*240 bytes over 1 s
        XCTAssertEqual(index.maxBackwardPtsSpanUs, 0)
        XCTAssertEqual(index.detectedFps, 240)
    }

    func testSortsBFrameCttsV1IntoPresentationOrderAndSkipsElstPreRoll() throws {
        // Decode ticks 0,100,200,300 with ctts +100,+200,0,+100 gives
        // presentation 100,300,200,400; elst mediaTime=150 shifts by
        // -150_000 µs, so the first frame is pre-roll and skipped.
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    rotation: 0,
                    mediaTimescale: 1000,
                    mediaDuration: 400,
                    codec: "hvc1",
                    width: 1280,
                    height: 720,
                    elst: elstBox(segmentDuration: 250, mediaTime: 150),
                    stts: sttsBox((4, 100)),
                    ctts: cttsBox(version: 1, pairs: [(1, 100), (1, 200), (1, 0), (1, 100)])
                )
            )
        )

        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameCount, 3)
        XCTAssertEqual(index.frameTimesUs, [50_000, 150_000, 250_000])
        XCTAssertEqual(index.maxBackwardPtsSpanUs, 100_000)
    }

    func testSortsBFrameCttsV0IntoPresentationOrder() throws {
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    rotation: 0,
                    mediaTimescale: 1000,
                    mediaDuration: 400,
                    codec: "avc1",
                    width: 1280,
                    height: 720,
                    stts: sttsBox((4, 100)),
                    ctts: cttsBox(version: 0, pairs: [(1, 100), (1, 200), (1, 0), (1, 100)])
                )
            )
        )

        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameTimesUs, [100_000, 200_000, 300_000, 400_000])
        XCTAssertEqual(index.maxBackwardPtsSpanUs, 100_000)
    }

    func testVariableFrameRateSttsUsesRealDeltas() throws {
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    rotation: 0,
                    mediaTimescale: 1000,
                    mediaDuration: 320,
                    codec: "avc1",
                    width: 640,
                    height: 480,
                    stts: sttsBox((2, 100), (2, 60))
                )
            )
        )

        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameTimesUs, [0, 100_000, 200_000, 260_000])
        XCTAssertEqual(index.frameCount, 4)
    }

    func testAllOrthogonalRotationsAndNonOrthogonalRejection() throws {
        for rotation in [0, 90, 180, 270] {
            let mp4 = buildMp4(
                ftyp(),
                box("moov",
                    mvhdBox(timescale: 1000),
                    videoTrak(
                        rotation: rotation,
                        mediaTimescale: 1000,
                        mediaDuration: 100,
                        codec: "avc1",
                        width: 640,
                        height: 480,
                        stts: sttsBox((2, 50))
                    )
                )
            )
            let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
            XCTAssertEqual(index.rotationDegrees, rotation)
            XCTAssertEqual(index.frameCount, 2)
        }

        let skewed = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    rotation: 0,
                    mediaTimescale: 1000,
                    mediaDuration: 100,
                    codec: "avc1",
                    width: 640,
                    height: 480,
                    stts: sttsBox((2, 50)),
                    matrix: [65_536, 65_536, 0, 0, 65_536]
                )
            )
        )
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(skewed)))
    }

    func testPrefersHevcBaseTrackOverDolbyVisionTrack() throws {
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "dvh1", width: 1920, height: 1080, stts: sttsBox((2, 50))),
                videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "hvc1", width: 1920, height: 1080, stts: sttsBox((3, 33)))
            )
        )

        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.mimeType, "video/hevc")
        XCTAssertEqual(index.frameCount, 3)
    }

    func testReturnsNilForFragmentedMp4AndNonMp4Data() throws {
        let fragmented = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                box("mvex", [UInt8](repeating: 0, count: 8)),
                videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "avc1", width: 640, height: 480, stts: sttsBox((2, 50)))
            )
        )
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(fragmented)))

        // A top-level moof is fragmented MP4 even before any mvex appears.
        let moof = buildMp4(
            ftyp(),
            box("moof", []),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "avc1", width: 640, height: 480, stts: sttsBox((2, 50)))
            )
        )
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(moof)))

        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data("not an mp4".utf8)))
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data()))
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data([0, 1, 2])))
    }

    func testReturnsNilForTruncatedAndGiantMoov() throws {
        // Header declares a 200-byte moov but only 20 payload bytes exist.
        var truncated = ftyp()
        truncated += bigEndian32(200)
        truncated += Array("moov".utf8)
        truncated += [UInt8](repeating: 0, count: 20)
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(truncated)))

        // A moov payload above the 16 MiB cap fails closed before reading it
        // (the claimed size is backed by real zero bytes so only the cap —
        // not truncation — can reject it).
        var giant = [UInt8](repeating: 0, count: 16 * 1024 * 1024 + 8)
        giant.replaceSubrange(0..<4, with: bigEndian32(16 * 1024 * 1024 + 8))
        giant.replaceSubrange(4..<8, with: Array("moov".utf8))
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(giant)))
    }

    func testReturnsNilWhenMoovSitsBeyondTopLevelBoxCap() throws {
        var boxes: [[UInt8]] = [ftyp()]
        for _ in 0..<600 {
            boxes.append(box("free", []))
        }
        boxes.append(box("moov",
            mvhdBox(timescale: 1000),
            videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "avc1", width: 640, height: 480, stts: sttsBox((2, 50)))
        ))
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(boxes.flatMap { $0 })))
    }

    func testOversizedSttsThrowsFrameLimitInsteadOfSilentlyFallingBack() {
        let oversized = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    rotation: 0, mediaTimescale: 1000, mediaDuration: 1000,
                    codec: "avc1", width: 640, height: 480,
                    stts: sttsBox((VideoFrameSafety.maxFrameCount + 1, 1))
                )
            )
        )
        XCTAssertThrowsError(try Mp4FastFrameIndexer.index(data: Data(oversized))) { error in
            XCTAssertEqual(error as? VideoFrameIndexError, .tooManyFrames)
        }
    }

    func testPopulatesExactNativeTicksForTimescale600() throws {
        // 60 fps in typical iPhone timescale 600 (10 ticks per frame).
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 600),
                videoTrak(
                    rotation: 0,
                    mediaTimescale: 600,
                    mediaDuration: 60,
                    codec: "hvc1",
                    width: 1920,
                    height: 1080,
                    stts: sttsBox((6, 10))
                )
            )
        )
        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.mediaTimescale, 600)
        XCTAssertEqual(index.frameTimesTicks, [0, 10, 20, 30, 40, 50])
        XCTAssertEqual(index.frameCount, 6)
    }

    func testCancellationCheckErrorPropagates() throws {
        struct Cancelled: Error, Equatable {}
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(rotation: 0, mediaTimescale: 1000, mediaDuration: 100, codec: "avc1", width: 640, height: 480, stts: sttsBox((2, 50)))
            )
        )
        XCTAssertThrowsError(
            try Mp4FastFrameIndexer.index(data: Data(mp4)) { throw Cancelled() }
        ) { error in
            XCTAssertEqual(error as? Cancelled, Cancelled())
        }
    }

    // MARK: - Real fixture

    func testRealDemoFixtureIndexesIdenticallyFromDataAndFile() throws {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "demo_cmj_sample", withExtension: "mp4", subdirectory: "Fixtures")
                ?? Bundle.module.url(forResource: "demo_cmj_sample", withExtension: "mp4"),
            "demo_cmj_sample.mp4 fixture must be bundled via Bundle.module"
        )
        let data = try Data(contentsOf: url)

        let fromData = try XCTUnwrap(Mp4FastFrameIndexer.index(data: data))
        let fromFile = try XCTUnwrap(Mp4FastFrameIndexer.index(fileURL: url))
        XCTAssertEqual(fromData, fromFile)

        XCTAssertEqual(fromData.frameCount, 120)
        XCTAssertEqual(fromData.width, 360)
        XCTAssertEqual(fromData.height, 640)
        XCTAssertEqual(fromData.rotationDegrees, 0)
        XCTAssertEqual(fromData.mimeType, "video/avc")
        XCTAssertEqual(fromData.durationUs, 2_000_000)
        XCTAssertEqual(fromData.detectedFps, 60)
        XCTAssertEqual(fromData.nominalFrameRate ?? .nan, 60.0, accuracy: 1e-9)
        XCTAssertFalse(fromData.hasAudio)
        XCTAssertEqual(fromData.maxBackwardPtsSpanUs, 0)
        XCTAssertEqual(fromData.frameTimesUs.first, 0)
        XCTAssertTrue(
            zip(fromData.frameTimesUs, fromData.frameTimesUs.dropFirst()).allSatisfy { $0.0 < $0.1 },
            "fixture PTS must be strictly increasing"
        )
        XCTAssertGreaterThan(fromData.averageBitrate ?? 0, 0)
    }

    // MARK: - Synthetic MP4 box builders (mirrors Mp4FastFrameIndexerTest.kt)

    private func buildMp4(_ boxes: [UInt8]...) -> [UInt8] {
        boxes.flatMap { $0 }
    }

    private func bigEndian32(_ value: Int32) -> [UInt8] {
        be32(UInt32(bitPattern: value))
    }

    private func be32(_ value: UInt32) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
    }

    private func put32(_ buffer: inout [UInt8], offset: Int, value: Int32) {
        let bytes = bigEndian32(value)
        for index in bytes.indices {
            buffer[offset + index] = bytes[index]
        }
    }

    private func put16(_ buffer: inout [UInt8], offset: Int, value: Int32) {
        // Low 16 bits, big-endian (ByteBuffer.putShort in Kotlin).
        buffer[offset] = UInt8((value >> 8) & 0xFF)
        buffer[offset + 1] = UInt8(value & 0xFF)
    }

    private func putASCII(_ buffer: inout [UInt8], offset: Int, _ text: String) {
        for (index, byte) in Array(text.utf8).enumerated() {
            buffer[offset + index] = byte
        }
    }

    private func box(_ type: String, _ segments: [UInt8]...) -> [UInt8] {
        let payload = segments.flatMap { $0 }
        return bigEndian32(Int32(8 + payload.count)) + Array(type.utf8) + payload
    }

    private func ftyp() -> [UInt8] {
        box("ftyp", Array("isom\u{0}\u{0}\u{2}\u{0}isommp41".utf8))
    }

    private func mvhdBox(timescale: Int) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 100)
        put32(&buffer, offset: 0, value: 0)
        put32(&buffer, offset: 4, value: 0)
        put32(&buffer, offset: 8, value: 0)
        put32(&buffer, offset: 12, value: Int32(timescale))
        put32(&buffer, offset: 16, value: Int32(timescale))
        return box("mvhd", buffer)
    }

    private func videoTrak(
        rotation: Int,
        mediaTimescale: Int,
        mediaDuration: Int,
        codec: String,
        width: Int,
        height: Int,
        elst: [UInt8]? = nil,
        stts: [UInt8],
        ctts: [UInt8]? = nil,
        stsz: [UInt8]? = nil,
        matrix: [Int32]? = nil
    ) -> [UInt8] {
        var sampleEntry = [UInt8](repeating: 0, count: 78)
        put16(&sampleEntry, offset: 24, value: Int32(width))
        put16(&sampleEntry, offset: 26, value: Int32(height))
        let stsd = box("stsd", be32(0) + be32(1), box(codec, sampleEntry))

        var stblChildren: [[UInt8]] = [stsd, stts]
        if let ctts { stblChildren.append(ctts) }
        if let stsz { stblChildren.append(stsz) }

        var mdhd = [UInt8](repeating: 0, count: 24)
        put32(&mdhd, offset: 0, value: 0)
        put32(&mdhd, offset: 4, value: 0)
        put32(&mdhd, offset: 8, value: 0)
        put32(&mdhd, offset: 12, value: Int32(mediaTimescale))
        put32(&mdhd, offset: 16, value: Int32(mediaDuration))

        var hdlr = [UInt8](repeating: 0, count: 24)
        putASCII(&hdlr, offset: 8, "vide")

        var tkhd = [UInt8](repeating: 0, count: 84)
        put32(&tkhd, offset: 0, value: 0)
        let fixed: Int32 = 0x0001_0000
        let matrixValues: [Int32] = matrix ?? {
            switch rotation {
            case 90: return [0, fixed, 0, -fixed, 0]
            case 180: return [-fixed, 0, 0, 0, -fixed]
            case 270: return [0, -fixed, 0, fixed, 0]
            default: return [fixed, 0, 0, 0, fixed]
            }
        }()
        for (index, value) in matrixValues.enumerated() {
            put32(&tkhd, offset: 40 + index * 4, value: value)
        }

        var trakChildren: [[UInt8]] = [box("tkhd", tkhd)]
        if let elst {
            trakChildren.append(box("edts", elst))
        }
        trakChildren.append(box("mdia",
            box("mdhd", mdhd),
            box("hdlr", hdlr),
            box("minf", box("stbl", stblChildren.flatMap { $0 }))
        ))
        return box("trak", trakChildren.flatMap { $0 })
    }

    private func audioTrak() -> [UInt8] {
        var hdlr = [UInt8](repeating: 0, count: 24)
        putASCII(&hdlr, offset: 8, "soun")
        return box("trak", box("mdia", box("hdlr", hdlr)))
    }

    private func elstBox(segmentDuration: Int, mediaTime: Int) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 20)
        put32(&payload, offset: 0, value: 0)
        put32(&payload, offset: 4, value: 1)
        put32(&payload, offset: 8, value: Int32(segmentDuration))
        put32(&payload, offset: 12, value: Int32(mediaTime))
        put16(&payload, offset: 16, value: 1)
        put16(&payload, offset: 18, value: 0)
        return box("elst", payload)
    }

    private func sttsBox(_ pairs: (Int, Int)...) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 8 + pairs.count * 8)
        put32(&payload, offset: 0, value: 0)
        put32(&payload, offset: 4, value: Int32(pairs.count))
        for (index, pair) in pairs.enumerated() {
            put32(&payload, offset: 8 + index * 8, value: Int32(pair.0))
            put32(&payload, offset: 12 + index * 8, value: Int32(pair.1))
        }
        return box("stts", payload)
    }

    private func cttsBox(version: Int, pairs: [(Int, Int32)]) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 8 + pairs.count * 8)
        put32(&payload, offset: 0, value: Int32(version) << 24)
        put32(&payload, offset: 4, value: Int32(pairs.count))
        for (index, pair) in pairs.enumerated() {
            put32(&payload, offset: 8 + index * 8, value: Int32(pair.0))
            put32(&payload, offset: 12 + index * 8, value: pair.1)
        }
        return box("ctts", payload)
    }

    private func stszFixedBox(sampleSize: Int, sampleCount: Int) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 12)
        put32(&payload, offset: 0, value: 0)
        put32(&payload, offset: 4, value: Int32(sampleSize))
        put32(&payload, offset: 8, value: Int32(sampleCount))
        return box("stsz", payload)
    }

    private func captureFpsMetaBox(fps: Float) -> [UInt8] {
        var hdlrPayload = [UInt8](repeating: 0, count: 24)
        putASCII(&hdlrPayload, offset: 8, "mdta")
        let hdlr = box("hdlr", hdlrPayload)

        let keyName = Array("com.android.capture.fps".utf8)
        var keysPayload = [UInt8](repeating: 0, count: 8 + 8 + keyName.count)
        put32(&keysPayload, offset: 0, value: 0)
        put32(&keysPayload, offset: 4, value: 1)
        put32(&keysPayload, offset: 8, value: Int32(8 + keyName.count))
        for (index, byte) in Array("mdta".utf8).enumerated() {
            keysPayload[12 + index] = byte
        }
        for (index, byte) in keyName.enumerated() {
            keysPayload[16 + index] = byte
        }
        let keys = box("keys", keysPayload)

        var dataPayload = [UInt8](repeating: 0, count: 12)
        put32(&dataPayload, offset: 0, value: 23) // Float32 BE
        put32(&dataPayload, offset: 4, value: 0)
        put32(&dataPayload, offset: 8, value: Int32(bitPattern: fps.bitPattern))
        let data = box("data", dataPayload)

        let ilstEntry = be32(UInt32(8 + data.count)) + be32(1) + data
        let ilst = box("ilst", ilstEntry)
        return box("meta", [0, 0, 0, 0], hdlr, keys, ilst)
    }
}
