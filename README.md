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

**Home** lists every verified pet under Feeding time and Meds. Fed records the scheduled amounts for the named pets due. Tapping a 30-hour catch-up amount logs only that pet’s adjusted portion. Log meds rechecks the displayed rounds before saving each pet’s entries. Undo covers the group. Each pet has its own Factory, Records & Labs and Meals links. With two pets, tap the name to switch, or hold for 1.5 seconds to open Account.

**Account → Add pet** creates a sibling on the signed-in account. The app checks the owner's family list before offering the new pet for selection. If the result is unclear, Refresh pets checks membership without submitting the form again. The original pet stays open.

**Upcoming → bell** controls the open pet's medication alerts. Each pet keeps the last server-provided next dose and any manual 25-minute snooze. Home uses separate in-memory sessions to refresh family schedules. Each pet keeps a separate dose journal.

**Home or Upcoming → Meals** shows the last feeding, today’s scheduled meals and a dated history. Tap Log or a notification to record a feeding. Tap the pencil beside a scheduled time to move that daily meal, or the pencil beside Fed to correct the actual feeding time. Record the actual time, optional grams, calories and a note. Tap **Use planned portion** to copy the plan when appropriate. An extra meal needs no schedule. Use Edit meal to change portions and notes or delete the entry. History follows the actual feeding date, even after midnight. Totals identify how many meals have each measurement.

**Meals → Meal plan** sets one to four times per day. Set grams, calories, both or neither under **Per meal**, or use **Daily foods** for a detailed menu. A meal alert shows the pet, scheduled time, planned serving when known and the last recorded feeding. An unlogged meal gets one follow-up after 45 minutes by default. Set the interval from 1 to 1,440 minutes. A manual snooze replaces that follow-up. Logging the meal clears it. The other meal times stay fixed.

**Calculators → Feeding planner → Review meals** copies the displayed foods, daily grams, calories, available grams per cup, extras budget and target into a draft. Check any example values before saving. The app preserves existing meal times and reminder preferences. It splits daily food equally and counts extras separately. US cups and tablespoons convert by volume. Weight conversion uses the specific food's grams per cup. In Daily foods, changing the calorie target recalculates daily and per-meal amounts after extras, preserving each food’s calorie share. Expand Food details to edit the calorie rates, density or shares.

The **Calorie guide** uses edited profile fields and asks for missing inputs. It offers starting estimates for healthy dogs and cats. Growth uses expected adult size for puppies when available. Age, activity, reproductive status and published breed examples are separate points of comparison. The guide covers pregnancy and nursing within the supported stages and allows a vet's target to be entered manually. Sources include [FEDIAF 2025, tables VII-6 through VII-10](https://europeanpetfood.org/wp-content/uploads/2025/09/FEDIAF-Nutritional-Guidelines_2025.pdf#page=54) and the [Merck Veterinary Manual energy table](https://www.merckvetmanual.com/multimedia/table/daily-maintenance-energy-requirements-for-dogs-and-cats). Applying a number to the web planner requires an explicit tap. No session or saved menu is sent to the web view.

### Storage and routing

The device-only Keychain holds a versioned reminder book. A matching v1 plan migrates with its original request IDs. A verified family switch changes the active pet and closes the prior dose journal. Other pets' alerts stay scheduled. A family refresh prunes removed pets. Meals and meal plans use the signed-in pet’s KareySharey Records. The website shows them under Records as Meal and Meal plan. These records have the same public visibility as other nonfinancial records. Existing on-device history stays local until the owner chooses Import earlier meals for that pet. Saving a new plan publishes the updated plan.

Protected per-pet files keep an offline cache and the last verified versions. Opening Meals, returning to the app and saving changes request a sync. The app compares local edits with the last confirmed and current online values, reads back writes, and flags conflicting edits. A lost reply is reconciled by the entry’s stable ID before another create. Use Retry sync when offline or after resolving a duplicate in Records. The API has no conditional writes, so simultaneous updates between the read and write can still race.

Signing out or losing a session clears scheduled alerts. Signing back in restores meals for the authenticated pet and reactivates saved plans for verified family members. Confirmed pet or account deletion removes the corresponding local meals. The device budget is 64 requests including unrelated alerts. Medication requests take priority and Upcoming surfaces scheduling errors.

Medication alerts and snoozes show the pet and medication names and the saved usual dose when available. Open each pet after upgrading to refresh pending alerts. A change to the name or usual dose updates the alert while preserving the scheduled time and any snooze. Meal alerts use a random slot identifier and dated follow-ups. Alerts contain no tokens. The app schedules up to a week of follow-ups in advance and replenishes them when it opens, refreshes or logs a meal. An early feeding replaces the repeating alert for that slot with dated reminders for the coming week until the next refresh after the skipped time. After unlocking, a reminder for another pet offers a switch. The server must return that pet's identity before a review can open. A notification cannot log a dose. Local grouped logging cancels the selected alerts on durable save. Undo restores alerts for unchanged events only.

### Regression checks

Run the synthetic Swift suites on macOS or Linux with Swift 6 in Swift 5 mode.

    sh Tests/check-reminders.sh

The session and notification suites compile temporary copies with platform adapters replaced by in-memory doubles. They do not contact an owner service, use a device Keychain or exercise iOS notification delivery. The optional browser test uses Playwright with a local copy of the public feeding planner containing index.html, app.js and foods.js.

    python3 -B Tests/Calculators/check_planner.py /path/to/local/planner

Before release, build with XcodeGen and Xcode on a Mac. Use a test account with two pets and overlapping medication IDs. Verify a cold notification tap before unlock, a switch during Undo, and a denied notification permission. Confirm the meal preview, a tap to log, automatic follow-up cancellation, an overnight feeding and restoration after signing back in. Check the planner import in WKWebView, including a manual unit and a locale with decimal commas. Verify Add pet with a test account and a duplicate address.


## Factory photo viewer

Open a photo from Home or Factory. The viewer shows the filename, capture date when available, place, pixel dimensions and file size. Info includes the published notes, archive metadata, ratings, direct link and camera details when the original contains them. An undated file stays undated. Web opens that photo, using the browser JPEG when the original is HEIC. Browse The Factory opens the gallery separately.

Save downloads the original for Photos or Files. The app asks for add-only Photos permission when saving there. A preview-only image is labeled explicitly. Copy original link and Share link use the filtered archive’s resource URL without owner credentials.

    swiftc -swift-version 5 KareySharey/Service/*.swift KareySharey/Views/FactoryLanguage.swift KareySharey/Views/FactoryArchive.swift Tests/Factory/CaptionChecks.swift -o /tmp/factory-checks
    /tmp/factory-checks

## Meals & meds widget

The small family opens medication or meal review. Medium and large show a timestamped summary from the last app sync. A link never writes a dose or meal. Review the current pets and amounts in the app, then tap the logging button. The shared snapshot contains display fields only, expires after 24 hours, and clears at sign-out.

The app ID com.kareysharey.app and widget ID com.kareysharey.app.CareWidget both need the App Group group.com.kareysharey.app. Install App Store profiles for both identifiers in Codemagic. The build writes widget-status.txt with included or omitted. When the profiles are missing the shared grant, the export is app-only. The release check verifies the widget extension and review URL scheme in included builds.

Run sh Tests/Widget/check.sh and python3 -B -m unittest discover -s Tests/Packaging. On a signed device, test both links in each size with the app open and after a cold unlock. Cancel must leave both histories untouched. Check an individual catch-up, a shared feeding, a dose and Undo, a removed pet, and sign-out.
