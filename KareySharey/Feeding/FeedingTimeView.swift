import SwiftUI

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
            if opened == nil { opened = session.screenID }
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
        guard opened == session.screenID, let owner = session.reminderPet, !session.locked else {
            dismiss()
            return
        }
        var family = [(owner, session.petName ?? "Your pet")]
        var failures = [String]()
        for ref in session.pets where ref.slug != owner.slug {
            guard let id = ref.petID, !id.isEmpty, !family.contains(where: { $0.0.id == id }) else {
                failures.append("Couldn’t verify \(ref.name).")
                continue
            }
            family.append((ReminderPet(id: id, slug: ref.slug), ref.name))
        }
        var refreshed = [FeedingTime]()
        for (pet, name) in family {
            if let row = rows.first(where: { $0.pet == pet }), edited.contains(pet.id) || row.saved || row.failure != nil {
                refreshed.append(row)
                continue
            }
            do {
                refreshed.append(try reminders.feedingTime(pet: pet, name: name, now: time))
            } catch {
                failures.append("\(name) · \(error.localizedDescription)")
            }
        }
        issues = failures
        rows = refreshed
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
                        let label = clock(date) + (row.completed[date] == nil ? "" : " · Fed")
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
                    Label("Already fed at \(clock(fed))", systemImage: "checkmark.circle")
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

    private func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func number(_ label: String, _ text: Binding<String>) -> some View {
        TextField("0", text: text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 52, maxWidth: 110)
            .accessibilityLabel(label)
    }
}
