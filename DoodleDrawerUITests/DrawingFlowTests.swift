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

    func testShapesInDifferentStyles() {
        app.buttons["New doodle"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        // Shapes pick up the style that was in use.
        app.buttons["Sparkle"].tap()
        app.buttons["Glitter tip"].tap()
        app.buttons["Shapes"].tap()
        XCTAssertEqual(app.buttons["Line style"].value as? String, "Glitter")
        let undo = app.buttons["Undo"]
        XCTAssertFalse(undo.isEnabled)

        app.buttons["Shape"].tap()
        XCTAssertTrue(app.buttons["Heart shape"].waitForExistence(timeout: 5))
        snap("shape picker")
        app.buttons["Heart shape"].tap()
        XCTAssertEqual(app.buttons["Shape"].value as? String, "Heart")
        drag(0.2, 0.15, 0.4, 0.45)
        XCTAssertTrue(undo.isEnabled)

        app.buttons["Filled"].tap()
        app.buttons["Line style"].tap()
        XCTAssertTrue(app.buttons["Crayon Pencil line"].waitForExistence(timeout: 5))
        snap("line styles")
        app.buttons["Crayon Pencil line"].tap()
        app.buttons["Shape"].tap()
        app.buttons["Cloud shape"].tap()
        drag(0.5, 0.15, 0.78, 0.45)

        // A tap drops a ready-made one.
        app.buttons["Shape"].tap()
        app.buttons["Star shape"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
        snap("shapes")

        for _ in 0..<3 { undo.tap() }
        XCTAssertFalse(undo.isEnabled, "each shape should be one undo step")
    }

    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let tall = orientation.isPortrait
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { [app] _, _ in
            let f = app!.windows.firstMatch.frame
            return (f.height > f.width) == tall
        }, object: nil)
        wait(for: [turned], timeout: 15)
    }

    func testPortraitAndTurning() {
        turn(.portrait)
        app.buttons["New doodle"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertEqual(canvas.value as? String, "Tall page")
        XCTAssertGreaterThan(canvas.frame.height, canvas.frame.width)

        // Everything fits, and switching tools never resizes the canvas.
        let size = canvas.frame.size, window = app.windows.firstMatch.frame
        for tool in ["Pencil", "Pen", "Marker", "Paint", "Sparkle", "Shapes", "Eraser", "Blend", "Fill", "Select"] {
            app.buttons[tool].tap()
            XCTAssertEqual(canvas.frame.size, size, tool)
            for control in app.buttons.allElementsBoundByIndex + app.sliders.allElementsBoundByIndex {
                XCTAssertTrue(window.contains(control.frame), "\(tool): \(control.label) runs off the screen")
            }
            if ["Paint", "Fill", "Select"].contains(tool) { snap("portrait \(tool)") }
        }

        app.buttons["Paint"].tap()
        drag(0.15, 0.2, 0.8, 0.3)
        app.buttons["Shapes"].tap()
        app.buttons["Line style"].tap()
        XCTAssertTrue(app.buttons["Glitter Sparkle line"].waitForExistence(timeout: 5))
        snap("portrait line styles")
        app.buttons["Glitter Sparkle line"].tap()
        drag(0.25, 0.45, 0.75, 0.8)
        snap("portrait editor")

        // Turning keeps the page and its drawing, and she can carry on.
        turn(.landscapeLeft)
        XCTAssertEqual(canvas.value as? String, "Tall page")
        XCTAssertGreaterThan(canvas.frame.width, canvas.frame.height)
        app.buttons["Pen"].tap()
        drag(0.45, 0.4, 0.55, 0.4)
        snap("tall page in landscape")
        let undo = app.buttons["Undo"]
        for _ in 0..<3 {
            XCTAssertTrue(undo.isEnabled)
            undo.tap()
        }
        XCTAssertFalse(undo.isEnabled)
        for _ in 0..<3 { app.buttons["Redo"].tap() }

        turn(.portrait)
        app.buttons["My Doodles"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Doodle from'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        snap("portrait gallery")
        saved.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        XCTAssertEqual(canvas.value as? String, "Tall page")
        app.buttons["Layers"].tap()
        XCTAssertTrue(app.buttons["Layer 1"].waitForExistence(timeout: 5))
        snap("portrait layers")
    }
}
