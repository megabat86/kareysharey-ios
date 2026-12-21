import Foundation

@main @MainActor
private struct NotificationChecks {
    static let center = UNUserNotificationCenter.current()
    static let dose = "com.kareysharey.dose.review", meal = "com.kareysharey.meal.review"
    static let later = "com.kareysharey.meal.later"
    static let open = "com.kareysharey.dose.open", snooze = "com.kareysharey.dose.later"

    static func respond(_ request: UNNotificationRequest, _ action: String) async {
        let response = UNNotificationResponse(notification: UNNotification(request: request, date: Date()),
                                              actionIdentifier: action)
        await withCheckedContinuation { done in
            center.delegate!.userNotificationCenter(center, didReceive: response) { done.resume() }
        }
    }

    static func foreground(_ request: UNNotificationRequest) async -> UNNotificationPresentationOptions {
        await withCheckedContinuation { done in
            let notice = UNNotification(request: request, date: Date())
            center.delegate!.userNotificationCenter(center, willPresent: notice) { done.resume(returning: $0) }
        }
    }

    static func check(_ category: String) -> UNNotificationRequest {
        let matches = center.pending.values.filter { $0.content.categoryIdentifier == category }
        precondition(matches.count == 1)
        let request = matches[0], content = request.content
        let prefix = category == dose ? ReminderPlan.prefix : MealPlan.prefix
        precondition(request.identifier.hasPrefix(prefix))
        precondition(UUID(uuidString: String(request.identifier.dropFirst(prefix.count))) != nil)
        precondition(content.userInfo.isEmpty && content.subtitle.isEmpty && content.sound == .default)
        precondition(content.threadIdentifier == (category == dose ? dose : meal))
        precondition(content.title == (category == dose ? "Medication reminder" : "Feeding reminder"))
        precondition(content.body == (category == dose ? "Open Upcoming to review the schedule and last log." :
                                       "Open the app to review the meal."))
        return request
    }

    static func main() async throws {
        let unrelated = UNNotificationCategory(identifier: "other", actions: [], intentIdentifiers: [], options: [])
        center.categories.insert(unrelated)
        for id in ["other", ReminderPlan.prefix + "obsolete", MealPlan.prefix + "obsolete"] {
            let request = UNNotificationRequest(identifier: id, content: UNMutableNotificationContent(),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false))
            center.pending[id] = request
            center.delivered[id] = UNNotification(request: request, date: Date())
        }
        let pet = Pet(id: "private-id", name: "Private pet", slug: "private-address")
        let owner = ReminderPet(id: pet.id, slug: pet.slug)
        let token = pet.id + ".private-token"
        Keychain.values = ["token": token, "slug": pet.slug]
        let reminders = DoseReminders.shared
        let med = Medication(id: "private-med", name: "Private medication", strength: "22 mg",
            presentation: "tablet", perDose: 2, intervalHours: 8, asNeeded: false, lastDose: nil,
            nextDue: Date().addingTimeInterval(3600))
        let snapshot = UpcomingSnapshot(pet: pet, medications: [med], doses: [], appointments: [], fetchedAt: Date())
        await reminders.sync(snapshot, token: token, excluding: [])
        await reminders.setEnabled(true, pet: owner)
        var menu = FeedingMenu(targetKcal: 300, foods: [
            FeedingFood(name: "Private food", amount: 95, unit: "g", kcal: 300)])
        menu.minutes = [497]
        menu.enabled = true
        let result = await reminders.saveMeal(menu, pet: owner)
        precondition(result == nil && center.prompts == 0 && center.pending.count == 3)
        precondition(center.pending["other"] != nil && Set(center.delivered.keys) == ["other"])
        let pill = check(dose), breakfast = check(meal)
        let once = pill.trigger as! UNTimeIntervalNotificationTrigger
        let daily = breakfast.trigger as! UNCalendarNotificationTrigger
        precondition(!once.repeats && (3500...3600).contains(once.timeInterval))
        precondition(daily.repeats && daily.dateMatching == DateComponents(hour: 8, minute: 17))

        await withCheckedContinuation { done in
            center.onRegistration = { done.resume() }
            reminders.install()
        }
        precondition(center.categories.count == 4 && center.categories.contains(unrelated))
        for category in center.categories where category != unrelated {
            precondition([dose, meal, later].contains(category.identifier))
            precondition(category.actions.map(\.identifier) == (category.identifier == later ? [open] : [open, snooze]))
            precondition(category.intentIdentifiers.isEmpty && category.options.isEmpty)
            precondition(category.actions[0].title == (category.identifier == dose ? "Review doses" : "Review meal"))
            precondition(category.actions[0].options == [.foreground, .authenticationRequired])
            if category.actions.count == 2 {
                precondition(category.actions[1].options == [.authenticationRequired])
                precondition(category.actions[1].title == (category.identifier == dose ? "Remind in 25 min" : "Snooze meal"))
            }
        }

        let saved = Keychain.values
        let current = await foreground(pill)
        precondition(current == [.banner, .sound])
        await respond(pill, "log-dose")
        precondition(reminders.review == nil)
        await respond(pill, open)
        precondition(reminders.review?.kind == .medication(med.id) && reminders.review?.pet == owner)
        reminders.consumeReview()
        await respond(breakfast, UNNotificationDefaultActionIdentifier)
        precondition(reminders.review?.kind == .meal && Keychain.values == saved)
        reminders.consumeReview()
        await respond(breakfast, snooze)
        let delayed = check(later).trigger as! UNTimeIntervalNotificationTrigger
        precondition(!delayed.repeats && (2600...2700).contains(delayed.timeInterval))
        precondition(check(meal).identifier == breakfast.identifier && center.prompts == 0)
        center.delivered[pill.identifier] = UNNotification(request: pill, date: Date())
        reminders.reset()
        await respond(pill, open)
        let stale = await foreground(pill)
        precondition(stale.isEmpty)
        precondition(reminders.review == nil && Set(center.pending.keys) == ["other"])
        precondition(Set(center.delivered.keys) == ["other"])
        print("Notification adapter, privacy and action checks passed (fake system center)")
    }
}
