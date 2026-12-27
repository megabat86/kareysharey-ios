import Foundation

@main @MainActor
private struct NotificationChecks {
    static let center = UNUserNotificationCenter.current()
    static let dose = "com.kareysharey.dose.review", meal = "com.kareysharey.meal.review"
    static let later = "com.kareysharey.meal.later"
    static let open = "com.kareysharey.dose.open", snooze = "com.kareysharey.dose.later"

    static func respond(_ request: UNNotificationRequest, _ action: String, at date: Date = Date()) async {
        let response = UNNotificationResponse(notification: UNNotification(request: request, date: date),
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
        let matches = center.pending.values.filter {
            $0.content.categoryIdentifier == category && !$0.identifier.contains(".after.")
        }
        precondition(matches.count == 1)
        let request = matches[0], content = request.content
        let prefix = category == dose ? ReminderPlan.prefix : MealPlan.prefix
        precondition(request.identifier.hasPrefix(prefix))
        precondition(UUID(uuidString: String(request.identifier.dropFirst(prefix.count))) != nil)
        precondition(content.userInfo.isEmpty && content.subtitle.isEmpty && content.sound == .default)
        precondition(content.threadIdentifier == (category == dose ? dose : meal))
        if category == dose {
            for value in ["private-id", "private-address", "private-token", "private-med"] {
                precondition(!content.title.contains(value) && !content.body.contains(value))
                precondition(!request.identifier.contains(value))
            }
        }
        return request
    }

    static func checkMeal(_ request: UNNotificationRequest, name: String, time: String, body: String) {
        let content = request.content
        precondition(content.userInfo.isEmpty && content.subtitle.isEmpty && content.sound == .default)
        precondition(content.threadIdentifier == meal)
        precondition(content.title.contains(name) && content.title.contains(time))
        precondition(content.body == body)
        for value in ["private-id", "private-address", "private-token", "private-med"] {
            precondition(!content.title.contains(value) && !content.body.contains(value))
            precondition(!request.identifier.contains(value))
        }
    }

    // Each unlogged occurrence has one follow-up, even if the app is suspended.
    static func checkSchedule(name: String, body: String, time: String) -> UNNotificationRequest {
        let primary = check(meal)
        checkMeal(primary, name: name, time: time, body: body)
        let followUps = center.pending.values.filter { $0.identifier.contains(".after.") }
        precondition((7...8).contains(followUps.count) && center.pending.count == followUps.count + 3)
        var days = Set<Date>()
        for notice in followUps {
            precondition(notice.identifier.hasPrefix(primary.identifier + ".after."))
            precondition(notice.content.categoryIdentifier == later)
            checkMeal(notice, name: name, time: time, body: body)
            let stamp = Int(notice.identifier.split(separator: ".").last!)!
            let due = Date(timeIntervalSince1970: TimeInterval(stamp))
            let calendar = Calendar.current
            precondition(calendar.component(.hour, from: due) == 8 && calendar.component(.minute, from: due) == 17)
            precondition(days.insert(calendar.startOfDay(for: due)).inserted)
            let delay = notice.trigger as! UNTimeIntervalNotificationTrigger
            precondition(!delay.repeats && abs(delay.timeInterval - due.timeIntervalSinceNow - 2700) < 10)
        }
        return primary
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
        let result = await reminders.saveMeal(menu, pet: owner, petName: pet.name)
        precondition(result == nil && center.prompts == 0)
        precondition(center.pending["other"] != nil && Set(center.delivered.keys) == ["other"])
        let original = check(dose)
        precondition(original.content.title == "Private pet · Private medication")
        precondition(original.content.body == "Tap to review this dose.")

        center.timeSensitiveSetting = .enabled
        await reminders.refreshNotificationAccess()
        precondition(check(dose).content.interruptionLevel == .timeSensitive)
        center.criticalAlertSetting = .enabled
        await reminders.refreshNotificationAccess()
        let critical = center.pending[original.identifier]!.content
        precondition(critical.interruptionLevel == .critical && critical.sound == .defaultCritical)
        precondition(check(meal).content.interruptionLevel == .timeSensitive)
        center.criticalAlertSetting = .disabled
        center.timeSensitiveSetting = .disabled
        await reminders.refreshNotificationAccess()
        precondition(check(dose).content.interruptionLevel == .active)

        // A saved dose can change without any change to the scheduled time.
        var revised = med
        revised.usual = DoseDetails(amount: 1, unit: "tablet", route: "oral")
        precondition(ReminderNotice.dose(pet: pet, medication: revised).body == original.content.body)
        revised.defaultSaved = true
        let updated = UpcomingSnapshot(pet: pet, medications: [revised], doses: [], appointments: [], fetchedAt: Date())
        await reminders.sync(updated, token: token, excluding: [])
        let pill = check(dose)
        precondition(pill.identifier == original.identifier && pill.content.title == original.content.title)
        precondition(pill.content.body == "Usual dose · 1 tablet · oral")
        revised.usual = DoseDetails(amount: nil, unit: nil, route: "oral")
        precondition(ReminderNotice.dose(pet: pet, medication: revised).body == original.content.body)
        revised.usual = DoseDetails(amount: 2, unit: nil, route: nil)
        precondition(ReminderNotice.dose(pet: pet, medication: revised).body == original.content.body)
        let clock = DateFormatter()
        clock.timeStyle = .short
        let due = Calendar.current.date(bySettingHour: 8, minute: 17, second: 0, of: Date())!
        let time = clock.string(from: due)
        let breakfast = checkSchedule(name: pet.name, body: "95 g · 300 kcal • Tap to log.", time: time)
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
            precondition(category.actions[0].title == (category.identifier == dose ? "Review doses" : "Log meal"))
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
        await respond(breakfast, UNNotificationDefaultActionIdentifier, at: due)
        precondition(reminders.review?.kind == .meal && Keychain.values == saved)
        precondition(reminders.reviewMealDate == due)
        reminders.consumeReview()
        let automatic = center.pending.values.first { $0.identifier.contains(".after.") }!
        let automaticDue = Date(timeIntervalSince1970: Double(automatic.identifier.split(separator: ".").last!)!)
        await respond(automatic, open, at: automaticDue.addingTimeInterval(2700))
        precondition(reminders.review?.pet == owner && reminders.reviewMealDate == automaticDue)
        reminders.consumeReview()
        // Keeping the same clock time must still refresh every pending message.
        menu.foods[0].amount = 105
        menu.foods[0].kcal = 325
        let edit = await reminders.saveMeal(menu, pet: owner, petName: pet.name)
        precondition(edit == nil)
        let editedBody = "105 g · 325 kcal • Tap to log."
        let edited = checkSchedule(name: pet.name, body: editedBody, time: time)
        await respond(edited, snooze)
        let manual = check(later)
        checkMeal(manual, name: pet.name, time: time, body: editedBody)
        let delayed = manual.trigger as! UNTimeIntervalNotificationTrigger
        precondition(!delayed.repeats && (2600...2700).contains(delayed.timeInterval))
        precondition(check(meal).identifier == edited.identifier && center.prompts == 0)
        precondition(center.pending[edited.identifier + ".after." + String(Int(due.timeIntervalSince1970))] == nil)
        await respond(manual, open, at: due.addingTimeInterval(2700))
        precondition(reminders.review?.pet == owner && reminders.reviewMealDate == due)
        reminders.consumeReview()

        let past = Medication(id: med.id, name: "Renamed medication", strength: med.strength,
            presentation: med.presentation, perDose: 2, intervalHours: 8, asNeeded: false,
            lastDose: nil, nextDue: Date().addingTimeInterval(-60),
            usual: DoseDetails(amount: 3, unit: "mL", route: nil), defaultSaved: true)
        let pastSchedule = UpcomingSnapshot(pet: pet, medications: [past], doses: [], appointments: [], fetchedAt: Date())
        await reminders.sync(pastSchedule, token: token, excluding: [])
        let snoozed = await reminders.snooze(med.id, petID: pet.id)
        precondition(snoozed)
        let next = check(dose)
        precondition(next.content.title == "Private pet · Renamed medication")
        precondition(next.content.body == "Usual dose · 3 mL")
        let deadline = reminders.snoozed[med.id]!
        let renamed = Pet(id: pet.id, name: "New name", slug: pet.slug)
        let renamedSchedule = UpcomingSnapshot(pet: renamed, medications: [past], doses: [], appointments: [], fetchedAt: Date())
        await reminders.sync(renamedSchedule, token: token, excluding: [])
        let refreshed = check(dose)
        precondition(refreshed.identifier == next.identifier && reminders.snoozed[med.id] == deadline)
        precondition(refreshed.content.title == "New name · Renamed medication")
        await respond(refreshed, snooze)
        let again = check(dose)
        precondition(again.identifier != refreshed.identifier && again.content.title == refreshed.content.title)
        precondition(again.content.body == refreshed.content.body)
        center.delivered[pill.identifier] = UNNotification(request: pill, date: Date())
        reminders.reset()
        await respond(pill, open)
        let stale = await foreground(pill)
        precondition(stale.isEmpty)
        for _ in 0..<100 where center.pending.count > 1 { await Task.yield() }
        precondition(reminders.review == nil && Set(center.pending.keys) == ["other"])
        precondition(Set(center.delivered.keys) == ["other"])
        print("Named dose and meal alerts, saved amounts, edit refresh, snooze, routing and reset passed (fake system center)")
    }
}
