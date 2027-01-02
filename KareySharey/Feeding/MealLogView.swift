import SwiftUI

/// The scheduled date links a reminder to a single meal. History follows the time eaten.
@MainActor
struct MealLogView: View {
    let pet: ReminderPet
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var selectedDay: Date?
    private var day: Date {
        get { selectedDay ?? Date() }
        nonmutating set { selectedDay = Calendar.current.isDateInToday(newValue) ? nil : newValue }
    }
    @State private var opening: Date?
    @State private var draft: MealDraft?
    @State private var settings = false
    @State private var timeEdit: MealTimeEdit?
    @State private var confirmImport = false
    @State private var confirmServer = false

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
            TimelineView(.everyMinute) { _ in
                dashboard(at: Date())
            }
        }
    }

    private func open(_ date: Date) {
        let scheduled = reminders.mealPlan?.originalOccurrence(date) ?? date
        let entry = reminders.mealEntries.first { $0.scheduled == scheduled }
        draft = MealDraft(entry: entry, scheduled: scheduled, time: Date())
    }

    private func dashboard(at now: Date) -> some View {
        let today = Calendar.current.isDateInToday(day)
        let history = reminders.mealEntries.filter { Calendar.current.isDate($0.fedAt, inSameDayAs: day) }
        let progress = MealProgress(menu: reminders.menu, entries: reminders.mealEntries, now: now,
                                    original: { reminders.mealPlan?.originalOccurrence($0) ?? $0 })
        return List {
            Section {
                NavigationLink {
                    FeedingTimeView()
                } label: {
                    Label("Feeding time", systemImage: "fork.knife").font(.headline)
                }
            }
            Section {
                if today { progressRows(progress) }
                DatePicker("History", selection: Binding(get: { day }, set: { day = $0 }),
                           in: ...Date(), displayedComponents: .date)
                if !today { Button("Back to today") { day = Date() } }
                if let latest = reminders.mealEntries.first, today {
                    LabeledContent("Last fed", value: stamp(latest.fedAt))
                        .font(.subheadline.weight(.semibold))
                }
                if !history.isEmpty {
                    if !today || progress.crossMidnight || progress.goal == nil {
                        total("Grams by time fed", values: history.compactMap(\.grams), count: history.count)
                    }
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
                            slot(date, minute: minute, menu: menu)
                        }
                    }
                    if let warning = reminders.errorMessage {
                        Text(warning).font(.footnote).foregroundStyle(Theme.alert)
                    }
                }
            }

            Section {
                if history.isEmpty {
                    Text("No meals logged for this day.").foregroundStyle(Theme.sub)
                }
                ForEach(history) { entry in historyRow(entry) }
            } header: {
                Text("Meals logged · \(history.count)")
            } footer: {
                syncFooter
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
        .onAppear {
            if !reminders.syncingMeals { reminders.requestMealSync() }
        }
        .confirmationDialog("Add earlier meals to Records?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Import earlier meals") {
                guard !session.locked, session.reminderPet == pet else { return }
                reminders.importEarlierMeals(for: pet)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds this pet’s earlier meal history, notes and plan to KareySharey. Anyone with the pet’s public link can see them.")
        }
        .confirmationDialog("Use the versions in Records?", isPresented: $confirmServer, titleVisibility: .visible) {
            Button("Use Records versions", role: .destructive) {
                guard !session.locked, session.reminderPet == pet else { return }
                reminders.requestMealSync(preferServer: reminders.mealConflicts)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only conflicting changes on this device will be replaced, including any meals deleted online.")
        }
        .sheet(isPresented: $settings, onDismiss: openPending) { NavigationStack { FeedingEditor() } }
        .sheet(item: $timeEdit, onDismiss: openPending) { edit in
            NavigationStack {
                MealTimeEditor(pet: pet, edit: edit) { savedDay in
                    if let savedDay { day = savedDay }
                    timeEdit = nil
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: reminders.review, initial: true) { _, _ in openPending() }
    }

    private func grams(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + " g"
    }

    @ViewBuilder
    private func progressRows(_ progress: MealProgress) -> some View {
        let total = progress.day
        if let remaining = progress.remaining, let goal = progress.goal {
            LabeledContent("Remaining today", value: grams(remaining))
                .font(.title3.weight(.semibold)).monospacedDigit()
            if let portion = progress.adjustedAverage ?? progress.perMeal, portion > 0 {
                let count = progress.mealsLeft
                LabeledContent(count == 1 ? "Last meal" : "Even split · \(count) meals left", value: grams(portion))
                    .font(.headline).monospacedDigit()
            }
            LabeledContent("Fed for today’s plan", value: "\(grams(total.grams)) of \(grams(goal))")
                .font(.subheadline)
        } else if !total.complete {
            Text("\(grams(total.grams)) recorded · \(total.count - total.measured) without a weight")
                .foregroundStyle(Theme.sub).font(.subheadline)
        }
        if let balance = progress.balance, abs(balance) >= 0.005 {
            VStack(alignment: .leading, spacing: 4) {
                if let next = progress.nextMeal {
                    LabeledContent("Next meal to balance", value: grams(next))
                        .font(.headline).monospacedDigit()
                }
                Text("\(grams(abs(balance))) \(balance > 0 ? "under" : "over") plan · Last 30 hours")
                    .font(.footnote).foregroundStyle(Theme.sub)
                if let normal = progress.portion, progress.nextMeal != nil {
                    Text("Then \(grams(normal)) per meal").font(.footnote).foregroundStyle(Theme.sub)
                }
            }
        }
        if progress.crossMidnight {
            Text("Meals count toward their scheduled day. History uses the time fed.")
                .font(.footnote).foregroundStyle(Theme.sub)
        }
        DisclosureGroup {
            ForEach(progress.recent) { meal in
                LabeledContent(stamp(meal.fedAt), value: meal.grams.map { grams($0) } ?? "No weight")
                    .font(.subheadline)
            }
            if !progress.missedSlots.isEmpty {
                Text("Unlogged times on the current plan").font(.footnote.weight(.medium))
                ForEach(progress.missedSlots, id: \.self) { date in
                    Text(stamp(date)).font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Last 30 hours", value: grams(progress.rolling.grams) +
                               (progress.rolling.complete ? "" : " recorded"))
                    .font(.headline).monospacedDigit()
                let count = progress.rolling.count
                let open = progress.missedSlots.count
                Text((count == 1 ? "1 feeding" : "\(count) feedings") +
                     (open > 0 ? " · \(open) unlogged" : "") +
                     (progress.rolling.complete ? "" : " · Missing weights"))
                    .font(.caption).foregroundStyle(Theme.sub)
            }
        }
    }

    private var syncFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if reminders.syncingMeals {
                Label("Syncing with KareySharey…", systemImage: "arrow.triangle.2.circlepath")
            } else if let issue = reminders.mealSyncIssue {
                Text(issue).foregroundStyle(Theme.alert)
                if !reminders.mealConflicts.isEmpty {
                    Button("Use versions in Records") { confirmServer = true }
                }
                Button("Retry sync") { reminders.requestMealSync() }
            } else if reminders.mealsVerified {
                Label(reminders.mealImportAvailable ? "New meals synced to Records" : "Synced to KareySharey Records",
                      systemImage: "checkmark.icloud")
            }
            if reminders.mealImportAvailable {
                Text("Earlier meals or a plan are still on this device. Import them to see them online.")
                Button("Import earlier meals") { confirmImport = true }
                    .disabled(reminders.syncingMeals)
            }
            Text("Anyone with this pet’s public link can see meal records and notes.")
        }
        .buttonStyle(.borderless)
    }

    // The previous meal’s history may still be open when the next banner is tapped.
    private func openPending() {
        guard !settings, timeEdit == nil, !session.locked, pet == session.reminderPet, let target = reminders.review,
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

    private func slot(_ date: Date, minute: Int, menu: FeedingMenu) -> some View {
        let original = reminders.mealPlan?.originalOccurrence(date) ?? date
        let entry = reminders.mealEntries.first { $0.scheduled == original }
        let previous = reminders.mealEntries.first {
            guard $0.id != entry?.id, let scheduled = $0.scheduled, scheduled < date else { return false }
            return Calendar.current.dateComponents([.hour, .minute], from: scheduled) ==
                Calendar.current.dateComponents([.hour, .minute], from: date)
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button {
                    timeEdit = MealTimeEdit(screen: session.screenID, target: .daily(menu, minute))
                } label: {
                    Label(clock(date), systemImage: "pencil").frame(minHeight: 44)
                }
                .accessibilityLabel("Change daily meal time, \(clock(date))")
                Spacer()
                Button { open(date) } label: {
                    if let entry {
                        Label("Fed \(stamp(entry.fedAt))", systemImage: "checkmark.circle.fill")
                    } else {
                        Label("Log", systemImage: "plus.circle")
                    }
                }
                .frame(minHeight: 44)
                .accessibilityHint(entry == nil ? "Log this scheduled meal" : "Edit this meal")
            }
            .font(.subheadline.weight(.semibold))
            if let previous {
                Text("Previously fed \(previous.fedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .monospacedDigit().buttonStyle(.borderless)
    }

    private func historyRow(_ entry: MealEntry) -> some View {
        let amount = mealAmounts(entry.grams, entry.kcal)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button {
                    timeEdit = MealTimeEdit(screen: session.screenID, target: .logged(entry))
                } label: {
                    Label("Fed \(clock(entry.fedAt))", systemImage: "pencil")
                        .font(.headline).frame(minHeight: 44)
                }
                .accessibilityLabel("Change feeding time, \(clock(entry.fedAt))")
                Spacer()
                Button("Edit meal") {
                    draft = MealDraft(entry: entry, scheduled: entry.scheduled, time: entry.fedAt)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            if let scheduled = entry.scheduled {
                let same = Calendar.current.isDate(scheduled, inSameDayAs: entry.fedAt)
                Text("Scheduled \(scheduled.formatted(date: same ? .omitted : .abbreviated, time: .shortened))")
            }
            if !amount.isEmpty { Text(amount).fontWeight(.semibold) }
            if !entry.note.isEmpty { Text(entry.note).lineLimit(2) }
        }
        .font(.subheadline).foregroundStyle(Theme.sub)
    }

    private func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func stamp(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? clock(date) : date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct MealTimeEdit: Identifiable {
    enum Target {
        case daily(FeedingMenu, Int)
        case logged(MealEntry)
    }

    let id = UUID()
    let screen: UUID
    let target: Target

    // Recurring times use wall-clock minutes, independent of today's daylight saving transition.
    var initial: Date {
        switch target {
        case .daily(_, let minute): return Date(timeIntervalSinceReferenceDate: Double(minute * 60))
        case .logged(let entry): return entry.fedAt
        }
    }
}

@MainActor
private struct MealTimeEditor: View {
    let pet: ReminderPet
    let edit: MealTimeEdit
    let finish: (Date?) -> Void
    @EnvironmentObject private var session: Session
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var selected: Date
    @State private var saving = false
    @State private var issue: String?
    @State private var savedWithWarning = false
    private let utc = TimeZone(secondsFromGMT: 0)!

    init(pet: ReminderPet, edit: MealTimeEdit, finish: @escaping (Date?) -> Void) {
        self.pet = pet
        self.edit = edit
        self.finish = finish
        _selected = State(initialValue: edit.initial)
    }

    private var minute: Int {
        let parts = Calendar.current.dateComponents(in: utc, from: selected)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private var validation: String? {
        guard !session.locked, session.reminderPet == pet, session.screenID == edit.screen,
              reminders.mealHistoryError == nil else { return "Reopen Meals for the current pet." }
        switch edit.target {
        case .daily(let menu, let original):
            guard let plan = reminders.mealPlan, plan.pet == pet, plan.menu == menu, menu.minutes.contains(original) else {
                return "The meal plan changed. Reopen this time."
            }
            if minute != original, menu.minutes.contains(minute) { return "Another meal uses this time." }
            // A moved, completed meal still owns its original timestamp in today's history.
            let now = Date()
            func today(_ time: Int) -> Date? {
                Calendar.current.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: now)
            }
            if let before = today(original), let after = today(minute),
               after != plan.originalOccurrence(before),
               reminders.mealEntries.contains(where: { $0.scheduled == after }) {
                return "Another feeding is already linked to this time today."
            }
        case .logged(let entry):
            guard reminders.mealEntries.contains(entry) else { return "This meal changed. Reopen it in history." }
            if selected > Date() { return "Choose a feeding time in the past." }
        }
        return nil
    }

    var body: some View {
        Form {
            Section {
                switch edit.target {
                case .daily:
                    DatePicker("Daily meal time", selection: $selected, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden().environment(\.timeZone, utc)
                case .logged:
                    DatePicker("Fed at", selection: $selected, in: ...Date())
                        .datePickerStyle(.wheel).labelsHidden()
                }
            } header: {
                Text(session.petName ?? "Your pet")
            } footer: {
                if let validation {
                    Text(validation).foregroundStyle(Theme.alert)
                } else {
                    switch edit.target {
                    case .daily: Text("Changes this meal’s daily schedule. Past feedings stay as recorded.")
                    case .logged: Text("Changes when this meal was eaten. The daily schedule stays the same.")
                    }
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { finish(nil) }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save") {
                    guard !saving else { return }
                    saving = true
                    Task { await save() }
                }
                .disabled(saving || selected == edit.initial || validation != nil)
            }
        }
        .alert(savedWithWarning ? "Time saved" : "Couldn’t change time", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) {
            Button("OK") { if savedWithWarning { finish(nil) } }
        } message: { Text(issue ?? "") }
    }

    private var title: String {
        switch edit.target {
        case .daily: return "Daily meal time"
        case .logged: return "Actual feeding time"
        }
    }

    private func save() async {
        defer { saving = false }
        if let validation { issue = validation; return }
        switch edit.target {
        case .daily(var menu, let original):
            menu.minutes = menu.minutes.map { $0 == original ? minute : $0 }.sorted()
            let error = await reminders.saveMeal(menu, pet: pet, petName: session.petName)
            guard session.screenID == edit.screen, session.reminderPet == pet, !session.locked else { return }
            if let error {
                savedWithWarning = reminders.menu == menu
                issue = error
            } else {
                finish(nil)
            }
        case .logged(let entry):
            let updated = MealEntry(id: entry.id, scheduled: entry.scheduled, fedAt: selected,
                                    grams: entry.grams, kcal: entry.kcal, note: entry.note)
            issue = reminders.logMeal(updated, replacing: entry, pet: pet)
            if issue == nil { finish(selected) }
        }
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
                    Text("New meals and notes appear in Records and are visible to anyone with this pet’s public link.")
                }
            }
            if draft.original != nil {
                Button("Delete meal", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete this meal from history and any synced record?", isPresented: $confirmDelete,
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
