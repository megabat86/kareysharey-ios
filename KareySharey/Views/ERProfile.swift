import Foundation

/// Read only the ER fields of the signed-in pet. Discard the full bootstrap, including the
/// original chip number, once the summary is prepared. No default medical authorizations.
struct ERProfile: Sendable {
    struct Contact: Sendable {
        let role: String?
        let name: String?
        let phone: String?
        let note: String?
        var callURL: URL? {
            guard let phone, phone.allSatisfy({ "0123456789+ .()-".contains($0) }) else { return nil }
            let digits = phone.filter(\.isNumber)
            guard (7...15).contains(digits.count) else { return nil }
            return URL(string: "tel:" + (phone.hasPrefix("+") ? "+" : "") + digits)
        }
    }
    struct Vaccination: Sendable {
        let name: String
        var given: String?
        var due: String?
    }
    let petID: String
    let name: String
    let nickname: String?
    let description: String
    let birthDate: String?
    let photoURL: URL?
    let weight: String?
    let conditionScore: String?
    let chip: String?
    let rabies: String?
    let allergies: String?
    let stabilization: String?
    let cpr: String?
    let exception: String?
    let limit: String?
    let owner: Contact
    let contacts: [Contact]
    let insurance: Contact
    let vaccines: [Vaccination]
    let fetchedAt: Date

    // Called off the main actor. Older profiles may encode a tag, phone or weight as a number.
    static func load(token: String) async throws -> Self {
        let data = try await RecordsService().bootstrap(token: token)
        try Task.checkCancellation()
        return try Self(data: data, token: token)
    }

    init(data: Data, token: String) throws {
        typealias Object = [String: Any]
        func value(_ key: String, in row: Object) -> String? {
            let raw = (row[key] as? String) ?? (row[key] as? NSNumber)?.stringValue
            guard let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else { return nil }
            return clean
        }
        guard let body = try JSONSerialization.jsonObject(with: data) as? Object,
              let pet = body["pet"] as? Object, let id = value("id", in: pet),
              token.hasPrefix(id + "."), let petName = value("name", in: pet),
              let care = pet["care"] as? Object else { throw KareyAPIError.invalidResponse }
        fetchedAt = Date()
        petID = id
        name = petName
        nickname = value("nickname", in: pet)
        description = ["species", "breed", "color", "sex"].compactMap { value($0, in: pet) }.joined(separator: " · ")
        birthDate = value("dob", in: pet)
        if value("photoKey", in: pet) != nil,
           var parts = URLComponents(string: "https://kareysharey.com/api/public/photo") {
            parts.queryItems = [URLQueryItem(name: "pet", value: value("slug", in: pet) ?? id)]
            photoURL = parts.url
        } else { photoURL = nil }
        let feeding = care["feeding"] as? Object ?? [:]
        conditionScore = value("bcs", in: feeding)
        allergies = value("allergies", in: feeding)
        chip = value("chip", in: pet).map { number in
            let suffix = number.count > 2 ? String(number.suffix(2)) : ""
            return (value("chipLabel", in: pet) ?? "Chip") + " •••••" + suffix
        }
        rabies = value("rabiesTag", in: pet).map { tag in
            [tag, value("rabiesIssuer", in: pet)].compactMap { $0 }.joined(separator: " · ")
        }

        let directive = care["directives"] as? Object ?? [:]
        let notes = value("stabilization", in: directive)
        switch value("stabilizationChoice", in: directive) {
        case "yes": stabilization = "Authorized"
        case "no": stabilization = "Not pre-authorized"
        case "notes": stabilization = "Authorized with notes\n" + (notes ?? "Notes unavailable")
        default: stabilization = notes
        }
        cpr = ["cprChoice", "cpr"].compactMap { value($0, in: directive) }.joined(separator: "\n").nilIfEmptyForER
        exception = value("cprException", in: directive)
        switch value("depositChoice", in: directive) {
        case "no": limit = "No limit selected"
        case "yes": limit = value("deposit", in: directive) ?? "Limit selected, details unavailable"
        default: limit = value("deposit", in: directive)
        }

        let person = care["owner"] as? Object ?? [:]
        owner = Contact(role: "Owner", name: value("name", in: person), phone: value("phone", in: person),
                        note: value("address", in: person))
        let policy = care["insurance"] as? Object ?? [:]
        insurance = Contact(role: nil, name: value("insurer", in: policy), phone: value("phone", in: policy),
                            note: value("policyNumber", in: policy).map { "Policy #\($0)" })
        var list = (care["contacts"] as? [Object] ?? []).map {
            Contact(role: value("role", in: $0), name: value("name", in: $0),
                    phone: value("phone", in: $0), note: value("note", in: $0))
        }
        if !list.contains(where: { $0.role == "Regular vet" && $0.name != nil }),
           let vet = value("rdvm", in: care) {
            list.append(Contact(role: "Regular vet", name: vet, phone: nil, note: nil))
        }
        contacts = list

        let records = body["records"] as? [Object] ?? []
        var weights = [String: Double]()
        var shots = [String: Vaccination]()
        func day(_ key: String, _ row: Object) -> String? {
            guard let stamp = value(key, in: row), stamp.count == 10,
                  stamp.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
            return stamp
        }
        func readWeight(_ key: String, _ row: Object) {
            guard let date = day("date", row), let text = value(key, in: row),
                  let lb = Double(text), lb > 0, lb.isFinite else { return }
            weights[date] = lb
        }
        for record in records {
            for row in record["weights"] as? [Object] ?? [] { readWeight("lb", row) }
            for entry in record["vaccines"] as? [Object] ?? [] {
                guard let label = value("name", in: entry) else { continue }
                let key = label.lowercased()
                var shot = shots[key] ?? Vaccination(name: label)
                if (entry["reminder"] as? Bool) != true, let stamp = day("date", record), stamp > (shot.given ?? "") {
                    shot.given = stamp
                }
                if let next = day("nextDue", entry), next > (shot.due ?? "") { shot.due = next }
                if shot.given != nil || shot.due != nil { shots[key] = shot }
            }
        }
        // Measurements recorded at the visit take priority over historical chart imports.
        for record in records { readWeight("weight", record) }
        if let date = weights.keys.max(), let lb = weights[date] {
            weight = String(format: "%.1f kg  ·  %.1f lb", lb * 0.45359237, lb) + "  ·  " + date
        } else { weight = nil }
        vaccines = shots.values.sorted { ($0.due ?? "9999", $0.name) < ($1.due ?? "9999", $1.name) }
    }
}

private extension String {
    var nilIfEmptyForER: String? { isEmpty ? nil : self }
}
