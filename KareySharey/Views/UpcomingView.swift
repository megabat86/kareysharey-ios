import SwiftUI

@MainActor
struct UpcomingView: View {
    @EnvironmentObject private var store: DoseStore
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var showingAlerts = false
    @State private var adding = false

    var body: some View {
        Screen("") {
            VStack(spacing: 0) {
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
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Remind me on this iPhone", isOn: Binding(
                        get: { reminders.enabled },
                        set: { enabled in
                            busy = true
                            Task {
                                await reminders.setEnabled(enabled)
                                busy = false
                            }
                        }
                    )).disabled(busy)
                } footer: {
                    Text("Alerts cover the next scheduled time for each medication on this pet’s list. Open the app to refresh after a change on the web. Your existing web and text reminders stay on.")
                }
                Section {
                    Label("Review a dose or snooze for 25 minutes from a notification.", systemImage: "clock")
                    Label("Pet and medication names stay off the lock screen.", systemImage: "lock")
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
