import SwiftUI

/// The scheduled date links a reminder to a single meal. History follows the time eaten.
@MainActor
struct MealLogView: View {
    let pet: ReminderPet
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var day = Date()
    @State private var opening: Date?
    @State private var draft: MealDraft?
    @State private var settings = false

    init(pet: ReminderPet, scheduled: Date?) {
        self.pet = pet
        _opening = State(initialValue: scheduled)
    }

    var body: some View {
        if session.locked || session.reminderPet != pet {
            Text("Reopen Meals for the current pet.").onAppear { dismiss() }
        } else if let error = reminders.mealHistoryError {
            ContentUnavailableView {
                Label("Meal history unavailable", systemImage: "fork.knife")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { reminders.reloadMeals() }
                Button("Close") { dismiss() }
            }
        } else if let scheduled = opening {
            // Resolve only after the selected pet's history has loaded, including after a retry.
            ProgressView().onAppear {
                open(scheduled)
                opening = nil
            }
        } else if let draft {
            MealEntryForm(pet: pet, initial: draft) { savedDay in
                if let savedDay { day = savedDay }
                self.draft = nil
            }
        } else {
            dashboard
        }
    }

    private func open(_ scheduled: Date) {
        let entry = reminders.mealEntries.first { $0.scheduled == scheduled }
        draft = MealDraft(entry: entry, scheduled: scheduled, time: Date())
    }

    private var dashboard: some View {
        let today = Calendar.current.isDateInToday(day)
        let history = reminders.mealEntries.filter { Calendar.current.isDate($0.fedAt, inSameDayAs: day) }
        return List {
            Section {
                DatePicker("History", selection: $day, in: ...Date(), displayedComponents: .date)
                if !today { Button("Back to today") { day = Date() } }
                if let latest = reminders.mealEntries.first, today {
                    LabeledContent("Last fed", value: stamp(latest.fedAt))
                        .font(.subheadline.weight(.semibold))
                }
                if !history.isEmpty {
                    total("Grams", values: history.compactMap(\.grams), count: history.count)
                    total("Calories (kcal)", values: history.compactMap(\.kcal), count: history.count)
                }
            } header: {
                Label(session.petName ?? "Your pet", systemImage: "pawprint.fill")
                    .font(.headline).foregroundStyle(Theme.blue).textCase(nil)
            }

            if today, let menu = reminders.menu {
                Section("Today’s schedule") {
                    ForEach(menu.minutes, id: \.self) { minute in
                        if let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60,
                                                            second: 0, of: day) {
                            slot(date)
                        }
                    }
                }
            }

            Section {
                if history.isEmpty {
                    Text("No meals logged for this day.").foregroundStyle(Theme.sub)
                }
                ForEach(history) { entry in
                    Button {
                        draft = MealDraft(entry: entry, scheduled: entry.scheduled, time: entry.fedAt)
                    } label: {
                        historyRow(entry)
                    }
                    .accessibilityHint("Edit this meal")
                }
            } header: {
                Text("Meals logged · \(history.count)")
            } footer: {
                Text("Meal history is saved on this iPhone.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .safeAreaInset(edge: .bottom) {
            Button {
                draft = MealDraft(entry: nil, scheduled: nil, time: today ? Date() : day)
            } label: {
                Label(today && reminders.menu != nil ? "Log an extra meal" : "Log meal", systemImage: "plus")
                    .font(.headline).foregroundStyle(Theme.onYellow)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain).padding(.horizontal).padding(.vertical, 10).background(.regularMaterial)
        }
        .navigationTitle("Meals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Meal plan") { settings = true }
            }
        }
        .sheet(isPresented: $settings, onDismiss: openPending) { NavigationStack { FeedingEditor() } }
        .onChange(of: reminders.review, initial: true) { _, _ in openPending() }
    }

    // The previous meal’s history may still be open when the next banner is tapped.
    private func openPending() {
        guard !settings, !session.locked, pet == session.reminderPet, let target = reminders.review,
              target.pet == pet, target.kind == .meal, reminders.isCurrent(target.requestID),
              let due = reminders.reviewMealDate else { return }
        open(due)
        reminders.consumeReview()
    }

    /// Never imply an unmeasured meal contributed zero to a daily total.
    @ViewBuilder
    private func total(_ name: String, values: [Double], count: Int) -> some View {
        let sum = values.reduce(0, +)
        if !values.isEmpty, sum.isFinite {
            LabeledContent {
                Text(sum.formatted(.number.precision(.significantDigits(1...6))))
                    .monospacedDigit().fontWeight(.semibold)
            } label: {
                Text(name)
                if values.count < count {
                    Text("Recorded for \(values.count) of \(count) meals").font(.caption).foregroundStyle(Theme.sub)
                }
            }
        }
    }

    private func slot(_ date: Date) -> some View {
        let entry = reminders.mealEntries.first { $0.scheduled == date }
        let previous = reminders.mealEntries.first {
            guard let scheduled = $0.scheduled, scheduled < date else { return false }
            return Calendar.current.dateComponents([.hour, .minute], from: scheduled) ==
                Calendar.current.dateComponents([.hour, .minute], from: date)
        }
        return Button { open(date) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(clock(date)).foregroundStyle(Theme.ink)
                    Spacer()
                    if let entry {
                        Label("Fed \(stamp(entry.fedAt))", systemImage: "checkmark.circle.fill")
                    } else {
                        Label("Log", systemImage: "plus.circle")
                    }
                }
                .font(.subheadline.weight(.semibold))
                if let previous {
                    Text("Previously fed \(previous.fedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(Theme.sub)
                }
            }
            .monospacedDigit().frame(minHeight: 44)
        }
        .accessibilityHint(entry == nil ? "Log this scheduled meal" : "Edit this meal")
    }

    private func historyRow(_ entry: MealEntry) -> some View {
        let amount = mealAmounts(entry.grams, entry.kcal)
        return HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("Fed \(clock(entry.fedAt))").font(.headline).foregroundStyle(Theme.ink)
                if let scheduled = entry.scheduled {
                    let same = Calendar.current.isDate(scheduled, inSameDayAs: entry.fedAt)
                    Text("Scheduled \(scheduled.formatted(date: same ? .omitted : .abbreviated, time: .shortened))")
                }
                if !amount.isEmpty { Text(amount).fontWeight(.semibold) }
                if !entry.note.isEmpty { Text(entry.note).lineLimit(2) }
            }
            .font(.subheadline).foregroundStyle(Theme.sub)
            Spacer()
            Image(systemName: "pencil").accessibilityHidden(true)
        }
        .frame(minHeight: 44)
    }

    private func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func stamp(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? clock(date) : date.formatted(date: .abbreviated, time: .shortened)
    }
}

private func mealAmounts(_ grams: Double?, _ kcal: Double?) -> String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...6))
    return [grams.map { $0.formatted(format) + " g" }, kcal.map { $0.formatted(format) + " kcal" }]
        .compactMap { $0 }.joined(separator: " · ")
}

private struct MealDraft {
    let id: UUID
    let original: MealEntry?
    let scheduled: Date?
    var fedAt: Date
    var grams: String
    var kcal: String
    var note: String

    init(entry: MealEntry?, scheduled: Date?, time: Date) {
        id = entry?.id ?? UUID()
        original = entry
        self.scheduled = scheduled
        fedAt = entry?.fedAt ?? time
        grams = entry?.grams.map(FeedingFoodDraft.display) ?? ""
        kcal = entry?.kcal.map(FeedingFoodDraft.display) ?? ""
        note = entry?.note ?? ""
    }

    var entry: MealEntry? {
        let weight = FeedingFoodDraft.number(grams)
        let energy = FeedingFoodDraft.number(kcal)
        guard grams.isEmpty || weight != nil, kcal.isEmpty || energy != nil else { return nil }
        return MealEntry(id: id, scheduled: scheduled, fedAt: fedAt, grams: weight, kcal: energy,
                         note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

@MainActor
private struct MealEntryForm: View {
    let pet: ReminderPet
    let finish: (Date?) -> Void
    @EnvironmentObject private var session: Session
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var draft: MealDraft
    @State private var confirmDelete = false
    @State private var issue: String?

    init(pet: ReminderPet, initial: MealDraft, finish: @escaping (Date?) -> Void) {
        self.pet = pet
        self.finish = finish
        _draft = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                Label(session.petName ?? "Your pet", systemImage: "pawprint.fill")
                    .font(.headline).foregroundStyle(Theme.blue)
                if let due = draft.scheduled {
                    LabeledContent("Scheduled", value: due.formatted(date: .abbreviated, time: .shortened))
                }
                if draft.original == nil, let last = reminders.mealEntries.first {
                    LabeledContent("Last fed", value: last.fedAt.formatted(date: .abbreviated, time: .shortened))
                }
                DatePicker("Fed at", selection: $draft.fedAt, in: ...Date())
                Button("Use current time") { draft.fedAt = Date() }
            }
            Section {
                amountField("Grams", $draft.grams)
                amountField("Calories (kcal)", $draft.kcal)
                if let menu = reminders.menu {
                    let amounts = mealAmounts(menu.plannedGrams, menu.plannedKcal)
                    if !amounts.isEmpty {
                        Button("Use planned portion · \(amounts)") {
                            if let grams = menu.plannedGrams { draft.grams = FeedingFoodDraft.display(grams) }
                            if let kcal = menu.plannedKcal { draft.kcal = FeedingFoodDraft.display(kcal) }
                        }
                    }
                }
                TextField("Note (optional)", text: $draft.note, axis: .vertical)
                    .lineLimit(1...5)
            } header: {
                Text("Amount eaten")
            } footer: {
                if draft.entry == nil {
                    Text("Enter zero or a positive number, or clear the field.").foregroundStyle(Theme.alert)
                } else {
                    Text("Enter grams, calories, both, or just the time.")
                }
            }
            if draft.original != nil {
                Button("Delete meal", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete this meal from history?", isPresented: $confirmDelete,
                                        titleVisibility: .visible) {
                        Button("Delete meal", role: .destructive) { save(deleting: true) }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(draft.original == nil ? "Log meal" : "Edit meal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(nil) } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(deleting: false) }
                    .disabled(draft.entry == nil || draft.fedAt > Date())
            }
        }
        .alert("Couldn’t update meal history", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) { Button("OK") { issue = nil } } message: { Text(issue ?? "") }
    }

    private func amountField(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("Optional", text: text)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel(label)
        }
    }

    private func save(deleting: Bool) {
        guard !session.locked, session.reminderPet == pet else { return }
        if deleting, let old = draft.original {
            issue = reminders.deleteMeal(old, pet: pet)
            if issue == nil { finish(old.fedAt) }
        } else if let entry = draft.entry, entry.fedAt <= Date() {
            issue = reminders.logMeal(entry, replacing: draft.original, pet: pet)
            if issue == nil { finish(entry.fedAt) }
        }
    }
}
