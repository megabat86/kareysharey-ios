# KareySharey for iPhone

The native app for KareySharey: pet medical records, doses, the photo Factory and the calculators in one place. Free to anyone.

This first version is the shell: the five tabs, the shared top bar, and a working Upcoming dose list on sample data. It does not yet sign in or talk to a KareySharey account.

## How it builds

There is no Xcode project in the repo. `project.yml` describes it and XcodeGen creates it at build time.

Codemagic builds on every run of the `ios-testflight` workflow (`codemagic.yaml`) and uploads the result to TestFlight. Signing files are kept in Codemagic, not here.

To build on a Mac: install XcodeGen (`brew install xcodegen`), run `xcodegen generate`, and open `KareySharey.xcodeproj`.
