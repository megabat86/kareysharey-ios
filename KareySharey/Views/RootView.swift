import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var phase
    @StateObject private var doses = DoseStore()
    @StateObject private var emergency = ERCardCache()
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var tab = 0
    @State private var undoError: String?
    @State private var groupReview: DoseBatch?
    @State private var calculator: PetCalculator?

    var body: some View {
        TabView(selection: $tab) {
            HomeView(showUpcoming: { tab = 1 }, showRecords: { tab = 2 })
                .tabItem { Label("Home", systemImage: "house") }.tag(0)
            UpcomingView()
                .tabItem { Label("Upcoming", systemImage: "clock") }.tag(1)
            NativeRecordsView()
                .tabItem { Label("Records", systemImage: "folder") }.tag(2)
            NativeFactoryView()
                .tabItem { Label("Factory", systemImage: "photo.on.rectangle") }.tag(3)
            InAppCalculatorsView()
                .tabItem { Label("Calculators", systemImage: "plus.forwardslash.minus") }.tag(4)
        }
        .safeAreaInset(edge: .bottom) {
            if let saved = doses.receipt {
                HStack {
                    Text("\(saved.entries.count == 1 ? "Dose" : "\(saved.entries.count) doses") logged · \(saved.time.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Undo") { undoError = doses.undo(saved) }
                        .frame(minHeight: 44)
                }
                .padding(.horizontal).background(.regularMaterial)
            }
        }
        .alert("Couldn’t undo", isPresented: Binding(
            get: { undoError != nil }, set: { if !$0 { undoError = nil } }
        )) { Button("OK") { undoError = nil } } message: { Text(undoError ?? "") }
        .environment(\.openURL, OpenURLAction { url in
            guard let destination = AppDestination(shortcut: url) else { return .systemAction }
            switch destination {
            case .records: tab = 2
            case .factory: tab = 3
            case .feeding: calculator = .feeding
            case .toxin: calculator = .toxin
            }
            return .handled
        })
        .sheet(item: $calculator) { tool in
            NavigationStack { CalculatorPage(tool: tool) }
        }
        .sheet(item: $doses.selection) { med in
            DoseReview(med: med).environmentObject(doses)
        }
        .sheet(item: $groupReview) { batch in
            GroupDoseReview(batch: batch).environmentObject(doses)
        }
        .environmentObject(doses)
        .environmentObject(emergency)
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
                            Image(systemName: "cross.case")
                                .foregroundStyle(Theme.alert)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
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
                    ERCardView()
                }
                .sheet(isPresented: $showAccount) {
                    AccountSheet()
                        .environmentObject(session)
                }
        }
    }
}
