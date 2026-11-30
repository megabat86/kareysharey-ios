# KareySharey iOS

Native SwiftUI app, iOS 17+, iPhone only. Bundle ID `com.kareysharey.app`.

- No `.xcodeproj` is committed. Edit `project.yml`; XcodeGen generates the project in CI.
- CI is Codemagic (`codemagic.yaml`, workflow `ios-testflight`): XcodeGen, signing from Codemagic's code signing identities, build, upload to TestFlight.
- There is no Mac. Code can't be compiled locally, so keep changes small and conservative, and read the Codemagic build log when a build fails.
- The repo is public. Never commit keys, certificates, profiles, tokens or real account data.
- The app is free and launches with no in-app purchases.
- Design source: the design canvas and feature spec on claude.ai (see Cole's register). Palette lives in `KareySharey/Theme.swift`: cloud blue ground, warm yellow buttons.
- Karen is she/her, always.
- Current state (11/29/26): real sign-in (`KareySharey/Account/`: Apple, email → pet pills → password or six-box text code), token in the Keychain, Face ID on reopen, account sheet with pet switch and sign out. The tabs still show sample data. Starting a new pet works too (`SignUpForm`: live address, inbox and existing-email checks; Apple-started accounts pass the ticket). Continue on an email with no account opens that form right under the email field (Cole 11/29/26); fixing the email and tapping Continue again swaps back to the pet pills. Account › Sign-in & security (`SecurityView.swift`) has devices, password, Apple link and delete, with a sign-in-again sheet (`ReauthSheet`) when the Worker answers `code:"reauth"`. Upcoming logs a dose through a confirm sheet (time, amount) and can add a medication.

## Sign-in (Cole's rulings 11/28–29/26; the server side is built in the KareySharey Worker)

- One sign-in sheet, the same as the website: Sign in with Apple at the top, then email. The owner's pets slide down as pills (pet names before sign-in is Cole's call), then the password or a text code to the phone on file, no password needed.
- Apple with several pets: the pills slide down under the button with the most recent pet picked; Open or pick another.
- Worker routes the app calls (send `X-KS-Client: ios` so sessions idle out at 90 days instead of 30):
  - `GET /api/public/apple/start` returns a single-use nonce; pass it as the Apple request's nonce, unhashed.
  - `POST /api/public/apple {idToken, code, name}` returns `{status:"ok", token, slug, pets}` or `{status:"unlinked", appleTicket, appleEmail, privateEmail}`. Unlinked: sign in once with password or code, passing `appleTicket`, or start a new pet via signup with `appleTicket`. Every account still needs a password (Cole 11/29/26).
  - Text codes: six boxes, digits only, submitted once all six are filled. One box is highlighted: tap highlights a box, a digit overwrites it and moves right, Delete clears it and, on an empty box, steps left and clears that one (Cole's corrected spec, 11/29/26). The website's `src/components/CodeBoxes.jsx` matches. 5 wrong codes pause text codes for that number for an hour (429, `code:"code_locked"`, `lockedUntil`); the password still works.
  - `POST /api/public/lookup {email}` returns pets and methods; `POST /api/public/login {pet, password, appleTicket?}`; `POST /api/public/login/code {pet}` + `/check {pet, code, appleTicket?}`.
  - Every sign-in returns a revocable session token. Keep it in the Keychain, reopen with Face ID, and send it as `X-Owner-Token`. A 401 with `code:"signed_out"` means it was revoked: show sign-in.
  - Account › Sign-in & security: `GET /api/owner/sessions`, `DELETE /api/owner/sessions/:id`, `POST /api/owner/signout`, `/signout-all`, `/password`, `POST|DELETE /api/owner/apple/link`.
  - Delete: `POST /api/owner/delete {scope:"pet"|"account", confirm:true}`. It needs a sign-in from the last 15 minutes, otherwise the app asks to sign in again first. Karen is locked against deletion.
- Apple setup (done 11/29/26): Sign in with Apple is on for `com.kareysharey.app`; the website uses Services ID `com.kareysharey.web` under it; Codemagic signs with the regenerated profile `ks_appstore_siwa`. The old `ks_appstore` profile in Codemagic is stale and unused.
- Codemagic's GitHub webhook was missing until 11/29/26, so builds 2+ start on push from then.
