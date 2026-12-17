# KareySharey for iPhone

The native app for KareySharey: pet medical records, doses, the photo Factory and the calculators in one place. Free to anyone.

Upcoming uses the signed-in pet’s schedule and dose history. Each group spans up to 60 minutes from the first scheduled time. Individual times remain visible. Review the checked entries, add another if needed and confirm only doses already given. As-needed doses are never selected automatically.

The app saves the selection once on the device, then reconciles each dose separately with the owner API. Unchecked entries retain their reminders. Entries needing review stay visible in Upcoming.

## How it builds

There is no Xcode project in the repo. `project.yml` describes it and XcodeGen creates it at build time.

Codemagic builds on every run of the `ios-testflight` workflow (`codemagic.yaml`) and uploads the result to TestFlight. Signing files are kept in Codemagic, not here.

To build on a Mac: install XcodeGen (`brew install xcodegen`), run `xcodegen generate`, and open `KareySharey.xcodeproj`.
