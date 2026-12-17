# KareySharey for iPhone

The native app for KareySharey: pet medical records, doses, the photo Factory and the calculators in one place. Free to anyone.

Upcoming uses the signed-in pet’s schedule and dose history. Each group spans up to 60 minutes from the first scheduled time. Individual times remain visible. Review the checked entries, add another if needed and confirm only doses already given. As-needed doses are never selected automatically.

The app saves the selection once on the device, then reconciles each dose separately with the owner API. Unchecked entries retain their reminders. Entries needing review stay visible in Upcoming.

## How it builds

There is no Xcode project in the repo. `project.yml` describes it and XcodeGen creates it at build time.

Codemagic builds on every run of the `ios-testflight` workflow (`codemagic.yaml`) and uploads the result to TestFlight. Signing files are kept in Codemagic, not here.

To build on a Mac: install XcodeGen (`brew install xcodegen`), run `xcodegen generate`, and open `KareySharey.xcodeproj`.

## Review and export

Upcoming reads the signed-in pet’s linked reminder state and all recorded administrations. The product strength, usual dose and amount actually given are separate values. A schedule edit requires a connection. A new administration can wait in the protected device journal until both its key and details have been verified.

History opens as a table in portrait or a scrollable timeline in landscape. Export builds a PDF on this device. A user can save it to Files, share it or review it in Mail. The report uses confirmed history and labels missing amounts.

Records and the emergency card use the signed-in pet’s owner data. Factory respects gallery privacy filtering. Calculators run the original online tools in isolated in-app views, without sharing the owner token.

## Lab history

Open Records and choose Labs. Panels include test results from every record category. Tap a result to see its trend, or switch to By test to find the latest result for each test and unit. A tap or drag on the plot selects a date. The chart uses the latest complete reference interval for shading. Each history row uses the interval saved with that result. Text and missing values stay in the list. Open a row to review the report and its attachments.

The lab tests use synthetic records. Run them from the project root with Swift.

    swiftc -swift-version 5 KareySharey/Service/*.swift KareySharey/Views/RecordsService.swift KareySharey/Views/LabSeries.swift Tests/Labs/LabChecks.swift -o /tmp/labchecks
    /tmp/labchecks

## ER vaccination and prevention status

The ER card groups vaccination names, excludes unrecognized lines, and combines current due dates with tracked preventatives. The table shows the item, next due date and current status. All original entries remain in Records. Open the certificate preview to review the document, optionally remove owner contact details, save to Files or share.

    swiftc -swift-version 5 KareySharey/Service/*.swift KareySharey/Views/RecordsService.swift KareySharey/Views/LabSeries.swift KareySharey/Views/ERProfile.swift KareySharey/Views/ERPrevention.swift Tests/ER/ERChecks.swift -o /tmp/erchecks
    /tmp/erchecks

## Verify a TestFlight release

The person icon opens Account. The version, installed build number and abbreviated source revision appear below the pet selector. This lets testers identify the app that is actually open.

Codemagic stamps the checkout before XcodeGen. It inspects the exported executable for the revision and the in-app Records, Factory and calculator identifiers. Only a matching package is moved to the publishing folder. These checks complement on-device testing. They do not exercise live services or screen taps.

    python3 -B -m unittest discover -s Tests/Packaging
    swiftc KareySharey/ReleaseInfo.swift Tests/Navigation/NavigationChecks.swift -o /tmp/navchecks
    /tmp/navchecks
