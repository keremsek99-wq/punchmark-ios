# PunchMark

[![iOS tests](https://github.com/keremsek99-wq/punchmark-ios/actions/workflows/ios-check.yml/badge.svg)](https://github.com/keremsek99-wq/punchmark-ios/actions/workflows/ios-check.yml)

SwiftUI · iPhone · iOS 17+ · 0.8.0 (8)

PunchMark tracks construction punch lists from the first inspection through the repair check. Each finding can include a location, trade, due date, annotated photos and a repair record.

## Log a finding and close it

1. Tap **Log first finding**. Keep the suggested **Project name** or enter your own.
2. Choose **Repair chip** and **Lobby**. You can add a trade, photo or due date. Tap **Save finding** to create the project and its first finding together.
3. After the repair, open the finding in **Follow-up**. Add an optional photo or note, then tap **Mark closed & save**.

When you return, open the project and tap **Add finding** or **Start recheck**. During a walk, **Save & add next** carries the room and trade into a new finding. One project of your own is free, with unlimited findings, rechecks and PDF reports. The sample does not count.

## Review work across projects

Tap **Follow-up** beside the project count to see active findings across your sites. Overdue items come first, followed by urgent items, work due today and other open items. Each finding appears once. Search by project, room, trade or finding number. The project name stays visible when you open a finding. **Mark closed & save** takes it off this list and keeps its photos, notes and history in the original project. The sample project stays separate.

Photos and inspection records stay on the device. Reports can include names, photos and signatures. Review the selected findings before sharing.

## Try Trade briefs

On the projects screen, tap the info icon and choose **Privacy & purchases → Preview Trade briefs**. Projects with an open finding assigned to a trade also show **Trade briefs**. Tap **Include the next 7 days** to expand the sample tile crew list, then **Through today** to narrow it. The example is free. Tap **Continue free** to leave it.

The Pro offer appears once, after you close the first PDF report of your own project. **Continue free** returns to the project.

A one-time Pro purchase (USD 19.99) unlocks unlimited projects, Excel and CSV exports and trade briefs. Briefs let you group open work by trade and deadline, check overdue items and preview the text before sharing it with a crew.

A pending approval stays visible when you close and reopen the offer during the session. If a request was declined, the recheck only looks for existing access. It does not initiate another purchase.

## Run locally

1. Open [PunchMark.xcodeproj](PunchMark.xcodeproj) in Xcode on macOS. Select the **PunchMark** scheme and an iPhone simulator running iOS 17 or later.
2. Press **⌘R** to run or **⌘U** to run the [XCTest suite](Tests).
3. To simulate the one-time purchase, open **Edit Scheme → Run → Options → StoreKit Configuration** and select [Pro.storekit](Pro.storekit). Use **Restore purchases** to check access after relaunch.

Open the downloaded [Turkish browser demo](preview/PunchMark.html) with JavaScript enabled. It stores data separately from the iOS app.

## App Store review requests

Saving a new finding or closing an existing one counts. Routine edits and work in the sample project are excluded.

The [review logic](Sources/ProAccess.swift) requires four completions at least 30 seconds apart and 24 hours since the first. It pauses for 15 minutes in the current session after viewing an offer or interacting with checkout and waits for a quiet moment with no keyboard, modal or purchase in progress. Requests are limited to one per version, at least 120 days apart, and three per rolling year. StoreKit decides whether to show a prompt. TestFlight suppresses it.

## Checks

`--preview-limit` opens the screen where the free edition ends.

Run `python3 tools/check.py` to validate the project and StoreKit settings. Test the browser demo with `node --test tools/*.test.cjs` on Node.js 22+.

On pushes and pull requests to `main`, the [iOS workflow](.github/workflows/ios-check.yml) runs both checks, verifies an unsigned iPhone Release archive and runs XCTest on a simulator. The `PunchMark-launch` artifact keeps four screenshots for 14 days. `PunchMark.png` shows first launch, `PunchMark-return.png` shows a return visit and `PunchMark-pro.png` shows the Pro example. To open that screen directly, pass `--preview-pro` to a Debug build in Simulator.

To inspect the returning user experience, launch a Debug simulator build with `--preview-return`. This opens Follow-up with two example sites in a fresh temporary directory. The normal project register is untouched.

## Release checks and internal testing

Before external testing, verify the app record for `com.keremsekerci.punchmark` and the non-consumable product `com.keremsekerci.punchmark.pro` in App Store Connect. Xcode’s local catalog applies only to Debug launches.

Run the [TestFlight workflow](.github/workflows/testflight.yml) manually on `main`. Restrict the `testflight` environment to `main` with a trusted reviewer before adding these credentials.

| Environment secret | Value |
| --- | --- |
| `IOS_DIST_P12_BASE64` | Apple Distribution certificate and private key as base64-encoded PKCS#12 |
| `IOS_DIST_P12_PASSWORD` | Password for the PKCS#12 file |
| `PROFILE_APP_BASE64` | Base64-encoded App Store provisioning profile for this app and certificate |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | Team App Store Connect API key ID, issuer ID and base64-encoded private key for upload only |

Use an unused build number. `export-only` verifies the signed archive, exports an IPA and discards it. `upload-internal` sends the build to Apple for internal testing. Check processing and manage testers in App Store Connect. The workflow neither invites testers nor submits to App Review.

**First device check** — Test the camera and dictation with access allowed and denied, close a finding with a recheck photo and open its PDF and Excel exports.
