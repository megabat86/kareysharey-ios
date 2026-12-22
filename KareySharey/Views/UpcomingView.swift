import SwiftUI

@MainActor
struct UpcomingView: View {
    @EnvironmentObject private var store: DoseStore
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var showingAlerts = false
    @State private var adding = false
    let showMeals: () -> Void

    var body: some View {
        Screen("") {
            VStack(spacing: 0) {
                Button(action: showMeals) {
                    HStack {
                        Label("Meals", systemImage: "fork.knife")
                        Spacer()
                        if let last = reminders.mealEntries.first {
                            let today = Calendar.current.isDateInToday(last.fedAt)
                            Text("Last fed \(last.fedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened))")
                        } else { Text("Log meal") }
                        if let menu = reminders.menu {
                            Image(systemName: menu.enabled ? "bell.fill" : "bell.slash")
                        }
                        Image(systemName: "chevron.right")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal).frame(minHeight: 48)
                }
                .background(Theme.card)
                if let current = store.snapshot {
                    if let message = reminders.errorMessage {
                        Button { showingAlerts = true } label: {
                            Label(message, systemImage: "bell.slash")
                                .font(.footnote.weight(.semibold)).padding(8)
                        }
                    }
                    NativeUpcomingView(snapshot: current, pending: store.pending, entries: store.journal?.entries ?? [],
                        failed: store.failed, snoozed: reminders.snoozed, isStale: store.stale,
                        onSelect: { store.selection = $0 }, onRefresh: { await store.refresh() })
                } else if let message = store.warning {
                    ContentUnavailableView {
                        Label("Schedule unavailable", systemImage: "arrow.triangle.2.circlepath")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try again") { Task { await store.refresh() } }
                            .buttonStyle(.borderedProminent).disabled(store.syncing)
                    }
                } else {
                    ProgressView("Loading schedule…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add medication or item")
                    .disabled(store.snapshot == nil)
                    Button { showingAlerts = true } label: {
                        Image(systemName: reminders.enabled ? "bell.fill" : "bell")
                    }
                    .accessibilityLabel("Dose reminders")
                }
            }
            .sheet(isPresented: $adding) { AddMedication().environmentObject(store) }
            .sheet(isPresented: $showingAlerts) { ReminderSettings() }
        }
    }
}

@MainActor
private struct ReminderSettings: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(session.petName ?? "Your pet").font(.headline)
                    Toggle("Remind me on this iPhone", isOn: Binding(
                        get: { reminders.enabled },
                        set: { enabled in
                            guard let pet = session.reminderPet else { return }
                            busy = true
                            Task {
                                await reminders.setEnabled(enabled, pet: pet)
                                busy = false
                            }
                        }
                    )).disabled(busy)
                } footer: {
                    Text("Alerts cover the next scheduled time for each medication on this pet’s list. Other pets keep their alerts. Open each pet to refresh after changes on the web. Your existing web and text reminders stay on.")
                }
                Section {
                    Label("Review a dose or snooze for 25 minutes from a notification.", systemImage: "clock")
                    Label("Dose alerts hide medication names. Meal alerts show the pet, time and planned portion.", systemImage: "bell")
                }
                if let message = reminders.errorMessage {
                    Section {
                        Text(message).foregroundStyle(Theme.alert)
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Open Settings", destination: url)
                        }
                    }
                }
            }
            .navigationTitle("Dose reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
