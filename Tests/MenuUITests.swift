import CoreGraphics
import XCTest

final class MenuUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testGolfMenu"]
        app.launch()
        XCTAssertTrue(app.buttons["menu.worlds"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func tap(_ button: XCUIElement, scrollingIn app: XCUIApplication? = nil) {
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        if !button.isHittable, let app, app.scrollViews.firstMatch.exists {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }

    @MainActor
    func testWorldArtworkAndPlayIconHitTheSameCard() {
        let app = launch()
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "Play golf lettering"
        home.lifetime = .keepAlways
        add(home)
        tap(app.buttons["menu.worlds"])

        // Hit the picture, the card center and the play icon. Accessibility
        // activation alone would not catch a neighboring image taking the tap.
        let hawaii = app.buttons["world.0"]
        for offset in [CGVector(dx: 0.16, dy: 0.16), CGVector(dx: 0.5, dy: 0.5), CGVector(dx: 0.89, dy: 0.62)] {
            XCTAssertTrue(hawaii.waitForExistence(timeout: 5))
            hawaii.coordinate(withNormalizedOffset: offset).tap()
            XCTAssertTrue(app.buttons["round.start"].waitForExistence(timeout: 5))
            tap(app.buttons["menu.back"])
        }
        let names = ["Hawaii", "Rainforest", "Volcano", "Christmas"]
        for index in 1...3 {
            let locked = app.buttons["world.\(index)"]
            tap(locked, scrollingIn: app)
            XCTAssertTrue(app.buttons["round.preview.back"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[names[index]].exists)
            XCTAssertFalse(app.buttons["round.start"].exists)
            tap(app.buttons["round.preview.back"])
        }
    }

    @MainActor
    func testTeeOffPauseExitAndResume() {
        let app = launch()
        tap(app.buttons["menu.worlds"])
        tap(app.buttons["world.0"])
        for length in [6, 9, 3] {
            let choice = app.buttons["length.\(length)"]
            tap(choice)
            XCTAssertTrue(choice.isSelected)
            XCTAssertTrue(app.staticTexts["Par \(length * 4)"].exists)
        }
        tap(app.buttons["round.start"])
        tap(app.buttons["game.pause"])
        tap(app.buttons["game.exit"], scrollingIn: app)
        tap(app.buttons["menu.worlds"])
        tap(app.buttons["world.0"])
        tap(app.buttons["length.6"])
        tap(app.buttons["round.start"])
        tap(app.alerts.buttons["Cancel"])
        tap(app.buttons["menu.back"])
        tap(app.buttons["menu.back"])
        tap(app.buttons["menu.continue"])
        XCTAssertTrue(app.buttons["game.pause"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Calm Beach"].exists)
    }

    @MainActor
    func testRivalRoundClubSelectionAndOverhead() {
        let app = launch()
        tap(app.buttons["menu.worlds"])
        tap(app.buttons["world.0"])
        for name in ["Hard", "Medium", "Easy"] {
            let option = app.buttons["mode.\(name)"]
            tap(option, scrollingIn: app)
            XCTAssertTrue(option.isSelected)
        }
        tap(app.buttons["round.start"])
        tap(app.buttons["game.map"])
        XCTAssertTrue(app.buttons["map.close"].waitForExistence(timeout: 5))
        let aerial = XCTAttachment(screenshot: app.screenshot())
        aerial.name = "Full hole and landing zone"
        aerial.lifetime = .keepAlways
        add(aerial)
        tap(app.buttons["map.close"])
        tap(app.buttons["game.club"])
        tap(app.buttons["Wedge • High and soft"])
        XCTAssertTrue(app.buttons["game.club"].label.contains("Wedge"))
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.59))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        from.press(forDuration: 0.12, thenDragTo: to)
        tap(app.buttons["shot.skip"])
        // The CPU plays through automatically and returns control to Hudson.
        XCTAssertTrue(app.buttons["game.pause"].waitForExistence(timeout: 15))
        // A mistimed release into water costs an extra stroke.
        XCTAssertTrue(app.staticTexts["Shot 2"].exists || app.staticTexts["Shot 3"].exists)
    }

    @MainActor
    func testInstructionsAndBothOutfits() {
        let app = launch()
        tap(app.buttons["How to play"])
        tap(app.buttons["Got it"], scrollingIn: app)
        tap(app.buttons["My golfer"])
        for name in ["Lime Stripe", "Forest Green"] {
            let choice = app.buttons[name]
            tap(choice)
            XCTAssertTrue(choice.isSelected)
        }
        tap(app.buttons["Done"], scrollingIn: app)
        XCTAssertTrue(app.buttons["menu.worlds"].waitForExistence(timeout: 5))
    }
}
