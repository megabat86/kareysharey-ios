import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var phase
    @StateObject private var doses = DoseStore()
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var tab = 1
    @State private var groupReview: DoseBatch?

    var body: some View {
        TabView(selection: $tab) {
            HomeView { tab = 1 }
                .tabItem { Label("Home", systemImage: "house") }.tag(0)
            UpcomingView()
                .tabItem { Label("Upcoming", systemImage: "clock") }.tag(1)
            RecordsView()
                .tabItem { Label("Records", systemImage: "folder") }.tag(2)
            FactoryView()
                .tabItem { Label("Factory", systemImage: "photo.on.rectangle") }.tag(3)
            CalculatorsView()
                .tabItem { Label("Calculators", systemImage: "plus.forwardslash.minus") }.tag(4)
        }
        .sheet(item: $doses.selection) { med in
            DoseReview(med: med).environmentObject(doses)
        }
        .sheet(item: $groupReview) { batch in
            GroupDoseReview(batch: batch).environmentObject(doses)
        }
        .environmentObject(doses)
        .task(id: phase) {
            guard phase == .active else { return }
            await doses.start(session)
            while !Task.isCancelled {
                let wait: UInt64 = doses.pending.isEmpty ? 60 : 15
                do { try await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                catch { break }
                await doses.refresh()
            }
        }
        .onChange(of: reminders.reviewID, initial: true) { _, _ in openReminder() }
        .onChange(of: doses.syncing) { _, running in if !running { openReminder() } }
    }

    private func openReminder() {
        guard let id = reminders.reviewID, let snapshot = doses.snapshot,
              !doses.stale, !doses.syncing else { return }
        tab = 1
        let batch = DoseBatch(snapshot: snapshot, now: Date(), calendar: .current,
                              pending: Set(doses.pending.keys), failed: doses.failed,
                              snoozed: reminders.snoozed, stale: doses.stale)
        if batch.suggested.count > 1, batch.suggested.contains(id) {
            groupReview = batch
        } else {
            doses.selection = snapshot.medications.first(where: { $0.id == id })
        }
        reminders.consumeReview()
    }
}

/// Wraps a tab's content with the shared top bar: the pet, the ER cross and the account.
struct Screen<Content: View>: View {
    let title: String
    let content: Content
    @EnvironmentObject private var session: Session
    @State private var showER = false
    @State private var showAccount = false

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            content
                .background(Theme.ground)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(title.isEmpty ? .inline : .large)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showAccount = true } label: {
                        Text(session.petName ?? "Your pet")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.ink)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 12)
                            .background(Theme.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                        }
                        .accessibilityHint("Opens your account and pet switcher")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showER = true
                        } label: {
                            Image(systemName: "cross.case.fill")
                                .foregroundStyle(Theme.alert)
                        }
                        .accessibilityLabel("ER card")
                        Button {
                            showAccount = true
                        } label: {
                            Image(systemName: "person.crop.circle")
                        }
                        .accessibilityLabel("Account")
                    }
                }
                .sheet(isPresented: $showER) {
                    PlaceholderSheet(
                        title: "ER card",
                        message: "Open KareySharey on the web to view this pet’s emergency card."
                    )
                }
                .sheet(isPresented: $showAccount) {
                    AccountSheet()
                        .environmentObject(session)
                }
        }
    }
}

struct PlaceholderSheet: View {
    let title: String
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(message)
                    .foregroundStyle(Theme.sub)
                Link("Open KareySharey", destination: URL(string: "https://kareysharey.com")!)
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ground)
            .navigationTitle(title)
                .navigationBarTitleDisplayMode(title.isEmpty ? .inline : .large)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
