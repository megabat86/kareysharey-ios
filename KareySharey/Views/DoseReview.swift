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
    @State private var logging = false
    @State private var time = DoseTime()
    @State private var busy = false
    @State private var issue: String?
    @State private var prompt: Prompt?
    @State private var draft: DoseDraft
    @State private var editing = false
    @State private var inventory = false
    @State private var settingsSaved = false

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

    private let teal = DoseTheme.teal
    private let lookback: TimeInterval = 30 * 86_400

    init(med: Medication) {
        self.med = med
        _draft = State(initialValue: DoseDraft(nil))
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
        let timeline = DoseTimeline(med, doses: store.snapshot?.doses ?? [])
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let pet = currentPet {
                        heading(pet)
                        if let time = store.pending[med.id] {
                            pending(time)
                        } else if unchanged {
                            Button { inventory = true } label: {
                                Label("Edit inventory & refills", systemImage: "pills")
                                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                            }.foregroundStyle(teal).disabled(busy)
                            Button { editing = true } label: {
                                Label("Edit usual dose & schedule", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .foregroundStyle(teal)
                            .disabled(busy || store.stale || med.revision == nil)
                            .accessibilityIdentifier("dose.settings")
                            if store.stale || med.revision == nil {
                                Text("Refresh online to edit this medication.")
                                    .font(.footnote).foregroundStyle(Theme.sub)
                            }
                            snoozeAction
                        } else {
                            caution("The schedule or dose history changed. Close this sheet and check Upcoming again.")
                        }
                        if let issue { caution(issue) }
                        doseHistory(timeline)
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
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if unchanged { newDoseBar(timeline) }
            }
            .navigationDestination(isPresented: $logging) {
                newDoseEditor(timeline)
            }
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
            .sheet(isPresented: $inventory, onDismiss: {
                if !unchanged { dismiss() }
            }) {
                PrescriptionTracker(selectedID: med.id)
            }
            .sheet(isPresented: $editing, onDismiss: {
                if settingsSaved { dismiss() }
            }) {
                if let pet = currentPet {
                    DoseSettings(med: med, pet: pet, timeline: timeline) {
                        settingsSaved = true
                        editing = false
                    }
                }
            }
        }
        .alert(item: $prompt) { prompt in
            switch prompt {
            case .log(let date, let reason):
                return Alert(
                    title: Text("Log \(med.name) for \(currentPet?.name ?? "this pet")?"),
                    message: Text("\(draft.summary)\n\(stamp(date))\n\n\(reason)\nOnly log a dose that was already given."),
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
        .tint(teal)
    }

    private func heading(_ pet: Pet) -> some View {
        let info = med.productLabel
        return VStack(alignment: .leading, spacing: 6) {
            Label(pet.name, systemImage: "pawprint.fill").font(.headline).foregroundStyle(teal)
            Text(med.name).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if !info.isEmpty { Text(info).foregroundStyle(Theme.sub) }
            if unchanged {
                if med.hasDefault, let usual = med.usual, !usual.summary.isEmpty {
                    Label("Usual · \(usual.summary)", systemImage: "pills")
                }
                if med.isPaused {
                    Label("Schedule off", systemImage: "bell.slash")
                } else if med.asNeeded {
                    Label("As needed", systemImage: "pills")
                } else {
                    if let hours = med.intervalHours {
                        Label("Every \(DoseDraft.display(hours)) hours", systemImage: "repeat")
                    }
                    if let due = med.nextDue {
                        Label("Next due · \(stamp(due))", systemImage: "clock")
                            .monospacedDigit().font(.headline)
                    } else {
                        Label("No next time on file", systemImage: "calendar.badge.questionmark")
                    }
                }
            }
            if let last = history.first {
                Text("Last logged · \(stamp(last))").font(.subheadline)
                    .foregroundStyle(Theme.sub).monospacedDigit()
            }
        }
    }

    private func newDoseBar(_ timeline: DoseTimeline) -> some View {
        HStack(spacing: 12) {
            if let last = timeline.rows.first?.date {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Since last dose").font(.caption.weight(.semibold))
                    TimelineView(.everyMinute) { context in
                        Text(DoseGap.text(context.date.timeIntervalSince(last)))
                            .font(.headline).monospacedDigit()
                    }
                }
                .foregroundStyle(DoseTheme.ink)
                Spacer(minLength: 0)
            }
            Button {
                draft = timeline.prefill
                time = DoseTime()
                issue = nil
                logging = true
            } label: {
                Label("New dose", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 16).frame(minHeight: 50)
                    .frame(maxWidth: timeline.rows.isEmpty ? .infinity : nil)
                    .foregroundStyle(DoseTheme.green)
                    .background(DoseTheme.nextSurface, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain).disabled(busy)
            .accessibilityIdentifier("dose.new")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private func newDoseEditor(_ timeline: DoseTimeline) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let pet = currentPet, unchanged {
                    Text(med.name).font(.title2.bold())
                    Text([pet.name, med.productLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(DoseTheme.muted)
                    Card { DoseTimePicker(time: $time) }
                    Card {
                        DoseFields(draft: $draft, usual: false, amounts: timeline.amounts)
                    }
                    if let issue { caution(issue) }
                    TimelineView(.everyMinute) { _ in logAction(now: Date()) }
                } else {
                    caution("The medication or active pet changed. Reopen this medication to log a dose.")
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .disabled(busy)
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Theme.ink)
        .background(Theme.ground.ignoresSafeArea())
        .navigationTitle("New dose")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func logAction(now: Date) -> some View {
        let reason = warnings(at: time.date(at: now), now: now)
        return VStack(alignment: .leading, spacing: 12) {
            if !reason.isEmpty { caution(reason) }
            Button {
                guard time.valid else { return }
                save(time.date(at: Date()))
            } label: {
                Label(reason.isEmpty ? "Log as given" : "Review before logging",
                      systemImage: reason.isEmpty ? "checkmark.circle" : "list.clipboard")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(DoseTheme.green)
                    .background(DoseTheme.nextSurface, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(!time.valid || draft.details == nil)
            .opacity(!time.valid || draft.details == nil ? 0.5 : 1)
            .accessibilityIdentifier("dose.log")
        }
    }

    @ViewBuilder private var snoozeAction: some View {
        if reminders.canSnooze(med.id, petID: petID) {
            if let until = reminders.snoozed[med.id], until > Date() {
                Label("Reminder · \(stamp(until))", systemImage: "bell.badge")
                    .font(.subheadline).foregroundStyle(teal)
            }
            Button(action: snooze) {
                Label("Remind in 25 minutes", systemImage: "bell")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .disabled(busy)
            .accessibilityIdentifier("dose.snooze")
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
                if let details = store.journal?.entries.first(where: { $0.med.id == med.id })?.details {
                    Text(DoseDraft(details).summary).font(.subheadline.weight(.semibold))
                }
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

    private func doseHistory(_ timeline: DoseTimeline) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("Dose history · \(timeline.rows.count)")
                .font(.headline).accessibilityAddTraits(.isHeader)
            if timeline.rows.isEmpty {
                Text("No doses on record.").foregroundStyle(Theme.sub)
            }
            ForEach(timeline.rows) { row in
                VStack(alignment: .leading, spacing: 5) {
                    Text(stamp(row.date)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text(DoseDraft(row.details).summary).font(.body)
                    if let gap = row.gap {
                        Label("\(DoseGap.text(gap)) since previous dose", systemImage: "clock.arrow.circlepath")
                            .font(.footnote).foregroundStyle(Theme.sub).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 15))
                .accessibilityElement(children: .combine)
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
            .background(Theme.highlight, in: RoundedRectangle(cornerRadius: 12))
    }

    // These checks flag potential duplicate records, never calculate dosing advice.
    private func warnings(at date: Date, now: Date) -> String {
        var reasons: [String] = []
        if let details = draft.details, details.amount == nil {
            reasons.append("This entry will have no recorded amount.")
        }
        if store.stale { reasons.append("This saved schedule may be out of date.") }
        if !med.asNeeded && !med.isPaused {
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
        guard !busy, unchanged, let details = draft.details else {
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
        if let error = store.record(med, at: date, details: details) {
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
        guard !busy, unchanged, reminders.canSnooze(med.id, petID: petID) else { return }
        busy = true
        let owner = petID
        Task { @MainActor in
            if await reminders.snooze(med.id, petID: owner) {
                dismiss()
            } else {
                issue = reminders.errorMessage ?? "The reminder couldn’t be set. Check Upcoming again."
                busy = false
            }
        }
    }
}

private enum DoseGap {
    static func text(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return seconds > 0 ? "<1 min" : "0 min" }
        let minutes = Int(seconds / 60)
        let days = minutes / 1440
        let hours = (minutes / 60) % 24
        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        if minutes % 60 != 0 { parts.append("\(minutes % 60)m") }
        return parts.joined(separator: " ")
    }
}
