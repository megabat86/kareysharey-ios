#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors KareySharey/Service/Models.swift \
    KareySharey/Upcoming/UpcomingAgenda.swift KareySharey/Widget/*.swift \
    Tests/Widget/WidgetChecks.swift -o "$work/widget"
"$work/widget"
