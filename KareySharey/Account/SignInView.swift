import AuthenticationServices
import SwiftUI

/// Sign-in, the same as the website: Sign in with Apple at the top, then email. The owner's pets slide
/// down as pills, then the password or a text code to the phone on file.
struct SignInView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var session: Session

    @State private var email = ""
    @State private var look: LookupReply?
    @State private var pick: String?
    @State private var password = ""
    @State private var codeSentTo: String?
    @State private var codeRound = 0                 // a new number clears the six boxes
    @State private var codeLockedUntil: Date?
    @State private var appleNonce: String?
    @State private var apple: AppleReply?            // Apple's answer when there's a choice to make
    @State private var applePick: String?
    @State private var busy: String?
    @State private var error: String?
    @State private var notice: String?
    @State private var showSignUp = false

    private var appleTicket: String? { apple?.status == "unlinked" ? apple?.appleTicket : nil }
    private var appleSeed: AppleSeed? {
        guard let apple, apple.status == "unlinked", let ticket = apple.appleTicket else { return nil }
        return AppleSeed(ticket: ticket, email: apple.privateEmail == true ? "" : (apple.appleEmail ?? ""), name: apple.name ?? "")
    }
    private var codesPaused: Bool { (codeLockedUntil ?? .distantPast) > Date() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("KareySharey")
                        .font(.largeTitle.weight(.heavy))
                        .foregroundStyle(Theme.ink)
                    Text("Medical records for your pet")
                        .foregroundStyle(Theme.sub)
                }
                .padding(.top, 24)

                if apple?.status != "unlinked" {
                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.fullName, .email]
                        request.nonce = appleNonce
                    } onCompletion: { result in
                        handleApple(result)
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(appleNonce == nil || busy != nil)
                    .opacity(appleNonce == nil ? 0.5 : 1)
                }

                if let apple, apple.status == "ok", let pets = apple.pets {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Signed in with Apple. Which pet?")
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                            PetPills(pets: pets, pick: $applePick)
                            PrimaryButton(title: busy == "open" ? "Opening…" : "Open", disabled: busy != nil || applePick == nil) {
                                openApplePick()
                            }
                        }
                    }
                } else {
                    if apple?.status == "unlinked" {
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Your Apple ID isn't connected to KareySharey yet.")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Theme.ink)
                                Text("Sign in once below with your KareySharey email to connect it. After that, Apple is all you need.")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.sub)
                                Button("New here? Start KareySharey for your pet with Apple") { showSignUp = true }
                                    .font(.subheadline.weight(.bold))
                                    .padding(.top, 2)
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            Rectangle().fill(Theme.line).frame(height: 1)
                            Text("or").font(.footnote).foregroundStyle(Theme.sub)
                            Rectangle().fill(Theme.line).frame(height: 1)
                        }
                    }
                    emailSection
                }

                if apple == nil && look?.pets.isEmpty != true {
                    Button("New here? Start KareySharey for your pet") { showSignUp = true }
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }

                if let error {
                    Text(error)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.alert)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.alertGround)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if let notice {
                    Text(notice)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.highlight)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(16)
            .animation(.easeOut(duration: 0.22), value: look?.pets)
            .animation(.easeOut(duration: 0.22), value: pick)
            .animation(.easeOut(duration: 0.22), value: codeSentTo)
        }
        .background(Theme.ground.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .task { await keepNonceFresh() }
        .sheet(isPresented: $showSignUp) {
            SignUpView(apple: appleSeed) { existing in
                showSignUp = false
                email = existing
                lookup(existing)
                notice = "An account already exists for \(existing). Pick your pet and sign in."
            }
            .environmentObject(session)
        }
    }

    // MARK: Email, pets, password, text code

    @ViewBuilder private var emailSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Email")
            HStack(spacing: 8) {
                TextField("you@example.com", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit { lookup() }
                    .onChange(of: email) { _, _ in
                        // a signup form that's open stays while the email is fixed; Continue looks it up again
                        if look?.pets.isEmpty == false { look = nil; pick = nil; codeSentTo = nil }
                    }
                    .fieldStyle()
                PrimaryButton(title: busy == "lookup" ? "…" : "Continue", disabled: !email.contains("@") || busy != nil, compact: true) {
                    lookup()
                }
            }
        }

        if let look {
            if look.pets.isEmpty {
                Card {
                    Text("No KareySharey account uses that email. Check the spelling.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                SignUpForm(apple: appleSeed, fixedEmail: email, onExistingAccount: { _ in }, onDone: {})
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(look.pets.count > 1 ? "Which pet?" : "Your pet")
                    PetPills(pets: look.pets, pick: $pick)
                }
                .transition(.move(edge: .top).combined(with: .opacity))

                if let pick, let methods = look.methods {
                    VStack(alignment: .leading, spacing: 10) {
                        if methods.password {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    FieldLabel("Password")
                                    Spacer()
                                    Button("I forgot my password") { forgot(pick) }
                                        .font(.footnote.weight(.bold))
                                        .disabled(busy != nil)
                                }
                                HStack(spacing: 8) {
                                    SecureField("", text: $password)
                                        .textContentType(.password)
                                        .submitLabel(.go)
                                        .onSubmit { signInWithPassword(pick) }
                                        .fieldStyle()
                                    PrimaryButton(title: busy == "pw" ? "…" : "Sign in", disabled: password.count < 6 || busy != nil, compact: true) {
                                        signInWithPassword(pick)
                                    }
                                }
                            }
                        }
                        if let phone = methods.text, !codesPaused {
                            if let codeSentTo {
                                VStack(alignment: .leading, spacing: 6) {
                                    FieldLabel("Code from the text to the number \(codeSentTo)")
                                    CodeBoxes(disabled: busy == "check") { code in
                                        checkCode(pick, code)
                                    }
                                    .id(codeRound)
                                    Button("Send a new code") { sendCode(pick) }
                                        .font(.footnote.weight(.bold))
                                        .disabled(busy != nil)
                                }
                            } else {
                                Button {
                                    sendCode(pick)
                                } label: {
                                    Text(busy == "send" ? "Sending…" : "\(methods.password ? "Or text me a code instead" : "Text me a code") (number \(phone))")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(Theme.card)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
                                }
                                .disabled(busy != nil)
                            }
                        }
                        if !methods.password && methods.text == nil {
                            Text("This account signs in with Apple. Use the button at the top.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: Actions

    private func run(_ what: String, _ work: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = what
        error = nil
        notice = nil
        Task {
            do {
                try await work()
            } catch let e as APIError {
                error = e.message
            } catch {
                self.error = "Something went wrong. Please try again."
            }
            busy = nil
        }
    }

    private func petName(_ slug: String) -> String? {
        (look?.pets ?? apple?.pets ?? []).first(where: { $0.slug == slug })?.name
    }

    private func lookup(_ given: String? = nil) {
        let address = (given ?? email).trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.contains("@") else { return }
        run("lookup") {
            let reply = try await API.lookup(email: address)
            look = reply
            password = ""
            codeSentTo = nil
            pick = reply.pets.count == 1 ? reply.pets[0].slug : nil
        }
    }

    private func signInWithPassword(_ pet: String) {
        guard password.count >= 6 else { return }
        run("pw") {
            let reply = try await API.login(pet: pet, password: password, appleTicket: appleTicket)
            session.adopt(token: reply.token, slug: reply.slug ?? pet, petName: petName(pet))
        }
    }

    private func pauseCodes(_ e: APIError) -> APIError {
        guard let ms = e.lockedUntil else { return e }
        let until = Date(timeIntervalSince1970: ms / 1000)
        codeLockedUntil = until
        codeSentTo = nil
        let time = until.formatted(date: .omitted, time: .shortened)
        return APIError(message: "Too many wrong codes, so text codes are paused until \(time). You can still sign in with your password.", code: e.code, lockedUntil: ms, status: e.status)
    }

    private func sendCode(_ pet: String) {
        run("send") {
            do {
                let reply = try await API.sendCode(pet: pet)
                codeSentTo = reply.sentTo
                codeRound += 1
            } catch let e as APIError {
                throw pauseCodes(e)
            }
        }
    }

    private func checkCode(_ pet: String, _ code: String) {
        run("check") {
            do {
                let reply = try await API.checkCode(pet: pet, code: code, appleTicket: appleTicket)
                session.adopt(token: reply.token, slug: reply.slug ?? pet, petName: petName(pet))
            } catch let e as APIError {
                codeRound += 1
                throw pauseCodes(e)
            }
        }
    }

    private func forgot(_ pet: String) {
        run("forgot") {
            let reply = try await API.forgot(pet: pet)
            notice = "Reset link sent to \(reply.sentTo). It lasts 1 hour."
        }
    }

    // MARK: Apple

    /// The nonce is single use and lasts 10 minutes, so a fresh one is always waiting for the tap.
    private func keepNonceFresh() async {
        while !Task.isCancelled {
            if let reply = try? await API.appleStart() {
                appleNonce = reply.nonce
                try? await Task.sleep(nanoseconds: 8 * 60 * 1_000_000_000)
            } else {
                try? await Task.sleep(nanoseconds: 5 * 1_000_000_000)
            }
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        appleNonce = nil
        Task { if let reply = try? await API.appleStart() { appleNonce = reply.nonce } }
        guard case .success(let authorization) = result,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8) else {
            return   // closed Apple's sheet
        }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        let first = credential.fullName?.givenName
        let last = credential.fullName?.familyName
        run("apple") {
            let reply = try await API.apple(idToken: idToken, code: code, firstName: first, lastName: last)
            if reply.status == "ok", let token = reply.token, let slug = reply.slug {
                let pets = reply.pets ?? []
                if pets.count <= 1 {
                    session.adopt(token: token, slug: slug, petName: pets.first?.name)
                } else {
                    apple = reply
                    applePick = slug
                }
            } else {
                apple = reply
                if let known = reply.appleEmail, reply.privateEmail != true, email.isEmpty { email = known }
            }
        }
    }

    private func openApplePick() {
        guard let apple, let token = apple.token, let slug = apple.slug, let chosen = applePick else { return }
        run("open") {
            if chosen == slug {
                session.adopt(token: token, slug: slug, petName: petName(slug))
            } else {
                let reply = try await API.switchPet(slug: chosen, token: token)
                session.adopt(token: reply.token, slug: reply.slug ?? chosen, petName: petName(chosen))
            }
        }
    }
}

// MARK: Pieces

struct PetPills: View {
    let pets: [PetRef]
    @Binding var pick: String?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(pets) { pet in
                let on = pick == pet.slug
                Button {
                    pick = pet.slug
                } label: {
                    Text("🐾 \(pet.name)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .background(on ? Theme.highlight : Theme.card)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(on ? Theme.ink : Theme.line, lineWidth: on ? 1.5 : 1))
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var disabled = false
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(Theme.onYellow)
                .padding(.horizontal, 16)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: 46)
                .background(Theme.yellow)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.sub)
    }
}

extension View {
    func fieldStyle() -> some View {
        self
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}
