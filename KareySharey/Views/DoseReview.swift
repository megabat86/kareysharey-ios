import SwiftUI

/// Review an administration. Opening this sheet, including via a reminder,
/// never writes a dose. The store owns the durable queue and its sync status.
@MainActor
struct DoseReview: View {
    let med: Medication

    @EnvironmentObject private var store: DoseStore
    @ObservedObject private var reminders = DoseReminders.shared
    @Environment(\.dismiss) private var dismiss
    @State private var petID: String?
    @State private var openedPending: Date?
    @State private var earlier = false
    @State private var selected = Date()
    @State private var busy = false
    @State private var issue: String?
    @State private var prompt: Prompt?

    private enum Prompt: Identifiable {
        case log(Date, String)
        case discard(Date)
        var id: String {
            switch self {
            case .log: return "log"
            case .discard: return "discard"
            }
        }
    }

    private let teal = Color(red: 0, green: 0.42, blue: 0.40)
    private let lookback: TimeInterval = 30 * 86_400

    init(med: Medication) {
        self.med = med
    }

    private var currentPet: Pet? {
        guard let pet = store.snapshot?.pet, pet.id == petID else { return nil }
        return pet
    }

    private var history: [Date] {
        var dates = (store.snapshot?.doses ?? []).filter { $0.medicationID == med.id }.map(\.givenAt)
        if let last = med.lastDose, !dates.contains(last) { dates.append(last) }
        return dates.sorted(by: >)
    }

    private var unchanged: Bool {
        guard currentPet != nil, openedPending == nil, store.pending[med.id] == nil,
              !store.failed.contains(med.id),
              store.snapshot?.medications.first(where: { $0.id == med.id }) == med else { return false }
        if let due = med.nextDue, let last = history.first, last >= due { return false }
        return true
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let pet = currentPet {
                        heading(pet)
                        if let time = store.pending[med.id] {
                            pending(time)
                        } else if unchanged {
                            TimelineView(.everyMinute) { _ in
                                editor(now: Date())
                            }
                        } else {
                            caution("The schedule or dose history changed. Close this sheet and check Upcoming again.")
                        }
                        if let issue { caution(issue) }
                        recentHistory
                    } else if petID != nil {
                        caution("The active pet changed. Close this sheet and reopen the medication.")
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Dose details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                guard petID == nil else { return }
                guard let pet = store.snapshot?.pet else { dismiss(); return }
                petID = pet.id
                openedPending = store.pending[med.id]
            }
            .alert(item: $prompt) { prompt in
                switch prompt {
                case .log(let date, let reason):
                    return Alert(
                        title: Text("Log \(med.name) for \(currentPet?.name ?? "this pet")?"),
                        message: Text("\(reason)\n\nGiven \(stamp(date)). Only log a dose that was already given."),
                        primaryButton: .default(Text("Confirm dose")) { save(date, confirming: reason) },
                        secondaryButton: .cancel()
                    )
                case .discard(let date):
                    return Alert(
                        title: Text("Remove the held entry for \(med.name)?"),
                        message: Text("This removes the entry for \(stamp(date)) from this iPhone and stops retries. Any record on the website will stay there. An unsynced entry will be lost."),
                        primaryButton: .destructive(Text("Remove from iPhone")) { discard(date) },
                        secondaryButton: .cancel()
                    )
                }
            }
        }
        .tint(teal)
    }

    private func heading(_ pet: Pet) -> some View {
        let info = med.productDetails
        return VStack(alignment: .leading, spacing: 6) {
            Label(pet.name, systemImage: "pawprint.fill").font(.headline).foregroundStyle(teal)
            Text(med.name).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if !info.isEmpty { Text(info).foregroundStyle(Theme.sub) }
            if unchanged {
                if med.asNeeded {
                    Label("As needed", systemImage: "pills")
                } else if let due = med.nextDue {
                    Label("Scheduled · \(stamp(due))", systemImage: "clock")
                        .monospacedDigit()
                }
            }
            if let last = history.first {
                Text("Last logged · \(stamp(last))").font(.subheadline)
                    .foregroundStyle(Theme.sub).monospacedDigit()
            }
        }
    }

    private func editor(now: Date) -> some View {
        let reason = warnings(at: earlier ? selected : now, now: now)
        return Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("When was it given?").font(.headline)
                Picker("Time given", selection: $earlier) {
                    Text("Now").tag(false)
                    Text("Earlier").tag(true)
                }
                .pickerStyle(.segmented)
                if earlier {
                    DatePicker("Time given", selection: $selected,
                               in: now.addingTimeInterval(-lookback)...now,
                               displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                }
                if !reason.isEmpty { caution(reason) }
                Button {
                    save(earlier ? selected : Date())
                } label: {
                    Label(reason.isEmpty ? "Log as given" : "Review before logging",
                          systemImage: reason.isEmpty ? "checkmark.circle" : "list.clipboard")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Theme.ink)
                        .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dose.log")
                if reminders.canSnooze(med.id) {
                    if let until = reminders.snoozed[med.id], until > now {
                        Label("Reminder · \(stamp(until))", systemImage: "bell.badge")
                            .font(.subheadline).foregroundStyle(teal)
                    }
                    Button(action: snooze) {
                        Label("Remind in 25 minutes", systemImage: "bell")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("dose.snooze")
                }
            }
            .disabled(busy)
        }
    }

    private func pending(_ date: Date) -> some View {
        let held = store.failed.contains(med.id)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                Label(held ? "Entry unconfirmed" : "Waiting to sync",
                      systemImage: held ? "exclamationmark.circle" : "icloud.and.arrow.up")
                    .font(.headline)
                Text("Given · \(stamp(date))").monospacedDigit()
                Text(held ? "Check the website for this entry before removing it from your phone."
                          : "Saved on this iPhone. You don’t need to log it again.")
                    .foregroundStyle(Theme.sub)
                Button {
                    issue = nil
                    Task { await store.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                if held {
                    Button("Remove held entry…", role: .destructive) { prompt = .discard(date) }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .disabled(busy || store.syncing)
        }
    }

    private var recentHistory: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Recent doses").font(.headline).accessibilityAddTraits(.isHeader)
                if history.isEmpty {
                    Text("No doses on record.").foregroundStyle(Theme.sub)
                }
                ForEach(Array(history.prefix(4).enumerated()), id: \.offset) { item in
                    if item.offset > 0 { Divider() }
                    Label(stamp(item.element), systemImage: "checkmark.circle")
                        .font(.subheadline).monospacedDigit().foregroundStyle(Theme.sub)
                }
            }
        }
    }

    private func caution(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.yellow.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    // These checks flag potential duplicate records, never calculate dosing advice.
    private func warnings(at date: Date, now: Date) -> String {
        var reasons: [String] = []
        if store.stale { reasons.append("This saved schedule may be out of date.") }
        if !med.asNeeded {
            if let due = med.nextDue {
                if date < due { reasons.append("This time is before the scheduled dose.") }
            } else {
                reasons.append("The schedule is unavailable.")
            }
        }
        if let near = history.first(where: { abs($0.timeIntervalSince(date)) < 3_600 }) {
            reasons.append("A dose is already logged for \(stamp(near)). Check for a duplicate.")
        } else if let last = history.first, last > date {
            reasons.append("A newer dose is already on record.")
        } else if now.timeIntervalSince(date) >= 86_400 {
            reasons.append("This entry is at least a day old.")
        }
        return reasons.joined(separator: " ")
    }

    private func save(_ date: Date, confirming: String? = nil) {
        guard !busy, unchanged else {
            issue = "Close this sheet and check the latest schedule before logging."
            return
        }
        let now = Date()
        guard date <= now, now.timeIntervalSince(date) < lookback else {
            issue = "Choose a time within the last 30 days."
            return
        }
        let reason = warnings(at: date, now: now)
        if !reason.isEmpty, reason != confirming {
            prompt = .log(date, reason)
            return
        }
        busy = true
        if let error = store.record(med, at: date) {
            issue = error
            busy = false
        } else {
            dismiss()
        }
    }

    private func discard(_ date: Date) {
        guard !busy, !store.syncing, currentPet != nil, store.failed.contains(med.id),
              store.pending[med.id] == date, openedPending == date else {
            issue = "The entry changed. Check Upcoming again."
            return
        }
        if let error = store.discard(med.id) { issue = error } else { dismiss() }
    }

    private func snooze() {
        guard !busy, unchanged, reminders.canSnooze(med.id) else { return }
        busy = true
        Task { @MainActor in
            if await reminders.snooze(med.id) {
                dismiss()
            } else {
                issue = reminders.errorMessage ?? "The reminder couldn’t be set. Check Upcoming again."
                busy = false
            }
        }
    }
}
