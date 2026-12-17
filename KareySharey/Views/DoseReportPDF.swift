import UIKit

/// A frozen report of the selected log rows. Product strengths, current
/// defaults and reminder times are deliberately absent from the renderer.
struct DoseReportPDF: Sendable {
    let pet: Pet
    let doses: [Dose]
    let allDoses: [Dose]
    let start: Date
    let end: Date
    let fetchedAt: Date

    private static let page = CGRect(x: 0, y: 0, width: 792, height: 612)
    private var ink: UIColor { UIColor(red: 0.08, green: 0.19, blue: 0.31, alpha: 1) }
    private var muted: UIColor { UIColor(red: 0.28, green: 0.37, blue: 0.46, alpha: 1) }
    private var pale: UIColor { UIColor(red: 0.94, green: 0.97, blue: 0.99, alpha: 1) }
    private var teal: UIColor { UIColor(red: 0, green: 0.39, blue: 0.40, alpha: 1) }

    private func label(_ string: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                       size: CGFloat = 10, weight: UIFont.Weight = .regular,
                       color: UIColor? = nil, height: CGFloat = 16) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = height > 25 ? .byWordWrapping : .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color ?? ink, .paragraphStyle: style
        ]
        (string as NSString).draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: attrs)
    }

    private func fill(_ rect: CGRect, _ color: UIColor) {
        color.setFill()
        UIBezierPath(rect: rect).fill()
    }

    private func format(_ pattern: String, utc: Bool = false) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = utc ? TimeZone(secondsFromGMT: 0) : TimeZone.current
        formatter.dateFormat = pattern
        return formatter
    }

    private func gaps() -> [String: String] {
        var last: [String: Date] = [:]
        var answer: [String: String] = [:]
        for dose in allDoses.sorted(by: { a, b in
            a.givenAt == b.givenAt ? a.id < b.id : a.givenAt < b.givenAt
        }) {
            if dose.source == "clinic" {
                last[dose.medicationID] = nil
                continue
            }
            if let previous = last[dose.medicationID] {
                let elapsed = dose.givenAt.timeIntervalSince(previous)
                let minutes = Int((elapsed / 60).rounded())
                let days = minutes / 1440
                let prefix = days > 0 ? "\(days)d " : ""
                answer[dose.id] = elapsed > 0 && elapsed < 60 ? "<1 min" :
                    "\(prefix)\((minutes / 60) % 24)h \(minutes % 60)m"
            }
            last[dose.medicationID] = dose.givenAt
        }
        return answer
    }

    private func source(_ dose: Dose) -> String {
        switch dose.source {
        case "clinic": return "Clinic"
        case "sms", "sms+ai": return "Text reply"
        case "doses": return "Doses"
        case "web": return "KareySharey"
        case "self-log": return "Self-log"
        case "ios": return "iPhone"
        default: return dose.source ?? "Unknown"
        }
    }

    func render() -> Data {
        let stamp = format("MMM d, yyyy  h:mm a z")
        let clinic = format("MMM d, yyyy", utc: true)
        let gap = gaps()
        let interval = "\(stamp.string(from: start)) – \(stamp.string(from: end))"
        let footer = "Saved data as of \(stamp.string(from: fetchedAt))    •    \(TimeZone.current.identifier)"
        let group = Dictionary(grouping: doses, by: \.medicationID)
        let ids = group.keys.sorted { a, b in
            let first = group[a]?.first?.name ?? ""
            let second = group[b]?.first?.name ?? ""
            return first == second ? a < b : first.localizedStandardCompare(second) == .orderedAscending
        }
        let colors: [UIColor] = [teal, .systemBlue, .systemOrange, .systemPurple, .systemPink, .systemIndigo]
        var keyed: [String: UIColor] = [:]
        for (index, id) in ids.enumerated() { keyed[id] = colors[index % colors.count] }
        return UIGraphicsPDFRenderer(bounds: Self.page).pdfData { context in
            var number = 0
            func page(_ title: String, _ subtitle: String) {
                context.beginPage()
                number += 1
                fill(Self.page, .white)
                label("KAREYSHAREY    /    DOSE HISTORY", 32, 23, 450, size: 9, weight: .bold, color: teal)
                label("\(pet.name)  ·  \(title)", 32, 39, 720, size: 21, weight: .bold, height: 26)
                label(subtitle, 32, 70, 728, size: 10, color: muted)
                fill(CGRect(x: 32, y: 572, width: 728, height: 1), pale)
                label(footer, 32, 579, 620, size: 9, color: muted)
                label("Page \(number)", 701, 579, 64, size: 9, weight: .semibold)
            }

            // Split longer ranges into readable, non-overlapping windows. Only
            // weeks with timed entries need a chart. Clinic times are placeholders.
            let week: TimeInterval = 7 * 86_400
            let span = max(end.timeIntervalSince(start), 1)
            let lastWindow = max(0, Int(ceil(span / week)) - 1)
            let timed = doses.filter { $0.source != "clinic" && $0.givenAt >= start && $0.givenAt <= end }
            let windows = Dictionary(grouping: timed) { dose in
                min(lastWindow, Int(dose.givenAt.timeIntervalSince(start) / week))
            }
            for index in windows.keys.sorted() {
                let a = start.addingTimeInterval(Double(index) * week)
                let b = min(end, a.addingTimeInterval(week))
                let rows = Dictionary(grouping: windows[index] ?? [], by: \.medicationID)
                let shown = ids.filter { rows[$0] != nil }
                for offset in stride(from: 0, to: shown.count, by: 13) {
                    page("Administration times", "\(stamp.string(from: a)) – \(stamp.string(from: b))")
                    chart(rows, ids: Array(shown.dropFirst(offset).prefix(13)), colors: keyed, from: a, to: b)
                }
            }

            let columns: [CGFloat] = [40, 182, 357, 552, 655, 758]
            let headers = ["Given", "Medication or item", "Amount and method", "Since previous", "Logged via"]
            var y: CGFloat = 600
            for (index, dose) in doses.enumerated() {
                let when = dose.source == "clinic" ? clinic.string(from: dose.givenAt) + "\nTime unknown" :
                    stamp.string(from: dose.givenAt)
                let details = dose.details
                let amount = details?.amount != nil && details?.unit != nil ? (details?.summary ?? "") :
                    ["Amount unknown", details?.route].compactMap { $0 }.joined(separator: " · ")
                let values = [when, dose.name, amount, gap[dose.id] ?? "—", source(dose)]
                var height: CGFloat = 32
                for (i, text) in values.enumerated() {
                    let font = UIFont.systemFont(ofSize: 10, weight: i == 1 ? .semibold : .regular)
                    let bounds = (text as NSString).boundingRect(
                        with: CGSize(width: columns[i+1] - columns[i] - 11, height: 400),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
                    height = max(height, ceil(bounds.height) + 17)
                }
                if y + height > 541 {
                    page("Recorded doses", "\(interval)    •    \(doses.count) entries")
                    fill(CGRect(x: 32, y: 95, width: 728, height: 27), ink)
                    for (i, text) in headers.enumerated() {
                        label(text, columns[i], 102, columns[i+1]-columns[i]-6, weight: .semibold, color: .white)
                    }
                    y = 122
                    label("Gaps use the prior logged entry for the same item, including earlier dates outside this range. A dash means the interval is unknown.",
                          32, 551, 726, size: 9, color: muted)
                }
                if index.isMultiple(of: 2) { fill(CGRect(x: 32, y: y, width: 728, height: height), pale) }
                fill(CGRect(x: 174, y: y+8, width: 3, height: height-16), keyed[dose.medicationID] ?? teal)
                for (i, text) in values.enumerated() {
                    label(text, columns[i], y + 8, columns[i+1] - columns[i] - 10,
                          weight: i == 1 ? .semibold : .regular, height: height - 5)
                }
                y += height
            }
        }
    }

    private func chart(_ rows: [String: [Dose]], ids: [String], colors: [String: UIColor],
                       from a: Date, to b: Date) {
        let left: CGFloat = 210, width: CGFloat = 535, top: CGFloat = 130, row: CGFloat = 31
        let height = row * CGFloat(ids.count)
        let seconds = max(b.timeIntervalSince(a), 1)
        func x(_ time: Date) -> CGFloat {
            left + width * CGFloat(time.timeIntervalSince(a) / seconds)
        }
        let calendar = Calendar.current
        let day = format("MMM d")
        let hour = format("ha")
        let step = seconds <= 86400 ? 2 : (seconds <= 259200 ? 3 : 6)
        var tick = calendar.dateInterval(of: .hour, for: a)?.start ?? a
        var lastDayX: CGFloat = -100
        var lastHourX: CGFloat = -100
        while tick <= b {
            let h = calendar.component(.hour, from: tick)
            let next = tick.addingTimeInterval(3600)
            if h < 6 || h >= 20 {
                let origin = x(max(a, tick))
                fill(CGRect(x: origin, y: top, width: x(min(b, next)) - origin, height: height), pale)
            }
            if tick >= a && h.isMultiple(of: step) {
                let cx = x(tick)
                fill(CGRect(x: cx, y: top, width: h == 0 ? 1 : 0.5, height: height),
                     muted.withAlphaComponent(h == 0 ? 0.5 : 0.18))
                if h == 0 && cx - lastDayX > 40 {
                    label(day.string(from: tick), cx-10, 94, 42, size: 9, weight: .bold)
                    lastDayX = cx
                }
                if cx - lastHourX >= 20 {
                    label(hour.string(from: tick), cx-8, 112, 26, size: 7, color: muted)
                    lastHourX = cx
                }
            }
            tick = next
        }
        for (index, id) in ids.enumerated() {
            guard let samples = rows[id], let first = samples.first else { continue }
            let y = top + row * CGFloat(index)
            let color = colors[id] ?? teal
            if index.isMultiple(of: 2) {
                fill(CGRect(x: 32, y: y, width: 717, height: row), ink.withAlphaComponent(0.035))
            }
            fill(CGRect(x: 32, y: y+7, width: 3, height: row-14), color)
            label(first.name, 42, y+9, 132, size: 10, weight: .semibold)
            label("\(samples.count)", 177, y+9, 25, size: 10, color: muted)
            for dose in samples {
                let dot = UIBezierPath(ovalIn: CGRect(x: x(dose.givenAt)-4, y: y+row/2-4, width: 8, height: 8))
                color.setFill()
                dot.fill()
                UIColor.white.setStroke()
                dot.lineWidth = 0.7
                dot.stroke()
            }
        }
        label("Counts include overlapping dots. Shading marks 8 PM to 6 AM. Clinic entries without a recorded time appear only in the table.",
              32, 551, 726, size: 9, color: muted)
    }
}
