import XCTest
@testable import DoodleEngine

final class EngineTests: XCTestCase {
    let red = PaintColor(r: 255, g: 0, b: 0)
    let blue = PaintColor(r: 0, g: 0, b: 255)
    let black = PaintColor(r: 0, g: 0, b: 0)

    func engine(_ w: Int = 300, _ h: Int = 200) -> PaintEngine { PaintEngine(width: w, height: h) }
    func brush(_ id: String) -> Brush {
        ToolKind.allCases.flatMap(Brush.tips).first { $0.id == id }!
    }
    func line(_ e: PaintEngine, _ id: String, _ c: PaintColor, size: Double = 20, opacity: Double = 1,
              from a: Point, to b: Point, pressure: Double = 1) {
        XCTAssertTrue(e.beginStroke(brush: brush(id), color: c, size: size, opacity: opacity, at: StrokePoint(a, pressure: pressure)))
        for i in 1...10 {
            let t = Double(i) / 10
            e.continueStroke(to: StrokePoint(Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t), pressure: pressure))
        }
        e.endStroke()
    }
    func contents(_ e: PaintEngine) -> [Data] { e.layers.map(\.bitmap.data) }
    func assertPremultiplied(_ b: Bitmap, file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<(b.width * b.height) {
            let p = b.pixels[i], a = p >> 24
            if p & 255 > a || (p >> 8) & 255 > a || (p >> 16) & 255 > a {
                return XCTFail("colour exceeds alpha at \(i): \(String(p, radix: 16))", file: file, line: line)
            }
        }
    }

    // MARK: Pixels

    func testScaleIsCorrectlyRounded() {
        for v in 0...255 {
            for a in 0...255 {
                let want = UInt32((Double(v * a) / 255).rounded())
                XCTAssertEqual(scale(UInt32(v) &* 0x0101_0101, UInt32(a)), want &* 0x0101_0101)
            }
        }
    }

    func testAddSaturatesEachChannelAlone() {
        XCTAssertEqual(addSat(0xFF80_01FF, 0x0180_01FF), 0xFFFF_02FF)
    }

    func testHSBRoundTrip() {
        for hex: UInt32 in [0xFF0000, 0x12AB34, 0xFFFFFF, 0, 0x7F7F7F, 0xFE01FD] {
            let c = PaintColor(hex: hex), h = c.hsb
            XCTAssertEqual(PaintColor(hue: h.hue, saturation: h.saturation, brightness: h.brightness), c)
        }
    }

    // MARK: Strokes

    func testEveryBrushMarksUndoesAndRedoes() {
        for b in ToolKind.allCases.flatMap(Brush.tips) {
            let e = engine()
            line(e, "pen.ball", red, size: 60, from: Point(60, 60), to: Point(150, 60))
            let before = contents(e)
            line(e, b.id, blue, size: 40, from: Point(40, 80), to: Point(250, 80))
            let after = contents(e)
            XCTAssertNotEqual(before, after, b.id)
            assertPremultiplied(e.activeLayer.bitmap)
            XCTAssertTrue(e.undo())
            XCTAssertEqual(contents(e), before, b.id)
            XCTAssertTrue(e.redo())
            XCTAssertEqual(contents(e), after, b.id)
            XCTAssertTrue(UnsafeBufferPointer(start: e.mask, count: 300 * 200).allSatisfy { $0 == 0 }, b.id)
        }
    }

    func testTapLeavesAMarkWithEveryColourTip() {
        for tool in [ToolKind.pencil, .pen, .marker, .paint, .sparkle] {
            for b in Brush.tips(for: tool) {
                let e = engine()
                e.beginStroke(brush: b, color: red, size: b.defaultSize, opacity: 1, at: StrokePoint(Point(150, 100)))
                e.endStroke()
                XCTAssertTrue(e.activeLayer.bitmap.data.contains { $0 != 0 }, b.id)
            }
        }
    }

    func testCancelledStrokeLeavesNoTrace() {
        let e = engine(), before = contents(e)
        e.beginStroke(brush: brush("marker.round"), color: red, size: 30, opacity: 1, at: StrokePoint(Point(50, 50)))
        e.continueStroke(to: StrokePoint(Point(150, 90)))
        e.cancelStroke()
        XCTAssertEqual(contents(e), before)
        XCTAssertFalse(e.canUndo)
    }

    func testStrokesOffTheCanvasAreSafe() {
        for b in ToolKind.allCases.flatMap(Brush.tips) {
            let e = engine()
            line(e, b.id, red, size: 100, from: Point(-300, -200), to: Point(700, 500))
            line(e, b.id, red, size: 100, from: Point(-500, -500), to: Point(-400, -400))
        }
    }

    func testMarkerDoesNotDarkenWhereOneStrokeOverlapsItself() {
        let e = engine()
        e.beginStroke(brush: brush("marker.round"), color: black, size: 20, opacity: 0.5, at: StrokePoint(Point(50, 100)))
        for x in [150.0, 50, 150, 50] { e.continueStroke(to: StrokePoint(Point(x, 100))) }
        e.endStroke()
        XCTAssertEqual(Double(e.activeLayer.bitmap[100, 100] >> 24), 128, accuracy: 2)
        line(e, "marker.round", black, opacity: 0.5, from: Point(50, 100), to: Point(150, 100))
        XCTAssertEqual(Double(e.activeLayer.bitmap[100, 100] >> 24), 192, accuracy: 3, "a second stroke should build up")
    }

    func testPressureWidensInk() {
        func width(_ p: Double) -> Int {
            let e = engine()
            line(e, "pen.ink", black, size: 40, from: Point(20, 100), to: Point(280, 100), pressure: p)
            return (0..<200).filter { e.activeLayer.bitmap[150, $0] >> 24 > 128 }.count
        }
        XCTAssertLessThan(width(0.1), 12)
        XCTAssertEqual(Double(width(1)), 40, accuracy: 2)
    }

    func testEraserOnlyTouchesActiveLayer() {
        let e = engine()
        line(e, "pen.ball", red, size: 40, from: Point(20, 100), to: Point(280, 100))
        e.addLayer()
        line(e, "pen.ball", blue, size: 40, from: Point(20, 100), to: Point(280, 100))
        line(e, "eraser.hard", black, size: 60, from: Point(150, 20), to: Point(150, 180))
        XCTAssertEqual(e.layers[1].bitmap[150, 100], 0)
        XCTAssertEqual(e.visibleColor(x: 150, y: 100), red)
        XCTAssertEqual(e.visibleColor(x: 40, y: 100), blue)
    }

    func testStrongerSmudgeDragsPaintFurther() {
        func reach(_ strength: Double) -> Int {
            let e = engine()
            line(e, "pen.ball", red, size: 60, from: Point(50, 60), to: Point(50, 140))
            line(e, "blend.smudge", black, size: 40, opacity: strength, from: Point(60, 100), to: Point(280, 100))
            return (80..<300).filter { e.activeLayer.bitmap[$0, 100] >> 24 > 20 }.count
        }
        let light = reach(0.1), medium = reach(0.5), strong = reach(1)
        XCTAssertLessThan(light, medium)
        XCTAssertLessThan(medium, strong)
    }

    func testSoftenKeepsFlatColourFlat() {
        let e = engine()
        e.fill(x: 5, y: 5, color: red)
        line(e, "blend.soften", black, size: 60, from: Point(0, 0), to: Point(290, 190))
        for (x, y) in [(0, 0), (150, 100), (299, 199)] { XCTAssertEqual(e.activeLayer.bitmap[x, y], red.opaquePixel) }
    }

    func testHiddenLayerRefusesPaint() {
        let e = engine()
        e.setVisible(false, layer: 0)
        XCTAssertFalse(e.beginStroke(brush: brush("pen.ball"), color: red, size: 5, opacity: 1, at: StrokePoint(Point(5, 5))))
        XCTAssertFalse(e.fill(x: 1, y: 1, color: red))
    }

    func testSparkleVariesButStillReadsAsTheChosenColour() {
        for id in ["sparkle.metallic", "sparkle.glitter", "sparkle.shimmer"] {
            let e = engine()
            line(e, id, blue, size: 100, from: Point(60, 100), to: Point(240, 100))
            var r = 0, b = 0, tones = Set<Pixel>()
            for y in 80..<120 { for x in 80..<220 {
                let p = e.activeLayer.bitmap[x, y]
                r += Int(p & 255); b += Int((p >> 16) & 255); tones.insert(p)
            } }
            XCTAssertGreaterThan(tones.count, 100, id)
            XCTAssertGreaterThan(b, r * 2, id)
        }
    }

    func testWhiteSparkleShowsUpOnWhitePaper() {
        for b in Brush.tips(for: .sparkle) where b.id != "sparkle.rainbow" {
            let e = engine()
            line(e, b.id, PaintColor(hex: 0xFFFFFF), size: 100, from: Point(60, 100), to: Point(240, 100))
            var sum = 0
            for y in 80..<120 { for x in 80..<220 { sum += Int(e.visibleColor(x: x, y: y)!.g) } }
            XCTAssertLessThan(sum / (40 * 140), 225, b.id)
        }
    }

    func testGoingOverSparkleAgainKeepsThePattern() {
        let e = engine()
        line(e, "sparkle.glitter", red, size: 60, from: Point(60, 100), to: Point(240, 100))
        let first = e.activeLayer.bitmap[150, 100]
        line(e, "sparkle.glitter", red, size: 60, from: Point(60, 100), to: Point(240, 100))
        XCTAssertEqual(e.activeLayer.bitmap[150, 100], first)
    }

    func testClearAllIsOneUndoStep() {
        let e = engine()
        line(e, "pen.ball", red, from: Point(50, 50), to: Point(90, 50))
        e.addLayer()
        line(e, "pen.ball", blue, from: Point(50, 90), to: Point(90, 90))
        let before = contents(e)
        e.clearAll()
        XCTAssertEqual(e.layers.count, 2)
        XCTAssertTrue(contents(e).allSatisfy { $0.allSatisfy { $0 == 0 } })
        e.undo()
        XCTAssertEqual(contents(e), before)
    }

    // MARK: Shapes

    func testEveryShapeDrawsInEveryStyleAsOneUndoStep() {
        for kind in ShapeKind.allCases {
            for b in ToolKind.coloring.flatMap(Brush.tips) {
                for filled in [false, true] {
                    let e = engine(), blank = contents(e)
                    XCTAssertTrue(e.drawShape(kind, from: Point(60, 40), to: Point(220, 160), filled: filled, brush: b,
                                              color: red, size: 12, opacity: b.defaultOpacity))
                    XCTAssertNotEqual(contents(e), blank, "\(kind) \(b.id)")
                    if kind == .star { assertPremultiplied(e.activeLayer.bitmap) }
                    XCTAssertTrue(UnsafeBufferPointer(start: e.mask, count: 300 * 200).allSatisfy { $0 == 0 })
                    e.undo()
                    XCTAssertEqual(contents(e), blank, "\(kind) \(b.id)")
                    XCTAssertFalse(e.canUndo)
                }
            }
        }
    }

    func testShapesFitTheDragInEveryDirection() {
        let corners = [(Point(50, 40), Point(210, 140)), (Point(210, 140), Point(50, 40)),
                       (Point(210, 40), Point(50, 140)), (Point(50, 140), Point(210, 40))]
        for kind in ShapeKind.allCases where !kind.isOpen {
            for (a, b) in corners {
                let points = kind.outline(from: a, to: b)[0]
                XCTAssertEqual(points.first, points.last, "\(kind) isn't closed")
                let xs = points.map(\.x), ys = points.map(\.y)
                let w = xs.max()! - xs.min()!, h = ys.max()! - ys.min()!
                if kind.keepsProportions {
                    XCTAssertEqual(max(w, h), 160, accuracy: 0.01, "\(kind)")
                } else {
                    XCTAssertEqual(xs.min()!, 50, accuracy: 0.01, "\(kind)")
                    XCTAssertEqual(w, 160, accuracy: 0.01, "\(kind)")
                    XCTAssertEqual(ys.min()!, 40, accuracy: 0.01, "\(kind)")
                    XCTAssertEqual(h, 100, accuracy: 0.01, "\(kind)")
                }
            }
        }
    }

    func testOutlineLeavesTheMiddleEmptyAndFilledCoversIt() {
        for kind in [ShapeKind.circle, .rectangle, .star, .heart, .cloud, .hexagon] {
            for filled in [false, true] {
                let e = engine()
                e.drawShape(kind, from: Point(60, 20), to: Point(220, 180), filled: filled, brush: brush("pen.ball"),
                            color: red, size: 8, opacity: 1)
                XCTAssertEqual(e.activeLayer.bitmap[140, 100], filled ? red.opaquePixel : 0, "\(kind)")
                XCTAssertEqual(e.activeLayer.bitmap[20, 100], 0)
            }
        }
    }

    func testDrawingBandsInParallelMatchesDrawingInOrder() {
        // A straight line drawn as a shape and by hand uses the same stamps.
        for id in ["marker.round", "pencil.crayon", "paint.flat", "sparkle.glitter"] {
            let shape = engine(), hand = engine(), b = brush(id)
            shape.drawShape(.line, from: Point(150, 20), to: Point(150, 180), filled: false, brush: b, color: red, size: 40, opacity: 1)
            hand.begin()
            let s = StrokeState(brush: b, layer: hand.activeLayer, color: red, size: 40, opacity: 1, seed: 1)
            hand.stroke = s
            let p = StrokePoint(Point(150, 20), pressure: 0.7), q = StrokePoint(Point(150, 180), pressure: 0.7)
            hand.trace(s, p, .mid(p, q), q)
            hand.finish(s)
            hand.commit()
            XCTAssertEqual(contents(shape), contents(hand), id)
        }
    }

    func testSeeThroughFilledShapeIsEvenWhereOutlineOverlaps() {
        let e = engine()
        e.drawShape(.rectangle, from: Point(60, 40), to: Point(220, 160), filled: true, brush: brush("marker.round"),
                    color: red, size: 20, opacity: 0.5)
        XCTAssertEqual(e.activeLayer.bitmap[66, 100], e.activeLayer.bitmap[140, 100])
    }

    func testShapeOutlinesHoldInAFill() {
        for kind in ShapeKind.allCases where !kind.isOpen {
            let e = engine()
            e.drawShape(kind, from: Point(60, 20), to: Point(220, 180), filled: false, brush: brush("pen.ball"),
                        color: black, size: 6, opacity: 1)
            e.fill(x: 2, y: 2, color: blue)
            XCTAssertTrue((0..<300).contains { x in (0..<200).contains { y in
                e.visibleColor(x: x, y: y) == PaintColor(hex: 0xFFFFFF)
            } }, "\(kind) leaked")
        }
    }

    func testShapesOffTheCanvasOrWithNoSizeAreSafe() {
        let e = engine()
        for kind in ShapeKind.allCases {
            e.drawShape(kind, from: Point(-500, -400), to: Point(900, 700), filled: true, brush: brush("paint.flat"), color: red, size: 60, opacity: 1)
            e.drawShape(kind, from: Point(-500, -400), to: Point(-300, -200), filled: true, brush: brush("pen.ball"), color: red, size: 6, opacity: 1)
            e.drawShape(kind, from: Point(50, 50), to: Point(50, 50), filled: true, brush: brush("pen.ball"), color: red, size: 6, opacity: 1)
        }
        e.setVisible(false, layer: 0)
        XCTAssertFalse(e.drawShape(.star, from: Point(5, 5), to: Point(90, 90), filled: true, brush: brush("pen.ball"), color: red, size: 6, opacity: 1))
    }

    // MARK: Fill

    /// Draws a closed box outline from (60,40) to (240,160).
    func box(_ e: PaintEngine) {
        for (a, b) in [(Point(60, 40), Point(240, 40)), (Point(240, 40), Point(240, 160)),
                       (Point(240, 160), Point(60, 160)), (Point(60, 160), Point(60, 40))] {
            line(e, "pen.ball", black, size: 6, from: a, to: b)
        }
    }

    func testFillStaysInsideOutlineWithoutHalo() {
        let e = engine()
        box(e)
        XCTAssertTrue(e.fill(x: 150, y: 100, color: red))
        XCTAssertEqual(e.visibleColor(x: 150, y: 100), red)
        XCTAssertEqual(e.visibleColor(x: 20, y: 20), PaintColor(r: 255, g: 255, b: 255))
        // Walking from the colour into the line should only ever get darker red.
        for x in 60...100 {
            let c = e.visibleColor(x: x, y: 100)!
            XCTAssertLessThan(Int(c.g), 12, "pale halo at \(x): \(c)")
        }
    }

    func testFillRespectsOutlineOnAnotherLayer() {
        let e = engine()
        e.addLayer()
        box(e)
        let ink = e.layers[1].bitmap.data
        e.selectLayer(0)
        e.fill(x: 150, y: 100, color: blue)
        XCTAssertEqual(e.layers[0].bitmap[150, 100], blue.opaquePixel)
        XCTAssertEqual(e.layers[0].bitmap[20, 20], 0)
        XCTAssertEqual(e.layers[1].bitmap.data, ink)
        for x in 60...100 { XCTAssertLessThan(Int(e.visibleColor(x: x, y: 100)!.r), 12) }
    }

    func testRefillReplacesColour() {
        let e = engine()
        box(e)
        e.fill(x: 150, y: 100, color: red)
        e.fill(x: 150, y: 100, color: blue)
        XCTAssertEqual(e.visibleColor(x: 150, y: 100), blue)
        XCTAssertEqual(e.visibleColor(x: 70, y: 100), blue)
        e.undo()
        XCTAssertEqual(e.visibleColor(x: 150, y: 100), red)
    }

    func testFillDoesNotSwallowPendingScreenUpdates() {
        let e = engine()
        _ = e.flushDisplay()
        line(e, "pen.ball", black, size: 6, from: Point(10, 10), to: Point(20, 10))
        box(e)
        e.fill(x: 150, y: 100, color: red)
        XCTAssertEqual(e.flushDisplay().intersection(IntRect(x0: 10, y0: 10, x1: 20, y1: 11)).area, 10)
    }

    func testSparklyFillsStayInsideAndCanBeRefilledWhole() {
        for finish in Finish.allCases {
            for color in [red, blue, black, PaintColor(hex: 0xFFFFFF), PaintColor(hex: 0xFDD835)] {
                for opacity in [1, 0.6] {
                    let e = engine()
                    box(e)
                    XCTAssertTrue(e.fill(x: 150, y: 100, color: color, finish: finish, opacity: opacity))
                    XCTAssertEqual(e.visibleColor(x: 20, y: 20), PaintColor(hex: 0xFFFFFF))
                    var shades = Set<PaintColor>()
                    for y in 60..<140 { for x in 80..<220 { shades.insert(e.visibleColor(x: x, y: y)!) } }
                    XCTAssertGreaterThan(shades.count, 50, "\(finish)")
                    // Pouring a new colour must cover it all, not one flake.
                    let green = PaintColor(hex: 0x43A047)
                    e.fill(x: 130, y: 90, color: green)
                    var missed = 0
                    for y in 50..<150 { for x in 70..<230 where e.visibleColor(x: x, y: y) != green { missed += 1 } }
                    XCTAssertEqual(missed, 0, "\(finish) \(color) \(opacity)")
                    XCTAssertEqual(e.visibleColor(x: 20, y: 20), PaintColor(hex: 0xFFFFFF))
                }
            }
        }
    }

    func testPlainFillStillWorksAfterSparkleWasUsed() {
        let e = engine()
        for f in Finish.allCases { e.noteSparkle(f, black, 1); e.noteSparkle(f, red, 1) }
        box(e)
        e.fill(x: 150, y: 100, color: red)
        e.fill(x: 150, y: 100, color: blue)
        for y in 50..<150 { for x in 70..<230 { XCTAssertEqual(e.visibleColor(x: x, y: y), blue) } }
        XCTAssertEqual(e.visibleColor(x: 20, y: 20), PaintColor(hex: 0xFFFFFF))
    }

    // MARK: Layers

    func testLayerOperationsUndoInOrder() {
        let e = engine()
        line(e, "pen.ball", red, from: Point(20, 100), to: Point(200, 100))
        var states: [([String], [Double], [Data], Int)] = []
        func note() { states.append((e.layers.map(\.name), e.layers.map(\.opacity), contents(e), e.activeIndex)) }
        note(); e.addLayer()
        line(e, "pen.ball", blue, from: Point(100, 20), to: Point(100, 180))
        note(); e.previewOpacity(0.3, layer: 1); e.commitOpacity(from: 1, layer: 1)
        note(); e.duplicateLayer(0)
        note(); e.moveLayer(from: 0, to: 2)
        note(); e.mergeDown(2)
        note(); e.deleteLayer(1)
        var undos = 0
        while let want = states.popLast() {
            e.undo(); undos += 1
            if states.isEmpty { e.undo() } // the blue line
            XCTAssertEqual(e.layers.map(\.name), want.0)
            XCTAssertEqual(e.layers.map(\.opacity), want.1)
            XCTAssertEqual(contents(e), want.2)
            XCTAssertEqual(e.activeIndex, want.3)
        }
        while e.redo() {}
        XCTAssertEqual(e.layers.count, 1)
    }

    func testMergeDownLooksTheSame() {
        let e = engine()
        line(e, "marker.round", red, size: 50, opacity: 0.7, from: Point(20, 100), to: Point(200, 100))
        e.addLayer()
        line(e, "marker.round", blue, size: 50, opacity: 0.8, from: Point(100, 20), to: Point(100, 180))
        e.previewOpacity(0.5, layer: 1)
        _ = e.flushDisplay()
        let before = [UInt8](e.display.data)
        e.mergeDown(1)
        _ = e.flushDisplay()
        let worst = zip(before, [UInt8](e.display.data)).map { abs(Int($0) - Int($1)) }.max()!
        XCTAssertLessThanOrEqual(worst, 2)
    }

    func testLayerLimits() {
        let e = engine(20, 20)
        XCTAssertFalse(e.deleteLayer(0))
        while e.addLayer() {}
        XCTAssertEqual(e.layers.count, PaintEngine.maxLayers)
        XCTAssertEqual(Set(e.layers.map(\.name)).count, PaintEngine.maxLayers)
        XCTAssertFalse(e.duplicateLayer(0))
    }

    func testUndoMemoryIsBounded() {
        let e = engine(512, 512)
        e.undoByteLimit = 5 << 20
        for i in 0..<20 { e.fill(x: 5, y: 5, color: i % 2 == 0 ? red : blue) }
        var n = 0
        while e.undo() { n += 1 }
        XCTAssertEqual(n, 5)
    }

    // MARK: Cut, copy, paste

    func testCopyTrimsToPaintAndPastesExactly() {
        let e = engine()
        line(e, "pen.ball", red, from: Point(50, 50), to: Point(90, 50))
        let piece = e.copyPixels(Selection(rect: e.bounds))!
        XCTAssertLessThan(piece.bitmap.width, 70)
        e.addLayer()
        e.drop(piece.bitmap, at: Placement(center: piece.center))
        XCTAssertEqual(e.layers[0].bitmap.data, e.layers[1].bitmap.data)
        XCTAssertNil(e.copyPixels(Selection(rect: IntRect(x0: 200, y0: 150, x1: 250, y1: 190))))
    }

    func testMoveIsOneUndoStep() {
        let e = engine()
        line(e, "pen.ball", red, from: Point(50, 50), to: Point(90, 50))
        let before = contents(e)
        let piece = e.lift(Selection(rect: e.bounds))!
        XCTAssertFalse(e.canUndo)
        XCTAssertEqual(e.activeLayer.bitmap[70, 50], 0)
        e.drop(piece.bitmap, at: Placement(center: Point(piece.center.x + 100, piece.center.y + 60)))
        XCTAssertEqual(e.activeLayer.bitmap[170, 110], red.opaquePixel)
        XCTAssertEqual(e.activeLayer.bitmap[70, 50], 0)
        e.undo()
        XCTAssertEqual(contents(e), before)
    }

    func testCancelLiftPutsEverythingBack() {
        let e = engine()
        line(e, "pen.ball", red, from: Point(50, 50), to: Point(90, 50))
        let before = contents(e)
        _ = e.lift(Selection(rect: e.bounds))
        e.cancelLift()
        XCTAssertEqual(contents(e), before)
    }

    func testRotatedAndScaledDrop() {
        let e = engine()
        let bar = Bitmap(width: 40, height: 10)
        bar.pixels.update(repeating: red.opaquePixel, count: 400)
        e.drop(bar, at: Placement(center: Point(150, 100), scale: 2, rotation: .pi / 2))
        XCTAssertEqual(e.activeLayer.bitmap[150, 65], red.opaquePixel)
        XCTAssertEqual(e.activeLayer.bitmap[150, 135], red.opaquePixel)
        XCTAssertEqual(e.activeLayer.bitmap[165, 100], 0)
        e.drop(bar, at: Placement(center: Point(-5000, 0)))
    }

    func testLassoSelectsInsideOnly() {
        let e = engine()
        e.fill(x: 1, y: 1, color: red)
        let tri = Selection(lasso: [Point(50, 50), Point(150, 50), Point(50, 150)], within: e.bounds)!
        e.deletePixels(tri)
        XCTAssertEqual(e.activeLayer.bitmap[60, 60], 0)
        XCTAssertEqual(e.activeLayer.bitmap[140, 140], red.opaquePixel)
        XCTAssertNil(Selection(lasso: [Point(1, 1), Point(2, 2)], within: e.bounds))
        XCTAssertNil(Selection(lasso: [Point(-50, -50), Point(-10, -50), Point(-10, -10)], within: e.bounds))
    }

    func testBitmapDataRoundTrip() {
        let e = engine()
        line(e, "paint.watercolor", red, size: 80, from: Point(50, 50), to: Point(200, 150))
        let copy = Bitmap(width: 300, height: 200)
        XCTAssertTrue(copy.load(e.activeLayer.bitmap.data))
        XCTAssertEqual(copy.data, e.activeLayer.bitmap.data)
        XCTAssertFalse(copy.load(Data(count: 7)))
    }
}
