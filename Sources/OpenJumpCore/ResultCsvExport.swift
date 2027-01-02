import Foundation

/// Formats a finite number for a CSV cell with a POSIX dot decimal separator
/// and at most `fractionDigits` fractional digits. Trailing zeros (and a
/// trailing dot) are removed; grouping is never applied. This keeps exported
/// CSV independent of the device locale.
private func resultCsvDecimal(_ value: Double, fractionDigits: Int) -> String {
    let raw = String(
        format: "%.\(fractionDigits)f",
        locale: Locale(identifier: "en_US_POSIX"),
        arguments: [value]
    )
    guard raw.contains(".") else { return raw }
    var trimmed = raw
    while trimmed.hasSuffix("0") { trimmed.removeLast() }
    if trimmed.hasSuffix(".") { trimmed.removeLast() }
    return trimmed == "-0" ? "0" : trimmed
}

/// Canonical UTC ISO-8601 timestamp with millisecond precision, matching the
/// analytical backup export contract (`AppleDataExport`).
private func resultCsvUTCTimestamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}

/// Joins already-escaped cells into a CSV row (without the line ending).
private func resultCsvRow(_ cells: [String]) -> String {
    cells.joined(separator: ",")
}

/// CRLF-terminated CSV builder for one saved jump result: jump metrics and
/// optional temporal-jump event marks. Pure display/export-only code: stored
/// values are emitted unchanged in their canonical units (no unit conversion)
/// and every free-text cell is hardened through `AppleDataExport.csvText`.
///
/// Columns: `type,key,label,value,unit,ordinal,detail`.
public enum JumpResultCsvExport {
    private static let header = "type,key,label,value,unit,ordinal,detail"

    /// Builds a CRLF-terminated CSV document with the fixed header, four
    /// `meta` rows (protocol, athlete, recorded_at, notes), then one `metric`
    /// row per saved metric in provided order, then one `event` row per event
    /// mark in provided order. Missing athlete/timestamp/notes become empty
    /// cells. Metric values use a POSIX dot with at most four decimals and no
    /// grouping; event ordinals are the zero-based index in `events`.
    public static func write(
        protocolKey: SavedProtocol,
        protocolTitle: String,
        athleteName: String?,
        recordedAt: Date?,
        notes: String?,
        metrics: [SavedMetric],
        events: [JumpEventMark]
    ) -> String {
        var rows = [header]
        rows.append(resultCsvRow([
            "meta",
            "protocol",
            AppleDataExport.csvText(protocolTitle),
            AppleDataExport.csvText(protocolKey.rawValue),
            "",
            "",
            "",
        ]))
        rows.append(resultCsvRow([
            "meta",
            "athlete",
            "Athlete",
            AppleDataExport.csvText(athleteName ?? ""),
            "",
            "",
            "",
        ]))
        rows.append(resultCsvRow([
            "meta",
            "recorded_at",
            "Recorded at",
            AppleDataExport.csvText(recordedAt.map(resultCsvUTCTimestamp) ?? ""),
            "",
            "",
            "",
        ]))
        rows.append(resultCsvRow([
            "meta",
            "notes",
            "Notes",
            AppleDataExport.csvText(notes ?? ""),
            "",
            "",
            "",
        ]))

        for metric in metrics {
            rows.append(resultCsvRow([
                "metric",
                AppleDataExport.csvText(metric.key),
                AppleDataExport.csvText(metric.key),
                resultCsvDecimal(metric.value, fractionDigits: 4),
                AppleDataExport.csvText(metric.unit),
                String(metric.ordinal),
                "",
            ]))
        }

        for (ordinal, event) in events.enumerated() {
            let detail = "frame_index=\(event.frameIndex);pts_us=\(event.ptsUs)"
            rows.append(resultCsvRow([
                "event",
                AppleDataExport.csvText(event.kind.rawValue),
                AppleDataExport.csvText(event.kind.rawValue),
                "",
                "",
                String(ordinal),
                AppleDataExport.csvText(detail),
            ]))
        }

        return rows.map { $0 + "\r\n" }.joined()
    }
}

/// CRLF-terminated CSV builder for one saved multi-frame angle analysis: one
/// row per saved mark per frame, frames in ordinal order and marks in mark
/// ordinal order. Pure display/export-only code: points are emitted in
/// canonical presentation pixels, the interior angle is measured with
/// `AngleGeometry` and converted with the direct clinical reading, and angle
/// names are hardened through `AppleDataExport.csvText`.
///
/// Columns: `frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,
/// point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,
/// reading_preset,reading_formula`.
///
/// `degrees` is the clinical reading (not the raw interior angle) selected by
/// the saved analysis's frozen formula. The appended preset/formula columns
/// make that interpretation explicit; a formula-only record leaves the preset
/// cell empty instead of fabricating `direct`. All numeric cells use a POSIX
/// dot decimal separator (degrees with at most one decimal, pixel coordinates
/// with at most two) regardless of the supplied `locale`, so exports are
/// deterministic across devices. `athleteName` and `locale` are retained in
/// the signature for API compatibility; the fixed header has no athlete
/// column. Frames without marks and unmeasurable marks emit no row.
public enum AngleResultCsvExport {
    private static let header = "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula"

    public static func write(
        analysis: SavedAngleAnalysis,
        athleteName: String?,
        locale: Locale
    ) -> String {
        _ = (athleteName, locale)
        let presetCell = analysis.csvPresetValue
        let formulaCell = analysis.csvFormulaValue
        var rows = [header]

        for frame in analysis.frames.sorted(by: { $0.ordinal < $1.ordinal }) {
            let frameCells = [
                String(frame.ordinal),
                String(frame.assignedFrameIndex),
                String(frame.assignedPtsUs),
            ]
            for mark in frame.marks.sorted(by: { $0.ordinal < $1.ordinal }) {
                guard case .measured(let rawInteriorDegrees) = AngleGeometry.measure(markers: mark.markers) else {
                    continue
                }
                let reading = AngleClinicalMath.evaluate(
                    markers: mark.markers,
                    rawInteriorDegrees: rawInteriorDegrees,
                    formula: analysis.effectiveFormula
                )
                rows.append(resultCsvRow(frameCells + [
                    AppleDataExport.csvText(mark.name),
                    resultCsvDecimal(reading.displayDegrees, fractionDigits: 1),
                    resultCsvDecimal(mark.pointAX, fractionDigits: 2),
                    resultCsvDecimal(mark.pointAY, fractionDigits: 2),
                    resultCsvDecimal(mark.pointBX, fractionDigits: 2),
                    resultCsvDecimal(mark.pointBY, fractionDigits: 2),
                    resultCsvDecimal(mark.pointCX, fractionDigits: 2),
                    resultCsvDecimal(mark.pointCY, fractionDigits: 2),
                    presetCell,
                    formulaCell,
                ]))
            }
        }

        return rows.map { $0 + "\r\n" }.joined()
    }
}

/// CRLF-terminated CSV builder for a group testing session summary & attempts.
public enum TestingSessionCsvExport {
    private static let header = "rank,athlete_id,athlete_name,status,completed_attempts,target_attempts,best_value,mean_value,metric_key,metric_unit,attempt_values,group_name,protocol_key,protocol_title,side,drop_height_cm,session_status,created_at"

    public static func write(
        session: TestingSession,
        analytics: TestingSessionAnalytics,
        protocolTitle: String
    ) -> String {
        var rows = [header]
        let createdAt = resultCsvUTCTimestamp(session.createdAt)
        let dropText = session.dropHeightCm.map { resultCsvDecimal($0, fractionDigits: 2) } ?? ""
        for (idx, summary) in analytics.rankedSummaries.enumerated() {
            let status: String
            if summary.progress.isOmitted { status = "OMITTED" }
            else if summary.progress.isComplete { status = "COMPLETED" }
            else { status = "PENDING" }
            let rank = summary.bestValue != nil ? String(idx + 1) : ""
            let best = summary.bestValue.map { resultCsvDecimal($0, fractionDigits: 4) } ?? ""
            let mean = summary.meanValue.map { resultCsvDecimal($0, fractionDigits: 4) } ?? ""
            let attempts = summary.primaryValues.map { resultCsvDecimal($0, fractionDigits: 4) }.joined(separator: ";")
            rows.append(resultCsvRow([
                rank,
                AppleDataExport.csvText(summary.progress.participant.athleteID.uuidString),
                AppleDataExport.csvText(summary.progress.athleteName),
                status,
                String(summary.progress.completedAttempts),
                String(summary.progress.targetAttempts),
                best,
                mean,
                AppleDataExport.csvText(summary.metricKey ?? analytics.metricKey ?? ""),
                AppleDataExport.csvText(summary.metricUnit ?? analytics.metricUnit ?? ""),
                AppleDataExport.csvText(attempts),
                AppleDataExport.csvText(session.groupNameSnapshot),
                AppleDataExport.csvText(session.protocolKey.rawValue),
                AppleDataExport.csvText(protocolTitle),
                AppleDataExport.csvText(session.side ?? ""),
                dropText,
                AppleDataExport.csvText(session.status.rawValue),
                AppleDataExport.csvText(createdAt),
            ]))
        }
        return rows.map { $0 + "\r\n" }.joined()
    }
}

/// CRLF-terminated CSV builder for a multi-athlete comparison result table.
public enum ComparisonCsvExport {
    private static let header = "rank,athlete_id,athlete_name,series_title,unit,period,sort,best_value,recent_value,average_value,cv_percent,count"

    public static func write(
        seriesTitle: String,
        unit: String,
        periodLabel: String,
        sortLabel: String,
        rows: [AthleteComparisonRow]
    ) -> String {
        var out = [header]
        for (idx, row) in rows.enumerated() {
            let hasData = (row.stats?.count ?? 0) > 0
            let rank = hasData ? String(idx + 1) : ""
            let best = row.stats?.best.map { resultCsvDecimal($0, fractionDigits: 4) } ?? ""
            let recent = row.stats?.recent.map { resultCsvDecimal($0, fractionDigits: 4) } ?? ""
            let avg = row.stats?.average.map { resultCsvDecimal($0, fractionDigits: 4) } ?? ""
            let cv = row.stats?.coefficientOfVariationPercent.map { resultCsvDecimal($0, fractionDigits: 2) } ?? ""
            let count = String(row.stats?.count ?? 0)
            out.append(resultCsvRow([
                rank,
                AppleDataExport.csvText(row.athlete.id.uuidString),
                AppleDataExport.csvText(row.athlete.name),
                AppleDataExport.csvText(seriesTitle),
                AppleDataExport.csvText(unit),
                AppleDataExport.csvText(periodLabel),
                AppleDataExport.csvText(sortLabel),
                best,
                recent,
                avg,
                cv,
                count,
            ]))
        }
        return out.map { $0 + "\r\n" }.joined()
    }
}

/// CRLF-terminated CSV builder for a saved bilateral mobility evaluation.
/// Emits `meta` rows (athlete, recorded_at, notes) followed by one `reading`
/// row per stored test in canonical units (`cm` for ankle lunge, `deg` for
/// goniometry). All numeric cells use a POSIX dot decimal separator and text
/// cells are hardened via `AppleDataExport.csvText`.
///
/// Columns: `type,key,label,left,right,unit,asymmetry_percent,detail`.
public enum MobilityResultCsvExport {
    private static let header = "type,key,label,left,right,unit,asymmetry_percent,detail"

    public static func write(
        evaluation: SavedMobilityEvaluation,
        athleteName: String?
    ) -> String {
        var rows = [header]
        rows.append(resultCsvRow([
            "meta", "athlete", "Athlete",
            AppleDataExport.csvText(athleteName ?? ""),
            "", "", "", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "recorded_at", "Recorded at",
            AppleDataExport.csvText(resultCsvUTCTimestamp(evaluation.createdAt)),
            "", "", "", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "notes", "Notes",
            AppleDataExport.csvText(evaluation.notes),
            "", "", "", "",
        ]))

        for reading in evaluation.readings {
            let unit = reading.test == .ankleLunge ? "cm" : "deg"
            let leftStr = reading.left.flatMap { $0.isFinite ? resultCsvDecimal($0, fractionDigits: 2) : nil } ?? ""
            let rightStr = reading.right.flatMap { $0.isFinite ? resultCsvDecimal($0, fractionDigits: 2) : nil } ?? ""
            let asymStr: String
            if let l = reading.left, let r = reading.right, l.isFinite, r.isFinite {
                let maxAbs = max(abs(l), abs(r))
                if maxAbs > 1e-6 {
                    asymStr = resultCsvDecimal(abs(l - r) / maxAbs * 100.0, fractionDigits: 1)
                } else {
                    asymStr = "0"
                }
            } else {
                asymStr = ""
            }
            rows.append(resultCsvRow([
                "reading",
                AppleDataExport.csvText(reading.test.rawValue),
                AppleDataExport.csvText(reading.test.rawValue),
                leftStr,
                rightStr,
                unit,
                asymStr,
                AppleDataExport.csvText("region=\(reading.test.region.rawValue)"),
            ]))
        }

        return rows.map { $0 + "\r\n" }.joined()
    }
}

/// CRLF-terminated CSV builder for a saved Force–Velocity Profile (F–V)
/// assessment. Emits `meta`, `metric`, and `condition` rows in canonical SI
/// units (`kg`, `cm`, `N`, `m/s`, `W`, `N*s/m`, `%`).
///
/// Columns: `type,key,label,value,unit,detail`.
public enum FvpResultCsvExport {
    private static let header = "type,key,label,value,unit,detail"

    public static func write(
        assessment: SavedFvpAssessment,
        athleteName: String?
    ) -> String {
        var rows = [header]
        rows.append(resultCsvRow([
            "meta", "protocol", "Protocol",
            AppleDataExport.csvText(assessment.fvpProtocol.rawValue), "", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "athlete", "Athlete",
            AppleDataExport.csvText(athleteName ?? ""), "", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "recorded_at", "Recorded at",
            AppleDataExport.csvText(resultCsvUTCTimestamp(assessment.recordedAt)), "", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "body_mass_kg", "Body mass",
            resultCsvDecimal(assessment.bodyMassKg, fractionDigits: 2), "kg", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "push_off_cm", "Push-off distance",
            resultCsvDecimal(assessment.pushOffM * 100.0, fractionDigits: 1), "cm", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "source_fps", "Source FPS",
            assessment.sourceFps.flatMap { $0.isFinite ? resultCsvDecimal($0, fractionDigits: 0) : nil } ?? "",
            "fps", "",
        ]))
        rows.append(resultCsvRow([
            "meta", "notes", "Notes",
            AppleDataExport.csvText(assessment.notes ?? ""), "", "",
        ]))

        // Metric rows
        rows.append(resultCsvRow([
            "metric", "f0", "F0",
            assessment.f0N.isFinite ? resultCsvDecimal(assessment.f0N, fractionDigits: 2) : "",
            "N", "",
        ]))
        if let f0Rel = assessment.f0RelNPerKg, f0Rel.isFinite {
            rows.append(resultCsvRow([
                "metric", "f0_rel", "F0 relative",
                resultCsvDecimal(f0Rel, fractionDigits: 2), "N/kg", "",
            ]))
        }
        if let v0 = assessment.v0Mps, v0.isFinite {
            rows.append(resultCsvRow([
                "metric", "v0", "V0",
                resultCsvDecimal(v0, fractionDigits: 3), "m/s", "",
            ]))
        }
        if let pmax = assessment.pmaxW, pmax.isFinite {
            rows.append(resultCsvRow([
                "metric", "pmax", "Pmax",
                resultCsvDecimal(pmax, fractionDigits: 2), "W", "",
            ]))
        }
        if let pmaxRel = assessment.pmaxRelWPerKg, pmaxRel.isFinite {
            rows.append(resultCsvRow([
                "metric", "pmax_rel", "Pmax relative",
                resultCsvDecimal(pmaxRel, fractionDigits: 2), "W/kg", "",
            ]))
        }
        if assessment.sfvNsPerM.isFinite {
            rows.append(resultCsvRow([
                "metric", "sfv", "Sfv",
                resultCsvDecimal(assessment.sfvNsPerM, fractionDigits: 2), "N*s/m", "",
            ]))
        }
        if let r2 = assessment.r2, r2.isFinite {
            rows.append(resultCsvRow([
                "metric", "r2", "R2",
                resultCsvDecimal(r2, fractionDigits: 4), "", "",
            ]))
        }
        rows.append(resultCsvRow([
            "metric", "condition_count", "Conditions",
            String(assessment.conditionCount), "", "",
        ]))

        // Optimal slope and imbalance via fvpEvaluate on reconstructed points
        let sortedConditions = assessment.conditions.sorted { $0.ordinal < $1.ordinal }
        let points: [FvpConditionPoint] = sortedConditions.compactMap { cond in
            (try? fvpJumpPoint(
                massKg: cond.totalMassKg,
                heightM: cond.selectedHeightM,
                pushOffM: cond.pushOffM
            )).map { r in
                FvpConditionPoint(
                    conditionID: cond.conditionKey,
                    totalMassKg: cond.totalMassKg,
                    heightM: cond.selectedHeightM,
                    pushOffM: cond.pushOffM,
                    forceN: r.forceN,
                    velocityMps: r.velocityMps,
                    powerW: r.powerW
                )
            }
        }
        if !points.isEmpty,
           let eval = try? fvpEvaluate(
               evaluationID: assessment.sessionKey,
               fvpProtocol: assessment.fvpProtocol,
               bodyMassKg: assessment.bodyMassKg,
               points: points,
               sourceFps: assessment.sourceFps
           ) {
            if let sfvOpt = eval.profile.sfvOptNsPerM, sfvOpt.isFinite {
                rows.append(resultCsvRow([
                    "metric", "sfv_opt", "Sfv optimal",
                    resultCsvDecimal(sfvOpt, fractionDigits: 2), "N*s/m", "",
                ]))
            }
            if let imb = eval.profile.fvImbalancePercent, imb.isFinite {
                rows.append(resultCsvRow([
                    "metric", "fv_imbalance_percent", "FV imbalance",
                    resultCsvDecimal(imb, fractionDigits: 1), "%", "",
                ]))
            }
        }

        for cond in sortedConditions {
            let detail = "total_mass_kg=\(resultCsvDecimal(cond.totalMassKg, fractionDigits: 2));height_cm=\(resultCsvDecimal(cond.selectedHeightM * 100.0, fractionDigits: 2));push_off_cm=\(resultCsvDecimal(cond.pushOffM * 100.0, fractionDigits: 1))"
            rows.append(resultCsvRow([
                "condition",
                AppleDataExport.csvText(cond.conditionKey),
                "load_\(cond.ordinal + 1)",
                resultCsvDecimal(cond.addedLoadKg, fractionDigits: 2),
                "kg",
                AppleDataExport.csvText(detail),
            ]))
        }

        return rows.map { $0 + "\r\n" }.joined()
    }
}
