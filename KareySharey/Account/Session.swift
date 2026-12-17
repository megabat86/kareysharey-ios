import Foundation
import LocalAuthentication
import SwiftUI

/// Who is signed in. The token is kept in the Keychain; opening the app again asks for Face ID.
@MainActor
final class Session: ObservableObject {
    @Published private(set) var token: String?
    @Published private(set) var slug: String?
    @Published private(set) var petName: String?
    @Published private(set) var pets: [PetRef] = []
    @Published private(set) var locked = false

    private(set) var screenID = UUID()

    var signedIn: Bool { token != nil }

    init() {
        token = Keychain.get("token")
        slug = Keychain.get("slug")
        petName = UserDefaults.standard.string(forKey: "ks.petName")
        locked = token != nil
    }

    /// A fresh sign-in: keep it and open the app.
    func adopt(token: String, slug: String, petName: String?) {
        if let old = self.token, self.slug != slug {
            DoseReminders.shared.reset()
            JournalFile.endSession(old)
            self.petName = nil
        }
        if self.token != token { screenID = UUID() }
        self.token = token
        self.slug = slug
        if let petName { self.petName = petName }
        locked = false
        Keychain.set(token, for: "token")
        Keychain.set(slug, for: "slug")
        UserDefaults.standard.set(self.petName, forKey: "ks.petName")
        Task { await refreshPets() }
    }

    /// Face ID, Touch ID or the phone's passcode. A phone with none of them opens straight away.
    func unlock() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            locked = false
            await refreshPets()
            return
        }
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open KareySharey")) ?? false
        if ok {
            locked = false
            await refreshPets()
        }
    }

    /// Loads the account's pets. A sign-in that was ended elsewhere comes back as signed out here.
    func refreshPets() async {
        guard let token else { return }
        do {
            let reply = try await API.family(token: token)
            guard self.token == token else { return }
            pets = reply.pets
            if let mine = reply.pets.first(where: { $0.slug == slug }) {
                petName = mine.name
                UserDefaults.standard.set(mine.name, forKey: "ks.petName")
            }
        } catch let e as APIError where e.code == "signed_out" {
            if self.token == token { clear() }
        } catch {
            // offline or a hiccup: stay signed in
        }
    }

    func switchTo(_ pet: PetRef) async throws {
        guard let token else { return }
        let reply = try await API.switchPet(slug: pet.slug, token: token)
        guard self.token == token else { return }
        adopt(token: reply.token, slug: reply.slug ?? pet.slug, petName: pet.name)
    }

    /// Signed in again on this phone (asked for before deleting): keep the new sign-in and end the one it replaces.
    func renew(token new: String, slug: String) async {
        let old = token
        adopt(token: new, slug: slug, petName: nil)
        if let old, old != new { _ = try? await API.signOut(token: old) }
    }

    /// The account, or the sign-in, is gone on the server: forget it here and show sign-in.
    func forget() {
        clear()
    }

    func signOut() async {
        let old = token
        clear()
        if let old { _ = try? await API.signOut(token: old) }
    }

    private func clear() {
        DoseReminders.shared.reset()
        JournalFile.endSession(token)
        token = nil
        slug = nil
        petName = nil
        pets = []
        locked = false
        Keychain.set(nil, for: "token")
        Keychain.set(nil, for: "slug")
        UserDefaults.standard.removeObject(forKey: "ks.petName")
    }
}
