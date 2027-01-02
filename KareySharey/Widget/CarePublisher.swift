import Foundation

extension CareSnapshot {
    static func medicationRows(_ snapshot: UpcomingSnapshot, now: Date, pending: Set<String>,
                               failed: Set<String>, snoozed: [String: Date]) -> [CareRow] {
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: .current, pending: pending, failed: failed)
        let rows = agenda.groups.filter { [.overdue, .next, .later].contains($0.kind) }.flatMap(\.medications)
        return rows.compactMap { med in
            guard let due = med.nextDue else { return nil }
            let snooze = snoozed[med.id].map { $0 > now } ?? false
            return CareRow(pet: snapshot.pet.name, title: med.name, due: due,
                           last: agenda.mostRecent[med.id], detail: snooze ? "Snoozed" : "")
        }
    }
}

#if os(iOS)
import WidgetKit
import SwiftUI
import Combine

@MainActor
enum CarePublisher {
    static func clear() {
        if let file = CareSnapshot.file { try? FileManager.default.removeItem(at: file) }
        WidgetCenter.shared.reloadTimelines(ofKind: CareSnapshot.kind)
    }

    static func publish(session: Session, family: HomeFamily, active: DoseStore, reminders: DoseReminders) {
        guard !session.locked, session.signedIn, let file = CareSnapshot.file else { return }
        let now = Date()
        var meds = [CareRow]()
        var meals = [CareRow]()
        for member in session.homeMembers {
            let name = member.pet.name
            if let store = family.store(for: member, selected: active), store.homeToken != nil,
               !store.stale, let snapshot = store.snapshot, member.identity.matches(snapshot.pet) {
                let items = CareSnapshot.medicationRows(snapshot, now: now, pending: Set(store.pending.keys),
                    failed: store.failed, snoozed: reminders.homeSnoozes(snapshot.pet))
                meds += items
                if !store.pending.isEmpty || !store.failed.isEmpty {
                    meds.append(CareRow(pet: name, title: "Check dose log", due: nil, last: snapshot.doses.first?.givenAt))
                } else if items.isEmpty {
                    meds.append(CareRow(pet: name, title: "No timed meds", due: nil, last: snapshot.doses.first?.givenAt))
                }
            } else {
                meds.append(CareRow(pet: name, title: "Check schedule", due: nil, last: nil))
            }
            if let row = try? reminders.feedingTime(pet: member.identity, name: name, now: now) {
                let amount = row.amount.isEmpty ? "Meal" : row.amount + " " + row.unit
                let adjustment = row.catchUpAmount.map { "Catch-up " + $0 + " g" } ?? ""
                meals.append(CareRow(pet: name, title: amount, due: row.nextMeal, last: row.lastFed, detail: adjustment))
            } else {
                meals.append(CareRow(pet: name, title: "Check meals", due: nil, last: nil))
            }
        }
        let snapshot = CareSnapshot(updated: now, meds: CareSnapshot.ordered(meds), meals: CareSnapshot.ordered(meals))
        if let old = CareSnapshot.read(), old.meds == snapshot.meds, old.meals == snapshot.meals,
           old.valid(at: now), now.timeIntervalSince(old.updated) < 900 { return }
        do {
            try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtection])
            WidgetCenter.shared.reloadTimelines(ofKind: CareSnapshot.kind)
        } catch { clear() }
    }
}

/// Coalesce journal, family and feeding updates. Publish before suspension too.
@MainActor
struct CareUpdates: ViewModifier {
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var phase
    @ObservedObject var family: HomeFamily
    @ObservedObject var doses: DoseStore
    @ObservedObject var reminders: DoseReminders
    private struct Key: Equatable {
        let phase: ScenePhase
        let members: [HomeMember]
    }
    @State private var scheduled: Task<Void, Never>?
    private func update() {
        CarePublisher.publish(session: session, family: family, active: doses, reminders: reminders)
    }
    func body(content: Content) -> some View {
        content
            .onReceive(Publishers.Merge4(session.objectWillChange, family.objectWillChange,
                                         doses.objectWillChange, reminders.objectWillChange)) { _ in
                scheduled?.cancel()
                scheduled = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                    update()
                }
            }
            .onDisappear { scheduled?.cancel() }
            .onChange(of: phase) { _, state in if state != .active { update() } }
            .task(id: Key(phase: phase, members: session.homeMembers)) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    if phase == .active {
                        await family.refresh(session)
                        guard !Task.isCancelled else { return }
                        update()
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
    }
}
#endif
