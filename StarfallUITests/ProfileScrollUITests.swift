import XCTest

/// Drives the real app: vertical swipes on Profile must scroll, sideways drags must move sliders.
final class ProfileScrollUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "1", "-orbitTab", "3"]
        app.launch()
        return app
    }

    func testVerticalSwipeOnSliderScrollsInsteadOfDragging() {
        let app = launch()
        let slider = app.descendants(matching: .any)["Introvert to Extrovert"].firstMatch
        if !slider.waitForExistence(timeout: 8) {
            app.swipeUp()
        }
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "nature slider should be on Profile")
        let before = slider.value as? String
        let y0 = slider.frame.midY

        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: -260))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertEqual(slider.value as? String, before, "a vertical swipe must not move the slider")
        XCTAssertLessThan(slider.frame.midY, y0 - 80, "the page should have scrolled up")
    }

    func testSidewaysDragMovesSlider() {
        let app = launch()
        let slider = app.descendants(matching: .any)["Introvert to Extrovert"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        // Bring it to the middle of the screen, clear of the tab bar.
        let window = app.windows.firstMatch.frame
        for _ in 0..<4 where slider.frame.midY > window.midY {
            let s = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            s.press(forDuration: 0.05, thenDragTo: s.withOffset(CGVector(dx: 0, dy: -200)))
        }
        XCTAssertLessThan(slider.frame.midY, window.maxY - 160)
        let before = slider.value as? String
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 140, dy: 0)))
        XCTAssertNotEqual(slider.value as? String, before, "a sideways drag should move the slider")
    }

    func testBlankOpensEditor() {
        let app = launch()
        let blank = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Where did you study")).firstMatch
        XCTAssertTrue(blank.waitForExistence(timeout: 8))
        blank.tap()
        XCTAssertTrue(app.staticTexts["Where did you study?"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 3))
    }
}
