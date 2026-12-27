# Doodle Drawer

A drawing app for iPad, made for one very important artist.

- **Tools:** pencil, pen, marker, paint, sparkle, eraser, blend, fill bucket, select. Each brush has several tips, with size and solidness sliders.
- **Sparkle:** metallic, glitter and shimmer versions of whatever colour is picked, plus rainbow. The fill bucket can pour them too.
- **Shapes:** 20 of them, from circles to clouds, outlined or filled, in any of the pencil, pen, marker, paint or sparkle styles. Drag to size one, or tap to drop one.
- **Blend:** smudge or soften, from barely to very blendy.
- **Layers:** up to 8. Hide, fade, reorder, duplicate, merge, clear.
- **Cut, copy, paste:** lasso or box, then drag, pinch and turn. Works between doodles and with pictures copied from other apps.
- **Fingers:** slow strokes come out bolder and quick ones lighter.
- **Apple Pencil (optional):** pressure and tilt. The first time a Pencil touches the canvas, finger drawing turns off so resting hands don't leave marks. A button then appears at the top to turn it back on.
- **Any way up:** works in portrait and landscape. A new doodle gets a page to match how the iPad is held, and keeps that shape when it's turned.
- Two fingers zoom and move the page. Doodles save themselves.

## Putting it on an iPad

The app runs on iPadOS 17 and later. You need a Mac with an Xcode at least as new as the iPad: Xcode 26 for iPadOS 26.

1. Open `DoodleDrawer.xcodeproj`.
2. Select the DoodleDrawer target, then **Signing & Capabilities**, and choose your team. A free Apple ID works, but the app then stops opening after 7 days until you run it again from Xcode. A paid developer account lasts a year, or use TestFlight.
3. On the iPad, turn on **Settings > Privacy & Security > Developer Mode**.
4. Plug the iPad in, pick it at the top of Xcode and press Run.

## Layout

- `DoodleEngine/`: the painting engine. Plain Swift with no Apple UI frameworks, so it builds and tests on Linux too: `swift test --package-path DoodleEngine`.
- `DoodleDrawer/`: the app. SwiftUI around a Metal view that displays the engine's picture.
- `DoodleDrawerUITests/`: drives the real app in a simulator.

Brushes are plain data in `DoodleEngine/Sources/DoodleEngine/Brush.swift`; adding a tip is a few lines there.
