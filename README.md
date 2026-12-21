# Doodle Drawer

A drawing app for iPad, made for one very important artist.

- **Tools:** pencil, pen, marker, paint, sparkle, eraser, blend, fill bucket, select. Each brush has several tips, with size and see-through sliders.
- **Blend:** smudge or soften, from barely to very blendy.
- **Layers:** up to 8. Hide, fade, reorder, duplicate, merge, clear.
- **Cut, copy, paste:** lasso or box, then drag, pinch and turn. Works between doodles and with pictures copied from other apps.
- **Apple Pencil:** pressure and tilt. The first time a Pencil touches the canvas, finger drawing turns off so resting hands don't leave marks. The button at the top turns it back on.
- Two fingers zoom and move the page. Doodles save themselves.

## Putting it on an iPad

Needs a Mac with Xcode 16 or newer. The app runs on iPadOS 17 and later.

1. Open `DoodleDrawer.xcodeproj`.
2. Select the DoodleDrawer target, then **Signing & Capabilities**, and choose your team. A free Apple ID works, but the app then stops opening after 7 days until you run it again from Xcode. A paid developer account lasts a year, or use TestFlight.
3. On the iPad, turn on **Settings > Privacy & Security > Developer Mode**.
4. Plug the iPad in, pick it at the top of Xcode and press Run.

## Layout

- `DoodleEngine/`: the painting engine. Plain Swift with no Apple UI frameworks, so it builds and tests on Linux too: `swift test --package-path DoodleEngine`.
- `DoodleDrawer/`: the app. SwiftUI around a Metal view that displays the engine's picture.
- `DoodleDrawerUITests/`: drives the real app in a simulator.

Brushes are plain data in `DoodleEngine/Sources/DoodleEngine/Brush.swift`; adding a tip is a few lines there.
