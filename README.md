# Hud Golf World

A single-player golf game for iPhone and iPad. Courses, art and saved games live on the device. There are no network services, accounts, ads or package dependencies.

## Play a round

Choose **Play golf**, tap anywhere on **Hawaii**, then choose **3**, **6** or **9** holes and **Tee off**. Tap a locked destination to preview its holes and see which round to finish first.

The short loop plays holes 1–3, the six-hole round adds 4–6, and the full course adds 7–9. Every trio includes one par 3, one par 4 and one par 5, for round pars of 12, 24 and 36. Finish any length to open the next destination. Each destination and length has its own best score.

| Order | Destination | Course | Scenery |
| --- | --- | --- | --- |
| 1 | Hawaii | Skipper’s Cove | Lighthouse, palms and turquoise surf |
| 2 | Rainforest | Fern Falls | Jungle canopies and twin waterfalls |
| 3 | Volcano | Crater Crown | Basalt towers and lava streams |
| 4 | Christmas | Lantern Village | Snowy peaks, lit trees and cabins |

- **Aim** by dragging across the top half of the course. Move up or down to change reach. The overhead ring shows the first bounce of a full swing, and dots show the run-out. Use the map button to stay overhead or the scope to reset. The flag shows yards to the cup.
- **Read the wind** using the arrow and speed in mph. Wind affects airborne shots. It changes on each new hole and stays the same on restart and resume.
- **Swing** by pulling down from the ball. Judge the power by feel. A stronger pull moves the pointer faster. Let go in the green for a straight release. Slide back up to cancel.
- **Putt** along the glowing line. It traces the green’s slope for a reference putt. Drag left or right to adjust your aim and choose the strength yourself.
- **Watch** the camera follow the ball. Close calls around the cup slow down on non-putts. Use **Replay** after a highlight or **Instant replay** on the scorecard. Replays and **Skip** leave the score alone. Water or lava adds one penalty stroke and returns the ball to its last lie.
- **Pause** for timing help, outfits, a hole restart or **Save & exit**. Timing help keeps the pointer centered. The iOS Reduce Motion setting gives a steadier camera.
- **Continue** restores the last unfinished round. Shots save locally on release. Starting a different round asks before replacing progress. An existing Calm Beach save carries over its best score and any unfinished hole when updating the same installation.

## Run in Xcode

1. Open **HudGolfWorld.xcodeproj** on a Mac with Xcode 16 or newer. The app targets iOS 17 and later.
2. To update an existing clone, choose **Integrate → Pull…** from main.
3. Select **HudGolfWorld** and an iPhone or iPad simulator. Choose **Product → Run**.
4. For a physical device, select the app target, open **Signing & Capabilities**, choose your development team, and use a unique bundle identifier if needed. Keep the identifier stable across updates to retain local progress.

## Verify

With the **HudGolfWorld** scheme and an iPhone or iPad simulator selected, choose **Product → Test**. The UI tests tap several parts of the Hawaii card, preview the locked worlds, select round lengths, start play, save, resume and check both outfits. They use an isolated Debug profile. The test report includes a home-screen screenshot for checking the lettering.

Run `./Tests/run.sh` with a C99 compiler and Swift 5.9+ on macOS or Linux. The script compiles the C simulation and Swift game model, exercises all 12 round configurations, tests green reads and the camera, and parses the iOS sources. For a full build against the iOS SDK without signing, run this on a Mac.

```sh
xcodebuild -project HudGolfWorld.xcodeproj -scheme HudGolfWorld -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

For an offline device check, play Hawaii’s short round with timing help. Drag to scout the landing, cancel a pull, then take a shot. Check the putt line, replay a finish and compare the score. Save and exit before the next tee, relaunch and continue. After hole 3, check that Rainforest opens and that Hawaii’s six- and nine-hole records are still empty on a fresh install.

## Project guide

- `Core/Golf.c` defines the 36 layouts, ground elevations, wind drag, bounce, roll and rim interactions. Internal units are SI and the simulation runs at 120 Hz.
- `HudGolfWorld/Game.swift` handles aim, timing, replay, the camera, rounds and local progress.
- `HudGolfWorld/Island.swift` generates the meshes. `CourseScene.swift` displays them using SceneKit and Metal textures.
- `HudGolfWorld/HudGolfWorldApp.swift` contains the main menu and world selection. `HoleView.swift` handles play, settings and scorecards.
