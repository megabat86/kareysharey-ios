import Foundation

// Mirror the web ER card. Due dates are calendar days, never localized midnight timestamps.
enum ERDate {
    static let utc: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    static func day(_ stamp: String?) -> Date? {
        guard let stamp, stamp.count == 10 else { return nil }
        let fields = stamp.split(separator: "-")
        guard fields.count == 3, fields[0].count == 4, fields[1].count == 2, fields[2].count == 2,
              let y = Int(fields[0]), let m = Int(fields[1]), let d = Int(fields[2]) else { return nil }
        let c = DateComponents(year: y, month: m, day: d)
        return c.isValidDate(in: utc) ? utc.date(from: c) : nil
    }

    static func iso(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }

    static func formatted(_ stamp: String?) -> String {
        guard let date = day(stamp) else { return "—" }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: utc.timeZone))
    }

    static func instant(_ input: Any?) -> Date? {
        if let ms = input as? NSNumber, ms.doubleValue.isFinite {
            return Date(timeIntervalSince1970: ms.doubleValue / 1000)
        }
        guard let stamp = input as? String else { return nil }
        if let day = day(stamp) { return day }
        let parser = ISO8601DateFormatter()
        if let first = parser.date(from: stamp) { return first }
        parser.formatOptions.insert(.withFractionalSeconds)
        return parser.date(from: stamp)
    }
}

struct ERStatus: Sendable {
    enum Tone: Sendable { case current, warning, overdue, missing }
    let label: String
    let tone: Tone
}

extension ERProfile {
    struct Vaccination: Sendable {
        let name: String
        var given: String?
        var due: String?
        var inferred = false
        var cadence: String?
        var monthly = false
        var note: String?
        var dayOfMonth: Int?

        func status(on date: Date) -> ERStatus {
            guard let due else { return ERStatus(label: "No due date", tone: .missing) }
            guard let deadline = ERDate.day(due) else { return ERStatus(label: "Invalid Date", tone: .overdue) }
            let days = ERDate.utc.dateComponents([.day], from: ERDate.utc.startOfDay(for: date), to: deadline).day ?? 0
            if days > (monthly ? 3 : 60) { return ERStatus(label: "Current", tone: .current) }
            if days < (monthly ? -3 : 0) { return ERStatus(label: "Overdue \(-days)d", tone: .overdue) }
            if monthly && days <= 0 {
                return ERStatus(label: days == 0 ? "Due today" : "Due \(-days)d ago", tone: .warning)
            }
            return ERStatus(label: "Due in \(days)d", tone: .warning)
        }
    }
}

/// Names and precedence follow vaccineStatus, preventativeStatuses and medCalc in the deployed web app.
enum ERPrevention {
    typealias Row = [String: Any]
    typealias Item = ERProfile.Vaccination
    private static let categories = [
        ("Rabies", #"rab"#),
        ("Leptospirosis", #"lepto"#),
        ("Bordetella", #"bord|kennel|bronchi"#),
        ("Canine Influenza", #"influenza|\bciv\b|h3n[28]|\bflu\b"#),
        ("DA2P/DHPP", #"da2p|dhpp|dapp|dhlpp|da2pp|distemper|parvo|adenovirus"#),
        ("Annual Heartworm Test", #"heartworm|\bhw\b|4dx"#),
        ("Annual Fecal Test", #"fecal|\bova\b|giardia|parasite"#),
        ("Annual Wellness Testing", #"wellness\s*test|annual\s*(wellness\s*)?testing|wellness\s*blood|senior\s*panel"#),
        ("Wellness Exam", #"wellness|annual\s*exam|physical\s*exam"#)
    ]

    private static func text(_ raw: Any?) -> String? {
        guard let input = raw as? String else { return nil }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func numeric(_ raw: Any?) -> Double? {
        let n = (raw as? NSNumber)?.doubleValue ?? text(raw).flatMap(Double.init)
        return n?.isFinite == true ? n : nil
    }

    private static func monthlyDay(_ raw: Any?) -> Int? {
        guard let n = numeric(raw), (1...31).contains(n), n.rounded() == n else { return nil }
        return Int(n)
    }

    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    static func summary(records: [Row], care: Row, now: Date) -> [Item] {
        var rows = [Item]()
        for record in records {
            for entry in record["vaccines"] as? [Row] ?? [] {
                guard let raw = text(entry["name"])?.lowercased(),
                      let name = categories.first(where: { raw.range(of: $0.1, options: .regularExpression) != nil })?.0 else { continue }
                let i = rows.firstIndex { $0.name == name } ?? rows.count
                if i == rows.count { rows.append(Item(name: name)) }
                if entry["reminder"] as? Bool != true, let stamp = text(record["date"]),
                   stamp > (rows[i].given ?? "") { rows[i].given = stamp }
                guard let next = text(entry["nextDue"]) else { continue }
                let a = ERDate.day(next) != nil, b = ERDate.day(rows[i].due) != nil
                if rows[i].due == nil || (a && !b) || (a == b && next > (rows[i].due ?? "")) {
                    rows[i].due = next
                }
            }
        }
        rows.removeAll { $0.given == nil && $0.due == nil }
        // The certificate marks annual dates inferred solely from reminders as assumed.
        // Rabies and DA2P/DHPP have more than one product duration. Never infer their dates.
        for i in rows.indices where rows[i].given == nil && !["Rabies", "DA2P/DHPP"].contains(rows[i].name) {
            if let due = ERDate.day(rows[i].due) {
                var parts = ERDate.utc.dateComponents([.year,.month,.day], from: due)
                parts.year = (parts.year ?? 1) - 1
                rows[i].given = ERDate.utc.date(from: parts).map(ERDate.iso)
                rows[i].inferred = rows[i].given != nil
            }
        }
        let tracker = care["medTracker"] as? [Row] ?? []
        var parasiteKey: String?
        if let p = care["parasitePrevention"] as? Row, let name = text(p["name"]) {
            parasiteKey = key(name)
            let pin = monthlyDay(p["dayOfMonth"]) ?? 7
            let log = records.compactMap { record -> Date? in
                guard (record["type"] as? String) == "Preventative Care",
                      (record["title"] as? String)?.hasPrefix("Self-administered preventative") == true,
                      let meds = record["meds"] as? [Row],
                      meds.contains(where: { key(text($0["name"]) ?? "") == parasiteKey }) else { return nil }
                return ERDate.day(text(record["date"]))
            }
            let doses = tracker.filter { key(text($0["name"]) ?? "") == parasiteKey }
                .compactMap { ERDate.instant($0["lastDose"]) }
            let last = (doses + log).max()
            let anchor = ERDate.utc.startOfDay(for: last?.addingTimeInterval(14 * 86400) ?? now)
            let next = pinned(pin, after: anchor, calendar: ERDate.utc, hour: 12)
            rows.append(Item(name: name, given: last.map(ERDate.iso), due: next.map(ERDate.iso),
                             cadence: "monthly", monthly: true, note: text(p["note"]), dayOfMonth: pin))
        }
        for m in tracker where (m["preventative"] as? Bool) == true {
            guard let name = text(m["name"]), key(name) != parasiteKey,
                  let item = trackerItem(m, name: name, now: now) else { continue }
            rows.append(item)
        }
        // Preserve source order for ties. A missing deadline sorts last.
        return rows.sorted { ($0.due ?? "9999") < ($1.due ?? "9999") }
    }

    private static func pinned(_ day: Int, after anchor: Date, calendar: Calendar, hour: Int) -> Date? {
        var parts = calendar.dateComponents([.year,.month], from: anchor)
        parts.day = day
        parts.hour = hour
        guard let candidate = calendar.date(from: parts) else { return nil }
        if candidate >= anchor { return candidate }
        parts.month = (parts.month ?? 1) + 1
        return calendar.date(from: parts)
    }

    private static func trackerItem(_ m: Row, name: String, now: Date) -> Item? {
        let hours = numeric(m["intervalHours"]) ?? 720
        guard hours > 0, hours <= 100000 else { return nil }
        let duration = hours * 3600
        let calendar = Calendar(identifier: .gregorian)
        let startDate = text(m["startDate"]) ?? ERDate.iso(now)
        let clock = text(m["firstDose"]) ?? "08:00"
        let start = try? Date(startDate + "T" + clock, strategy: Date.ParseStrategy(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current))
        let logged = ERDate.instant(m["lastDose"])
        let indefinite = m["indefinite"] as? Bool == true
        let qty = indefinite ? Double.infinity : numeric(m["qty"])
        let taken: Double
        let last: Date?
        if let logged {
            taken = numeric(m["dosesGiven"]) ?? max(1, floor(logged.timeIntervalSince(start ?? logged) / duration) + 1)
            last = logged
        } else if let start, now >= start {
            taken = min(qty ?? .infinity, floor(now.timeIntervalSince(start) / duration) + 1)
            last = taken > 0 ? start.addingTimeInterval((taken - 1) * duration) : nil
        } else { taken = 0; last = nil }
        if let qty, qty <= taken { return nil }
        var due: Date?
        if qty != nil && (m["asNeeded"] as? Bool) != true && (m["inClinic"] as? Bool) != true,
           let proposed = last?.addingTimeInterval(duration) ?? start {
            let step = hours <= 24 ? 1800.0 : 3600.0
            let mode: FloatingPointRoundingRule = hours < 8 ? .up : hours <= 24 ? .down : .toNearestOrAwayFromZero
            due = Date(timeIntervalSince1970: (proposed.timeIntervalSince1970 / step).rounded(mode) * step)
            if let day = monthlyDay(m["dayOfMonth"]), hours >= 700, hours < 2000, let last {
                due = pinned(day, after: last.addingTimeInterval(14 * 86400), calendar: calendar, hour: 8)
            }
        }
        let cadence = hours >= 8000 ? "yearly" : hours >= 2000 ? "every 3 months" : hours >= 700 ? "monthly"
            : "every " + String(format: "%g", hours) + "h"
        let note = [text(m["strength"]), text(m["presentation"])].compactMap { $0 }.joined(separator: " · ")
        return Item(name: name, given: logged.map(ERDate.iso), due: due.map(ERDate.iso),
                    cadence: cadence, monthly: hours < 2000, note: note.isEmpty ? nil : note)
    }
}
