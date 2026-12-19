import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RecordFile: Identifiable, Sendable {
    let ownerID: String
    let key: String
    let title: String
    let subtitle: String
    let firstPage: Int?
    var id: String { key }

    // Saved receipt emails are inert text. Never load remote images, scripts or links.
    func text(from data: Data) -> String? {
        let ext = (key as NSString).pathExtension.lowercased()
        guard ["html", "htm", "txt"].contains(ext), var text = String(data: data, encoding: .utf8) else { return nil }
        if ext == "txt" { return text }
        for (pattern, replacement) in [
            (#"(?is)<(head|script|style)\b[^>]*>.*?</\1>"#, " "),
            (#"(?i)<(br|/p|/div|/tr|/li|/h\d)\b[^>]*>"#, "\n"),
            (#"<[^>]*>"#, " "), (#"[ \t]+"#, " "), (#"\n\s*\n+"#, "\n")
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, value) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&#36;", "$"),
                                ("&rsquo;", "’"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct PetRecord: Identifiable, Sendable {
    struct Detail: Identifiable, Sendable {
        let title: String
        let lines: [String]
        var id: String { title }
    }

    let id: String
    let type: String
    let title: String
    let date: String
    let clinic: String
    let vet: String
    let notes: String
    let amount: String?
    let files: [RecordFile]
    let labs: [LabResult]
    let details: [Detail]
    let number: String?
    let searchable: String
    let isHomeDose: Bool

    /// Historic entries use both string and numeric IDs, measurements and lab values.
    init(_ row: [String: Any], ownerID: String) throws {
        func field(_ value: Any?) -> String? {
            let s = (value as? String) ?? (value as? NSNumber)?.stringValue
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        func money(_ value: Any?) -> String? {
            guard let s = field(value), let n = Double(s), n.isFinite else { return nil }
            return n.formatted(.currency(code: "USD"))
        }
        func joined(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " · ") }
        guard let identifier = field(row["id"]) else { throw RecordsIssue.unreadable }
        id = identifier
        number = field(row["ksNo"])
        let claim = row["claim"] as? [String: Any] ?? [:]
        type = (claim["estimate"] as? Bool) == true ? "Estimate" : field(row["type"]) ?? "Other"
        title = field(row["title"]) ?? type
        date = field(row["date"]) ?? "Undated"
        clinic = field(row["clinic"]) ?? ""
        vet = field(row["vet"]) ?? ""
        // Match the owner log's generated records. @Home alone also includes
        // manual vaccines and weigh-ins. A clinic note may mention self-administration.
        let heading = title.lowercased()
        let doseTitle = heading.hasPrefix("self-administered — ") ||
            heading.hasPrefix("self-administered preventative — ") ||
            heading == "self-administered preventative (home)"
        isHomeDose = clinic.lowercased() == "@home" && vet.isEmpty &&
            (type == "Rx" || type == "Preventative Care") && doseTitle
        notes = field(row["notes"]) ?? ""
        amount = money(row["amount"])
        labs = LabResult.read(row["labs"], ownerID: ownerID, recordID: identifier,
                              date: date, clinic: clinic, vet: vet, notes: notes)

        var docs = [RecordFile]()
        if let key = field(row["fileKey"]) {
            let range = (row["pageRange"] as? [Any] ?? []).compactMap { field($0).flatMap(Int.init) }.filter { $0 > 0 }
            let pages = range.first.map { first in
                if let last = range.last, last > first { return "Pages \(first)–\(last)" }
                return "Page \(first)"
            }
            docs.append(RecordFile(ownerID: ownerID, key: key, title: "Original document",
                                   subtitle: pages ?? "", firstPage: range.first))
        }
        for case let file as [String: Any] in row["attachments"] as? [Any] ?? [] {
            guard let key = field(file["key"]), !docs.contains(where: { $0.key == key }) else { continue }
            docs.append(RecordFile(ownerID: ownerID, key: key, title: field(file["kind"]) ?? "Attachment",
                                   subtitle: joined(field(file["name"]), field(file["date"]), field(file["note"])),
                                   firstPage: nil))
        }
        files = docs

        var sections = [Detail]()
        func add(_ heading: String, _ lines: [String?]) {
            let rows = lines.compactMap { $0 }.filter { !$0.isEmpty }
            if !rows.isEmpty { sections.append(Detail(title: heading, lines: rows)) }
        }
        func list(_ key: String, _ heading: String, _ describe: ([String: Any]) -> String) {
            add(heading, (row[key] as? [Any] ?? []).map { item in
                if let entry = item as? [String: Any] { return describe(entry) }
                return field(item)
            })
        }
        add("Visit", [field(row["weight"]).map { "Weight \($0) lb" }])
        list("meds", "Medications") { m in
            joined(field(m["name"]), field(m["dose"]), field(m["freq"]), field(m["where"]),
                   field(m["start"]), field(m["days"]).map { "\($0) days" }, field(m["instructions"]))
        }
        list("labs", "Lab results") { lab in
            let range = [field(lab["lo"]), field(lab["hi"])]
            let limits: String?
            switch (range[0], range[1]) {
            case let (low?, high?): limits = "Reference \(low)–\(high)"
            case let (low?, nil): limits = "Minimum \(low)"
            case let (nil, high?): limits = "Maximum \(high)"
            default: limits = nil
            }
            return joined(field(lab["name"]), [field(lab["value"]), field(lab["unit"])].compactMap { $0 }.joined(separator: " "), limits)
        }
        list("vaccines", "Vaccines & reminders") { v in
            joined(field(v["name"]), (v["reminder"] as? Bool) == true ? "Reminder" : nil,
                   field(v["nextDue"]).map { "Due \($0)" })
        }
        list("weights", "Weight history") { w in
            joined(field(w["date"]), field(w["lb"]).map { "\($0) lb" })
        }
        list("items", "Items") { i in
            joined(field(i["desc"]) ?? field(i["name"]), money(i["amount"]), field(i["cat"]))
        }
        add("Billing & insurance", [
            field(claim["invoiceNo"]).map { "Invoice #\($0)" },
            field(claim["claimNo"]).map { "Claim #\($0)" },
            field(claim["submittedOn"]).map { "Submitted \($0)" },
            money(claim["covered"]).map { "Covered \($0)" },
            money(claim["reimbursed"]).map { "Reimbursed \($0)" },
            field(claim["denied"]), field(claim["personalNote"])
        ])
        details = sections
        let words = [title, date, type, clinic, vet, notes, number ?? "", amount ?? ""]
        searchable = (words + docs.map(\.subtitle) + sections.flatMap(\.lines)).joined(separator: " ")
    }
}

/// Presentation only. Keep the full collection for Labs, refresh and record details.
struct RecordFilters {
    var query = ""
    var category = ""
    var filesOnly = false
    var showHomeDoses = false

    func results(in records: [PetRecord]) -> (visible: [PetRecord], homeCount: Int) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var homeCount = 0
        let visible = records.filter { record in
            guard (category.isEmpty || record.type == category),
                  (!filesOnly || !record.files.isEmpty),
                  (term.isEmpty || record.searchable.localizedStandardContains(term)) else { return false }
            if record.isHomeDose {
                homeCount += 1
                return showHomeDoses
            }
            return true
        }
        return (visible, homeCount)
    }
}

enum RecordsIssue: LocalizedError {
    case unreadable, missing, unsupported, offline
    var errorDescription: String? {
        switch self {
        case .unreadable: return "This record couldn’t be verified for the current pet."
        case .missing: return "The original file couldn’t be found."
        case .unsupported: return "This file can’t be displayed."
        case .offline: return "Couldn’t reach KareySharey. Check your connection and try again."
        }
    }
}

struct RecordsService: Sendable {
    let transport: any KareyTransport
    init(transport: any KareyTransport = OwnerTransport()) { self.transport = transport }

    private func get(_ path: String, token: String) async throws -> Data {
        guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: "https://kareysharey.com/api/owner/" + path) else { throw RecordsIssue.unreadable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(token, forHTTPHeaderField: "X-Owner-Token")
        request.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        request.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        try Task.checkCancellation()
        let (data, status) = try await transport.send(request)
        try Task.checkCancellation()
        switch status {
        case 200: return data
        case 401: throw KareyAPIError.unauthorized
        case 404: throw RecordsIssue.missing
        default: throw RecordsIssue.offline
        }
    }

    private func ownerData(token: String) async throws -> (Data, [String: Any], String) {
        let data = try await get("bootstrap", token: token)
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pet = body["pet"] as? [String: Any], let id = pet["id"] as? String,
              !id.isEmpty, token.hasPrefix(id + ".") else { throw RecordsIssue.unreadable }
        return (data, body, id)
    }

    func bootstrap(token: String) async throws -> Data {
        try await ownerData(token: token).0
    }

    func records(token: String) async throws -> [PetRecord] {
        let (_, body, id) = try await ownerData(token: token)
        guard let rows = body["records"] as? [[String: Any]] else { throw RecordsIssue.unreadable }
        return try rows.map { try PetRecord($0, ownerID: id) }
    }

    func document(_ file: RecordFile, token: String) async throws -> Data {
        guard token.hasPrefix(file.ownerID + "."), !file.key.isEmpty, file.key != ".", file.key != "..",
              !file.key.contains("/"), !file.key.contains("\\"),
              let name = file.key.addingPercentEncoding(withAllowedCharacters:
                .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else { throw RecordsIssue.unreadable }
        return try await get("doc/" + name, token: token)
    }
}
