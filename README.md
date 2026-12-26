# Hud Golf World

An offline, single-player iPhone and iPad golf game for Hudson. This build is **Calm Beach**, the opening 90 m par 3 in Hawaii. The game launches at the tee and saves each shot locally. You can finish the hole, see the scorecard and play again to improve your best.

## Run in Xcode

1. Open **HudGolfWorld.xcodeproj** on a Mac with Xcode 16 or newer. The app targets iOS 17 and later. All assets are bundled and there are no package dependencies.
2. Choose the **HudGolfWorld** scheme and an iPhone or iPad simulator. Press **⌘R**.
3. To play on a device, select the app target, open **Signing & Capabilities**, choose your development team, and use a unique bundle identifier if needed. Select the device and run. Keep its bundle identifier stable across updates.

For TestFlight, use a current App Store Connect supported Xcode version, create an app record with that identifier, choose a generic iOS device, then use **Product → Archive** and distribute through App Store Connect. Manage installation through an eligible adult tester. Each TestFlight build expires after 90 days. Installation and updates need connectivity. The installed game itself uses no backend, game account, ads or telemetry.

## Play a hole

- **Aim** by dragging across the top half of the course. Drag up for a longer target or down for a shorter one. Use the scope button to reset. The flag distance and estimated shot length are separate.
- **Pull** down from the ball. A small haptic marks the target power zone. Hold to watch the pointer, then release in the green. Slide back to the start before lifting to cancel.
- **Putt** the same way. The game chooses an iron, wedge or putter by distance and surface. The suggested tee shot leaves a short putt. Aim slightly farther for a chance at an ace.
- **Pause** to turn on timing help, switch between Forest Green and Lime Stripe, or restart the hole. Timing help keeps the pointer centered. Enable Reduce Motion in iOS for a steadier camera.
- **Skip** jumps to the end of a shot without changing the result. Water costs a stroke and returns the ball to its last lie. Finishing preserves your best score across replays.

## Verify

Run `./Tests/run.sh` with a C99 compiler and Swift 5.9+ on macOS or Linux. This builds the same C physics and Swift round and camera logic the app uses. It also parses the SwiftUI and SceneKit files. To compile against the iOS SDK without device signing, run this on the Mac.

```sh
xcodebuild -project HudGolfWorld.xcodeproj -scheme HudGolfWorld -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

For a device check, go into airplane mode after installation. Cancel a pull, play a straight drive with timing help, putt out, and replay. Try a wide miss, skip the flight, relaunch and check the ball and stroke count. Confirm the camera tracks the first bounce, the cup stays visible on short putts, and the swing fits on both device sizes.

## Project guide

- `Core/Golf.c` simulates ballistic flight, drag, impact energy loss, roll and cup capture at 120 Hz. The guide and playback use the same simulation.
- `HudGolfWorld/Game.swift` handles shot setup, timing, sampling, the score and the camera poses.
- `HudGolfWorld/Island.swift` generates the course geometry. `CourseScene.swift` displays it with SceneKit.
- `HudGolfWorld/HoleView.swift` contains the SwiftUI controls, wardrobe, local progress and scorecard.

This first milestone is a solo hole. Rivals, rewards, a world map and additional courses are future work.
