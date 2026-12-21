import SwiftUI

struct AddPetView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var pet = FamilyPetDraft()
    @State private var busy = false
    @State private var verifying = false
    @State private var error: String?

    var body: some View {
        Form {
            Group {
                Section("Pet details") {
                    TextField("Pet’s name", text: $pet.name).textInputAutocapitalization(.words)
                    Picker("Species", selection: $pet.species) {
                        ForEach(["Dog", "Cat", "Other"], id: \.self) { Text($0) }
                    }
                    TextField("Breed (optional)", text: $pet.breed).textInputAutocapitalization(.words)
                    Picker("Sex", selection: $pet.sex) {
                        Text("Not set").tag("")
                        ForEach(["Female (spayed)", "Female (intact)", "Male (neutered)", "Male (intact)"],
                                id: \.self) { Text($0) }
                    }
                    if let date = Binding($pet.birthday) {
                        DatePicker("Birthday", selection: date, in: ...Date(), displayedComponents: .date)
                    } else {
                        Button("Set birthday") { pet.birthday = Date() }
                    }
                }
                Section("Addresses") {
                    HStack {
                        Text("kareysharey.com/").foregroundStyle(Theme.sub)
                        TextField("Pet address", text: $pet.slug)
                    }
                    HStack {
                        TextField("Private inbox", text: $pet.alias)
                        Text("@kshare.net").foregroundStyle(Theme.sub)
                    }
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                Section("Your account") {
                    Text("This pet uses your existing sign-in. Your account email links your pets, receives copies of every document sent to this inbox and lets you reset your password.")
                    Text("No mailing lists, no marketing, ever. You can turn off weight PIN notices. Toxin reports and replies are sent on request.")
                    Toggle("I agree to link this pet and receive these emails", isOn: $pet.agreed)
                }
                .font(.subheadline)
            }
            .disabled(busy || verifying)
            Section {
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(Theme.alert)
                } else if verifying {
                    Text("We couldn’t confirm this pet in your account. Refresh to check again before trying to add the pet a second time.")
                }
                PrimaryButton(title: busy ? "Checking…" : (verifying ? "Refresh pets" : "Add pet"),
                              disabled: busy || !pet.agreed || pet.birthday == nil, action: submit)
            }
        }
        .navigationTitle("Add pet")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
    }

    private func submit() {
        guard !busy else { return }
        busy = true
        error = nil
        let screen = session.screenID
        Task { @MainActor in
            defer { busy = false }
            do {
                let found = try await session.addPet(pet, screen: screen, verifyOnly: verifying)
                guard session.screenID == screen else { return }
                if found { dismiss() } else { verifying = true }
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
