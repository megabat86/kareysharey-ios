import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keep the unmodified tracker as the server's compare-and-swap token. Editing
/// one row must preserve script links, unknown properties and actual dose times.
struct PrescriptionInventory {
    typealias Row = [String: Any]
    let petID: String
    let petName: String
    private let before: Row
    private let rows: [Row]
    let items: [Item]

    struct Item: Identifiable {
        let id: String
        let name: String
        let strength: String
        let form: String
        let perDose: Double
        let onHand: Double?
        let refills: Int?
        let lastDose: Date?
        let stopped: Bool
        let archived: Bool
        let needsCheck: Bool
        let hours: Double?
        let asNeeded: Bool
        let first: Date?
        let missing: Bool
        let usual: DoseDetails?
        var unit: String { PrescriptionInventory.unit(form) }
    }

    static func unit(_ form: String) -> String {
        let word = form.lowercased()
        if ["liquid","suspension","solution","syrup","ml"].contains(where: word.contains) { return "mL" }
        if word.contains("capsule") || word == "cap" { return "cap" }
        if ["tablet","chewable","caplet"].contains(where: word.contains) || word == "tab" { return "tab" }
        return "unit"
    }

    private static func value(_ raw: Any?) -> String {
        if let value = raw as? String { return value }
        return (raw as? NSNumber)?.stringValue ?? ""
    }
    private static func number(_ raw: Any?) -> Double? {
        guard let n = Double(value(raw)), n.isFinite, n >= 0 else { return nil }
        return n
    }

    init(data: Data, token: String) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Row,
              let pet = root["pet"] as? Row, let id = pet["id"] as? String,
              !id.isEmpty, token.hasPrefix(id + "."), let care = pet["care"] as? Row,
              care["medTracker"] == nil || care["medTracker"] is [Row] else {
            throw KareyAPIError.invalidResponse
        }
        petID = id
        petName = pet["name"] as? String ?? ""
        before = care
        rows = care["medTracker"] as? [Row] ?? []
        let recent = root["recentLogs"] as? [Row] ?? []
        let archived = Set(root["archived"] as? [String] ?? [])
        let known = Set(rows.map { Self.value($0["id"]) })
        guard known.count == rows.count, !known.contains("") else { throw KareyAPIError.invalidResponse }
        let lost: [Row] = recent.compactMap { log in
            let key = Self.value(log["med_id"])
            guard !key.isEmpty, !known.contains(key), let name = log["name"] as? String,
                  !name.isEmpty, let stamp = log["given_at"] as? String, OwnerDate.parse(stamp) != nil
            else { return nil }
            return ["id": key, "name": name, "lastDose": stamp, "manualEnd": true]
        }
        var seen = Set<String>()
        items = (rows + lost).compactMap { row -> Item? in
            let key = Self.value(row["id"]), form = Self.value(row["presentation"])
            let usual = row["usual"] as? Row
            let route = usual?["route"] as? String
            guard seen.insert(key).inserted, row["inClinic"] as? Bool != true,
                  !Dose.isInjection(form), !Dose.isInjection(route),
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            let per = Self.number(row["perDose"]).flatMap { $0 > 0 ? $0 : nil } ?? 1
            let given = Self.number(row["dosesGiven"]) ?? 0
            let quantity = Self.number(row["qty"])
            let counted = Self.number(row["onHand"])
            let left = counted.map { max(0, $0 - per * max(0, given - (Self.number(row["countedAtDose"]) ?? 0))) }
            let limited = row["indefinite"] as? Bool != true
            let remaining = left ?? (limited && row["dosesGiven"] != nil ? quantity.map { max(0, $0 - given) * per } : nil)
            let stopped = row["manualEnd"] as? Bool == true || row["done"] as? Bool == true ||
                (counted == nil && limited && quantity != nil && given >= (quantity ?? 0))
            let hm = Self.value(row["firstDose"]).split(separator: ":").compactMap { Int($0) }
            let localStart = hm.count == 2 ? Calendar.current.date(bySettingHour: hm[0], minute: hm[1], second: 0, of: Date()) : nil
            let preset = usual.map { DoseDetails(amount: Self.number($0["amount"]), unit: $0["unit"] as? String, route: route) }
            return Item(id: key, name: name, strength: Self.value(row["strength"]), form: form, perDose: per,
                        onHand: remaining, refills: Int(Self.value(row["refills"])),
                        lastDose: OwnerDate.parse(row["lastDose"] as? String), stopped: stopped, archived: archived.contains(key),
                        needsCheck: row["inventoryCheck"] as? Bool == true,
                        hours: Self.number(row["intervalHours"]), asNeeded: row["asNeeded"] as? Bool == true,
                        first: OwnerDate.parse(row["clockStart"] as? String) ?? OwnerDate.parse(row["firstDue"] as? String) ?? localStart,
                        missing: !known.contains(key),
                        usual: preset)
        }.sorted {
            if $0.stopped != $1.stopped { return !$0.stopped }
            return ($0.lastDose ?? .distantPast) > ($1.lastDose ?? .distantPast)
        }
    }

    // Keep the chosen clock separate from the next occurrence. Selecting noon at
    // 1:30 pm on a 12-hour schedule means the next reminder is midnight.
    static func clock(_ time: Date, hours: Double, now: Date = Date(),
                      calendar: Calendar = .current) -> (start: Date, next: Date)? {
        let minutes = hours * 60
        guard minutes.isFinite, minutes >= 1, minutes <= 120_000,
              abs(minutes.rounded() - minutes) < 1e-6,
              let start = calendar.date(bySettingHour: calendar.component(.hour, from: time),
                 minute: calendar.component(.minute, from: time), second: 0, of: now) else { return nil }
        let gap = Int(minutes.rounded())
        var next = start
        if 1440 % gap == 0 {
            let minute = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
            let midnight = calendar.startOfDay(for: now)
            for slot in stride(from: minute % gap, through: 1440 + minute % gap, by: gap) {
                guard let day = calendar.date(byAdding: .day, value: slot / 1440, to: midnight),
                      let date = calendar.date(bySettingHour: (slot % 1440) / 60, minute: slot % 60, second: 0, of: day)
                else { continue }
                if date >= now { return (start, date) }
            }
            return nil
        }
        if next < now {
            let seconds = Double(gap * 60)
            next.addTimeInterval(ceil(now.timeIntervalSince(start) / seconds) * seconds)
        }
        return (start, next)
    }

    struct Change {
        var strength: String
        var form: String
        var perDose: Double
        var onHand: Double?
        var refills: Int?
        var restore = false
        var next: Date?
        var hours: Double?
        var start: Date?
    }

    func payload(for id: String, change c: Change, now: Date = Date()) throws -> Data {
        guard let item = items.first(where: { $0.id == id }),
              c.perDose.isFinite, c.perDose > 0, c.perDose <= 1e6,
              c.onHand.map({ $0.isFinite && $0 >= 0 && $0 <= 1e6 }) ?? true,
              (0...1_000_000).contains(c.refills ?? 0),
              [c.strength,c.form].allSatisfy({ $0.utf16.count <= 80 && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
              !Dose.isInjection(c.form), !item.missing || c.restore else { throw KareyAPIError.rejected(400) }
        var updated = rows
        let index = rows.firstIndex { Self.value($0["id"]) == id }
        var row: Row = index.map { rows[$0] } ?? ["id":id, "name":item.name,"addedVia":"history",
            "lastDose":item.lastDose.map(OwnerDate.string) ?? "", "dosesGiven":0, "indefinite":true]
        let stamp = OwnerDate.string(now)
        row["strength"] = c.strength
        row["presentation"] = c.form
        row["perDose"] = c.perDose
        row["refills"] = c.refills.map { $0 as Any } ?? NSNull()
        row["ownerEdited"] = true
        if c.perDose != item.perDose || c.form != item.form || item.missing ||
            (item.usual == nil && !c.form.isEmpty && c.onHand != nil && item.onHand == nil && c.perDose != 1) {
            // Save the explicitly reviewed physical unit. Never relabel a mass as a pill.
            var usual: Row = ["amount": c.perDose, "unit": Self.unit(c.form)]
            if let route = item.usual?.route { usual["route"] = route }
            row["usual"] = usual
        }
        if let stock = c.onHand {
            let count = Self.number(row["dosesGiven"]) ?? 0
            row["onHand"] = stock
            row["countedAtDose"] = count
            row["inventoryAsOf"] = stamp
            row["inventoryCheck"] = false
            // Older readers use qty in doses, including doses already given.
            row["qty"] = count + floor(stock / c.perDose + 1e-9)
            row["indefinite"] = false
            if item.stopped && !c.restore { row["done"] = true }
            if !item.stopped || c.restore { row["endDate"] = NSNull() }
        }
        if c.restore || (c.next != nil && !item.stopped) {
            row["manualEnd"] = false
            row["done"] = false
            row.removeValue(forKey: "endedVia")
            row["reactivatedAt"] = stamp
            row["scheduleRevision"] = stamp
            if c.onHand == nil && item.stopped {
                // There is no current count. Don't reuse a completed course's old stock.
                row["indefinite"] = true
                row["endDate"] = NSNull()
            }
        }
        if let next = c.next {
            guard let hours = c.hours ?? item.hours, hours.isFinite, hours >= 1.0/60, hours <= 2000,
                  next > (item.lastDose ?? .distantPast), next > now.addingTimeInterval(-60),
                  !item.stopped || c.restore else { throw KareyAPIError.rejected(400) }
            row["firstDue"] = OwnerDate.string(next)
            row["clockStart"] = OwnerDate.string(c.start ?? next)
            row["intervalOnly"] = false
            row["nextOverride"] = OwnerDate.string(next)
            row["intervalHours"] = hours
            row["asNeeded"] = false
            row["scheduleUnconfirmed"] = false
            row["scheduleRevision"] = stamp
        } else if item.missing {
            throw KareyAPIError.rejected(400)
        }
        if let index { updated[index] = row } else { updated.append(row) }
        var after = before
        after["medTracker"] = updated
        return try JSONSerialization.data(withJSONObject: ["pet":petID,"before":before,"after":after])
    }
}

struct InventoryClient {
    var transport: any KareyTransport = OwnerTransport()
    private func send(token: String, body: Data? = nil) async throws -> Data {
        guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw KareyAPIError.unauthorized
        }
        var request = URLRequest(url: URL(string:"https://kareysharey.com/api/owner/meds/tracker")!)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField:"Content-Type")
        request.setValue(token, forHTTPHeaderField:"X-Owner-Token")
        request.setValue("ios", forHTTPHeaderField:"X-KS-Client")
        request.setValue("no-store", forHTTPHeaderField:"Cache-Control")
        let (data, status) = try await transport.send(request)
        guard status != 401 else { throw KareyAPIError.unauthorized }
        guard status == 200 else { throw KareyAPIError.rejected(status) }
        return data
    }
    func read(token: String) async throws -> PrescriptionInventory {
        try await PrescriptionInventory(data: send(token: token), token: token)
    }
    func save(_ inventory: PrescriptionInventory, id: String, change: PrescriptionInventory.Change,
              token: String) async throws {
        guard token.hasPrefix(inventory.petID + ".") else { throw KareyAPIError.unauthorized }
        let reply = try await send(token: token, body: inventory.payload(for: id, change: change))
        guard let result = try JSONSerialization.jsonObject(with: reply) as? [String: Any],
              result["ok"] as? Bool == true else { throw KareyAPIError.unconfirmed }
    }
}
