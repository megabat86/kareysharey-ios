# KareySharey iOS

Native SwiftUI app, iOS 17+, iPhone only. Bundle ID `com.kareysharey.app`.

- No `.xcodeproj` is committed. Edit `project.yml`; XcodeGen generates the project in CI.
- CI is Codemagic (`codemagic.yaml`, workflow `ios-testflight`): XcodeGen, signing from Codemagic's code signing identities, build, upload to TestFlight.
- There is no Mac. Code can't be compiled locally, so keep changes small and conservative, and read the Codemagic build log when a build fails.
- The repo is public. Never commit keys, certificates, profiles, tokens or real account data.
- The app is free and launches with no in-app purchases.
- Design source: the design canvas and feature spec on claude.ai (see Cole's register). Palette lives in `KareySharey/Theme.swift`: cloud blue ground, warm yellow buttons.
- Karen is she/her, always.
- Current state (11/26/26): shell only, sample data, no sign-in and no network calls. Upcoming logs a dose through a confirm sheet (time, amount) and can add a medication.
