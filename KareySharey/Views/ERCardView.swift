import SwiftUI

/// Memory only. RootView resets this when the session changes, including on pet switches.
@MainActor
final class ERCardCache: ObservableObject {
    @Published var profile: ERProfile?
}

@MainActor
struct ERCardView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var cache: ERCardCache
    @EnvironmentObject private var doses: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let profile = cache.profile, session.token?.hasPrefix(profile.petID + ".") == true {
                    card(profile)
                } else if failed {
                    ContentUnavailableView {
                        Label("ER card unavailable", systemImage: "cross.case")
                    } description: {
                        Text("Couldn’t load this pet’s emergency details. Check your connection and try again.")
                    } actions: {
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ProgressView("Loading ER card…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.ground)
            .navigationTitle("ER card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if loading {
                        ProgressView()
                    } else {
                        Button { Task { await refresh() } } label: {
                            Label("Refresh ER card", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
            .task(id: session.screenID) { await refresh() }
        }
    }

    private func refresh() async {
        guard !loading, let token = session.token, !session.locked else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let profile = try await ERProfile.load(token: token)
            guard !Task.isCancelled, session.token == token, !session.locked else { return }
            cache.profile = profile
        } catch {
            guard !Task.isCancelled, session.token == token else { return }
            if error as? KareyAPIError == .unauthorized {
                cache.profile = nil
                session.forget()
            } else {
                failed = true
            }
        }
    }

    private func card(_ profile: ERProfile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if failed {
                    Label("Saved copy. Couldn’t check for changes.", systemImage: "icloud.slash")
                        .foregroundStyle(Theme.alert).font(.subheadline.bold())
                }
                identity(profile)
                directives(profile)
                if !profile.contacts.isEmpty {
                    panel("Emergency contacts", icon: "phone.fill") {
                        ForEach(profile.contacts.indices, id: \.self) { index in
                            if index != 0 { Divider() }
                            contact(profile.contacts[index])
                        }
                    }
                }
                panel("Insurance", icon: "shield.fill") {
                    contact(profile.insurance)
                }
                medications(profile.petID)
                if !profile.vaccines.isEmpty {
                    panel("Vaccination and prevention", icon: "syringe.fill") {
                        ForEach(profile.vaccines, id: \.name) { vaccine in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(vaccine.name).bold()
                                if let day = vaccine.given { Text("Recorded \(day)") }
                                if let day = vaccine.due { Text("Next due \(day)") }
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }
            .padding(16)
            .foregroundStyle(Theme.ink)
            .textSelection(.enabled)
        }
        .refreshable { await refresh() }
    }

    private func identity(_ p: ERProfile) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                if let photo = p.photoURL {
                    AsyncImage(url: photo) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "pawprint.fill").foregroundStyle(Theme.blue)
                    }
                    .frame(width: 64, height: 64).background(Theme.card)
                    .clipShape(Circle()).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.system(.title, design: .rounded, weight: .bold))
                    if let nickname = p.nickname { Text(nickname).font(.headline) }
                    if !p.description.isEmpty { Text(p.description).font(.subheadline) }
                }
            }
            Text("Updated \(p.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(Theme.sub)
            if let date = p.birthDate { Text("Born \(date)") }
            if let weight = p.weight { Text(weight).fontWeight(.semibold) }
            if let score = p.conditionScore { Text("Body condition score · \(score)") }
            if let chip = p.chip { Text("Microchip · \(chip)") }
            if let rabies = p.rabies { Text("Rabies tag · \(rabies)") }
            contact(p.owner)
        }
        .font(.subheadline)
    }

    private func directives(_ p: ERProfile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Label("Allergies", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(Theme.alert)
                Text(p.allergies ?? "Not recorded")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.alertGround, in: RoundedRectangle(cornerRadius: 16))
            panel("Emergency directives", icon: "heart.text.square.fill") {
                detail("Immediate stabilization", p.stabilization)
                Divider()
                detail("CPR", p.cpr)
                if let exception = p.exception {
                    detail("CPR exception", exception).foregroundStyle(Theme.alert)
                }
                if let limit = p.limit { detail("Stabilization and CPR limit", limit) }
            }
        }
    }

    @ViewBuilder
    private func medications(_ petID: String) -> some View {
        panel("Tracked medications", icon: "pills.fill") {
            if let snapshot = doses.journal?.cached, snapshot.pet.id == petID {
                let active = snapshot.medications.filter { !$0.isPaused }
                if doses.stale {
                    Label("Saved schedule from \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))",
                          systemImage: "icloud.slash").foregroundStyle(Theme.alert)
                }
                if active.isEmpty { Text("No active medications in the tracker.") }
                ForEach(active) { med in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(med.name).font(.body.bold())
                        if !med.productDetails.isEmpty { Text(med.productDetails) }
                        if let last = med.lastDose {
                            let recorded = snapshot.doses.first { $0.medicationID == med.id && $0.givenAt == last }
                            Text("Last logged \(last.formatted(date: .abbreviated, time: .shortened)) · \(AdministrationLabel.actual(recorded?.details))")
                                .foregroundStyle(Theme.sub)
                        }
                        if doses.pending[med.id] != nil {
                            Text("An entry is unconfirmed. Check Upcoming.").foregroundStyle(Theme.alert)
                        }
                    }
                    .font(.subheadline)
                }
            } else {
                Text("Medication list unavailable. Check Upcoming.")
            }
        }
    }

    private func contact(_ person: ERProfile.Contact) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let role = person.role { Text(role).font(.subheadline.bold()).foregroundStyle(Theme.sub) }
            if let name = person.name { Text(name).font(.body.weight(.semibold)) }
            if let note = person.note { Text(note).font(.subheadline) }
            if let phone = person.phone {
                if let url = person.callURL {
                    Link(destination: url) {
                        Label(phone, systemImage: "phone.fill")
                            .font(.body.bold()).foregroundStyle(Theme.blue)
                            .frame(minHeight: 44)
                    }
                } else { Text(phone) }
            }
            if person.name == nil && person.note == nil && person.phone == nil { Text("Not recorded") }
        }
    }

    private func detail(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold()).foregroundStyle(Theme.sub)
            Text(value ?? "Not recorded")
        }
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label(title, systemImage: icon).font(.headline)
                content()
            }
        }
    }
}
