import SwiftUI

@MainActor
struct FeedingEditor: View {
    let imported: FeedingMenu?

    init(imported: FeedingMenu? = nil) { self.imported = imported }
    @EnvironmentObject private var session: Session
    @ObservedObject private var reminders = DoseReminders.shared

    var body: some View {
        if let pet = session.reminderPet, !session.locked {
            let screen = session.screenID
            FeedingSetupView(petName: session.petName ?? "Your pet", initial: initial) { draft in
                guard screen == session.screenID, session.reminderPet == pet, !session.locked else {
                    return "The open pet changed. Reopen feeding reminders."
                }
                return await reminders.saveMeal(draft, pet: pet, petName: session.petName)
            }
            .id(screen)
        }
    }

    private var initial: FeedingMenu {
        let saved = reminders.menu ?? FeedingMenu()
        guard var imported else { return saved }
        imported.enabled = saved.enabled
        imported.minutes = saved.minutes
        imported.snoozeMinutes = saved.snoozeMinutes
        return imported
    }
}

/// Use only saved times. Editing a draft cannot move a notification.
@MainActor
struct MealSnoozes: View {
    let draft: FeedingMenu
    @EnvironmentObject private var session: Session
    @ObservedObject private var reminders = DoseReminders.shared
    @State private var busy = false

    private func matches(_ saved: FeedingMenu) -> Bool {
        var comparable = draft
        comparable.carryPortions(from: saved, at: Date(), hasMeals: false)
        return comparable == saved
    }

    var body: some View {
        if let plan = reminders.mealPlan, plan.pet == session.reminderPet, matches(plan.menu) {
            Section {
                ForEach(plan.slots, id: \.requestID) { slot in
                    if let time = slot.occurrence(on: Date()), time <= Date(), plan.completed?.contains(time) != true {
                        if let later = slot.later, Calendar.current.isDate(later.occurrence, inSameDayAs: time) {
                            LabeledContent(time.formatted(date: .omitted, time: .shortened),
                                value: later.fire > Date() ? "Snoozed until \(later.fire.formatted(date: .omitted, time: .shortened))" : "Snooze used")
                        } else {
                            Button("Snooze \(time.formatted(date: .omitted, time: .shortened)) for \(draft.snoozeMinutes) min") {
                                busy = true
                                Task {
                                    await reminders.snoozeToday(slot, pet: plan.pet)
                                    busy = false
                                }
                            }.disabled(busy)
                        }
                    }
                }
                if let warning = reminders.errorMessage {
                    Text(warning).font(.footnote).foregroundStyle(Theme.alert)
                }
            }
        }
    }
}
