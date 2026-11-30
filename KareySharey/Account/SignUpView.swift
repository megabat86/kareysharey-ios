import SwiftUI

/// What Sign in with Apple hands over when the Apple ID isn't on an account yet.
struct AppleSeed {
    let ticket: String
    let email: String
    let name: String
}

/// The signup form as its own sheet (the "New here?" link, and Apple IDs that aren't on an account yet).
struct SignUpView: View {
    let apple: AppleSeed?
    let onExistingAccount: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                SignUpForm(apple: apple, fixedEmail: nil, onExistingAccount: onExistingAccount) { dismiss() }
                    .padding(16)
            }
            .background(Theme.ground)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Start KareySharey")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// Start KareySharey for a pet: the same form as the website. The address and the pet's inbox are suggested
/// from the name and birthday and checked as they're typed. On the sign-in screen it appears under an email
/// that has no account (`fixedEmail`, the email typed there); in its own sheet it asks for the email, and one
/// that already has an account goes back to sign-in instead.
struct SignUpForm: View {
    let apple: AppleSeed?
    let fixedEmail: String?
    let onExistingAccount: (String) -> Void
    let onDone: () -> Void

    @EnvironmentObject private var session: Session

    @State private var name = ""
    @State private var species = "Dog"
    @State private var breed = ""
    @State private var sex = ""
    @State private var dob = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var ownerName: String
    @State private var ownerEmail: String
    @State private var password = ""
    @State private var password2 = ""
    @State private var slug = ""
    @State private var slugTouched = false
    @State private var slugFree: Bool?
    @State private var alias = ""
    @State private var aliasTouched = false
    @State private var aliasFree: Bool?
    @State private var emailTaken = false
    @State private var busy = false
    @State private var error: String?

    private static let sexes = ["", "Female (spayed)", "Female (intact)", "Male (neutered)", "Male (intact)"]

    init(apple: AppleSeed?, fixedEmail: String?, onExistingAccount: @escaping (String) -> Void, onDone: @escaping () -> Void) {
        self.apple = apple
        self.fixedEmail = fixedEmail
        self.onExistingAccount = onExistingAccount
        self.onDone = onDone
        _ownerName = State(initialValue: apple?.name ?? "")
        _ownerEmail = State(initialValue: apple?.email ?? "")
    }

    private var cleanEmail: String { (fixedEmail ?? ownerEmail).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var emailOK: Bool {
        let parts = cleanEmail.split(separator: "@")
        return parts.count == 2 && parts[1].contains(".") && !cleanEmail.contains(" ")
    }
    private var passwordOK: Bool { password.count >= 6 && password == password2 }
    private var ready: Bool {
        !busy && !emailTaken && !name.trimmingCharacters(in: .whitespaces).isEmpty && emailOK && passwordOK
            && slug.count >= 3 && slugFree != false && alias.count >= 3 && aliasFree != false
    }

    var body: some View {
                VStack(alignment: .leading, spacing: 12) {
                    if apple != nil {
                        Card {
                            Text("You're starting with Sign in with Apple. Choose a password too, so you can always get in, even without Apple.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                    }

                    labeled("Pet's name") {
                        TextField("", text: $name).textInputAutocapitalization(.words).fieldStyle()
                    }
                    HStack(spacing: 10) {
                        labeled("Species") {
                            Picker("Species", selection: $species) {
                                ForEach(["Dog", "Cat", "Other"], id: \.self) { Text($0).tag($0) }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fieldStyle()
                        }
                        labeled("Sex") {
                            Picker("Sex", selection: $sex) {
                                ForEach(SignUpForm.sexes, id: \.self) { Text($0.isEmpty ? "Not set" : $0).tag($0) }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fieldStyle()
                        }
                    }
                    labeled("Breed") {
                        TextField("", text: $breed).textInputAutocapitalization(.words).fieldStyle()
                    }
                    labeled("Birthday") {
                        DatePicker("Birthday", selection: $dob, in: ...Date(), displayedComponents: .date)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    labeled("Your name") {
                        TextField("", text: $ownerName).textContentType(.name).textInputAutocapitalization(.words).fieldStyle()
                    }
                    if fixedEmail == nil {
                        labeled("Your email") {
                            TextField("you@example.com", text: $ownerEmail)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .fieldStyle()
                        }
                    }
                    if emailTaken {
                        hint(fixedEmail == nil ? "An account already exists for this email. Taking you to sign in…"
                             : "An account already exists for \(cleanEmail). Tap Continue above to sign in.", color: Theme.alert)
                    } else if fixedEmail != nil {
                        hint("You'll sign in with \(cleanEmail). No mailing lists, no marketing, ever.", color: Theme.sub)
                    } else {
                        hint("You'll sign in with this email. No mailing lists, no marketing, ever.", color: Theme.sub)
                    }

                    labeled("Password (6 or more characters)") {
                        SecureField("", text: $password).textContentType(.newPassword).fieldStyle()
                    }
                    labeled("Password again") {
                        SecureField("", text: $password2).textContentType(.newPassword).fieldStyle()
                    }
                    if !password2.isEmpty && password != password2 {
                        hint("The two passwords don't match.", color: Theme.alert)
                    }

                    labeled("\(name.isEmpty ? "Your pet" : name)'s address") {
                        HStack(spacing: 4) {
                            Text("kareysharey.com/").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
                            TextField("", text: Binding(get: { slug }, set: { slugTouched = true; slug = SignUpForm.clean($0) }))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .fieldStyle()
                        }
                    }
                    availability(slugFree, shown: slug.count >= 3, yes: "kareysharey.com/\(slug) is available", no: "That address is already taken. Try another.")

                    labeled("A private inbox: email records there and they import by themselves") {
                        HStack(spacing: 4) {
                            TextField("", text: Binding(get: { alias }, set: { aliasTouched = true; alias = SignUpForm.clean($0) }))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .fieldStyle()
                            Text("@kshare.net").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
                        }
                    }
                    availability(aliasFree, shown: alias.count >= 3, yes: "\(alias)@kshare.net is available", no: "That inbox is already taken. Try another.")

                    if let error {
                        Text(error)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.alert)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.alertGround)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    PrimaryButton(title: busy ? "Creating…" : "Create my pet's KareySharey", disabled: !ready) {
                        create()
                    }
                }
                .onChange(of: name) { _, _ in suggest() }
                .onChange(of: dob) { _, _ in suggest() }
                .task(id: slug) { await checkSlug() }
                .task(id: alias) { await checkAlias() }
                .task(id: cleanEmail) { await checkEmail() }
    }

    // MARK: Pieces

    private func labeled<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            FieldLabel(label)
            content()
        }
    }

    private func hint(_ text: String, color: Color) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(color)
    }

    @ViewBuilder private func availability(_ free: Bool?, shown: Bool, yes: String, no: String) -> some View {
        if shown, let free {
            hint(free ? "✓ \(yes)" : "✕ \(no)", color: free ? Theme.blue : Theme.alert)
        }
    }

    // MARK: Suggestions and checks

    private static func clean(_ text: String) -> String {
        String(text.lowercased().filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }.prefix(40))
    }

    private static func stamp(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: date)
    }

    /// The website's defaults: karen051319 for the address, karen0519 for the inbox.
    private func suggest() {
        let base = String(name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        guard !base.isEmpty else { return }
        if !slugTouched { slug = SignUpForm.clean(base + SignUpForm.stamp(dob, "MMddyy")) }
        if !aliasTouched { alias = SignUpForm.clean(base + SignUpForm.stamp(dob, "MMyy")) }
    }

    private func pause(_ ms: UInt64) async -> Bool {
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
        return !Task.isCancelled
    }

    private func checkSlug() async {
        slugFree = nil
        guard slug.count >= 3, await pause(400) else { return }
        if let reply = try? await API.slugCheck(slug), !Task.isCancelled { slugFree = reply.available }
    }

    private func checkAlias() async {
        aliasFree = nil
        guard alias.count >= 3, await pause(400) else { return }
        if let reply = try? await API.aliasCheck(alias), !Task.isCancelled { aliasFree = reply.available }
    }

    private func checkEmail() async {
        emailTaken = false
        guard emailOK, await pause(600) else { return }
        guard let reply = try? await API.lookup(email: cleanEmail), !Task.isCancelled, !reply.pets.isEmpty else { return }
        emailTaken = true
        guard fixedEmail == nil, await pause(900) else { return }   // on the sign-in screen, Continue does the switch
        onExistingAccount(cleanEmail)
    }

    // MARK: Create

    private func create() {
        guard ready else { return }
        busy = true
        error = nil
        let petName = name.trimmingCharacters(in: .whitespaces)
        var body: [String: Any] = [
            "name": petName,
            "species": species,
            "breed": breed.trimmingCharacters(in: .whitespaces),
            "sex": sex,
            "dob": SignUpForm.stamp(dob, "yyyy-MM-dd"),
            "ownerName": ownerName.trimmingCharacters(in: .whitespaces),
            "ownerEmail": cleanEmail,
            "password": password,
            "slug": slug,
            "emailAlias": alias
        ]
        if let apple { body["appleTicket"] = apple.ticket }
        Task {
            do {
                let made = try await API.signup(body)
                if let token = made.token {
                    session.adopt(token: token, slug: made.slug, petName: petName)
                } else {
                    let signIn = try await API.login(pet: made.slug, password: password, appleTicket: nil)
                    session.adopt(token: signIn.token, slug: signIn.slug ?? made.slug, petName: petName)
                }
                onDone()
            } catch let e as APIError {
                error = e.message
            } catch {
                self.error = "Something went wrong. Please try again."
            }
            busy = false
        }
    }
}
