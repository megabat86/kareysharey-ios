import SwiftUI

/// Resolve family membership through the current session before consulting
/// any protected local file. Both quick logging and detailed edits use this list.
@MainActor
private struct FamilyFeedings {
    var rows: [FeedingTime] = []
    var issues: [String] = []

    init(session: Session, reminders: DoseReminders, now: Date) {
        guard !session.locked, let owner = session.reminderPet else { return }
        var family = [(owner, session.petName ?? "Your pet")]
        for ref in session.pets where ref.slug != owner.slug {
            guard let id = ref.petID, !id.isEmpty, !family.contains(where: { $0.0.id == id }) else {
                issues.append("Couldn’t verify \(ref.name).")
                continue
            }
            family.append((ReminderPet(id: id, slug: ref.slug), ref.name))
        }
        for (pet, name) in family {
            do {
                rows.append(try reminders.feedingTime(pet: pet, name: name, now: now))
            } catch {
                issues.append("\(name) · \(error.localizedDescription)")
            }
        }
    }
}

private func mealClock(_ date: Date) -> String {
    let clock = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInYesterday(date) { return "Yesterday " + clock }
    if Calendar.current.isDateInTomorrow(date) { return "Tomorrow " + clock }
    return Calendar.current.isDateInToday(date) ? clock : date.formatted(date: .abbreviated, time: .shortened)
}

@MainActor
struct HomeFeedingCard: View {
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var screen: UUID?
    @State private var rows: [FeedingTime] = []
    @State private var issues = [String]()
    @State private var receipt: String?
    @State private var failure: String?

    private var ready: Bool {
        !rows.isEmpty && issues.isEmpty && rows.allSatisfy { $0.entry != nil }
    }

    let refresh: Int
    var didLog: (() -> Void)? = nil
    @State private var allRows: [FeedingTime] = []
    private var members: [HomeMember] { session.homeMembers }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Feeding time", systemImage: "fork.knife").font(.headline).foregroundStyle(DoseTheme.teal)
                    Spacer()
                    NavigationLink {
                        FeedingTimeView(dueOnly: true)
                    } label: {
                        Text(rows.isEmpty ? "Log meal" : "Edit")
                            .font(.subheadline.bold()).foregroundStyle(Theme.blue)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityHint("Adjust times, portions, pets or extras.")
                }
                if screen == session.screenID && !session.locked {
                    ForEach(members) { member in
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(member.pet.name).font(.headline).accessibilityAddTraits(.isHeader)
                            if let row = allRows.first(where: { $0.pet == member.identity }) {
                                serving(row)
                            } else {
                                Text("Meal history unavailable").font(.subheadline).foregroundStyle(Theme.sub)
                            }
                        }
                        .accessibilityIdentifier("home.pet." + member.id)
                    }
                    if let receipt {
                        Label(receipt, systemImage: "checkmark.circle.fill")
                            .font(.subheadline).foregroundStyle(DoseTheme.teal)
                    }
                    if let failure { Text(failure).font(.footnote).foregroundStyle(Theme.alert) }
                    if let issue = issues.first {
                        Text(issue).font(.footnote).foregroundStyle(Theme.alert)
                    }
                    if !rows.isEmpty {
                        Button { [rows] in feed(rows) } label: {
                            Text("Fed").font(.headline).foregroundStyle(Theme.onYellow)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain).disabled(!ready).opacity(ready ? 1 : 0.5)
                        .accessibilityHint("Log scheduled amounts for " + rows.map(\.name).joined(separator: ", "))
                        Text("Scheduled portions · " + rows.map(\.name).joined(separator: " & "))
                            .font(.footnote).foregroundStyle(Theme.sub)
                    } else {
                        Text("No meals due in the next two hours.").font(.footnote).foregroundStyle(Theme.sub)
                    }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            reload()
            if !session.pets.isEmpty { reminders.refreshFeedings() }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                reload()
            }
        }
        .onChange(of: refresh) { _, _ in reload() }
        .onChange(of: session.screenID) { _, _ in reload() }
        .onChange(of: session.pets) { _, _ in
            reload()
            if !session.locked && !session.pets.isEmpty { reminders.refreshFeedings() }
        }
        .onChange(of: reminders.mealPlan) { _, _ in reload() }
        .onChange(of: reminders.mealEntries) { _, _ in reload() }
        .onChange(of: reminders.syncingSiblingIDs) { _, _ in reload() }
    }

    private func reload() {
        if screen != session.screenID {
            screen = session.screenID
            receipt = nil
            failure = nil
        }
        let batch = FamilyFeedings(session: session, reminders: reminders, now: Date())
        issues = batch.issues
        allRows = batch.rows
        rows = QuickFeed.due(batch.rows)
    }

    @ViewBuilder
    private func serving(_ row: FeedingTime) -> some View {
        let due = rows.contains { $0.pet == row.pet }
        let amount = row.amount.isEmpty ? "Set amount" : row.amount + " " + row.unit
        HStack(alignment: .firstTextBaseline) {
            Text(row.nextMeal.map { (due ? "Scheduled " : "Next ") + mealClock($0) } ?? "No upcoming meal")
                .font(.subheadline)
            Spacer()
            Text(amount).font(.headline).monospacedDigit()
        }
        if let last = row.lastFed {
            Text("Last fed " + mealClock(last)).font(.footnote).foregroundStyle(Theme.sub)
        } else {
            Text("No meals logged").font(.footnote).foregroundStyle(Theme.sub)
        }
        if let balance = row.balance {
            let difference = abs(balance).formatted(.number.precision(.fractionLength(0...2)))
            Text(abs(balance) < 0.005 ? "30 hours · On plan" :
                    "30 hours · \(difference) g \(balance > 0 ? "under" : "over") plan")
                .font(.subheadline).foregroundStyle(Theme.sub)
        } else {
            Text("30-hour catch-up unavailable · Missing weight")
                .font(.footnote).foregroundStyle(Theme.sub)
        }
        let canLog = due && row.entry != nil
        Group {
            if let adjusted = row.catchUpAmount {
                let label = "(30-hour catch-up · \(adjusted) g)"
                if canLog {
                    Button { logCatchUp(row) } label: {
                        Text(label).font(.subheadline.bold()).foregroundStyle(Theme.blue)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Theme.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Log \(adjusted) grams for \(row.name), 30-hour catch-up")
                    .accessibilityIdentifier("home.catchUp." + row.id)
                } else {
                    Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Theme.sub)
                }
            } else if let balance = row.balance, abs(balance) < 0.005 {
                Text("(30-hour catch-up · \(amount))").font(.subheadline).foregroundStyle(Theme.sub)
            } else if row.balance != nil {
                Text("No positive catch-up portion").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
    }

    private func logCatchUp(_ displayed: FeedingTime) {
        guard screen == session.screenID, !session.locked else { return }
        let now = Date()
        let batch = FamilyFeedings(session: session, reminders: reminders, now: now)
        guard members.contains(where: { $0.identity == displayed.pet }),
              let row = QuickFeed.single(displayed, catchUp: true, current: batch.rows, at: now) else {
            reload()
            receipt = nil
            failure = "Meal changed. Check the updated amounts. Nothing logged."
            return
        }
        failure = reminders.logFeeding(row)
        if failure == nil { didLog?() }
        receipt = failure == nil ? "\(row.name) · \(row.amount) \(row.unit) logged at \(mealClock(now))" : nil
        reload()
    }

    private func feed(_ displayed: [FeedingTime]) {
        guard screen == session.screenID, !session.locked, ready else { return }
        let now = Date()
        let batch = FamilyFeedings(session: session, reminders: reminders, now: now)
        guard batch.issues.isEmpty, let entries = QuickFeed.checked(displayed, current: batch.rows, at: now) else {
            reload()
            failure = "Meals changed. Check the updated list before logging."
            return
        }
        var saved = [String]()
        var errors = [String]()
        for row in entries {
            if let error = reminders.logFeeding(row) { errors.append(row.name + " · " + error) }
            else { saved.append(row.name) }
        }
        receipt = saved.isEmpty ? nil : saved.joined(separator: ", ") + " fed at " + mealClock(now)
        failure = errors.isEmpty ? nil : errors.joined(separator: "\n")
        if errors.isEmpty && !saved.isEmpty { didLog?() }
        reload()
    }
}


/// One review, separate pet records. A failure for one pet leaves the other
/// saved and locked in the list, so retry never logs that serving twice.
@MainActor
struct FeedingTimeView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var opened: UUID?
    @State private var time = Date()
    @State private var rows: [FeedingTime] = []
    @State private var edited = Set<String>()
    @State private var issues: [String] = []

    private let dueOnly: Bool

    init(dueOnly: Bool = false) { self.dueOnly = dueOnly }

    private var selected: [FeedingTime] { rows.filter { $0.included && !$0.saved } }
    private var canSave: Bool { !selected.isEmpty && selected.allSatisfy { $0.entry != nil } }

    var body: some View {
        Form {
            ForEach($rows) { $row in
                ServingEditor(row: $row) { edited.insert(row.id) }
            }
            if !issues.isEmpty {
                Section {
                    ForEach(issues.indices, id: \.self) { i in
                        Text(issues[i]).foregroundStyle(Theme.alert)
                    }
                    Button("Refresh pets") {
                        Task {
                            await session.refreshPets()
                            reload()
                            reminders.refreshFeedings()
                        }
                    }
                }
            }
            if reminders.mealSyncIssue != nil || !reminders.siblingMealIssues.isEmpty {
                Section {
                    ForEach(rows) { row in
                        if let message = issue(for: row) {
                            Text(row.name + " · " + message).foregroundStyle(Theme.alert)
                        }
                    }
                    Button("Retry sync") { reminders.refreshFeedings() }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Feeding time")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text(selected.count > 1 ? "Log \(selected.count) meals" : "Log meal")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(Theme.onYellow)
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.5)
            .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
        }
        .onAppear {
            if opened == nil { opened = session.screenID; time = Date() }
            reload()
            reminders.refreshFeedings()
        }
        .onChange(of: session.pets) { _, _ in reload() }
        .onChange(of: session.screenID) { _, _ in dismiss() }
        .onChange(of: session.locked) { _, locked in if locked { dismiss() } }
        .onChange(of: reminders.syncingMeals) { _, running in if !running { reload() } }
        .onChange(of: reminders.syncingSiblingIDs) { _, _ in reload() }
    }

    private func issue(for row: FeedingTime) -> String? {
        row.pet == session.reminderPet ? reminders.mealSyncIssue : reminders.siblingMealIssues[row.id]
    }

    private func reload() {
        guard opened == session.screenID, session.reminderPet != nil, !session.locked else {
            dismiss()
            return
        }
        let batch = FamilyFeedings(session: session, reminders: reminders, now: time)
        let prior = rows
        issues = batch.issues
        let onlyDue = dueOnly && !QuickFeed.due(batch.rows).isEmpty
        rows = batch.rows.map { fresh in
            if let old = prior.first(where: { $0.pet == fresh.pet }),
               edited.contains(old.id) || old.saved || old.failure != nil { return old }
            var row = fresh
            if onlyDue && row.due == nil { row.included = false }
            return row
        }
    }

    private func save() {
        guard opened == session.screenID, !session.locked, canSave else { return }
        for i in rows.indices where rows[i].included && !rows[i].saved {
            let issue = reminders.logFeeding(rows[i])
            rows[i].failure = issue
            rows[i].saved = issue == nil
        }
        if selected.isEmpty { dismiss() }
    }
}

@MainActor
private struct ServingEditor: View {
    @Binding var row: FeedingTime
    let changed: () -> Void
    @State private var showingExtra = false

    var body: some View {
        Section {
            if row.saved {
                Label("Saved on this iPhone", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(DoseTheme.teal)
            } else {
                Picker("Scheduled time", selection: $row.scheduled) {
                    ForEach(row.choices, id: \.self) { date in
                        let label = mealClock(date) + (row.completed[date] == nil ? "" : " · Fed")
                        Text(label).tag(Optional(date))
                    }
                    Text("Off schedule").tag(nil as Date?)
                }
                .pickerStyle(.menu)
                .onChange(of: row.scheduled) { _, time in
                    row.included = time.flatMap { row.completed[$0] } == nil
                    row.failure = nil
                }
                if let date = row.scheduled, let fed = row.completed[date] {
                    Label("Already fed at \(mealClock(fed))", systemImage: "checkmark.circle")
                } else if row.included {
                    DatePicker("Time given", selection: $row.fedAt, in: ...Date(), displayedComponents: .hourAndMinute)
                    HStack {
                        Text("Amount given")
                        Spacer()
                        number("Amount", $row.amount)
                        Picker("Unit", selection: Binding(get: { row.unit }, set: { row.changeUnit($0) })) {
                            ForEach(row.units, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().pickerStyle(.menu)
                    }
                    if row.unit == "g", let slot = row.scheduled, slot == row.due {
                        if let grams = row.balancedGrams {
                            adjustment("Balance in one meal", grams)
                        }
                        if let grams = row.splitGrams, grams > 0, Calendar.current.isDateInToday(slot) {
                            adjustment("Split across today’s meals", grams)
                        }
                    }
                    DisclosureGroup("Add something extra", isExpanded: $showingExtra) {
                        TextField("Food or note", text: $row.extra)
                        LabeledContent("Extra grams") { number("Grams", $row.extraGrams) }
                        LabeledContent("Extra kcal") { number("Calories", $row.extraKcal) }
                    }
                    if let failure = row.failure {
                        Text(failure).foregroundStyle(Theme.alert)
                    } else if row.entry == nil {
                        Text("Enter an amount and check the time.").foregroundStyle(Theme.alert)
                    }
                }
            }
        } header: {
            HStack {
                Label(row.name, systemImage: "pawprint.fill")
                    .font(.headline).foregroundStyle(Theme.blue)
                Spacer()
                if !row.saved && row.scheduled.flatMap({ row.completed[$0] }) == nil {
                    Toggle("Include \(row.name)", isOn: $row.included).labelsHidden()
                }
            }.textCase(nil)
        }
        .listRowBackground(Theme.card)
        .onChange(of: row) { old, updated in
            if old.entryID == updated.entryID { changed() }
        }
    }

    private func adjustment(_ label: String, _ grams: Double) -> some View {
        let text = grams.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        return Button("\(label) · \(text) g") { row.amount = text }
            .font(.subheadline).buttonStyle(.borderless)
    }

    private func number(_ label: String, _ text: Binding<String>) -> some View {
        TextField("0", text: text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 52, maxWidth: 110)
            .accessibilityLabel(label)
    }
}
