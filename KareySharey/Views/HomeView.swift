import SwiftUI

@MainActor
struct HomeView: View {
    let showUpcoming: () -> Void
    let showRecords: () -> Void
    let showMeals: () -> Void
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var recentExpanded = false
    @State private var photoRefresh = 0
    @EnvironmentObject private var store: DoseStore

    var body: some View {
        Screen("") {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let current = store.snapshot {
                        HomePhoto(pet: current.pet, refresh: photoRefresh).id(current.pet.id)
                    }
                    NavigationLink {
                        FeedingTimeView()
                    } label: {
                        HStack {
                            Label("Feeding time", systemImage: "fork.knife")
                                .font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(.horizontal, 16).frame(minHeight: 50)
                        .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(Theme.onYellow)
                    }
                    .buttonStyle(.plain)
                    if !reminders.siblingMealIssues.isEmpty || reminders.mealSyncIssue != nil {
                        Button("Meals waiting to sync · Retry") { reminders.refreshFeedings() }
                            .font(.subheadline).foregroundStyle(Theme.alert)
                    }
                    if let current = store.snapshot {
                        if store.stale {
                            Label("Saved schedule · Open Upcoming to refresh", systemImage: "icloud.slash")
                        }
                        Button(action: showUpcoming) {
                            Card {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Label("Upcoming", systemImage: "clock").font(.headline).foregroundStyle(DoseTheme.teal)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                    }
                                    Text("Active medications · \(current.medications.filter { !$0.isPaused }.count)")
                                        .font(.subheadline).foregroundStyle(Theme.sub)
                                    if !store.failed.isEmpty {
                                        Label("Check unconfirmed entries", systemImage: "exclamationmark.circle")
                                    } else if !store.pending.isEmpty {
                                        Label("Waiting to sync · \(store.pending.count)", systemImage: "icloud.and.arrow.up")
                                    }
                                    if let next = current.medications.filter({
                                        !$0.isPaused && !$0.asNeeded && $0.nextDue != nil &&
                                            store.pending[$0.id] == nil && !store.failed.contains($0.id)
                                    }).min(by: { ($0.nextDue ?? .distantFuture) < ($1.nextDue ?? .distantFuture) }),
                                       let date = next.nextDue {
                                        Text(next.name).font(.title2.bold())
                                        Text(date.formatted(date: .abbreviated, time: .shortened))
                                    }
                                }
                            }
                        }.buttonStyle(.plain)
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
                    } else {
                        Button("Open Upcoming", action: showUpcoming)
                    }
                    Button(action: showMeals) {
                        Card {
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label("Meals", systemImage: "fork.knife").font(.headline)
                                    if let last = reminders.mealEntries.first {
                                        let today = Calendar.current.isDateInToday(last.fedAt)
                                        Text("Last fed \(last.fedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened))")
                                            .font(.subheadline).foregroundStyle(Theme.sub)
                                    } else {
                                        Text("Log a meal or set reminders").font(.subheadline).foregroundStyle(Theme.sub)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                        }
                    }.buttonStyle(.plain)
                    Button(action: showRecords) {
                        Card {
                            HStack {
                                Label("Records & Labs", systemImage: "folder").font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.sub)
                            }
                        }
                    }.buttonStyle(.plain)
                }
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }.refreshable {
                photoRefresh += 1
                await store.refresh()
            }
        }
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
private struct HomePhoto: View {
    let pet: Pet
    let refresh: Int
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

    init(pet: Pet, refresh: Int) {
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
                if canChoose {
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
        guard let token = session.token, token.hasPrefix(pet.id + ".") else { return }
        let requested = pinned
        loading = true
        defer { loading = false }
        do {
            let available = try await archive.photos(token: token)
            guard !Task.isCancelled, session.token == token, requested == pinned else { return }
            selection = HomeMemory.pick(from: available, pinned: requested, today: Date(), calendar: calendar)
            canChoose = true
            status = selection == nil ? "Choose a photo from Factory." : nil
        } catch {
            guard !Task.isCancelled, session.token == token, requested == pinned else { return }
            selection = nil
            switch error {
            case KareyAPIError.unauthorized: session.forget()
            case FactoryError.noArchive:
                status = "No linked Factory archive."
                canChoose = false
            default: status = "Photo unavailable. Pull down to retry."
            }
        }
    }
}
