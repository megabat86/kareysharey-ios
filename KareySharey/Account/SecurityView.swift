import AuthenticationServices
import SwiftUI

/// Account › Sign-in & security, the same as the website: where you're signed in, the password,
/// Sign in with Apple, and deleting a pet or the whole account.
struct SecurityView: View {
    @EnvironmentObject private var session: Session
    let closeSheet: () -> Void

    @State private var data: SecurityReply?
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @State private var current = ""
    @State private var next1 = ""
    @State private var next2 = ""
    @State private var confirmUnlink = false
    @State private var deleting: DeleteAsk?
    @State private var typed = ""
    @State private var reauth: ReauthAsk?

    private var token: String { session.token ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let data {
                    devicesCard(data)
                    passwordCard(data)
                    appleCard(data)
                    deleteCard(data)
                } else if error == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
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
        }
        .background(Theme.ground)
        .navigationTitle("Sign-in & security")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Unlink Sign in with Apple?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) {
                run("Apple is unlinked, and its access was withdrawn with Apple.") {
                    _ = try await API.appleUnlink(token: token)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $reauth) { ask in
            ReauthSheet(hasPassword: data?.hasPassword ?? true, appleLinked: data?.apple.linked ?? false, why: ask.why) {
                switch ask.then {
                case .delete: deleteNow()
                case .password: savePassword()
                }
            }
            .environmentObject(session)
        }
    }

    // MARK: Signed in on

    @ViewBuilder
    private func devicesCard(_ data: SecurityReply) -> some View {
        let others = data.sessions.filter { !$0.current }.count
        Card {
            VStack(alignment: .leading, spacing: 10) {
                FieldLabel("Signed in on")
                ForEach(data.sessions) { device in
                    deviceRow(device)
                }
                if others > 0 {
                    QuietButton(title: "Sign out everywhere else (\(others))", disabled: busy) {
                        run("Every other device is signed out.") {
                            _ = try await API.signOutOthers(token: token)
                        }
                    }
                }
            }
        }
    }

    private func deviceRow(_ device: SecurityReply.Device) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(device.device ?? "A device")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(Theme.ink)
                    if device.current {
                        Text("This iPhone")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(Theme.blue)
                    }
                }
                Text(deviceLine(device))
                    .font(.footnote)
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Sign out") {
                if device.current {
                    busy = true
                    Task { await session.signOut() }
                } else {
                    run("Signed out \(device.device ?? "that device").") {
                        _ = try await API.revokeSession(id: device.id, token: token)
                    }
                }
            }
            .font(.footnote.weight(.bold))
            .disabled(busy)
        }
        .padding(.top, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private func deviceLine(_ device: SecurityReply.Device) -> String {
        let methods = ["password": "password", "sms": "text code", "apple": "Sign in with Apple", "switch": "pet switch", "reset": "password reset"]
        var parts = [device.pet]
        if let method = device.method { parts.append(methods[method] ?? method) }
        if let ms = device.signedInAt { parts.append("signed in \(when(ms))") }
        if let ms = device.lastUsedAt { parts.append("last used \(when(ms))") }
        return parts.joined(separator: " · ")
    }

    private func when(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: Password

    private var passwordReady: Bool {
        next1.count >= 6 && next1 == next2 && (data?.hasPassword != true || current.count >= 6)
    }

    @ViewBuilder
    private func passwordCard(_ data: SecurityReply) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel(data.hasPassword ? "Change password" : "Set a password")
                Text("One password covers every pet on this account. Changing it signs out your other devices.")
                    .font(.footnote)
                    .foregroundStyle(Theme.sub)
                if data.hasPassword {
                    SecureField("Current password", text: $current)
                        .textContentType(.password)
                        .fieldStyle()
                }
                SecureField("New password (6+ characters)", text: $next1)
                    .textContentType(.newPassword)
                    .fieldStyle()
                SecureField("New password again", text: $next2)
                    .textContentType(.newPassword)
                    .fieldStyle()
                if !next2.isEmpty && next1 != next2 {
                    Text("The two new passwords don't match.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.alert)
                }
                PrimaryButton(title: "Save password", disabled: busy || !passwordReady) {
                    savePassword()
                }
            }
        }
    }

    private func savePassword() {
        let old = current
        let new = next1
        run("Password saved. Your other devices are signed out.", reauthFor: .password) {
            _ = try await API.changePassword(current: old, next: new, token: token)
            current = ""
            next1 = ""
            next2 = ""
        }
    }

    // MARK: Apple

    @ViewBuilder
    private func appleCard(_ data: SecurityReply) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("Sign in with Apple")
                if data.apple.linked {
                    HStack(spacing: 10) {
                        Text(appleLine(data.apple))
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Unlink") { confirmUnlink = true }
                            .font(.footnote.weight(.bold))
                            .disabled(busy)
                    }
                } else {
                    Text("Link your Apple ID and Apple is all you need to sign in.")
                        .font(.footnote)
                        .foregroundStyle(Theme.sub)
                    AppleAuthButton(label: .continue, disabled: busy) { idToken, code, _, _ in
                        run("Sign in with Apple is linked.") {
                            _ = try await API.appleLink(idToken: idToken, code: code, token: token)
                        }
                    }
                }
            }
        }
    }

    private func appleLine(_ apple: SecurityReply.Apple) -> String {
        if apple.hidden == true { return "Linked (Hide My Email)" }
        if let email = apple.email, !email.isEmpty { return "Linked as \(email)" }
        return "Linked"
    }

    // MARK: Delete

    @ViewBuilder
    private func deleteCard(_ data: SecurityReply) -> some View {
        let mine = data.pets.first(where: { $0.current })
        let several = data.pets.count > 1
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Delete")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.alert)
                Text("Deleting is immediate and permanent: every record, file, link and sign-in goes. You'll get an email receipt.")
                    .font(.footnote)
                    .foregroundStyle(Theme.sub)
                if let deleting {
                    confirmDelete(deleting, data)
                } else {
                    if let mine, mine.locked {
                        Text("\(mine.name)'s file is locked against deletion.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.sub)
                    } else if let mine {
                        QuietButton(title: several ? "Delete \(mine.name)'s KareySharey" : "Delete my account", tint: Theme.alert, disabled: busy) {
                            typed = ""
                            deleting = DeleteAsk(scope: several ? "pet" : "account", name: mine.name)
                        }
                    }
                    if several && !data.pets.contains(where: { $0.locked }) {
                        QuietButton(title: "Delete my whole account (\(data.pets.count) pets)", tint: Theme.alert, disabled: busy) {
                            typed = ""
                            deleting = DeleteAsk(scope: "account", name: "delete my account")
                        }
                    }
                }
            }
        }
    }

    private func confirmDelete(_ ask: DeleteAsk, _ data: SecurityReply) -> some View {
        let names = data.pets.map(\.name).joined(separator: ", ")
        let what = ask.scope == "account"
            ? "This deletes your whole account\(data.pets.count > 1 ? ": \(names)" : "")."
            : "This deletes \(ask.name)'s KareySharey."
        let matches = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == ask.name.lowercased()
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(what) It can't be undone.")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.alert)
                .fixedSize(horizontal: false, vertical: true)
            Text("Type \(ask.name) to confirm:")
                .font(.subheadline)
                .foregroundStyle(Theme.alert)
            TextField("", text: $typed)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .fieldStyle()
            HStack(spacing: 8) {
                Button {
                    deleteNow()
                } label: {
                    Text(busy ? "Deleting…" : "Delete permanently")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Theme.destructiveFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(busy || !matches)
                .opacity(busy || !matches ? 0.5 : 1)
                QuietButton(title: "Cancel", disabled: busy) {
                    deleting = nil
                }
            }
        }
        .padding(12)
        .background(Theme.alertGround)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func deleteNow() {
        guard let ask = deleting, let data else { return }
        let nextName: (String) -> String? = { slug in data.pets.first(where: { $0.slug == slug })?.name }
        let original = token
        run(nil, reauthFor: .delete, reload: false) {
            guard session.token == original else { return }
            let reply = try await API.delete(scope: ask.scope, token: original)
            guard session.token == original else { return }
            if ask.scope == "pet", let next = reply.next {
                session.afterDeletion(token: next.token, slug: next.slug, petName: nextName(next.slug))
                closeSheet()
            } else {
                session.afterDeletionWithoutSession(wholeAccount: ask.scope == "account")
            }
        }
    }

    // MARK: Plumbing

    private func load() async {
        guard session.token != nil else { return }
        do {
            data = try await API.security(token: token)
        } catch let e as APIError {
            if e.code == "signed_out" { await session.refreshPets() } else { error = e.message }
        } catch {
            self.error = "Couldn't load this. Please try again."
        }
    }

    /// Runs one change, then reloads the screen. When the server wants a sign-in from the last 15 minutes,
    /// the sign-in-again sheet opens and the change carries on from there.
    private func run(_ done: String?, reauthFor: ReauthAsk.Then? = nil, reload: Bool = true, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        notice = nil
        Task {
            do {
                try await work()
                if let done { notice = done }
                if reload { await load() }
            } catch let e as APIError {
                if e.code == "signed_out" {
                    await session.refreshPets()
                } else if e.code == "reauth", let reauthFor {
                    reauth = ReauthAsk(then: reauthFor)
                } else {
                    error = e.message
                }
            } catch {
                self.error = "Something went wrong. Please try again."
            }
            busy = false
        }
    }
}

private struct DeleteAsk: Equatable {
    let scope: String      // "pet" or "account"
    let name: String       // what has to be typed to confirm
}

private struct ReauthAsk: Identifiable {
    enum Then { case delete, password }
    let then: Then
    var id: Int { then == .delete ? 0 : 1 }
    var why: String {
        then == .delete
            ? "Deleting needs a sign-in from the last 15 minutes. Sign in again and the deletion goes ahead."
            : "Setting a password needs a sign-in from the last 15 minutes. Sign in again and your password is saved."
    }
}

/// A white outlined button for the quieter actions.
struct QuietButton: View {
    let title: String
    var tint: Color = Theme.blue
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// Apple's button with a single-use nonce from the Worker always waiting (they last 10 minutes).
@MainActor
struct AppleAuthButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: SignInWithAppleButton.Label
    var disabled = false
    let onToken: (_ idToken: String, _ code: String?, _ firstName: String?, _ lastName: String?) -> Void

    @State private var nonce: String?

    var body: some View {
        SignInWithAppleButton(label) { request in
            request.requestedScopes = [.fullName, .email]
            request.nonce = nonce
        } onCompletion: { result in
            nonce = nil
            Task { await fetch() }
            guard case .success(let authorization) = result,
                  let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8) else {
                return   // closed Apple's sheet
            }
            let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            onToken(idToken, code, credential.fullName?.givenName, credential.fullName?.familyName)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .disabled(nonce == nil || disabled)
        .opacity(nonce == nil ? 0.5 : 1)
        .task { await keepFresh() }
    }

    private func fetch() async {
        if let reply = try? await API.appleStart() { nonce = reply.nonce }
    }

    private func keepFresh() async {
        while !Task.isCancelled {
            await fetch()
            let seconds: UInt64 = nonce == nil ? 5 : 8 * 60
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
        }
    }
}

/// Sign in again, without leaving the account: the password, a text code, or Apple.
/// The fresh sign-in replaces this phone's old one.
struct ReauthSheet: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    let hasPassword: Bool
    let appleLinked: Bool
    let why: String
    let onDone: () -> Void

    @State private var password = ""
    @State private var codeSentTo: String?
    @State private var codeRound = 0
    @State private var busy = false
    @State private var error: String?

    private var pet: String { session.slug ?? "" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(why)
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    if appleLinked {
                        AppleAuthButton(label: .continue, disabled: busy) { idToken, code, _, _ in
                            withApple(idToken, code)
                        }
                    }
                    if hasPassword {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel("Password")
                            HStack(spacing: 8) {
                                SecureField("", text: $password)
                                    .textContentType(.password)
                                    .submitLabel(.go)
                                    .onSubmit { withPassword() }
                                    .fieldStyle()
                                PrimaryButton(title: "Sign in", disabled: password.count < 6 || busy, compact: true) {
                                    withPassword()
                                }
                            }
                        }
                    }
                    if let codeSentTo {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel("Code from the text to the number \(codeSentTo)")
                            CodeBoxes(disabled: busy) { code in
                                withCode(code)
                            }
                            .id(codeRound)
                            Button("Send a new code") { sendCode() }
                                .font(.footnote.weight(.bold))
                                .disabled(busy)
                        }
                    } else {
                        QuietButton(title: hasPassword ? "Or text me a code instead" : "Text me a code", disabled: busy) {
                            sendCode()
                        }
                    }
                    if let error {
                        Text(error)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.alert)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
            .background(Theme.ground)
            .navigationTitle("Sign in again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            do {
                try await work()
            } catch let e as APIError {
                if let ms = e.lockedUntil {
                    let time = Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
                    codeSentTo = nil
                    error = "Too many wrong codes, so text codes are paused until \(time). Your password still works."
                } else {
                    error = e.message
                }
            } catch {
                self.error = "Something went wrong. Please try again."
            }
            busy = false
        }
    }

    private func finish(_ token: String) async {
        await session.renew(token: token, slug: pet)
        guard session.token == token, !session.locked else { return }
        dismiss()
        onDone()
    }

    private func withPassword() {
        let slug = pet
        let entered = password
        run {
            let reply = try await API.login(pet: slug, password: entered, appleTicket: nil)
            await finish(reply.token)
        }
    }

    private func sendCode() {
        let slug = pet
        run {
            let reply = try await API.sendCode(pet: slug)
            codeSentTo = reply.sentTo
            codeRound += 1
        }
    }

    private func withCode(_ code: String) {
        let slug = pet
        run {
            do {
                let reply = try await API.checkCode(pet: slug, code: code, appleTicket: nil)
                await finish(reply.token)
            } catch {
                codeRound += 1
                throw error
            }
        }
    }

    /// Apple signs in to the most recent pet; when that's a different one, switch to the pet that's open.
    private func withApple(_ idToken: String, _ code: String?) {
        let slug = pet
        run {
            let reply = try await API.apple(idToken: idToken, code: code, firstName: nil, lastName: nil)
            guard reply.status == "ok", let token = reply.token, let pets = reply.pets, pets.contains(where: { $0.slug == slug }) else {
                throw APIError(message: "That Apple ID isn't linked to this account.", code: nil, lockedUntil: nil, status: 0)
            }
            if reply.slug == slug {
                await finish(token)
            } else {
                let mine = try await API.switchPet(slug: slug, token: token)
                _ = try? await API.signOut(token: token)
                await finish(mine.token)
            }
        }
    }
}
