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

## Family reminders and meals

**Account → Add pet** creates a sibling on the signed-in account. The app checks the owner's family list before offering the new pet for selection. If the result is unclear, Refresh pets checks membership without submitting the form again. The original pet stays open.

**Upcoming → bell** controls the open pet's medication alerts. Each pet keeps the last server-provided next dose and any manual 25-minute snooze. Open each pet to load its schedule or pick up changes made elsewhere. The app never fabricates subsequent dose times or keeps another pet's session token for background reads.

**Upcoming → Feeding** lets you set 1–4 different local times per day. Each meal has one daily alert and one optional snooze per occurrence. The snooze defaults to 45 minutes and is editable from 1 to 1,440 minutes for each pet. Snoozing leaves the other meals at their regular times. Turning meal alerts off keeps the saved menu on the phone. Saving a meal plan does not record a dose or a feeding.

**Calculators → Feeding planner → Review meals** copies the displayed foods, daily grams, calories, available grams per cup, extras budget and target into a draft. Check any example values before saving. The app preserves existing meal times and reminder preferences. It splits daily food equally and counts extras separately. US cups and tablespoons convert by volume. Weight conversion uses the specific food's grams per cup. For other units, enter the daily amount and kcal per unit. Changing the calorie target alone leaves portions unchanged.

The **Calorie guide** uses edited profile fields and asks for missing inputs. It offers starting estimates for healthy dogs and cats. Growth uses expected adult size for puppies when available. Age, activity, reproductive status and published breed examples are separate points of comparison. The guide covers pregnancy and nursing within the supported stages and allows a vet's target to be entered manually. Sources include [FEDIAF 2025, tables VII-6 through VII-10](https://europeanpetfood.org/wp-content/uploads/2025/09/FEDIAF-Nutritional-Guidelines_2025.pdf#page=54) and the [Merck Veterinary Manual energy table](https://www.merckvetmanual.com/multimedia/table/daily-maintenance-energy-requirements-for-dogs-and-cats). Applying a number to the web planner requires an explicit tap. No session or saved menu is sent to the web view.

### Storage and routing

The device-only Keychain holds a versioned reminder book. A matching v1 plan migrates with its original request IDs. A verified family switch changes the active pet and closes the prior dose journal. Other pets' alerts stay scheduled. A family refresh prunes removed pets. Signing out, a revoked session or a fresh account sign-in clears all local reminder plans and menus. The device budget is 64 requests including unrelated alerts. Medication requests take priority and Upcoming surfaces scheduling errors.

Notifications use generic text and opaque random IDs. After unlocking, a reminder for another pet offers a switch. The server must return that pet's identity before a review can open. A notification cannot log a dose. Local grouped logging cancels the selected alerts on durable save. Undo restores alerts for unchanged events only.

### Regression checks

Run the synthetic Swift suites on macOS or Linux with Swift 6 in Swift 5 mode.

    sh Tests/check-reminders.sh

The session and notification suites compile temporary copies with platform adapters replaced by in-memory doubles. They do not contact an owner service, use a device Keychain or exercise iOS notification delivery. The optional browser test uses Playwright with a local copy of the public feeding planner containing index.html, app.js and foods.js.

    python3 -B Tests/Calculators/check_planner.py /path/to/local/planner

Before release, build with XcodeGen and Xcode on a Mac. Use a test account with two pets and overlapping medication IDs. Verify a cold notification tap before unlock, a switch during Undo, and a denied notification permission. Confirm one daily meal occurrence per slot, one snooze, generic lock-screen copy, and cleanup after sign-out. Check the planner import in WKWebView, including a manual unit and a locale with decimal commas. Verify Add pet with a test account and a duplicate address.
