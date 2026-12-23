import Foundation

public enum ShapeKind: String, CaseIterable, Codable, Sendable {
    case line, arrow, circle, oval, square
    case rectangle, roundedRectangle, triangle, rightTriangle, diamond
    case pentagon, hexagon, octagon, star, heart
    case flower, cloud, moon, lightning, speechBubble

    public var name: String {
        switch self {
        case .roundedRectangle: return "Rounded box"
        case .rightTriangle: return "Corner"
        case .speechBubble: return "Bubble"
        case .line, .arrow, .circle, .oval, .square, .rectangle, .triangle, .diamond, .pentagon,
             .hexagon, .octagon, .star, .heart, .flower, .cloud, .moon, .lightning:
            return rawValue.capitalized
        }
    }

    /// Lines and arrows run between two points and have no inside to fill.
    public var isOpen: Bool { self == .line || self == .arrow }

    /// Shapes that look wrong when stretched stay in proportion however they're dragged.
    var keepsProportions: Bool {
        switch self {
        case .circle, .square, .pentagon, .hexagon, .octagon, .star, .heart, .flower: return true
        case .line, .arrow, .oval, .rectangle, .roundedRectangle, .triangle, .rightTriangle, .diamond,
             .cloud, .moon, .lightning, .speechBubble: return false
        }
    }

    /// The outline for a drag from one point to another, as one or more strokes.
    /// Closed shapes end on the point they started from.
    public func outline(from a: Point, to b: Point) -> [[Point]] {
        if self == .line { return [[a, b]] }
        if self == .arrow { return arrow(a, b) }

        var w = abs(b.x - a.x), h = abs(b.y - a.y)
        if keepsProportions { w = max(w, h); h = w }
        // Grow away from where the drag began, whichever way it went.
        let left = b.x < a.x ? a.x - w : a.x, top = b.y < a.y ? a.y - h : a.y
        guard w > 0, h > 0 else { return [] }

        var points = rawPoints(aspect: w / h)
        let xs = points.map(\.x), ys = points.map(\.y)
        let x0 = xs.min()!, y0 = ys.min()!, spanX = xs.max()! - x0, spanY = ys.max()! - y0
        var scaleX = w / spanX, scaleY = h / spanY
        if keepsProportions { scaleX = min(scaleX, scaleY); scaleY = scaleX }
        let insetX = (w - spanX * scaleX) / 2, insetY = (h - spanY * scaleY) / 2
        points = points.map { Point(left + insetX + ($0.x - x0) * scaleX, top + insetY + ($0.y - y0) * scaleY) }
        points.append(points[0])
        return [points]
    }

    private func arrow(_ a: Point, _ b: Point) -> [[Point]] {
        let length = a.distance(to: b)
        guard length > 0 else { return [] }
        let angle = atan2(b.y - a.y, b.x - a.x), head = min(length * 0.35, 170)
        func barb(_ turn: Double) -> Point { Point(b.x - head * cos(angle + turn), b.y - head * sin(angle + turn)) }
        return [[a, b], [barb(0.6), b, barb(-0.6)]]
    }

    /// Points in any convenient scale with y pointing down; the caller fits them to the drag.
    private func rawPoints(aspect: Double) -> [Point] {
        func polar(_ n: Int, start: Double = -.pi / 2, _ radius: (Int) -> Double = { _ in 1 }) -> [Point] {
            (0..<n).map { i in
                let a = start + 2 * .pi * Double(i) / Double(n)
                return Point(radius(i) * cos(a), radius(i) * sin(a))
            }
        }
        func arc(_ c: Point, _ r: Double, _ from: Double, _ to: Double, _ n: Int = 24) -> [Point] {
            (0...n).map { i in
                let a = from + (to - from) * Double(i) / Double(n)
                return Point(c.x + r * cos(a), c.y + r * sin(a))
            }
        }
        /// A box `aspect` wide and 1 tall, so its corners stay round when it is fitted.
        func roundedBox(height: Double) -> [Point] {
            let r = min(aspect, height) * 0.22
            return arc(Point(aspect - r, r), r, -.pi / 2, 0) + arc(Point(aspect - r, height - r), r, 0, .pi / 2)
                + arc(Point(r, height - r), r, .pi / 2, .pi) + arc(Point(r, r), r, .pi, 1.5 * .pi)
        }

        switch self {
        case .line, .arrow: return []
        case .circle, .oval: return polar(180)
        case .square, .rectangle: return [Point(0, 0), Point(1, 0), Point(1, 1), Point(0, 1)]
        case .roundedRectangle: return roundedBox(height: 1)
        case .triangle: return [Point(0.5, 0), Point(1, 1), Point(0, 1)]
        case .rightTriangle: return [Point(0, 0), Point(1, 1), Point(0, 1)]
        case .diamond: return polar(4)
        case .pentagon: return polar(5)
        case .hexagon: return polar(6, start: 0)
        case .octagon: return polar(8, start: .pi / 8)
        case .star: return polar(10) { $0 % 2 == 0 ? 1 : 0.46 }
        case .heart:
            return (0..<160).map { i in
                let t = 2 * .pi * Double(i) / 160
                return Point(16 * pow(sin(t), 3), -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)))
            }
        case .flower:
            return polar(200) { i in 0.5 + 0.5 * pow(abs(cos(5 * .pi * Double(i) / 200)), 0.7) }
        case .cloud:
            // Seen from the middle, the edge is the farthest puff in each direction, with a flat base.
            let puffs = [(-0.95, 0.12, 0.45), (-0.4, -0.3, 0.6), (0.38, -0.2, 0.55), (0.95, 0.15, 0.42), (0, 0.1, 0.5)]
            return (0..<240).map { i in
                let a = 2 * .pi * Double(i) / 240, dx = cos(a), dy = sin(a)
                var reach = 0.0
                for (x, y, r) in puffs {
                    let along = x * dx + y * dy, off = x * dy - y * dx
                    if abs(off) < r { reach = max(reach, along + (r * r - off * off).squareRoot()) }
                }
                if dy > 0 {
                    // A solid body between the outer puffs keeps the base flat.
                    let base = 0.55 / dy
                    reach = min(max(reach, min(base, 0.95 / max(abs(dx), 1e-9))), base)
                }
                return Point(reach * dx, reach * dy)
            }
        case .moon:
            // Two arcs meeting at the tips.
            let tip = 50 * Double.pi / 180, center = Point(0.55, 0)
            let bite = center.distance(to: Point(cos(tip), sin(tip)))
            let inner = atan2(sin(tip), cos(tip) - center.x)
            return arc(Point(0, 0), 1, tip, 2 * .pi - tip, 90)
                + arc(center, bite, 2 * .pi - inner, inner, 60).dropFirst().dropLast()
        case .lightning:
            return [Point(0.55, 0), Point(0.1, 0.56), Point(0.42, 0.56), Point(0.25, 1), Point(0.9, 0.38), Point(0.56, 0.38), Point(0.85, 0)]
        case .speechBubble:
            let box = roundedBox(height: 0.78)
            // The tail goes in the bottom edge, after the first two corners.
            let tail = [Point(aspect * 0.5, 0.78), Point(aspect * 0.22, 1), Point(aspect * 0.3, 0.78)]
            return Array(box[..<50]) + tail + Array(box[50...])
        }
    }
}

extension PaintEngine {
    /// Draws a shape on the active layer with any colour or sparkle brush, as one undo step.
    /// Returns false if it can't be drawn, e.g. the layer is hidden.
    @discardableResult
    public func drawShape(_ kind: ShapeKind, from a: Point, to b: Point, filled: Bool, brush: Brush,
                          color: PaintColor, size: Double, opacity: Double, seed: UInt64 = 1) -> Bool {
        let strokes = kind.outline(from: a, to: b)
        guard transaction == nil, activeLayer.isVisible, !strokes.isEmpty else { return false }
        begin()
        let s = StrokeState(brush: brush, layer: activeLayer, color: color, size: max(size, 0.5), opacity: opacity, seed: seed)
        // Nobody sees the shape part-drawn, so it can all be done in one go at the end.
        s.queue = []
        stroke = s
        if case .sparkle(let finish) = brush.effect { noteSparkle(finish, color, s.opacity) }
        if filled, !kind.isOpen {
            fillInside(s, strokes[0])
            // Faint brushes would leave a pale rim around the solid middle.
            s.flowBoost = 4
        }
        for points in strokes { trace(s, points) }
        applyQueuedStamps(s)
        finish(s)
        commit()
        return true
    }

    /// Follows straight segments exactly. Freehand strokes are smoothed, which would round off corners.
    private func trace(_ s: StrokeState, _ points: [Point]) {
        // Steady, slightly firm pressure.
        let samples = points.map { StrokePoint($0, pressure: 0.7) }
        s.untilNext = 0
        for (p, q) in zip(samples, samples.dropFirst()) {
            turnCorner(s, at: p, towards: q)
            trace(s, p, .mid(p, q), q)
        }
        if points.count > 2, points.first == points.last { turnCorner(s, at: samples[0], towards: samples[1]) }
    }

    /// Swivels a brush that follows the stroke, so flat tips leave no notch at a sharp corner.
    private func turnCorner(_ s: StrokeState, at p: StrokePoint, towards q: StrokePoint) {
        guard case .followStroke = s.brush.angle, s.brush.aspect < 0.9, s.stampCount > 0, p.position != q.position else { return }
        let start = s.angle
        let end = atan2(q.position.y - p.position.y, q.position.x - p.position.x)
        let turn = atan2(sin(end - start), cos(end - start))
        guard abs(turn) > 0.3 else { return }
        let steps = Int((abs(turn) / 0.15).rounded(.up))
        for i in 0...steps {
            s.angle = start + turn * Double(i) / Double(steps)
            emit(s, p)
        }
    }

    /// Covers the inside of an outline in the stroke mask, with soft edges.
    private func fillInside(_ s: StrokeState, _ outline: [Point]) {
        let xs = outline.map(\.x), ys = outline.map(\.y)
        let r = IntRect(x0: Int(xs.min()!.rounded(.down)), y0: Int(ys.min()!.rounded(.down)),
                        x1: Int(xs.max()!.rounded(.up)), y1: Int(ys.max()!.rounded(.up))).intersection(bounds)
        guard !r.isEmpty else { return }
        willChange(s.layer, r)
        s.maskBounds = s.maskBounds.union(r)
        let grain = Float(s.brush.grain) * 0.6
        let lines = 4
        var cover = [Float](repeating: 0, count: r.width)
        for y in r.y0..<r.y1 {
            for i in cover.indices { cover[i] = 0 }
            for k in 0..<lines {
                let sy = Double(y) + (Double(k) + 0.5) / Double(lines)
                var hits: [Double] = []
                for (p, q) in zip(outline, outline.dropFirst()) where (p.y <= sy) != (q.y <= sy) {
                    hits.append(p.x + (sy - p.y) / (q.y - p.y) * (q.x - p.x))
                }
                hits.sort()
                for j in stride(from: 0, to: hits.count - 1, by: 2) {
                    let from = max(hits[j], Double(r.x0)) - Double(r.x0), to = min(hits[j + 1], Double(r.x1)) - Double(r.x0)
                    guard from < to else { continue }
                    for i in Int(from)..<min(Int(to.rounded(.up)), r.width) {
                        cover[i] += Float(min(to, Double(i + 1)) - max(from, Double(i))) / Float(lines)
                    }
                }
            }
            let row = mask + y * width
            for i in cover.indices where cover[i] > 0 {
                let x = r.x0 + i
                var c = min(cover[i], 1)
                // Pencils and crayons let the paper show through inside, too.
                if grain > 0 { c *= clamp01((paperGrain[(y & 255) << 8 | (x & 255)] - grain * 0.6) * 3 + (1 - grain)) }
                row[x] = max(row[x], UInt16(c * 65535))
            }
        }
    }
}
