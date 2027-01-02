import Foundation

/// Parser for MyJump 2 CSV database exports (Spanish and English headers,
/// `;` or `,` delimiters, decimal `,` or `.`).
///
/// Physics contract: all stored metrics are recomputed from flight time
/// (and contact time for drop jumps) using `JumpMath` (`g = 9.80665`).
/// MyJump 2's CSV `Velocidad` (Samozino mean velocity = half of takeoff
/// velocity) and `RSI` (`ft / ct` dimensionless) are intentionally ignored.
public enum MyJump2CsvParser {
    public static let maxInputBytes = 8 * 1024 * 1024
    public static let maxRows = 50_000

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let dateFormats = [
        "d.M.yyyy, H:m",
        "d.M.yyyy, H:m:s",
        "d/M/yyyy, H:m",
        "d/M/yyyy H:m",
        "d/M/yyyy, H:m:s",
        "d/M/yyyy H:m:s",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd HH:mm",
        "yyyy-MM-dd'T'HH:mm:ss",
        "M/d/yyyy, H:m",
        "d.M.yyyy",
        "yyyy-MM-dd",
    ]

    private struct ColumnMap {
        let date: Int
        let team: Int?
        let name: Int?
        let bodyWeight: Int?
        let jumpType: Int
        let boxHeight: Int?
        let load: Int?
        let flightTime: Int
        let contactTime: Int?
        let stiffness: Int?
    }

    public static func parse(data: Data, timeZone: TimeZone = .current) throws -> ExternalImportDocument {
        guard !data.isEmpty else { throw ExternalImportError.emptyFile }
        guard data.count <= maxInputBytes else { throw ExternalImportError.tooLarge }

        var rawText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        if rawText.hasPrefix("\u{FEFF}") {
            rawText.removeFirst()
        }
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExternalImportError.emptyFile
        }

        let delimiter = detectDelimiter(in: rawText)
        let allRows = parseCSVRows(rawText, delimiter: delimiter)
            .filter { row in row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

        guard allRows.count >= 2 else { throw ExternalImportError.emptyFile }
        guard allRows.count - 1 <= maxRows else { throw ExternalImportError.tooLarge }

        let header = allRows[0]
        guard let columns = resolveColumns(header: header) else {
            throw ExternalImportError.invalidFormat
        }

        let formatters = dateFormats.map { format -> DateFormatter in
            let formatter = DateFormatter()
            formatter.locale = posixLocale
            formatter.timeZone = timeZone
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.isLenient = false
            formatter.dateFormat = format
            return formatter
        }

        var jumps: [ExternalImportedJump] = []
        jumps.reserveCapacity(allRows.count - 1)

        var skippedUnsupportedProtocolCount = 0
        var skippedInvalidRowCount = 0
        var loadedJumpCount = 0
        var normalizedDropHeightCount = 0
        var protocolCounts: [SavedProtocol: Int] = [:]
        var unsupportedProtocolSet = Set<String>()
        var occurrenceCounts: [String: Int] = [:]
        var teamSet = Set<String>()
        var minDate: Date?
        var maxDate: Date?

        struct AthleteAccumulator {
            var displayName: String
            var latestWeightKg: Double?
            var latestWeightDate: Date?
            var teams: Set<String>
            var jumpCount: Int
        }
        var athleteMap: [String: AthleteAccumulator] = [:]
        var athleteOrder: [String] = []

        for (offset, row) in allRows.dropFirst().enumerated() {
            let rowIndex = offset + 2 // 1-based line number accounting for header

            guard let dateRaw = cell(row, at: columns.date),
                  let recordedAt = parseDate(dateRaw, formatters: formatters),
                  recordedAt.timeIntervalSince1970.isFinite else {
                skippedInvalidRowCount += 1
                continue
            }

            guard let rawType = cell(row, at: columns.jumpType), !rawType.isEmpty else {
                skippedInvalidRowCount += 1
                continue
            }

            guard let (protocolKey, side) = mapProtocol(rawType) else {
                skippedUnsupportedProtocolCount += 1
                unsupportedProtocolSet.insert(rawType)
                continue
            }

            // Athlete name: trim trailing spaces; fall back to "MyJump 2" only if column is absent.
            let athleteName: String
            if let nameColumn = columns.name {
                guard let rawName = cell(row, at: nameColumn), !rawName.isEmpty,
                      rawName.count <= 120, !rawName.contains("\0") else {
                    skippedInvalidRowCount += 1
                    continue
                }
                athleteName = rawName
            } else {
                athleteName = "MyJump 2"
            }

            let normalizedAthleteKey = SearchText.normalizeForSearch(athleteName)

            let teamName: String? = columns.team.flatMap { col -> String? in
                guard let raw = cell(row, at: col), !raw.isEmpty,
                      raw.count <= 120, !raw.contains("\0") else { return nil }
                return raw
            }

            let bodyWeightKg: Double? = columns.bodyWeight.flatMap { col -> Double? in
                guard let raw = cell(row, at: col),
                      let parsed = parseDecimal(raw),
                      parsed.isFinite, parsed > 0 else { return nil }
                return parsed
            }

            let addedLoadKg: Double? = columns.load.flatMap { col -> Double? in
                guard let raw = cell(row, at: col),
                      let parsed = parseDecimal(raw),
                      parsed.isFinite, parsed > 0 else { return nil }
                return parsed
            }

            let stiffnessKNPerM: Double? = columns.stiffness.flatMap { col -> Double? in
                guard let raw = cell(row, at: col),
                      let parsed = parseDecimal(raw),
                      parsed.isFinite, parsed > 0 else { return nil }
                return parsed
            }

            guard let flightRaw = cell(row, at: columns.flightTime),
                  let flightTimeMs = parseDecimal(flightRaw),
                  flightTimeMs.isFinite, flightTimeMs >= 50.0 else {
                skippedInvalidRowCount += 1
                continue
            }

            let flightUs = Int64((flightTimeMs * 1000.0).rounded())
            let flight: JumpMath.FlightResults
            do {
                flight = try JumpMath.computeFlight(takeoffUs: 0, landingUs: flightUs)
            } catch {
                skippedInvalidRowCount += 1
                continue
            }

            let metrics: [SavedMetric]
            var dropHeightCm: Double?
            var dropHeightNormalized = false
            var contactUsForHash: Int64?

            if protocolKey == .dropJump {
                guard let contactColumn = columns.contactTime,
                      let contactRaw = cell(row, at: contactColumn),
                      let contactTimeMs = parseDecimal(contactRaw),
                      contactTimeMs.isFinite, contactTimeMs >= 10.0 else {
                    skippedInvalidRowCount += 1
                    continue
                }
                guard let boxColumn = columns.boxHeight,
                      let boxRaw = cell(row, at: boxColumn),
                      let rawBox = parseDecimal(boxRaw),
                      rawBox.isFinite, rawBox > 0 else {
                    skippedInvalidRowCount += 1
                    continue
                }

                // MyJump 2 sometimes writes cm (e.g. 35,00) into the column labelled in meters (0,35).
                let cmRaw: Double
                if rawBox > 3.0 {
                    cmRaw = rawBox
                    dropHeightNormalized = true
                } else {
                    cmRaw = rawBox * 100.0
                    dropHeightNormalized = false
                }
                let roundedCm = (cmRaw * 100.0).rounded() / 100.0
                guard roundedCm.isFinite, roundedCm > 0 else {
                    skippedInvalidRowCount += 1
                    continue
                }
                dropHeightCm = roundedCm

                let contactUs = Int64((contactTimeMs * 1000.0).rounded())
                guard contactUs > 0 else {
                    skippedInvalidRowCount += 1
                    continue
                }
                contactUsForHash = contactUs
                let contactTimeS = Double(contactUs) / 1_000_000.0
                let contactMs = Double(contactUs) / 1000.0
                let rsi = flight.heightM / contactTimeS
                guard rsi.isFinite, rsi > 0 else {
                    skippedInvalidRowCount += 1
                    continue
                }

                do {
                    metrics = [
                        try SavedMetric(key: "RSI", unit: "METER_PER_SECOND", value: rsi, ordinal: 0),
                        try SavedMetric(key: "CONTACT_TIME_MS", unit: "MILLISECOND", value: contactMs, ordinal: 1),
                        try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: flight.heightCm, ordinal: 2),
                        try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: flight.flightTimeMs, ordinal: 3),
                    ]
                } catch {
                    skippedInvalidRowCount += 1
                    continue
                }
            } else {
                do {
                    metrics = [
                        try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: flight.heightCm, ordinal: 0),
                        try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: flight.flightTimeMs, ordinal: 1),
                        try SavedMetric(key: "TAKEOFF_VELOCITY_MPS", unit: "METER_PER_SECOND", value: flight.takeoffVelocityMS, ordinal: 2),
                    ]
                } catch {
                    skippedInvalidRowCount += 1
                    continue
                }
            }

            let dropFormatted = String(format: "%.2f", locale: posixLocale, dropHeightCm ?? 0.0)
            let loadFormatted = String(format: "%.2f", locale: posixLocale, addedLoadKg ?? 0.0)
            let fingerprint = "\(normalizedAthleteKey)|\(Int64(recordedAt.timeIntervalSince1970))|\(protocolKey.rawValue)|\(side ?? "")|\(dropFormatted)|\(loadFormatted)|\(flightUs)|\(contactUsForHash ?? 0)"
            let hash = String(PureSHA256.hexDigest(of: Array(fingerprint.utf8)).prefix(24))
            let occurrence = (occurrenceCounts[hash] ?? 0) + 1
            occurrenceCounts[hash] = occurrence
            let sessionKey = "\(ExternalAppSource.myJump2.sessionKeyPrefix)\(hash)#\(occurrence)"

            if addedLoadKg != nil { loadedJumpCount += 1 }
            if dropHeightNormalized { normalizedDropHeightCount += 1 }
            protocolCounts[protocolKey, default: 0] += 1
            if let teamName { teamSet.insert(teamName) }
            if minDate == nil || recordedAt < minDate! { minDate = recordedAt }
            if maxDate == nil || recordedAt > maxDate! { maxDate = recordedAt }

            if var acc = athleteMap[normalizedAthleteKey] {
                acc.jumpCount += 1
                if let teamName { acc.teams.insert(teamName) }
                if let bodyWeightKg {
                    if acc.latestWeightDate == nil || recordedAt >= acc.latestWeightDate! {
                        acc.latestWeightKg = bodyWeightKg
                        acc.latestWeightDate = recordedAt
                    }
                }
                athleteMap[normalizedAthleteKey] = acc
            } else {
                athleteOrder.append(normalizedAthleteKey)
                athleteMap[normalizedAthleteKey] = AthleteAccumulator(
                    displayName: athleteName,
                    latestWeightKg: bodyWeightKg,
                    latestWeightDate: bodyWeightKg == nil ? nil : recordedAt,
                    teams: teamName.map { Set([$0]) } ?? [],
                    jumpCount: 1
                )
            }

            jumps.append(ExternalImportedJump(
                rowIndex: rowIndex,
                sessionKey: sessionKey,
                athleteName: athleteName,
                normalizedAthleteKey: normalizedAthleteKey,
                teamName: teamName,
                bodyWeightKg: bodyWeightKg,
                protocolKey: protocolKey,
                side: side,
                dropHeightCm: dropHeightCm,
                addedLoadKg: addedLoadKg,
                stiffnessKNPerM: stiffnessKNPerM,
                recordedAt: recordedAt,
                metrics: metrics,
                dropHeightAutoNormalizedFromCm: dropHeightNormalized
            ))
        }

        guard !jumps.isEmpty else {
            throw ExternalImportError.noSupportedRows
        }

        let athletes = athleteOrder.compactMap { key -> ExternalImportAthleteSummary? in
            guard let acc = athleteMap[key] else { return nil }
            return ExternalImportAthleteSummary(
                normalizedKey: key,
                displayName: acc.displayName,
                latestWeightKg: acc.latestWeightKg,
                teamNames: acc.teams.sorted(),
                jumpCount: acc.jumpCount
            )
        }

        let dateRange: ClosedRange<Date>?
        if let minDate, let maxDate {
            dateRange = minDate...maxDate
        } else {
            dateRange = nil
        }

        return ExternalImportDocument(
            source: .myJump2,
            jumps: jumps,
            athletes: athletes,
            teamNames: teamSet.sorted(),
            skippedUnsupportedProtocolCount: skippedUnsupportedProtocolCount,
            skippedInvalidRowCount: skippedInvalidRowCount,
            loadedJumpCount: loadedJumpCount,
            normalizedDropHeightCount: normalizedDropHeightCount,
            protocolCounts: protocolCounts,
            dateRange: dateRange,
            unsupportedProtocolNames: unsupportedProtocolSet.sorted()
        )
    }

    // MARK: - Header & CSV parsing

    private static func resolveColumns(header: [String]) -> ColumnMap? {
        let normalized = header.map {
            SearchText.normalizeForSearch($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        func index(matchingExact candidates: [String]) -> Int? {
            normalized.firstIndex { candidates.contains($0) }
        }
        func index(containing candidates: [String]) -> Int? {
            normalized.firstIndex { headerName in
                candidates.contains { headerName.contains($0) }
            }
        }

        guard let date = index(matchingExact: ["fecha", "date"]) ?? index(containing: ["fecha", "date"]),
              let jumpType = index(matchingExact: ["tipo de salto", "jump type", "jump", "type"])
                ?? index(containing: ["tipo de salto", "jump type"]),
              let flightTime = index(containing: ["tiempo de vuelo", "flight time"]) else {
            return nil
        }

        let team = index(matchingExact: ["equipo", "team", "group", "grupo"])
            ?? index(containing: ["equipo", "team", "grupo"])
        let name = index(matchingExact: ["nombre", "name", "athlete", "atleta", "subject"])
            ?? index(containing: ["nombre", "athlete", "atleta", "subject"])
        let bodyWeight = index(containing: ["peso", "body mass", "body weight", "weight"])
        let boxHeight = index(containing: ["cajon", "box height", "drop height"])
        let load = index(containing: ["carga", "load"])
        let contactTime = index(containing: ["tiempo de contacto", "contact time"])
        let stiffness = index(containing: ["stiffness", "rigidez"])

        return ColumnMap(
            date: date,
            team: team,
            name: name,
            bodyWeight: bodyWeight,
            jumpType: jumpType,
            boxHeight: boxHeight,
            load: load,
            flightTime: flightTime,
            contactTime: contactTime,
            stiffness: stiffness
        )
    }

    private static func detectDelimiter(in text: String) -> Character {
        var inQuotes = false
        var semicolons = 0
        var commas = 0
        var sawContent = false

        for ch in text {
            if ch == "\"" {
                inQuotes.toggle()
            } else if !inQuotes {
                if ch == "\n" || ch == "\r" {
                    if sawContent { break }
                } else if ch == ";" {
                    semicolons += 1
                    sawContent = true
                } else if ch == "," {
                    commas += 1
                    sawContent = true
                } else if !ch.isWhitespace {
                    sawContent = true
                }
            }
        }
        return semicolons >= commas ? ";" : ","
    }

    private static func parseCSVRows(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false

        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == delimiter {
                    row.append(field)
                    field = ""
                } else if ch == "\r" {
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    if i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                } else if ch == "\n" {
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                } else {
                    field.append(ch)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func cell(_ row: [String], at index: Int) -> String? {
        guard index >= 0 && index < row.count else { return nil }
        let trimmed = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Protocol, Date & Number parsing

    private static func mapProtocol(_ raw: String) -> (SavedProtocol, String?)? {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let key = SearchText.normalizeForSearch(collapsed).uppercased()

        switch key {
        case "CMJ":
            return (.cmj, nil)
        case "SJ":
            return (.sj, nil)
        case "DJ", "DROP JUMP", "DROPJUMP":
            return (.dropJump, nil)
        case "ABALAKOV", "ABK", "CMJ FREE ARMS", "CMJFA", "CMJ BRAZOS LIBRES":
            return (.abalakov, nil)
        case "CMJ L", "CMJ LEFT", "CMJ IZQ", "CMJ IZQUIERDA",
             "SLJ L", "SINGLE LEG LEFT", "SINGLE LEG L", "UNILATERAL LEFT":
            return (.unilateral, "LEFT")
        case "CMJ R", "CMJ RIGHT", "CMJ DER", "CMJ DERECHA",
             "SLJ R", "SINGLE LEG RIGHT", "SINGLE LEG R", "UNILATERAL RIGHT":
            return (.unilateral, "RIGHT")
        default:
            return nil
        }
    }

    private static func parseDate(_ raw: String, formatters: [DateFormatter]) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for formatter in formatters {
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    static func parseDecimal(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let hasComma = cleaned.contains(",")
        let hasDot = cleaned.contains(".")
        let normalized: String
        if hasComma && hasDot {
            if let lastComma = cleaned.lastIndex(of: ","),
               let lastDot = cleaned.lastIndex(of: "."),
               lastComma > lastDot {
                // European format: 1.234,56
                normalized = cleaned
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else {
                // US format: 1,234.56
                normalized = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma {
            normalized = cleaned.replacingOccurrences(of: ",", with: ".")
        } else {
            normalized = cleaned
        }
        guard let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}
