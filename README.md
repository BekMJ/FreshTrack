# FreshTrack

A personal iOS app for keeping track of what's in the fridge, freezer and pantry, so food gets eaten before it goes bad.

- **Add food** by typing a name, scanning a barcode (looked up on Open Food Facts), or photographing a grocery receipt. Receipts are read on the phone with Apple's text recognition; nothing is uploaded.
- **Shelf-life guesses** fill in where it goes and how long it keeps. Fixes you make to scanned barcodes and receipt lines are remembered.
- **Going-bad alerts**: a morning heads-up, a warning ahead of each item's date, and a nudge the day after. Alerts have Used it / Still good (+2 days) / Tossed it buttons.

SwiftUI + SwiftData, iOS 17+. Open `FreshTrack.xcodeproj` in Xcode, choose your signing team, and run.

`tools/make-icon.swift` redraws the app icon: `swift tools/make-icon.swift`, then copy `AppIcon.png` into `FreshTrack/Assets.xcassets/AppIcon.appiconset/`.
