# PunchMark

[![iOS tests](https://github.com/keremsek99-wq/punchmark-ios/actions/workflows/ios-check.yml/badge.svg)](https://github.com/keremsek99-wq/punchmark-ios/actions/workflows/ios-check.yml)

SwiftUI · iPhone · iOS 17+ · 0.3.0

PunchMark tracks construction punch lists from the first inspection through the repair check. Each finding can include a location, trade, due date, annotated photos and a repair record.

## Try a recheck

1. Select **Explore a sample project** and start a recheck in **West Pier renovation**.
2. Open **#002 · Repair chipped tile**. Choose **Try sample repair photo**, then **Mark closed & save**.
3. Select **This walk** to see the changed item. Open **Report** and check the scope before exporting a PDF, Excel workbook or CSV.

Project records, rechecks and report exports are free. **Trade briefs** is the optional Pro feature. It groups outstanding work by trade and deadline. To see the tile in a brief, choose **Through today** and **Stoneworks** before closing it.

Photos and inspection records are stored on the device. Reports can include names, photos and signatures. Review the selected records before sharing. Test camera capture and optional on-device dictation on a physical iPhone.

## Run locally

1. Open [PunchMark.xcodeproj](PunchMark.xcodeproj) in Xcode on macOS. Select the **PunchMark** scheme and an iPhone simulator running iOS 17 or later.
2. Press **⌘R** to run or **⌘U** to run the [XCTest suite](Tests).
3. To test the one-time Pro purchase locally, check **Edit Scheme → Run → Options → StoreKit Configuration** and select [Pro.storekit](Pro.storekit). Use **Restore purchases** to check access after relaunch.

For a separate Turkish browser demo, download [PunchMark.html](preview/PunchMark.html) and open it in a browser with JavaScript enabled. The demo and the iOS app have independent local data.

## Checks

Run `python3 tools/check.py` to validate the project and purchase configuration. GitHub Actions runs these checks and the XCTest suite on an iPhone simulator for pushes and pull requests to `main`.

With Node.js 22 or newer, run `node --test tools/*.test.cjs` for the browser demo tests. These tests use only built-in Node modules.

## Release checks and internal testing

The app uses `com.keremsekerci.punchmark` and a single non-consumable product, `com.keremsekerci.punchmark.pro`. Confirm the explicit identifier, App Store Connect record and purchase in the Apple team account before testing transactions. The local StoreKit catalog only affects Xcode's Debug launch.

The regular [iOS workflow](.github/workflows/ios-check.yml) builds an unsigned iPhone Release archive, checks its contents and runs simulator tests. The `PunchMark-launch` artifact shows a fresh simulator launch and expires after 14 days. Signing credentials and distribution binaries are excluded from these artifacts.

The separate [TestFlight workflow](.github/workflows/testflight.yml) runs manually on `main`. Restrict the `testflight` environment to `main` with a trusted reviewer before adding credentials. Use a current Apple Distribution identity and a separate App Store profile for this exact app.

| Environment secret | Value |
| --- | --- |
| `IOS_DIST_P12_BASE64` | Base64-encoded distribution certificate and private key in PKCS#12 format |
| `IOS_DIST_P12_PASSWORD` | Password for the PKCS#12 file |
| `PROFILE_APP_BASE64` | Base64-encoded distribution provisioning profile matching this app and certificate |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | Team App Store Connect API key ID, issuer ID and base64-encoded private key for upload only |

Start with `export-only` and an unused build number. The temporary runner verifies the signed archive, exports an IPA and discards it. Select `upload-internal` only when ready to send a build to Apple. It requests internal testing only. Check processing and tester access in App Store Connect. This workflow does not submit to App Review or invite testers.

**First device check** — Test the camera and dictation with access allowed and denied, close a finding with a recheck photo and open its PDF and Excel exports.
