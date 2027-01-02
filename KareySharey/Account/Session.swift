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

    enum Destination: Int { case home, upcoming, records, factory, calculators, meals }
    var destination: Destination = .home

    /// Only switch directly when the other pet is unambiguous.
    var otherPet: PetRef? {
        guard !locked, let owner = reminderPet, pets.count == 2,
              pets.contains(where: { $0.slug == owner.slug && $0.petID == owner.id }),
              let other = pets.first(where: { $0.slug != owner.slug }),
              let id = other.petID, !id.isEmpty, id != owner.id, !other.slug.isEmpty else { return nil }
        return other
    }

    private(set) var screenID = UUID()

    private var familyRequest = UUID()
    var reminderPet: ReminderPet? { ReminderPet(token: token, slug: slug) }

    var signedIn: Bool { token != nil }

    init() {
        token = Keychain.get("token")
        slug = Keychain.get("slug")
        petName = UserDefaults.standard.string(forKey: "ks.petName")
        locked = token != nil
    }

    /// A fresh sign-in: keep it and open the app.
    func adopt(token: String, slug: String, petName: String?) {
        accept(token: token, slug: slug, petName: petName, family: false)
    }

    func afterDeletion(token: String, slug: String, petName: String?) {
        accept(token: token, slug: slug, petName: petName, family: true, deleted: true)
    }

    private func accept(token: String, slug: String, petName: String?, family: Bool, deleted: Bool = false) {
        guard let pet = ReminderPet(token: token, slug: slug) else { clear(); return }
        let oldPet = reminderPet
        if !family {
            DoseReminders.shared.reset()
            pets = []
        } else if deleted {
            pets.removeAll { $0.slug == oldPet?.slug }
        }
        if !family || oldPet != pet {
            JournalFile.endSession(self.token)
            self.petName = nil
        }
        familyRequest = UUID()
        if self.token != token || oldPet != pet { screenID = UUID(); destination = .home }
        self.token = token
        self.slug = slug
        if let petName { self.petName = petName }
        locked = false
        Keychain.set(token, for: "token")
        Keychain.set(slug, for: "slug")
        guard Keychain.get("token") == token, Keychain.get("slug") == slug else { clear(); return }
        DoseReminders.shared.select(pet, deletingPrevious: deleted, petName: self.petName)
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
        guard let token, let pet = reminderPet, !locked else { return }
        let request = UUID()
        familyRequest = request
        do {
            let reply = try await API.family(token: token)
            guard self.token == token, familyRequest == request else { return }
            guard reply.pets.contains(where: { $0.slug == pet.slug && ($0.petID == nil || $0.petID == pet.id) }) else {
                // No linked family. Only the authenticated pet can keep alerts.
                pets = []
                DoseReminders.shared.retainFamily([PetRef(name: "", slug: pet.slug, petID: pet.id)], token: token)
                return
            }
            pets = reply.pets
            DoseReminders.shared.retainFamily(pets, token: token)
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

    func switchTo(_ pet: PetRef, reviewing: ReminderTarget? = nil, opening: Destination = .home) async throws {
        guard let token, !locked, pets.contains(pet) else { throw CancellationError() }
        let reply: SignInReply
        do {
            reply = try await API.switchPet(slug: pet.slug, token: token)
        } catch let e as APIError where e.code == "signed_out" {
            if self.token == token { clear() }
            throw e
        }
        guard self.token == token, !locked, pets.contains(pet),
              let target = ReminderPet(token: reply.token, slug: reply.slug ?? pet.slug),
              target.slug == pet.slug, pet.petID == nil || pet.petID == target.id else {
            throw CancellationError()
        }
        if let reviewing {
            guard target == reviewing.pet, DoseReminders.shared.review == reviewing else { throw CancellationError() }
        }
        accept(token: reply.token, slug: target.slug, petName: pet.name, family: true)
        if reminderPet == target { destination = opening }
    }

    /// Signed in again on this phone (asked for before deleting): keep the new sign-in and end the one it replaces.
    func renew(token new: String, slug: String) async {
        guard let old = token, !locked, let current = reminderPet,
              ReminderPet(token: new, slug: slug) == current else { return }
        accept(token: new, slug: slug, petName: nil, family: true)
        if old != new { _ = try? await API.signOut(token: old) }
    }

    /// The account, or the sign-in, is gone on the server: forget it here and show sign-in.
    func forget() {
        clear()
    }

    /// Only after the server confirms deletion. Expired credentials and ordinary
    /// sign-out pause alerts without removing the local feeding history.
    func afterDeletionWithoutSession(wholeAccount: Bool) {
        var ids: Set<String> = wholeAccount ? Set(pets.compactMap(\.petID)) : []
        if let id = reminderPet?.id { ids.insert(id) }
        DoseReminders.shared.eraseMeals(for: ids)
        clear()
    }

    func signOut() async {
        let old = token
        clear()
        if let old { _ = try? await API.signOut(token: old) }
    }

    private func clear() {
        destination = .home
        screenID = UUID()
        familyRequest = UUID()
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
