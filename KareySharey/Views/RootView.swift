import SwiftUI

@MainActor
struct RootView: View {
    @Binding var widgetReview: CareRoute?
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var phase
    @StateObject private var family = HomeFamily()
    @StateObject private var doses = DoseStore()
    @StateObject private var emergency = ERCardCache()
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var tab = 0
    @State private var undoError: String?
    @State private var groupReview: DoseBatch?
    @State private var calculator: PetCalculator?
    private struct MealRoute: Identifiable {
        let id = UUID()
        let pet: ReminderPet
        let scheduled: Date?
    }
    @State private var meal: MealRoute?
    @State private var switching = false
    @State private var switchError: String?

    @State private var opened = false
    var body: some View {
        TabView(selection: $tab) {
            HomeView(family: family, showUpcoming: { tab = 1 }, showRecords: { tab = 2 }, showMeals: showMeals, showFactory: { tab = 3 })
                .tabItem { Label("Home", systemImage: "house") }.tag(0)
            UpcomingView(showMeals: showMeals)
                .tabItem { Label("Upcoming", systemImage: "clock") }.tag(1)
            NativeRecordsView()
                .tabItem { Label("Records", systemImage: "folder") }.tag(2)
            NativeFactoryView()
                .tabItem { Label("Factory", systemImage: "photo.on.rectangle") }.tag(3)
            InAppCalculatorsView()
                .tabItem { Label("Calculators", systemImage: "plus.forwardslash.minus") }.tag(4)
        }
        .environment(\.currentHomeTab, tab)
        .onAppear {
            guard !opened else { return }
            opened = true
            let destination = session.destination
            session.destination = .home
            if destination == .meals { showMeals() }
            else { tab = destination.rawValue }
            openReminder()
        }
        .safeAreaInset(edge: .top) {
            if let target = reminders.review, target.pet != session.reminderPet {
                switchPrompt(target)
            }
        }
        .safeAreaInset(edge: .bottom) {
            let receipts = family.receipts(selected: doses)
            if let first = receipts.first {
                let count = receipts.reduce(0) { $0 + $1.1.entries.count }
                HStack {
                    Text("\(count == 1 ? "Dose" : "\(count) doses") logged · \(first.1.time.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Undo") {
                        let failures = receipts.compactMap { store, receipt in store.undo(receipt) }
                        undoError = failures.isEmpty ? nil : failures.joined(separator: "\n")
                    }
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
        .sheet(item: $widgetReview, onDismiss: openReminder) { route in
            NavigationStack {
                ScrollView {
                    if route == .meal {
                        HomeFeedingCard(refresh: 0, didLog: { widgetReview = nil })
                    } else {
                        HomeMedications(family: family, didLog: { widgetReview = nil }) { member in
                            widgetReview = nil
                            if member.selected {
                                tab = 1
                            } else if let pet = session.pets.first(where: {
                                $0.petID == member.id && $0.slug == member.pet.slug
                            }) {
                                Task { try? await session.switchTo(pet, opening: .upcoming) }
                            }
                        }
                    }
                }
                .padding().background(Theme.ground)
                .navigationTitle(route == .meds ? "Review meds" : "Review meal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { widgetReview = nil }
                    }
                }
            }
            .task {
                await session.refreshPets()
                reminders.refreshFeedings()
                await doses.refresh()
                await family.refresh(session)
            }
        }
        .sheet(item: $meal, onDismiss: openReminder) { route in
            NavigationStack { MealLogView(pet: route.pet, scheduled: route.scheduled) }
        }
        .sheet(item: $calculator, onDismiss: openReminder) { tool in
            NavigationStack { CalculatorPage(tool: tool) }
        }
        .sheet(item: $doses.selection, onDismiss: openReminder) { med in
            DoseReview(med: med).environmentObject(doses)
        }
        .sheet(item: $groupReview, onDismiss: openReminder) { batch in
            GroupDoseReview(batch: batch).environmentObject(doses)
        }
        .modifier(CareUpdates(family: family, doses: doses, reminders: reminders))
        .environmentObject(doses)
        .environmentObject(emergency)
        .task(id: phase) {
            guard phase == .active else { return }
            openReminder()
            Task { await session.refreshPets() }
            Task { await reminders.refreshMealAlerts() }
            await doses.start(session)
            guard !Task.isCancelled else { return }
            openReminder()
            while !Task.isCancelled {
                let wait: UInt64 = doses.pending.isEmpty ? 60 : 15
                do { try await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                catch { break }
                if reminders.mealSyncIssue != nil && reminders.mealConflicts.isEmpty && !reminders.syncingMeals {
                    reminders.requestMealSync()
                }
                await doses.refresh()
            }
        }
        .onChange(of: doses.selection?.id) { _, id in
            if id != nil { widgetReview = nil }
        }
        .onChange(of: reminders.review, initial: true) { _, _ in
            switchError = nil
            openReminder()
        }
        .onChange(of: doses.syncing) { _, running in if !running { openReminder() } }
    }

    private func switchPrompt(_ target: ReminderTarget) -> some View {
        let pet = session.pets.first {
            $0.slug == target.pet.slug && ($0.petID == nil || $0.petID == target.pet.id)
        }
        return HStack {
            VStack(alignment: .leading) {
                Text(switchError ?? "This reminder is for another pet.").font(.footnote)
                Button(pet.map { "Switch to \($0.name) to review" } ?? "Refresh pets") {
                    switching = true
                    Task {
                        defer { switching = false }
                        guard reminders.review == target, !session.locked else { return }
                        guard let pet else { await session.refreshPets(); return }
                        do { try await session.switchTo(pet, reviewing: target) }
                        catch { switchError = "Couldn’t switch pets. Try again." }
                    }
                }
            }
            Spacer()
            Button("Dismiss") { reminders.consumeReview() }
        }
        .disabled(switching)
        .padding().background(Theme.card)
    }

    private func showMeals() {
        guard let pet = session.reminderPet, !session.locked else { return }
        meal = MealRoute(pet: pet, scheduled: nil)
    }

    private func openReminder() {
        guard phase == .active, widgetReview == nil, meal == nil, calculator == nil, doses.selection == nil, groupReview == nil,
              let target = reminders.review, !session.locked, session.reminderPet == target.pet,
              reminders.isCurrent(target.requestID) else { return }
        if target.kind == .meal {
            meal = MealRoute(pet: target.pet, scheduled: reminders.reviewMealDate)
            reminders.consumeReview()
            return
        }
        guard case .medication(let id) = target.kind, let snapshot = doses.snapshot,
              target.pet.matches(snapshot.pet), !doses.stale, !doses.syncing,
              doses.pending[id] == nil, !doses.failed.contains(id),
              snapshot.medications.contains(where: { $0.id == id }) else { return }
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

private struct CurrentHomeTab: EnvironmentKey { static let defaultValue = 0 }
private extension EnvironmentValues {
    var currentHomeTab: Int {
        get { self[CurrentHomeTab.self] }
        set { self[CurrentHomeTab.self] = newValue }
    }
}

/// Wraps a tab's content with the shared top bar: the pet, the ER cross and the account.
struct Screen<Content: View>: View {
    let title: String
    let content: Content
    @EnvironmentObject private var session: Session
    @State private var showER = false
    @State private var showAccount = false
    @Environment(\.currentHomeTab) private var currentTab
    @State private var switching = false
    @State private var switchFailed = false

    private func swap() {
        guard !switching else { return }
        guard let other = session.otherPet else { showAccount = true; return }
        let destination = Session.Destination(rawValue: currentTab) ?? .home
        switching = true
        Task { @MainActor in
            defer { switching = false }
            do { try await session.switchTo(other, opening: destination) }
            catch { switchFailed = true }
        }
    }

    private var petSwitcher: some View {
        HStack(spacing: 5) {
            Text(session.petName ?? "Your pet").lineLimit(1)
            if switching { ProgressView().controlSize(.small) }
            else if session.otherPet != nil { Image(systemName: "arrow.left.arrow.right").font(.caption) }
        }
        .font(.subheadline.bold()).foregroundStyle(Theme.ink)
        .padding(.vertical, 5).padding(.horizontal, 12)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
        .frame(minHeight: 44).contentShape(Rectangle())
        .gesture(LongPressGesture(minimumDuration: 1.5).exclusively(before: TapGesture())
            .onEnded { result in
                switch result {
                case .first: showAccount = true
                case .second: swap()
                }
            })
        .disabled(switching)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.petName ?? "Your pet")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(session.otherPet.map { "Switch to \($0.name). Hold to open Account." } ?? "Open Account")
        .accessibilityAction { swap() }
        .accessibilityAction(named: Text("Open Account")) { showAccount = true }
    }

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
                        petSwitcher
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
                .alert("Couldn’t switch pets. Try again.", isPresented: $switchFailed) {
                    Button("OK", role: .cancel) {}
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
