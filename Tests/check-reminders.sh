#!/bin/sh
# Run from a checkout on macOS or Linux. These tests never contact the owner service.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
check() {
    name=$1
    shift
    swiftc -swift-version 5 -warnings-as-errors "$@" -o "$work/$name"
    "$work/$name"
}
app=KareySharey
check service -D SERVICE_TESTS "$app"/Service/*.swift Tests/Service/ServiceChecks.swift
check schedule "$app"/Service/Models.swift "$app"/Upcoming/UpcomingAgenda.swift \
    "$app"/State/DoseJournal.swift "$app"/Reminders/ReminderPlan.swift Tests/Schedule/ScheduleChecks.swift
check family -D FAMILY_TESTS "$app"/Service/*.swift "$app"/Account/API.swift \
    "$app"/Account/FamilyPet.swift Tests/Account/FamilyChecks.swift
check menu "$app"/Feeding/FeedingMenu.swift Tests/Feeding/MenuChecks.swift
check energy "$app"/Feeding/FeedingEnergy.swift Tests/Feeding/EnergyChecks.swift
check planner "$app"/Feeding/FeedingMenu.swift "$app"/Feeding/PlannerImport.swift Tests/Calculators/PlannerChecks.swift
check history "$app"/Feeding/FeedingMenu.swift "$app"/Feeding/MealHistory.swift Tests/Feeding/MealHistoryChecks.swift
check progress "$app"/Feeding/FeedingMenu.swift "$app"/Feeding/MealHistory.swift "$app"/Feeding/MealProgress.swift Tests/Feeding/MealProgressChecks.swift
check mealmerge "$app"/Feeding/FeedingMenu.swift "$app"/Feeding/MealHistory.swift Tests/Feeding/MealMergeChecks.swift
check mealsync -D MEAL_TESTS -D MEAL_SYNC_TESTS "$app"/Service/*.swift "$app"/Account/API.swift \
    "$app"/Reminders/ReminderBook.swift "$app"/Reminders/ReminderPlan.swift "$app"/Reminders/DoseReminders.swift \
    "$app"/Feeding/FeedingMenu.swift "$app"/Feeding/MealHistory.swift "$app"/Feeding/MealRecords.swift "$app"/Feeding/MealProgress.swift "$app"/Feeding/FeedingTime.swift \
    Tests/Reminders/Fakes.swift Tests/Feeding/MealSyncChecks.swift
check reminders -D MEAL_TESTS "$app"/Feeding/MealHistory.swift "$app"/Service/*.swift "$app"/Account/API.swift "$app"/Feeding/FeedingMenu.swift \
    "$app"/Reminders/ReminderBook.swift "$app"/Reminders/ReminderPlan.swift \
    "$app"/Reminders/DoseReminders.swift Tests/Reminders/*.swift
sh Tests/Isolation/check.sh
sh Tests/Notifications/check.sh
