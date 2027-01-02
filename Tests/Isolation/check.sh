#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Swap framework imports only. The session and dose store run their production code.
for file in KareySharey/Account/Session.swift KareySharey/DoseStore.swift; do
    {
        printf '%s\n' 'import Foundation' '#if canImport(Combine)' 'import Combine' '#endif'
        sed '/^import Foundation$/d; /^import LocalAuthentication$/d; /^import SwiftUI$/d' "$file"
    } > "$work/${file##*/}"
done
# Use real response types, omitting the live network client.
sed '/^enum API {/,$d' KareySharey/Account/API.swift > "$work/Replies.swift"
swiftc -swift-version 5 -D MEAL_TESTS KareySharey/Feeding/MealHistory.swift "$work"/*.swift KareySharey/Service/Models.swift KareySharey/Views/HomeFamily.swift \
    KareySharey/State/DoseJournal.swift KareySharey/Feeding/FeedingMenu.swift \
    KareySharey/Reminders/ReminderPlan.swift KareySharey/Reminders/ReminderBook.swift \
    KareySharey/Reminders/DoseReminders.swift Tests/Reminders/Fakes.swift \
    Tests/Isolation/*.swift -o "$work/checks"
"$work/checks"
