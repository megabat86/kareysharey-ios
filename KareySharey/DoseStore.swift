import SwiftUI

@MainActor
final class DoseStore: ObservableObject {
    @Published private(set) var journal: DoseJournal?
    @Published private(set) var syncing = false
    @Published private(set) var stale = true
    @Published private(set) var warning: String?
    @Published var selection: Medication?

    var snapshot: UpcomingSnapshot? { journal?.display }
    var pending: [String: Date] { journal?.pending ?? [:] }
    var failed: Set<String> { journal?.failed ?? [] }

    private let api = KareyAPI()
    private weak var session: Session?
    private var credential: String?
    private var file: JournalFile?
    // A family store has its own journal and a short-lived credential. It can
    // never replace the active Keychain token or sign the owner out on a 401.
    private var sibling: PetRef?
    private var ownerToken: String?
    private var siblingKeys = Set<String>()

    var homeToken: String? {
        guard let credential, active(credential) else { return nil }
        return credential
    }

    private var identity: ReminderPet? {
        if let sibling { return ReminderPet(token: credential, slug: sibling.slug) }
        return session?.reminderPet
    }

    func startSibling(_ ref: PetRef, in session: Session) async {
        guard !syncing, let owner = session.token, !session.locked,
              let id = ref.petID, !id.isEmpty, id != session.reminderPet?.id,
              ref.slug != session.slug, session.pets.contains(ref),
              session.pets.filter({ $0.petID == id || $0.slug == ref.slug }).count == 1,
              credential == nil || (ownerToken == owner && sibling == ref) else { return }
        self.session = session
        ownerToken = owner
        sibling = ref
        if credential == nil {
            syncing = true
            defer { syncing = false }
            do {
                let reply = try await API.switchPet(slug: ref.slug, token: owner)
                guard reply.token != owner, reply.slug == ref.slug,
                      ReminderPet(token: reply.token, slug: reply.slug)?.id == id else {
                    throw KareyAPIError.invalidResponse
                }
                credential = reply.token
                guard !Task.isCancelled, active(reply.token) else { closeSibling(); return }
            } catch {
                warning = "Couldn’t load \(ref.name)’s schedule."
                return
            }
        }
        await refresh()
    }

    func closeSibling() {
        guard sibling != nil, let token = credential else { return }
        credential = nil
        journal = nil
        file = nil
        stale = true
        Task { _ = try? await API.signOut(token: token) }
    }

    deinit {
        if sibling != nil, let token = credential {
            Task { _ = try? await API.signOut(token: token) }
        }
    }
    private var rerun = false
    struct Receipt: Identifiable {
        let id = UUID()
        let entries: Set<String>
        let time: Date
        let alerts: [String: ReminderPlan.Entry]
    }
    @Published private(set) var receipt: Receipt?

    func undo(_ saved: Receipt) -> String? {
        guard receipt?.id == saved.id, let token = credential, active(token),
              var next = journal else { return "Undo is no longer available." }
        let rows = next.entries.filter { saved.entries.contains($0.id) }
        guard rows.count == saved.entries.count, rows.allSatisfy({ !$0.received }) else {
            return "The log changed. Check History."
        }
        next.entries.removeAll { saved.entries.contains($0.id) }
        do { try save(next) } catch { return "Couldn’t undo. The entries are still saved." }
        receipt = nil
        siblingKeys.subtract(saved.entries)
        if let cached = next.cached {
            DoseReminders.shared.undo(saved.alerts, snapshot: cached, excluding: Set(next.pending.keys), family: sibling != nil)
        }
        Task { await refresh() }
        return nil
    }

    func start(_ session: Session) async {
        guard sibling == nil, let token = session.token, !session.locked else { return }
        if credential != token {
            self.session = session
            credential = token
            receipt = nil
            journal = nil
            selection = nil
            stale = true
            file = nil
        }
        await refresh()
    }

    private func active(_ token: String) -> Bool {
        guard let session, !session.locked, credential == token else { return false }
        guard let sibling else { return session.token == token }
        return session.token == ownerToken && session.pets.contains(sibling) &&
            session.pets.filter { $0.petID == sibling.petID || $0.slug == sibling.slug }.count == 1 &&
            session.reminderPet?.id != sibling.petID && identity?.id == sibling.petID
    }

    private func save(_ next: DoseJournal) throws {
        guard let file else { throw KareyAPIError.invalidResponse }
        try file.save(next)
        journal = next
    }

    func record(_ med: Medication, at time: Date, details: DoseDetails) -> String? {
        recordGroup([med], at: time, details: [med.id: details], allowUndo: false)
    }

    func recordGroup(_ meds: [Medication], at time: Date, details: [String: DoseDetails], allowUndo: Bool = true) -> String? {
        guard receipt == nil else { return "Finish the previous log first." }
        guard !details.isEmpty else { return "Review the doses again before saving." }
        guard let token = credential, active(token), var next = journal else { return "Unlock and refresh first." }
        guard let pet = next.cached?.pet, identity?.matches(pet) == true else {
            return "Refresh this pet’s schedule first."
        }
        if let error = next.addGroup(meds, at: time, now: Date(), details: details) { return error }
        do { try save(next) }
        catch { return "Couldn’t save on this phone. No entry was sent." }
        // Cancel on durable save. Switching pets during the Undo window cannot strand an alert.
        let alerts = DoseReminders.shared.cancel(Set(meds.map(\.id)), pet: pet, family: sibling != nil)
        if sibling != nil { siblingKeys.formUnion(next.entries.suffix(meds.count).map(\.id)) }
        if allowUndo {
            let saved = Receipt(entries: Set(next.entries.suffix(meds.count).map(\.id)), time: time, alerts: alerts)
            receipt = saved
            Task {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                guard receipt?.id == saved.id else { return }
                receipt = nil
                guard active(token) else { return }
                await refresh()
            }
            return nil
        }
        Task { await refresh() }
        return nil
    }

    func addMedication(name: String, strength: String, presentation: String, hours: Double?,
                       firstDue: Date?, usual: DoseDetails, key: String, start: Date? = nil) async -> String? {
        guard sibling == nil, let token = credential, active(token), !stale, !syncing, snapshot != nil else {
            return "Refresh Upcoming before adding a medication."
        }
        syncing = true
        do {
            let id = try await api.addMedication(token: token, name: name, strength: strength,
                                                 presentation: presentation, hours: hours,
                                                 firstDue: firstDue, usual: usual, key: key, start: start)
            syncing = false
            await refresh()
            guard active(token), snapshot?.medications.contains(where: { $0.id == id }) == true else {
                return "Added online. Refresh Upcoming to see this medication."
            }
            return nil
        } catch {
            syncing = false
            if active(token), let failure = error as? KareyAPIError, failure == .unauthorized { session?.forget() }
            await refresh()
            return "Couldn’t confirm this medication. Check Upcoming before adding it again."
        }
    }

    func edit(_ med: Medication, hours: Double?, usual: DoseDetails) async -> String? {
        guard sibling == nil, let token = credential, active(token), !stale, !syncing,
              pending[med.id] == nil, journal?.cached?.medications.contains(med) == true else {
            return "Refresh Upcoming and check any waiting entries before editing."
        }
        syncing = true
        do {
            try await api.edit(token: token, medication: med, hours: hours, usual: usual)
        } catch {
            syncing = false
            if active(token), let failure = error as? KareyAPIError, failure == .unauthorized { session?.forget() }
            await refresh()
            return "Couldn’t confirm the change. Check the current settings before trying again."
        }
        syncing = false
        guard active(token), let pet = snapshot?.pet else { return "The open pet changed." }
        DoseReminders.shared.cancel([med.id], pet: pet)
        await refresh()
        if stale { return "Saved online. Refresh Upcoming to see the new schedule." }
        return nil
    }

    func discard(_ id: String) -> String? {
        guard let token = credential, active(token), !syncing,
              receipt == nil, var next = journal, next.failed.contains(id) else { return "Refresh and review this entry again." }
        next.entries.removeAll { $0.med.id == id && $0.held }
        do { try save(next) }
        catch { return "Couldn’t clear this entry from the phone." }
        Task { await refresh() }
        return nil
    }

    private func read(_ token: String) async throws {
        let fresh = try await api.snapshot(token: token)
        guard active(token), var updated = journal else { throw CancellationError() }
        guard identity?.matches(fresh.pet) == true else { throw KareyAPIError.invalidResponse }
        try updated.reconcile(fresh)
        try save(updated)
        stale = false
        warning = nil
    }

    func refresh() async {
        guard let token = credential, active(token) else { return }
        if syncing { rerun = true; return }
        syncing = true
        defer {
            syncing = false
            if rerun && active(token) {
                rerun = false
                Task { await refresh() }
            }
        }
        do {
            if file == nil {
                guard let petID = token.components(separatedBy: ".").first else { throw KareyAPIError.unauthorized }
                let disk = try JournalFile(petID: petID)
                let saved = try disk.load()
                if let cached = saved.cached, identity?.matches(cached.pet) != true {
                    throw KareyAPIError.invalidResponse
                }
                journal = saved
                file = disk
            }
            try await read(token)
            let waiting = receipt?.entries ?? []
            let keys = journal?.entries.filter { !$0.held && !$0.received && !waiting.contains($0.id) && (sibling == nil || siblingKeys.contains($0.id)) }.map(\.id) ?? []
            for key in keys {
                guard active(token), !Task.isCancelled else { return }
                guard let entry = journal?.entries.first(where: { $0.id == key && !$0.held && !$0.received }) else { continue }
                do {
                    _ = try await api.logDose(token: token, medicationID: entry.med.id,
                                              givenAt: entry.givenAt, key: entry.id,
                                              details: entry.details, revision: entry.med.revision)
                    guard active(token), var next = journal else { return }
                    next.hold(key, received: true)
                    try save(next)
                } catch let issue as KareyAPIError {
                    guard active(token), var next = journal else { return }
                    switch issue {
                    case .rejected, .unconfirmed, .invalidResponse:
                        next.hold(key)
                        try save(next)
                    default: throw issue
                    }
                }
                // Verify the exact time in the same history feed the website uses.
                try await read(token)
            }
            if active(token), let verified = journal?.cached {
                if sibling != nil {
                    siblingKeys.formIntersection(journal?.entries.map(\.id) ?? [])
                    await DoseReminders.shared.syncFamily(verified, excluding: Set(pending.keys))
                } else {
                    await DoseReminders.shared.sync(verified, token: token, excluding: Set(pending.keys))
                }
            }
        } catch {
            guard active(token) else { return }
            stale = true
            if let issue = error as? KareyAPIError {
                if issue == .unauthorized {
                    if sibling == nil { session?.forget() }
                    else { closeSibling(); warning = "Refresh to reconnect this pet." }
                    return
                }
                warning = issue.localizedDescription
            } else if !(error is CancellationError) {
                warning = "Can’t open or update this phone’s saved entries. Check storage and try again."
            }
        }
    }
}
