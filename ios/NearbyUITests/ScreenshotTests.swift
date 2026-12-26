import XCTest

/// Walks the app as a new user would, against the live feed, and keeps a
/// picture of every screen. CI publishes the pictures.
final class ScreenshotTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    override func tearDown() {
        if let run = testRun, run.totalFailureCount > 0 { snap("failed-" + name.filter(\.isLetter)) }
    }

    /// A list's first cell can be its heading, so go by identifier.
    private var firstEvent: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "event").firstMatch
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Posters come from other people's servers, so give them a moment.
    private func settle(_ seconds: TimeInterval = 4) { Thread.sleep(forTimeInterval: seconds) }

    private func allowSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow While Using App", "Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 8) { button.tap() }
        }
    }

    private func launchPastOnboarding(_ extra: [String] = []) {
        app.launchArguments = ["-onboarding.complete", "YES"] + extra
        app.launch()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 40), "no events listed")
    }

    func test1FirstRunToList() {
        app.launch()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 20))
        snap("01-onboarding")
        app.buttons["Continue"].tap()
        allowSystemPrompts()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 40), "no events listed")
        settle()
        snap("02-today")
        app.buttons["Weekend"].tap()
        settle()
        snap("03-weekend")
        app.buttons["All"].firstMatch.tap()
        app.buttons["Music"].firstMatch.tap()
        settle()
        snap("04-all-music")
    }

    func test2SearchAndDetail() {
        launchPastOnboarding()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        search.tap()
        search.typeText("magic")
        XCTAssertTrue(firstEvent.waitForExistence(timeout: 10))
        settle()
        snap("05-search")
        firstEvent.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 10))
        settle()
        snap("06-detail")
        app.swipeUp()
        settle(1)
        snap("07-detail-scrolled")
    }

    func test2OpensFromList() {
        launchPastOnboarding()
        XCTAssertTrue(firstEvent.waitForExistence(timeout: 10))
        firstEvent.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 10), "row did not open")
    }

    func test3MapPinsOpen() {
        launchPastOnboarding()
        app.tabBars.buttons["Map"].tap()
        let pins = app.buttons.matching(identifier: "pin")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 20), "no pins")
        settle()
        snap("08-map")
        // Clusters zoom in; a venue opens a sheet. Either way, keep tapping
        // and a sheet must appear.
        let sheet = app.buttons["Directions"].firstMatch
        for step in 1...6 where !sheet.exists && !app.sheets.firstMatch.exists && app.cells.count == 0 {
            let pin = pins.allElementsBoundByIndex.first { $0.isHittable }
            pin?.tap()
            settle(3)
            snap("09-map-tap-\(step)")
        }
        XCTAssertTrue(sheet.exists || app.cells.firstMatch.exists, "tapping pins never opened a venue")
    }

    /// CI runs this one by itself after switching the simulator to dark mode;
    /// switching from inside a test has no effect.
    func testDarkMode() {
        launchPastOnboarding()
        settle()
        snap("10-dark")
        app.tabBars.buttons["Map"].tap()
        settle()
        snap("10-dark-map")
    }

    func test4LargeText() {
        launchPastOnboarding(["-UIPreferredContentSizeCategoryName",
                              "UICTContentSizeCategoryAccessibilityL"])
        settle()
        snap("11-large-text")
        app.tabBars.buttons["Settings"].tap()
        settle(1)
        snap("12-settings")
    }
}
