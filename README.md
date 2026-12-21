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
