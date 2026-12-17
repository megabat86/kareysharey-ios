import SwiftUI

extension Medication {
    /// Review and edit screens display the actual amount separately.
    var productLabel: String {
        [presentation, strength.isEmpty ? "" : "Strength \(strength)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Keep partially typed quantities out of the journal. An empty amount is
/// allowed, but an incomplete number or an orphaned unit must never become nil.
struct DoseDraft {
    var amount: String
    var unit: String
    var route: String

    init(_ details: DoseDetails?) {
        amount = Self.display(details?.amount)
        unit = details?.unit ?? ""
        route = details?.route ?? ""
    }

    static func display(_ number: Double?) -> String {
        guard let number else { return "" }
        let decimal = NSDecimalNumber(string: String(number), locale: Locale(identifier: "en_US_POSIX")).stringValue
        return decimal.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    static func number(_ text: String) -> Double? {
        var raw = text.trimmingCharacters(in: .whitespaces)
        if Locale.current.decimalSeparator == "," {
            raw = raw.replacingOccurrences(of: ",", with: ".")
        }
        guard raw.range(of: #"^([0-9]+(\.[0-9]+)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              raw.rangeOfCharacter(from: .controlCharacters) == nil,
              let number = Double(raw), number.isFinite, number > 0 else { return nil }
        return number
    }

    var details: DoseDetails? {
        let value = amount.trimmingCharacters(in: .whitespaces)
        let measure = unit.trimmingCharacters(in: .whitespaces)
        let how = route.trimmingCharacters(in: .whitespaces)
        let parsed = Self.number(value)
        guard value.isEmpty == measure.isEmpty,
              value.isEmpty || parsed != nil else { return nil }
        let result = DoseDetails(amount: parsed, unit: measure.isEmpty ? nil : measure,
                                 route: how.isEmpty ? nil : how)
        return result.valid ? result : nil
    }

    var summary: String {
        guard let details else { return "Check dose details" }
        if details.amount == nil {
            return ["Amount not recorded", details.route].compactMap { $0 }.joined(separator: " · ")
        }
        return details.summary
    }

    var issue: String? {
        guard details == nil else { return nil }
        let value = amount.trimmingCharacters(in: .whitespaces)
        if value.isEmpty { return "Enter an amount or clear the unit." }
        if (Self.number(value) ?? .infinity) > 1_000_000 {
            return "Enter a positive amount up to 1,000,000."
        }
        if unit.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose or type the unit." }
        return "Use up to 16 characters for the unit and 80 for the method."
    }
}

/// All calculations refer to recorded administration times. An edit made
/// later must not move a dose ahead of a more recent administration.
struct DoseTimeline {
    struct Row: Identifiable {
        let id: String
        let date: Date
        let details: DoseDetails?
        let gap: TimeInterval?
    }

    let rows: [Row]
    let amounts: [DoseDetails]
    let prefill: DoseDraft

    init(_ med: Medication, doses: [Dose]) {
        let history = doses.filter { $0.medicationID == med.id }.sorted {
            if $0.givenAt != $1.givenAt { return $0.givenAt > $1.givenAt }
            if $0.loggedAt != $1.loggedAt { return $0.loggedAt > $1.loggedAt }
            return $0.id < $1.id
        }
        var ordered = history.map { (id: $0.id, date: $0.givenAt, details: $0.details) }
        if let last = med.lastDose, !ordered.contains(where: { $0.date == last }) {
            let index = ordered.firstIndex { $0.date < last } ?? ordered.endIndex
            ordered.insert(("recorded-last-" + med.id, last, nil), at: index)
        }
        rows = ordered.enumerated().map { index, dose in
            let gap = index + 1 < ordered.count ? dose.date.timeIntervalSince(ordered[index + 1].date) : nil
            return Row(id: dose.id, date: dose.date, details: dose.details, gap: gap)
        }
        var seen = Set<DoseDetails>()
        var options: [DoseDetails] = []
        var latest: DoseDetails?
        for dose in history {
            guard let entry = dose.details, entry.valid, let amount = entry.amount, let unit = entry.unit else { continue }
            if latest == nil { latest = entry }
            let measured = DoseDetails(amount: amount, unit: unit, route: nil)
            if seen.insert(measured).inserted { options.append(measured) }
        }
        amounts = options
        prefill = DoseDraft(med.hasDefault ? med.usual : latest)
    }
}

struct DoseTime {
    var minutesAgo: Int? = 0
    var exact = Date()

    func date(at now: Date) -> Date {
        guard let minutesAgo else { return exact }
        return now.addingTimeInterval(-Double(minutesAgo) * 60)
    }
}

private struct DoseChip: View {
    let label: String
    let chosen: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            Text(label).font(.subheadline.weight(.semibold))
                .foregroundStyle(chosen ? DoseTheme.navy : DoseTheme.teal)
                .padding(.horizontal, 8).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(chosen ? DoseTheme.butter : DoseTheme.canvas, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct DoseTimePicker: View {
    @Binding var time: DoseTime
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.everyMinute) { context in
                Text("Given · \(time.date(at: context.date).formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                    count: textSize.isAccessibilitySize ? 2 : 3), spacing: 2) {
                ForEach([0, 5, 15, 30, 60], id: \.self) { minutes in
                    let title = minutes == 0 ? "Now" : minutes == 60 ? "1h ago" : "\(minutes)m ago"
                    DoseChip(label: title, chosen: time.minutesAgo == minutes) {
                        time.minutesAgo = minutes
                    }
                }
                DoseChip(label: "Earlier…", chosen: time.minutesAgo == nil) {
                    time.minutesAgo = nil
                }
            }
            if time.minutesAgo == nil {
                let now = Date()
                DatePicker("Exact time", selection: $time.exact,
                           in: now.addingTimeInterval(-30 * 86_400)...now,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden().accessibilityLabel("Exact time given")
            }
        }
    }
}

struct DoseFields: View {
    @Binding var draft: DoseDraft
    let usual: Bool
    let amounts: [DoseDetails]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(usual ? "Usual amount" : "Amount given").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                DoseChip(label: "No amount", chosen: draft.amount.isEmpty && draft.unit.isEmpty) {
                    draft.amount = ""
                    draft.unit = ""
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            if !amounts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(amounts, id: \.self) { option in
                            DoseChip(label: option.summary, chosen: draft.details?.amount == option.amount && draft.unit == option.unit) {
                                draft.amount = DoseDraft.display(option.amount)
                                draft.unit = option.unit ?? ""
                            }
                            .accessibilityHint("Use this previous amount")
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Amount", text: $draft.amount)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel(usual ? "Usual amount" : "Amount given")
                TextField("Unit", text: $draft.unit)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Dose unit")
                DoseUnitMenu(value: $draft.unit)
            }
            Text(usual ? "Usual method" : "How given").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                TextField("Optional", text: $draft.route)
                    .accessibilityLabel(usual ? "Usual method" : "How given")
                options("Choose a method", ["By mouth", "With food", "By injection", "On skin", "Eye drops", "Ear drops"],
                        value: $draft.route)
            }
            if let issue = draft.issue {
                Text(issue)
                    .font(.footnote).foregroundStyle(DoseTheme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .textFieldStyle(.roundedBorder)
        .foregroundStyle(DoseTheme.ink)
    }

    private func options(_ title: String, _ choices: [String], value: Binding<String>) -> some View {
        Menu {
            ForEach(choices, id: \.self) { choice in
                Button(choice) { value.wrappedValue = choice }
            }
            Button("Clear") { value.wrappedValue = "" }
        } label: {
            Image(systemName: "chevron.down.circle").font(.title3)
                .foregroundStyle(DoseTheme.teal).frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless).accessibilityLabel(title)
    }
}

/// Editing the schedule is an online operation, separate from logging a dose.
@MainActor
struct DoseSettings: View {
    let med: Medication
    let pet: Pet
    let saved: () -> Void
    let amounts: [DoseDetails]
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var hours: String
    @State private var draft: DoseDraft
    @State private var saving = false
    @State private var error: String?

    init(med: Medication, pet: Pet, timeline: DoseTimeline, saved: @escaping () -> Void) {
        self.med = med
        self.pet = pet
        self.saved = saved
        self.amounts = timeline.amounts
        _enabled = State(initialValue: !med.asNeeded && !med.isPaused)
        _hours = State(initialValue: DoseDraft.display(med.intervalHours))
        _draft = State(initialValue: timeline.prefill)
    }

    private var interval: Double? {
        guard enabled, let value = DoseDraft.number(hours), value <= 2000 else { return nil }
        let minutes = value * 60
        guard minutes.rounded() >= 1, abs(minutes.rounded() - minutes) < 0.000001 else { return nil }
        return minutes.rounded() / 60
    }

    private var current: Bool {
        store.snapshot?.pet.id == pet.id && store.snapshot?.medications.contains(med) == true &&
            store.pending[med.id] == nil && med.revision != nil
    }

    private var canSave: Bool {
        current && !saving && !store.stale && !store.syncing &&
            (!enabled || interval != nil) && draft.details != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(med.name).font(.headline)
                    if !med.productLabel.isEmpty {
                        Text(med.productLabel).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Toggle("Schedule doses", isOn: $enabled)
                    if enabled {
                        HStack {
                            Text("Every")
                            TextField("Hours", text: $hours)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityLabel("Interval in hours")
                            Text("hours")
                        }
                        if interval == nil {
                            Text("Enter an interval in hours, from one minute to 2,000 hours, in whole minutes.")
                                .foregroundStyle(DoseTheme.amber).font(.footnote)
                        }
                    }
                } header: {
                    Text(pet.name)
                } footer: {
                    Text(enabled ? "This changes the repeating schedule in KareySharey and linked Doses reminders."
                         : "Reminders will be off. You can still log doses as needed.")
                }
                Section {
                    DoseFields(draft: $draft, usual: true, amounts: amounts)
                } footer: {
                    Text("These details prefill future doses. Earlier entries and product strength stay the same.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(DoseTheme.amber) }
                } else if !saving && (store.stale || !current) {
                    Section { Text("Refresh Upcoming and reopen this medication before saving.") }
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Dose & schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { save() }.disabled(!canSave)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .tint(DoseTheme.teal)
    }

    private func save() {
        guard canSave, let details = draft.details else { return }
        let newHours = interval
        saving = true
        error = nil
        Task { @MainActor in
            if let message = await store.edit(med, hours: newHours, usual: details) {
                error = message
                saving = false
            } else {
                saved()
            }
        }
    }
}
