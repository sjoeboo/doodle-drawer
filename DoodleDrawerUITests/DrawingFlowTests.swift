import XCTest

/// Drives the real app the way a child would, then checks the picture survives.
final class DrawingFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        // Launch arguments override stored preferences.
        app.launchArguments = ["-fingerDraws", "YES"]
        app.launch()
    }

    private var canvas: XCUIElement { app.descendants(matching: .any)["canvas"] }

    private func drag(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1)))
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDrawFillLayersMoveAndReopen() {
        app.buttons["New doodle"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let undo = app.buttons["Undo"]
        XCTAssertFalse(undo.isEnabled)

        var y = 0.12
        for tool in ["Pencil", "Pen", "Marker", "Paint", "Sparkle"] {
            app.buttons[tool].tap()
            drag(0.1, y, 0.45, y + 0.06)
            XCTAssertTrue(undo.isEnabled, tool)
            y += 0.12
        }
        app.buttons["Blend"].tap()
        drag(0.3, 0.2, 0.3, 0.6)
        app.buttons["Eraser"].tap()
        drag(0.2, 0.1, 0.2, 0.7)

        app.buttons["Layers"].tap()
        app.buttons["Add layer"].tap()
        XCTAssertTrue(app.buttons["Layer 2"].waitForExistence(timeout: 5))
        snap("layers")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()

        app.buttons["Fill"].tap()
        app.buttons["Glitter tip"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8)).tap()
        snap("glitter fill")
        undo.tap()
        XCTAssertTrue(app.buttons["Redo"].isEnabled)

        app.buttons["Pen"].tap()
        drag(0.6, 0.3, 0.8, 0.3)
        app.buttons["Select"].tap()
        app.buttons["Select all"].tap()
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 5))
        app.buttons["Copy"].tap()
        app.buttons["Move"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        drag(0.7, 0.3, 0.7, 0.6)
        snap("moving")
        app.buttons["Done"].tap()

        app.buttons["Choose colour"].tap()
        snap("colours")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        snap("editor")

        app.buttons["Clear"].tap()
        XCTAssertTrue(app.buttons["Clear it"].waitForExistence(timeout: 5))
        app.buttons["Clear it"].tap()
        XCTAssertTrue(app.buttons["Clear it"].waitForNonExistence(timeout: 5))
        snap("cleared")
        undo.tap()

        app.buttons["My Doodles"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Doodle from'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        snap("gallery")

        app.terminate()
        app.launch()
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        saved.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        app.buttons["Layers"].tap()
        XCTAssertTrue(app.buttons["Layer 2"].waitForExistence(timeout: 5))
        snap("reopened")
    }
}
