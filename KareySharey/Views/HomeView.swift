import SwiftUI

@MainActor
struct HomeView: View {
    @ObservedObject var family: HomeFamily
    let showUpcoming: () -> Void
    let showRecords: () -> Void
    let showMeals: () -> Void
    let showFactory: () -> Void
    @ObservedObject private var reminders = DoseReminders.shared
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DoseStore
    @Environment(\.scenePhase) private var phase
    @State private var photoRefresh = 0
    @State private var routing = false
    @State private var issue: String?

    private struct RefreshKey: Equatable {
        let phase: ScenePhase
        let members: [HomeMember]
    }

    var body: some View {
        Screen("") {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HomeFeedingCard(refresh: photoRefresh)
                    if !reminders.siblingMealIssues.isEmpty || reminders.mealSyncIssue != nil {
                        Button("Meals waiting to sync · Retry") { reminders.refreshFeedings() }
                            .font(.subheadline).foregroundStyle(Theme.alert)
                    }
                    HomeMedications(family: family) { member in open(member, .upcoming) }
                    ForEach(session.homeMembers) { member in
                        HomeDetails(member: member, doses: family.store(for: member, selected: store),
                                    refresh: photoRefresh) { destination in open(member, destination) }
                            .id(member)
                    }
                }
                .disabled(routing)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .task(id: RefreshKey(phase: phase, members: session.homeMembers)) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await family.refresh(session)
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                }
            }
            .refreshable {
                await session.refreshPets()
                reminders.refreshFeedings()
                await store.refresh()
                await family.refresh(session)
                photoRefresh += 1
            }
            .alert("Couldn’t open pet", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("OK") { issue = nil }
            } message: { Text(issue ?? "") }
        }
    }

    private func open(_ member: HomeMember, _ destination: Session.Destination) {
        guard !routing, session.homeMembers.contains(member) else { return }
        if member.selected {
            switch destination {
            case .upcoming: showUpcoming()
            case .records: showRecords()
            case .factory: showFactory()
            case .meals: showMeals()
            default: break
            }
            return
        }
        guard let ref = session.pets.first(where: { $0.petID == member.id && $0.slug == member.pet.slug }) else { return }
        routing = true
        Task { @MainActor in
            defer { routing = false }
            do { try await session.switchTo(ref, opening: destination) }
            catch { issue = "Couldn’t open \(member.pet.name). Please try again." }
        }
    }
}

@MainActor
private struct HomeDetails: View {
    let member: HomeMember
    let doses: DoseStore?
    let refresh: Int
    let open: (Session.Destination) -> Void
    @State private var recentExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(member.pet.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let doses, doses.homeToken != nil {
                HomePhoto(pet: member.pet, refresh: refresh, doses: doses, selected: member.selected)
            }
            Card {
                VStack(spacing: 0) {
                    link("Factory Archive", "photo.on.rectangle", .factory)
                    Divider()
                    link("Records & Labs", "folder", .records)
                    Divider()
                    link("Meals", "fork.knife", .meals)
                }
            }
            if let current = doses?.snapshot, member.identity.matches(current.pet) {
                if let latest = current.doses.first {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Last logged dose", systemImage: "checkmark.circle")
                                .font(.subheadline.bold()).foregroundStyle(DoseTheme.teal)
                            doseRow(latest)
                            if current.doses.count > 1 {
                                DisclosureGroup("Earlier doses", isExpanded: $recentExpanded) {
                                    ForEach(current.doses.dropFirst().prefix(4)) { dose in
                                        Divider()
                                        doseRow(dose)
                                    }
                                }
                                .font(.subheadline.weight(.medium))
                            }
                        }
                    }
                } else {
                    Text("No recent doses on record.").foregroundStyle(Theme.sub)
                }
            }
        }
    }

    private func link(_ label: String, _ icon: String, _ destination: Session.Destination) -> some View {
        Button { open(destination) } label: {
            HStack {
                Label(label, systemImage: icon).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.sub)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(member.pet.name + " · " + label)
    }

    private func doseRow(_ dose: Dose) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dose.name).font(.body.weight(.semibold))
            if let detail = dose.details, !detail.summary.isEmpty {
                Text(detail.summary).font(.subheadline)
            }
            Text(dose.givenAt.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct HomeMedications: View {
    @ObservedObject var family: HomeFamily
    let details: (HomeMember) -> Void
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DoseStore
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var saving = false
    @State private var issue: String?

    private func rounds(_ date: Date) -> [HomeMedicationRound] {
        session.homeMembers.compactMap { member in
            guard let source = family.store(for: member, selected: store),
                  let snapshot = source.snapshot, member.identity.matches(snapshot.pet) else { return nil }
            return HomeMedicationRound(snapshot: snapshot, now: date, pending: Set(source.pending.keys),
                failed: source.failed, snoozed: reminders.homeSnoozes(snapshot.pet), stale: source.stale)
        }
    }

    private var ready: Bool {
        session.homeMembers.allSatisfy { member in
            guard let source = family.store(for: member, selected: store) else { return false }
            return source.homeToken != nil && !source.stale && !source.syncing && source.receipt == nil
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            let displayed = rounds(tick.date)
            let due = displayed.filter(\.canLog)
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Meds", systemImage: "pills").font(.headline).foregroundStyle(DoseTheme.teal)
                    ForEach(session.homeMembers) { member in
                        Divider()
                        if let source = family.store(for: member, selected: store),
                           let round = displayed.first(where: { member.identity.matches($0.pet) }) {
                            HomeMedicationCard(displayed: round, selected: member.selected, saving: saving) {
                                details(member)
                            }.environmentObject(source)
                        } else {
                            Button { details(member) } label: {
                                Text(member.pet.name + " · " +
                                     (family.store(for: member, selected: store)?.warning ?? "Loading schedule…"))
                            }
                        }
                    }
                    if !due.isEmpty {
                        let names = due.map { $0.pet.name + " (" + String($0.medications.count) + ")" }
                        Text("Ready to log · " + names.joined(separator: " & ")).font(.subheadline.bold())
                        Button { log(displayed) } label: {
                            Label(saving ? "Checking schedules…" : "Log meds", systemImage: "checkmark.circle")
                                .font(.headline).foregroundStyle(Theme.onYellow)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .disabled(saving || !ready)
                        .accessibilityIdentifier("home.logMeds")
                    }
                    if let issue { Text(issue).font(.subheadline).foregroundStyle(Theme.alert) }
                }
            }
        }
    }

    private func log(_ displayed: [HomeMedicationRound]) {
        let members = session.homeMembers
        guard !saving, ready, displayed.count == members.count else { return }
        let time = Date()
        let screen = session.screenID
        saving = true
        issue = nil
        Task { @MainActor in
            defer { saving = false }
            await store.refresh()
            guard session.screenID == screen, members == session.homeMembers else { return }
            await family.refresh(session)
            guard session.screenID == screen, members == session.homeMembers, ready,
                  displayed == rounds(time), displayed == rounds(Date()) else {
                issue = "Check the refreshed schedules. Nothing logged."
                return
            }
            var saved = [(DoseStore, DoseStore.Receipt)]()
            for (member, round) in zip(members, displayed) where round.canLog {
                guard member.identity.matches(round.pet), let source = family.store(for: member, selected: store),
                      source.recordGroup(round.medications, at: time, details: round.details) == nil,
                      let receipt = source.receipt else {
                    let failed = saved.compactMap { $0.0.undo($0.1) }
                    issue = failed.isEmpty ? "Couldn’t save \(member.pet.name)’s doses. Nothing logged." :
                        "Only some entries were saved. Check each pet’s history before trying again."
                    return
                }
                saved.append((source, receipt))
            }
        }
    }
}

@MainActor
private struct HomeMedicationCard: View {
    let displayed: HomeMedicationRound
    let selected: Bool
    let saving: Bool
    let showUpcoming: () -> Void
    @EnvironmentObject private var store: DoseStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: showUpcoming) {
                HStack {
                    Label("\(displayed.pet.name) · Next meds", systemImage: "pills")
                        .font(.headline)
                    Spacer()
                    Text("Details").font(.subheadline)
                    Image(systemName: "chevron.right").font(.footnote.bold())
                }
                .foregroundStyle(DoseTheme.teal)
                .frame(minHeight: 36).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if store.stale {
                Label("Saved schedule · Pull down to refresh", systemImage: "icloud.slash")
                    .font(.subheadline).foregroundStyle(Theme.sub)
            }
            if displayed.medications.isEmpty && displayed.review.isEmpty {
                Text("No upcoming doses.").foregroundStyle(Theme.sub)
            }
            ForEach(displayed.medications.indices, id: \.self) { index in
                let med = displayed.medications[index]
                if selected, !displayed.canLog, !store.stale, med.revision?.isEmpty == false {
                    Button { store.selection = med } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            medicationRow(med)
                            Text("Log early").font(.subheadline.bold()).foregroundStyle(Theme.blue)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(saving || store.syncing || store.receipt != nil)
                    .accessibilityHint("Review the amount and time for an early entry.")
                } else {
                    medicationRow(med)
                }
            }
            status(displayed)
        }
    }

    private func medicationRow(_ med: Medication) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(med.name).font(.body.weight(.semibold))
                Spacer()
                if let due = med.nextDue {
                    Text(due.formatted(date: Calendar.current.isDateInToday(due) ? .omitted : .abbreviated,
                                       time: .shortened))
                        .font(.subheadline.monospacedDigit())
                }
            }
            if med.hasDefault, let usual = med.usual, usual.valid, usual.amount != nil {
                Text(usual.summary).font(.subheadline).foregroundStyle(Theme.sub)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func status(_ displayed: HomeMedicationRound) -> some View {
        if !displayed.review.isEmpty || displayed.overdueCount > 0 || !store.failed.isEmpty || !store.pending.isEmpty {
            Button(action: showUpcoming) {
                VStack(alignment: .leading, spacing: 6) {
                    if !displayed.review.isEmpty {
                        Text("Review in Upcoming").font(.subheadline.bold())
                        ForEach(displayed.review.indices, id: \.self) { index in
                            medicationRow(displayed.review[index])
                        }
                    }
                    if displayed.overdueCount > 0 {
                        Text("Earlier overdue doses · \(displayed.overdueCount)")
                    }
                    if !store.failed.isEmpty {
                        Label("Check unconfirmed entries", systemImage: "exclamationmark.circle")
                    } else if !store.pending.isEmpty {
                        Label("Waiting to sync · \(store.pending.count)", systemImage: "icloud.and.arrow.up")
                    }
                }
                .font(.subheadline).foregroundStyle(DoseTheme.teal)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

}

@MainActor
private struct HomePhoto: View {
    let pet: Pet
    let refresh: Int
    @ObservedObject var doses: DoseStore
    let selected: Bool
    @EnvironmentObject private var session: Session
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage private var pinned: Int
    @State private var archive = FactoryArchive()
    @State private var selection: FactoryPhoto?
    @State private var choosing = false
    @State private var viewing: FactoryPhoto?
    @State private var retry = 0
    @State private var status: String?
    @State private var loading = false
    @State private var canChoose = true

    init(pet: Pet, refresh: Int, doses: DoseStore, selected: Bool) {
        self.doses = doses
        self.selected = selected
        self.refresh = refresh
        self.pet = pet
        _pinned = AppStorage(wrappedValue: 0, HomeMemory.key(for: pet.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Theme.ink.opacity(0.08)
                    .aspectRatio(1.45, contentMode: .fit)
                    .overlay {
                        if let selection {
                            FactoryImage(archive: archive, photo: selection, tile: false, fillFrame: true)
                                .id(selection.id)
                                .accessibilityLabel(selection.caption)
                        } else if loading {
                            ProgressView().accessibilityLabel("Finding a photo")
                        } else {
                            Image(systemName: "pawprint.fill").font(.system(size: 54))
                                .foregroundStyle(DoseTheme.teal.opacity(0.55))
                        }
                    }
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.78)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 90).allowsHitTesting(false)
                Label(pet.name, systemImage: "pawprint.fill")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(.white).shadow(radius: 3).padding(16)
                    .accessibilityAddTraits(.isHeader)
            }
            .background(Color.black.opacity(selection == nil ? 0 : 0.8))
            .contentShape(Rectangle())
            .onTapGesture { viewing = selection }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Open this photo and its Factory details")
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(Theme.sub)
                    } else if let selection {
                        Text(memoryLabel(selection))
                            .font(.subheadline.weight(.semibold))
                        if !selection.place.isEmpty {
                            Text(selection.place).font(.footnote).foregroundStyle(Theme.sub).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected && canChoose {
                    Button { choosing = true } label: {
                        Label("Change photo", systemImage: "photo.on.rectangle")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(DoseTheme.teal)
                    .accessibilityIdentifier("home.changePhoto")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .task(id: retry + refresh) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if pinned == 0 { retry += 1 }
        }
        .fullScreenCover(item: $viewing) { item in
            FactoryViewer(archive: archive, photos: [item], start: 0, pet: pet.name)
        }
        .sheet(isPresented: $choosing) {
            NavigationStack {
                if let token = session.token {
                    FactoryGallery(onPick: { photo in
                        guard token == session.token else { return }
                        pinned = photo.id
                        selection = photo
                        status = nil
                        choosing = false
                    }, token: token)
                    .navigationTitle("Choose a photo")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { choosing = false }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("Daily photo") {
                                pinned = 0
                                selection = nil
                                choosing = false
                                retry += 1
                            }
                            .disabled(pinned == 0)
                        }
                    }
                }
            }
        }
    }

    private func memoryLabel(_ photo: FactoryPhoto) -> String {
        let parts = photo.date.prefix(10).split(separator: "-").compactMap { Int($0) }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        guard parts.count == 3, let date = local.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return "From Factory" }
        let now = Date()
        if local.component(.year, from: date) < local.component(.year, from: now),
           local.component(.month, from: date) == local.component(.month, from: now),
           local.component(.day, from: date) == local.component(.day, from: now) {
            return "On this day in " + String(parts[0])
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func load() async {
        guard let token = doses.homeToken, token.hasPrefix(pet.id + ".") else { return }
        let requested = pinned
        loading = true
        defer { loading = false }
        do {
            let available = try await archive.photos(token: token)
            guard !Task.isCancelled, doses.homeToken == token, requested == pinned else { return }
            selection = HomeMemory.pick(from: available, pinned: requested, today: Date(), calendar: calendar)
            canChoose = true
            status = selection == nil ? "Choose a photo from Factory." : nil
        } catch {
            guard !Task.isCancelled, doses.homeToken == token, requested == pinned else { return }
            selection = nil
            switch error {
            case KareyAPIError.unauthorized:
                if selected { session.forget() } else { status = "Photo unavailable." }
            case FactoryError.noArchive:
                status = "No linked Factory archive."
                canChoose = false
            default: status = "Photo unavailable. Pull down to retry."
            }
        }
    }
}
