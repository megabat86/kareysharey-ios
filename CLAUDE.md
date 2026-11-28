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

## Sign-in plan (Cole's rulings, 11/28/26)

- One landing page. Sign in with Apple sits at the top.
- Below it, email. An email that matches an owner shows that owner's pets as pills to pick from. Showing pet names before sign-in is Cole's call and is fine.
- After picking a pet: the owner password, or a text code to the phone on file with no password.
- Signing in returns the KareySharey Worker's existing 30-day pet-owner session. The app keeps it in the Keychain and reopens with Face ID.
- Worker routes still to build: email lookup, text code send and check, Sign in with Apple check and link.
- Account deletion is an Apple requirement and is not built yet. It must also revoke the Sign in with Apple grant on Apple's side.
- Karen already has an owner password.
