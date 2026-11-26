import SwiftUI

struct UpcomingView: View {
    @EnvironmentObject private var doses: DoseStore
    @State private var logging: Med?
    @State private var showAdd = false

    var body: some View {
        Screen("Upcoming") {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                List {
                    Section {
                        ForEach(doses.displayMeds) { med in
                            DoseRow(med: med, now: context.date) {
                                logging = med
                            }
                            .listRowBackground(Theme.card)
                        }
                        .onMove { source, destination in
                            doses.move(from: source, to: destination)
                        }
                        Button {
                            showAdd = true
                        } label: {
                            Label("Add to Karen", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                        }
                        .listRowBackground(Theme.card)
                    } header: {
                        HStack {
                            Text("Karen")
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            Text(orderLabel)
                                .font(.caption)
                                .foregroundStyle(Theme.sub)
                            Spacer()
                            Button {
                                doses.toggleSort()
                            } label: {
                                Image(systemName: sortIcon)
                                    .font(.body.weight(.semibold))
                            }
                            .accessibilityLabel("Change sort order")
                        }
                        .textCase(nil)
                    } footer: {
                        Text("Sample data. Hold and drag a row to set your own order; the arrow puts it back to time remaining.")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .sheet(item: $logging) { med in
                LogDoseSheet(med: med) { time, dose in
                    doses.give(med.id, at: time, dose: dose)
                }
            }
            .sheet(isPresented: $showAdd) {
                AddMedSheet { name, dose, hours in
                    doses.add(name: name, dose: dose, intervalHours: hours)
                }
            }
        }
    }

    private var sortIcon: String {
        if doses.customOrder { return "arrow.up.arrow.down" }
        return doses.ascending ? "arrow.up" : "arrow.down"
    }

    private var orderLabel: String {
        if doses.customOrder { return "your order" }
        return doses.ascending ? "soonest first" : "latest first"
    }
}

struct DoseRow: View {
    let med: Med
    let now: Date
    let onGive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(Theme.sub)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(med.name)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(med.strength)
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                Text(Clock.dueText(med.nextDue, now: now))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(med.nextDue < now ? Theme.alert : Theme.blue)
            }
            Spacer()
            Text(Clock.sinceText(med.lastGiven, now: now))
                .font(.body.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
            Button(action: onGive) {
                Image(systemName: "plus")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(Theme.yellow)
                    .clipShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Log a dose of \(med.name)")
        }
        .padding(.vertical, 4)
    }
}

/// Confirms a dose before it is logged: when it was given and how much.
/// Defaults to now and the previous amount; an earlier time or a different amount can be chosen.
struct LogDoseSheet: View {
    let med: Med
    let onLog: (Date, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var time: Date
    @State private var dose: String

    init(med: Med, onLog: @escaping (Date, String) -> Void) {
        self.med = med
        self.onLog = onLog
        _time = State(initialValue: Date())
        _dose = State(initialValue: med.strength)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        "Time given",
                        selection: $time,
                        in: ...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                } footer: {
                    Text("Starts at now. Pick an earlier time if you gave it a while ago.")
                }
                Section {
                    TextField("Dose", text: $dose)
                } header: {
                    Text("Dose")
                } footer: {
                    Text("Starts at the last dose, \(med.strength). Change it if this one was different.")
                }
            }
            .navigationTitle("Log \(med.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Log dose") {
                        onLog(time, dose)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Adds a new medication to the list.
struct AddMedSheet: View {
    let onAdd: (String, String, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var dose = ""
    @State private var hours: Double = 12

    private let intervals: [(String, Double)] = [
        ("Every 6 hours", 6),
        ("Every 8 hours", 8),
        ("Every 12 hours", 12),
        ("Once a day", 24),
        ("Once a month", 720)
    ]

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, for example Gabapentin", text: $name)
                    TextField("Dose, for example 300 mg", text: $dose)
                } header: {
                    Text("Medication")
                }
                Section {
                    Picker("How often", selection: $hours) {
                        ForEach(intervals, id: \.1) { item in
                            Text(item.0).tag(item.1)
                        }
                    }
                } footer: {
                    Text("It shows as due now, so log the first dose when you give it.")
                }
            }
            .navigationTitle("Add medication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") {
                        onAdd(
                            name.trimmingCharacters(in: .whitespaces),
                            dose.trimmingCharacters(in: .whitespaces),
                            hours
                        )
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(!canAdd)
                }
            }
        }
    }
}
