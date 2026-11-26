import SwiftUI

struct Med: Identifiable, Equatable {
    let id: UUID
    var name: String
    var strength: String
    var intervalHours: Double
    var lastGiven: Date

    var nextDue: Date {
        lastGiven.addingTimeInterval(intervalHours * 3600)
    }
}

/// Holds the dose list for the Upcoming tab.
/// Default order is soonest due first; the sort arrow flips it; dragging a row
/// sets a custom order that holds until the arrow is tapped again.
final class DoseStore: ObservableObject {
    @Published private(set) var meds: [Med]
    @Published private(set) var ascending: Bool = true
    @Published private(set) var customOrder: Bool = false

    init() {
        let now = Date()
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        meds = [
            Med(id: UUID(), name: "Carprofen", strength: "50 mg", intervalHours: 12, lastGiven: ago(0.3)),
            Med(id: UUID(), name: "Robaxin", strength: "500 mg", intervalHours: 12, lastGiven: ago(0.3)),
            Med(id: UUID(), name: "Amantadine", strength: "100 mg", intervalHours: 12, lastGiven: ago(0.3)),
            Med(id: UUID(), name: "Gabapentin", strength: "300 mg", intervalHours: 12, lastGiven: ago(0.3)),
            Med(id: UUID(), name: "Hoxley", strength: "0.75 tsp", intervalHours: 12, lastGiven: ago(9.5)),
            Med(id: UUID(), name: "Codeine", strength: "30 mg", intervalHours: 8, lastGiven: ago(0.3)),
            Med(id: UUID(), name: "NexGard Spectra", strength: "monthly", intervalHours: 30 * 24, lastGiven: ago(27.7 * 24))
        ]
    }

    var displayMeds: [Med] {
        if customOrder { return meds }
        return meds.sorted { a, b in
            ascending ? a.nextDue < b.nextDue : a.nextDue > b.nextDue
        }
    }

    /// Logs a dose at the confirmed time and amount. The amount becomes the default next time.
    func give(_ id: UUID, at time: Date, dose: String) {
        guard let index = meds.firstIndex(where: { $0.id == id }) else { return }
        meds[index].lastGiven = time
        let trimmed = dose.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { meds[index].strength = trimmed }
    }

    /// Adds a medication that is due straight away.
    func add(name: String, dose: String, intervalHours: Double) {
        let due = Date().addingTimeInterval(-intervalHours * 3600)
        meds.append(Med(id: UUID(), name: name, strength: dose, intervalHours: intervalHours, lastGiven: due))
    }

    func toggleSort() {
        if customOrder {
            customOrder = false
            ascending = true
        } else {
            ascending.toggle()
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        var ordered = displayMeds
        ordered.move(fromOffsets: source, toOffset: destination)
        meds = ordered
        customOrder = true
    }
}

enum Clock {
    /// "11h 43m", "2d 7h" or "overdue 12m".
    static func dueText(_ due: Date, now: Date) -> String {
        let seconds = Int(due.timeIntervalSince(now))
        if seconds < 0 { return "overdue " + span(-seconds) }
        return "due in " + span(seconds)
    }

    /// Time since the last dose as hh:mm:ss, or days and hours past two days.
    static func sinceText(_ last: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(last)))
        if seconds >= 48 * 3600 {
            return "\(seconds / 86400)d \((seconds % 86400) / 3600)h"
        }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private static func span(_ seconds: Int) -> String {
        if seconds >= 86400 { return "\(seconds / 86400)d \((seconds % 86400) / 3600)h" }
        if seconds >= 3600 { return "\(seconds / 3600)h \((seconds % 3600) / 60)m" }
        return "\(max(1, seconds / 60))m"
    }
}
