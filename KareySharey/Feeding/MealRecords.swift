import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Use the existing pet-scoped Records API. Only rows carrying our marker are
/// managed here. Ordinary medical records and the web nutrition profile stay intact.
struct MealRecords {
    private static let marker = "kareysharey.meals.v1"
    let transport: any KareyTransport
    init(transport: any KareyTransport = OwnerTransport()) { self.transport = transport }

    enum Issue: LocalizedError {
        case invalid, offline, signIn, changed, duplicate, unverified, attached

        var errorDescription: String? {
            switch self {
            case .invalid: return "Couldn’t verify these meal records for this pet."
            case .offline: return "Waiting for KareySharey. Changes are safe on this device."
            case .signIn: return "Sign in again to sync meals."
            case .changed: return "Meals changed on another device. Your edits are still here."
            case .duplicate: return "Two records match the same meal or plan. Check Records before syncing."
            case .unverified: return "KareySharey hasn’t confirmed all changes. Retry to check again."
            case .attached: return "This meal has an attachment. Review it in Records before deleting."
            }
        }
    }

    struct Snapshot {
        let documents: MealDocuments
        fileprivate let rows: [String: [String: Any]]
        fileprivate let owner: ReminderPet
    }

    private func request(_ method: String, path: String, pet: ReminderPet, token: String,
                         body: [String: Any]? = nil) async throws -> [String: Any] {
        guard ReminderPet(token: token, slug: pet.slug) == pet,
              token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: "https://kareysharey.com/api/owner/" + path) else { throw Issue.invalid }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        request.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        request.setValue(token, forHTTPHeaderField: "X-Owner-Token")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try Task.checkCancellation()
        let (data, status) = try await transport.send(request)
        try Task.checkCancellation()
        guard status != 401 else { throw Issue.signIn }
        guard (200..<300).contains(status) else { throw Issue.offline }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Issue.invalid }
        return result
    }

    func read(pet: ReminderPet, token: String) async throws -> Snapshot {
        let result = try await request("GET", path: "bootstrap", pet: pet, token: token)
        guard let owner = result["pet"] as? [String: Any],
              owner["id"] as? String == pet.id, owner["slug"] as? String == pet.slug,
              let records = result["records"] as? [[String: Any]] else { throw Issue.invalid }
        var documents = MealDocuments()
        var rows = [String: [String: Any]]()
        for row in records {
            guard let items = row["items"] as? [[String: Any]],
                  let item = items.first(where: { $0["kind"] as? String == Self.marker }) else { continue }
            guard let id = row["id"] as? String, UUID(uuidString: id) != nil,
                  let payload = item["payload"] as? String,
                  var doc = try? JSONDecoder().decode(MealDocument.self, from: Data(payload.utf8)),
                  doc.valid, doc.key == item["key"] as? String else { throw Issue.invalid }
            switch doc {
            case .meal(let entry):
                guard row["type"] as? String == "Meal" else { throw Issue.invalid }
                // The visible Notes field is authoritative, including corrections on the website.
                doc = .meal(MealEntry(id: entry.id, scheduled: entry.scheduled, fedAt: entry.fedAt,
                                      grams: entry.grams, kcal: entry.kcal, note: row["notes"] as? String ?? ""))
            case .plan:
                guard row["type"] as? String == "Meal plan" else { throw Issue.invalid }
            }
            guard documents[doc.key] == nil else { throw Issue.duplicate }
            documents[doc.key] = doc
            rows[doc.key] = row
        }
        return Snapshot(documents: documents, rows: rows, owner: pet)
    }

    func write(key: String, document: MealDocument?, snapshot: Snapshot,
               pet: ReminderPet, token: String) async throws {
        guard pet == snapshot.owner else { throw Issue.invalid }
        let existing = snapshot.rows[key]
        let id = existing?["id"] as? String
        let path = "records" + (id.map { "/" + $0 } ?? "")
        if let document {
            guard document.key == key, document.valid else { throw Issue.invalid }
            let body = try Self.row(document, previous: existing)
            let reply = try await request(id == nil ? "POST" : "PUT", path: path,
                                          pet: pet, token: token, body: body)
            if id == nil {
                guard let created = reply["id"] as? String, UUID(uuidString: created) != nil
                else { throw Issue.unverified }
            } else if reply["ok"] as? Bool != true { throw Issue.unverified }
        } else if let existing, id != nil {
            guard (existing["attachments"] as? [Any] ?? []).isEmpty,
                  existing["fileKey"] as? String == nil else { throw Issue.attached }
            let reply = try await request("DELETE", path: path, pet: pet, token: token)
            guard reply["ok"] as? Bool == true else { throw Issue.unverified }
        }
    }

    private static func row(_ document: MealDocument, previous: [String: Any]?) throws -> [String: Any] {
        // PUT replaces the entire row. Pass through fields we don't manage.
        var body = previous ?? ["clinic": "@Home", "attachments": [Any]()]
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.calendar = Calendar(identifier: .gregorian)
        date.dateFormat = "yyyy-MM-dd"
        let clock = DateFormatter()
        clock.locale = date.locale
        clock.dateFormat = "h:mm a"
        func amounts(_ grams: Double?, _ kcal: Double?) -> [String] {
            [grams.map { FeedingFoodDraft.display($0) + " g" },
             kcal.map { FeedingFoodDraft.display($0) + " kcal" }].compactMap { $0 }
        }
        let payload: MealDocument
        switch document {
        case .meal(let meal):
            body["type"] = "Meal"
            body["date"] = date.string(from: meal.fedAt)
            var title = ["Fed " + clock.string(from: meal.fedAt)] + amounts(meal.grams, meal.kcal)
            if let scheduled = meal.scheduled {
                let day = date.string(from: scheduled)
                let prefix = day == date.string(from: meal.fedAt) ? "" : day + " "
                title.append("Scheduled " + prefix + clock.string(from: scheduled))
            }
            body["title"] = title.joined(separator: " · ")
            body["notes"] = meal.note
            // Don't leave old notes hidden in the metadata after a web edit.
            payload = .meal(MealEntry(id: meal.id, scheduled: meal.scheduled, fedAt: meal.fedAt,
                                      grams: meal.grams, kcal: meal.kcal, note: ""))
        case .plan(let plan):
            body["type"] = "Meal plan"
            body["date"] = date.string(from: Date())
            clock.timeZone = TimeZone(secondsFromGMT: 0)
            let times = plan.minutes.map { clock.string(from: Date(timeIntervalSinceReferenceDate: Double($0 * 60))) }
            body["title"] = "Daily meals · " + times.joined(separator: ", ")
            var lines = amounts(plan.plannedGrams, plan.plannedKcal)
            lines += plan.portions.map { "\(FeedingFoodDraft.display($0.amount)) \($0.unit) \($0.name)" }
            body["notes"] = lines.isEmpty ? "Schedule only" : "Per meal: " + lines.joined(separator: " · ")
            payload = document
        }
        // Keep exact date and measurement precision through the Worker's JS round trip.
        var items = body["items"] as? [[String: Any]] ?? []
        items.removeAll { $0["kind"] as? String == marker }
        items.append(["kind": marker, "key": document.key,
                      "payload": String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)])
        body["items"] = items
        return body
    }
}
