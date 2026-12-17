import Foundation
import CoreFoundation

enum LabFlag: String, Sendable {
    case low, high, normal, unknown
}

/// A single observation on a report. Never assign a numeric value to a negative
/// screen, an inequality ("<1") or a missing result.
struct LabResult: Identifiable, Sendable {
    let id: String
    let seriesID: String
    let recordID: String
    let date: String
    let day: Date?
    let clinic: String
    let vet: String
    let name: String
    let unit: String
    let value: String
    let number: Double?
    let low: Double?
    let high: Double?
    let rangeText: String?
    let estimatedRange: Bool
    fileprivate let analyte: String

    var flag: LabFlag {
        guard let number, low != nil || high != nil else { return .unknown }
        if let low, number < low { return .low }
        if let high, number > high { return .high }
        return .normal
    }

    private static func text(_ input: Any?) -> String? {
        if let raw = input as? String {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        guard let value = input as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return value.stringValue
    }

    private static func numeric(_ value: String?) -> Double? {
        guard let value, let n = Double(value), n.isFinite else { return nil }
        return n
    }

    // A collection date is a calendar day at the clinic, not a UTC instant.
    // Local noon avoids shifting it to the preceding day in the chart.
    private static func collectionDay(_ date: String) -> Date? {
        let fields = date.prefix(10).split(separator: "-")
        guard date.count == 10 || date.dropFirst(10).first == "T",
              fields.count == 3, fields[0].count == 4, fields[1].count == 2, fields[2].count == 2,
              let year = Int(fields[0]), year > 0,
              let month = Int(fields[1]), let day = Int(fields[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = DateComponents(year: year, month: month, day: day, hour: 12)
        guard parts.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: parts)
    }

    static func read(_ input: Any?, ownerID: String, recordID: String, date: String,
                     clinic: String, vet: String, notes: String) -> [LabResult] {
        guard let labs = input as? [Any], !labs.isEmpty else { return [] }
        let day = collectionDay(date)
        let estimated = notes.range(of: #"(?i)estimated\s+(?:reference\s+)?(?:ranges?|intervals?)"#,
                                    options: .regularExpression) != nil
        return labs.enumerated().compactMap { offset, entry in
            guard let row = entry as? [String: Any], let name = text(row["name"]) else { return nil }
            let unit = text(row["unit"]) ?? ""
            let value = text(row["value"])
            let lower = text(row["lo"]), upper = text(row["hi"])
            let lo = numeric(lower), hi = numeric(upper)
            // A malformed or inverted interval should never produce an alert.
            let valid = (lower == nil || lo != nil) && (upper == nil || hi != nil)
                && (lo ?? -.infinity) <= (hi ?? .infinity)
            let range: String?
            switch (lower, upper) {
            case let (l?, h?): range = "\(l)–\(h)"
            case let (l?, nil): range = "≥ \(l)"
            case let (nil, h?): range = "≤ \(h)"
            default: range = nil
            }
            let key = LabNames.analyte(name)
            let scale = LabNames.scale(unit, name: name)
            return LabResult(
                id: "\(ownerID)|\(recordID)|\(offset)", seriesID: "\(ownerID)|\(key)|\(scale)",
                recordID: recordID, date: date, day: day, clinic: clinic, vet: vet, name: name,
                unit: unit, value: value ?? "Not reported", number: numeric(value),
                low: valid ? lo : nil, high: valid ? hi : nil,
                rangeText: range.map { estimated ? $0 + " (estimated)" : $0 },
                estimatedRange: estimated && range != nil, analyte: key
            )
        }
    }
}

/// Results remain in the account's in-memory Records snapshot. Each chart is
/// limited to one pet, one analyte and one unit scale.
struct LabSeries: Identifiable, Sendable {
    let id: String
    let name: String
    let unit: String
    let searchable: String
    let results: [LabResult]     // newest first, including text-only results
    let points: [LabResult]      // oldest first, dated numeric results
    var latest: LabResult { results[0] }
    var latestRange: LabResult? { points.last { $0.low != nil && $0.high != nil } }

    static func group(_ records: [PetRecord]) -> [LabSeries] {
        let groups = Dictionary(grouping: records.flatMap(\.labs), by: \.seriesID)
        return groups.compactMap { LabSeries(id: $0.key, rows: $0.value) }.sorted { a, b in
            let comparison = a.name.localizedStandardCompare(b.name)
            return comparison == .orderedSame ? a.id < b.id : comparison == .orderedAscending
        }
    }

    private struct Reading: Hashable {
        let date: String
        let number: Double
    }

    private init?(id: String, rows: [LabResult]) {
        // As in the web drill-down, a numeric result may be copied into a
        // discharge summary. Prefer the copy with the most complete interval.
        var chosen = [Reading: Int]()
        var unique = [LabResult]()
        func quality(_ result: LabResult) -> Int {
            (result.low == nil ? 0 : 2) + (result.high == nil ? 0 : 2) + (result.estimatedRange ? 0 : 1)
        }
        for row in rows {
            if let n = row.number, row.day != nil {
                let reading = Reading(date: row.date, number: n)
                if let index = chosen[reading] {
                    if quality(row) > quality(unique[index]) { unique[index] = row }
                    continue
                }
                chosen[reading] = unique.count
            }
            unique.append(row)
        }
        unique.sort { ($0.day ?? .distantPast) > ($1.day ?? .distantPast) }
        guard let first = unique.first else { return nil }
        self.id = id
        results = unique
        points = unique.reversed().filter { $0.day != nil && $0.number != nil }
        let occurrences = Dictionary(grouping: unique, by: \.name).mapValues(\.count)
        name = unique.first { occurrences[$0.name] == occurrences.values.max() }?.name ?? first.name
        unit = first.unit
        let aliases = LabNames.aliases.compactMap { $0.value == first.analyte ? $0.key : nil }
        searchable = ([first.analyte, unit] + aliases + Array(Set(rows.map(\.name)))).joined(separator: " ")
    }
}

private enum LabNames {
    // Web Drill.jsx aliases plus common abbreviated headings in uploaded panels.
    static let aliases: [String: String] = [
        "a g ratio": "a/g ratio", "alanine aminotransferase": "alt", "alb": "albumin",
        "alb glob": "a/g ratio", "albumin globulin ratio": "a/g ratio", "alk phos": "alp",
        "alkaline phosphatase": "alp", "alkp": "alp", "alt sgpt": "alt", "amyl": "amylase",
        "b c ratio": "bun creatinine ratio", "band": "bands", "band neutrophils": "bands",
        "bas": "basophils", "baso": "basophils", "bicarbonate": "tco2", "bilirubin": "total bilirubin",
        "bilirubin total": "total bilirubin", "bun crea": "bun creatinine ratio", "bun urea": "bun",
        "ca": "calcium", "chol": "cholesterol", "ck": "creatine kinase", "cl": "chloride",
        "crea": "creatinine", "creat": "creatinine", "eos": "eosinophils", "glob": "globulin",
        "glu": "glucose", "hct": "hematocrit", "hgb": "hemoglobin", "idexx sdma": "sdma", "k": "potassium",
        "lipa": "lipase", "lym": "lymphocytes", "lymph": "lymphocytes", "lymphs": "lymphocytes",
        "mon": "monocytes", "mono": "monocytes", "monos": "monocytes", "na": "sodium", "na k": "na k ratio",
        "neu": "neutrophils", "neut": "neutrophils", "neut bands": "bands", "neuts": "neutrophils",
        "partial pressure of carbon dioxide vein": "pco2 vein", "phos": "phosphorus",
        "platelet count": "platelets", "plt": "platelets", "ret": "reticulocytes", "retic": "reticulocytes",
        "retics": "reticulocytes", "rhe": "reticulocyte hemoglobin", "seg neut": "neutrophils",
        "segmented neutrophils": "neutrophils", "segs": "neutrophils", "sgot": "ast", "sgpt": "alt",
        "tbil": "total bilirubin", "total carbon dioxide vein": "total co2 vein", "tp": "total protein",
        "urea": "bun", "urea nitrogen": "bun", "urine sp gravity": "urine specific gravity",
    ]

    static func analyte(_ name: String) -> String {
        // Keep clinical qualifiers (e.g. corrected calcium) and drop only
        // reporting-method notes and known redundant labels.
        let normalized = name.lowercased()
            .replacingOccurrences(of: #"\((?:manual|absolute|abs|gpt|sgpt|bicarbonate|%)\)"#,
                                  with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let key = normalized.hasPrefix("abs ") ? String(normalized.dropFirst(4)) : normalized
        return aliases[key] ?? (key.isEmpty ? name.lowercased() : key)
    }

    static func scale(_ unit: String, name: String) -> String {
        let key = unit.lowercased().replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "µ", with: "u").replacingOccurrences(of: "μ", with: "u")
        switch key {
        case "": return name.contains("%") ? "unlabelled-percent" : ""
        case "10^3/ul", "10³/ul": return "k/ul"
        case "10^6/ul", "10⁶/ul": return "m/ul"
        case "iu/l": return "u/l"
        case "/hpf": return "hpf"
        default: return key
        }
    }
}
