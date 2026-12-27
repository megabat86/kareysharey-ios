#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Swap the framework import. Exercise the production adapter, delegate and planner.
sed '/^import UserNotifications$/d' KareySharey/Reminders/ReminderNotifications.swift > "$work/Adapter.swift"
sed '/^enum API {/,$d' KareySharey/Account/API.swift > "$work/Replies.swift"
sed '/^@MainActor$/,$d' Tests/Reminders/Fakes.swift > "$work/Storage.swift"
swiftc -D KS_TIME_SENSITIVE -D KS_CRITICAL_ALERTS -swift-version 5 -D MEAL_TESTS KareySharey/Feeding/MealHistory.swift "$work"/*.swift KareySharey/Service/Models.swift \
    KareySharey/Feeding/FeedingMenu.swift KareySharey/Reminders/ReminderPlan.swift \
    KareySharey/Reminders/ReminderBook.swift KareySharey/Reminders/DoseReminders.swift \
    Tests/Notifications/*.swift -o "$work/checks"
"$work/checks"
