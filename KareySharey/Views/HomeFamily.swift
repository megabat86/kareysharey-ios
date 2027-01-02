import Foundation

/// The Home roster is independent of which pets have a meal or dose due.
struct HomeMember: Identifiable, Hashable {
    let pet: Pet
    let selected: Bool
    var id: String { pet.id }
    var identity: ReminderPet { ReminderPet(id: id, slug: pet.slug) }

    static func roster(owner: ReminderPet, name: String, family: [PetRef]) -> [HomeMember] {
        let current = HomeMember(pet: Pet(id: owner.id, name: name, slug: owner.slug), selected: true)
        guard family.contains(where: { $0.slug == owner.slug && $0.petID == owner.id }) else {
            return [current]
        }
        let others = family.compactMap { ref -> HomeMember? in
            guard let id = ref.petID, !id.isEmpty, !ref.slug.isEmpty,
                  id != owner.id, ref.slug != owner.slug,
                  family.filter({ $0.petID == id || $0.slug == ref.slug }).count == 1 else { return nil }
            return HomeMember(pet: Pet(id: id, name: ref.name, slug: ref.slug), selected: false)
        }
        return [current] + others
    }

}

@MainActor
extension Session {
    var homeMembers: [HomeMember] {
        guard let owner = reminderPet, !locked else { return [] }
        return HomeMember.roster(owner: owner, name: petName ?? "Your pet", family: pets)
    }
}

#if canImport(Combine)
import Combine

@MainActor
final class HomeFamily: ObservableObject {
    @Published private var siblings: [HomeMember: DoseStore] = [:]
    private var observations: [AnyCancellable] = []

    func store(for member: HomeMember, selected: DoseStore) -> DoseStore? {
        member.selected ? selected : siblings[member]
    }

    func refresh(_ session: Session) async {
        let members = session.homeMembers.filter { !$0.selected }
        if Set(siblings.keys) != Set(members) {
            for (member, store) in siblings where !members.contains(member) { store.closeSibling() }
            siblings = Dictionary(uniqueKeysWithValues: members.map { ($0, siblings[$0] ?? DoseStore()) })
            observations = siblings.values.map { store in
                store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            }
        }
        for member in members {
            guard !Task.isCancelled, let ref = session.pets.first(where: {
                $0.petID == member.id && $0.slug == member.pet.slug
            }) else { return }
            await siblings[member]?.startSibling(ref, in: session)
        }
    }

    func receipts(selected: DoseStore) -> [(DoseStore, DoseStore.Receipt)] {
        ([selected] + Array(siblings.values)).compactMap { store in
            store.receipt.map { (store, $0) }
        }
    }
}
#endif
