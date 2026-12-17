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
    private var rerun = false

    func start(_ session: Session) async {
        guard let token = session.token, !session.locked else { return }
        if credential != token {
            self.session = session
            credential = token
            journal = nil
            selection = nil
            stale = true
            file = nil
        }
        await refresh()
    }

    private func active(_ token: String) -> Bool {
        session?.token == token && credential == token && session?.locked == false
    }

    private func save(_ next: DoseJournal) throws {
        guard let file else { throw KareyAPIError.invalidResponse }
        try file.save(next)
        journal = next
    }

    func record(_ med: Medication, at time: Date) -> String? {
        recordGroup([med], at: time)
    }

    func recordGroup(_ meds: [Medication], at time: Date) -> String? {
        guard let token = credential, active(token), var next = journal else { return "Unlock and refresh first." }
        if let error = next.addGroup(meds, at: time, now: Date()) { return error }
        do { try save(next) }
        catch { return "Couldn’t save on this phone. No entry was sent." }
        for med in meds { DoseReminders.shared.cancel(id: med.id) }
        Task { await refresh() }
        return nil
    }

    func discard(_ id: String) -> String? {
        guard let token = credential, active(token), !syncing,
              var next = journal, next.failed.contains(id) else { return "Refresh and review this entry again." }
        next.entries.removeAll { $0.med.id == id && $0.held }
        do { try save(next) }
        catch { return "Couldn’t clear this entry from the phone." }
        Task { await refresh() }
        return nil
    }

    private func read(_ token: String) async throws {
        let fresh = try await api.snapshot(token: token)
        guard active(token), var updated = journal else { throw CancellationError() }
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
                journal = try disk.load()
                file = disk
            }
            try await read(token)
            let keys = journal?.entries.filter { !$0.held && !$0.received }.map(\.id) ?? []
            for key in keys {
                guard active(token), !Task.isCancelled else { return }
                guard let entry = journal?.entries.first(where: { $0.id == key && !$0.held && !$0.received }) else { continue }
                do {
                    _ = try await api.logDose(token: token, medicationID: entry.med.id,
                                              givenAt: entry.givenAt, key: entry.id)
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
                await DoseReminders.shared.sync(verified, excluding: Set(pending.keys))
            }
        } catch {
            guard active(token) else { return }
            stale = true
            if let issue = error as? KareyAPIError {
                if issue == .unauthorized { session?.forget(); return }
                warning = issue.localizedDescription
            } else if !(error is CancellationError) {
                warning = "Can’t open or update this phone’s saved entries. Check storage and try again."
            }
        }
    }
}
