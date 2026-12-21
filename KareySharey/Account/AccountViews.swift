import SwiftUI

/// Shown when the app is opened while signed in: Face ID, then straight in.
struct LockView: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "pawprint.fill")
                .font(.system(size: 52))
                .foregroundStyle(Theme.blue)
            Text(session.petName.map { "\($0)'s KareySharey" } ?? "KareySharey")
                .font(.title2.weight(.heavy))
                .foregroundStyle(Theme.ink)
            PrimaryButton(title: "Unlock") {
                Task { await session.unlock() }
            }
            .frame(maxWidth: 240)
            Button("Sign out") {
                Task { await session.signOut() }
            }
            .font(.footnote.weight(.bold))
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground.ignoresSafeArea())
        .task { await session.unlock() }
    }
}

/// The account sheet behind the person icon: which pet is open, switching pets, signing out.
struct AccountSheet: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            FieldLabel(session.pets.count > 1 ? "Your pets" : "Signed in for")
                            if session.pets.isEmpty {
                                Text(session.petName ?? "Your pet")
                                    .font(.headline)
                                    .foregroundStyle(Theme.ink)
                            } else {
                                PetPills(pets: session.pets, pick: Binding(
                                    get: { session.slug },
                                    set: { new in
                                        guard let new, new != session.slug,
                                              let pet = session.pets.first(where: { $0.slug == new }) else { return }
                                        switchTo(pet)
                                    }
                                ))
                                .disabled(busy)
                            }
                            NavigationLink {
                                AddPetView()
                            } label: {
                                Label("Add pet", systemImage: "plus.circle")
                                    .font(.subheadline.bold())
                                    .frame(minHeight: 44)
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("account.addPet")
                        }
                    }
                    Text(ReleaseInfo.description)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.sub)
                        .textSelection(.enabled)
                        .accessibilityIdentifier(ReleaseInfo.marker)
                    if let error {
                        Text(error)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.alert)
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Appearance", systemImage: "circle.lefthalf.filled")
                                .font(.subheadline.bold()).foregroundStyle(Theme.ink)
                                .accessibilityHidden(true)
                            Picker("Appearance", selection: $appearance) {
                                ForEach(AppAppearance.allCases, id: \.self) { choice in
                                    Text(choice.rawValue.capitalized).tag(choice)
                                }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("account.appearance")
                        }
                    }
                    NavigationLink {
                        SecurityView(closeSheet: { dismiss() })
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sign-in & security")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Theme.ink)
                                Text("Devices, password, Sign in with Apple, delete")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.sub)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
                    }
                    .disabled(busy)
                    Button {
                        busy = true
                        Task {
                            await session.signOut()
                            dismiss()
                        }
                    } label: {
                        Text("Sign out")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.alert)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
                    }
                    .disabled(busy)
                }
                .padding(16)
            }
            .background(Theme.ground)
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task { await session.refreshPets() }
        }
        .preferredColorScheme(appearance.scheme)
    }

    private func switchTo(_ pet: PetRef) {
        busy = true
        error = nil
        Task {
            do {
                try await session.switchTo(pet)
            } catch let e as APIError {
                error = e.message
            } catch {
                self.error = "Couldn't switch pets. Please try again."
            }
            busy = false
        }
    }
}
