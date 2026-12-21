import Foundation

/// An area picked out with the select tool.
public struct Selection {
    public let bounds: IntRect
    /// Row-major coverage of `bounds`; nil means the whole rectangle.
    let coverage: [UInt8]?

    public init(rect: IntRect) { bounds = rect; coverage = nil }

    /// Everything inside a closed freehand outline (even-odd rule).
    public init?(lasso points: [Point], within canvas: IntRect) {
        guard points.count > 2 else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = IntRect(x0: Int(xs.min()!.rounded(.down)), y0: Int(ys.min()!.rounded(.down)),
                          x1: Int(xs.max()!.rounded(.up)), y1: Int(ys.max()!.rounded(.up))).intersection(canvas)
        guard box.width > 1, box.height > 1 else { return nil }
        var cover = [UInt8](repeating: 0, count: box.area)
        var any = false
        for row in 0..<box.height {
            let y = Double(box.y0 + row) + 0.5
            var hits: [Double] = []
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                if (a.y <= y) != (b.y <= y) { hits.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            hits.sort()
            for k in stride(from: 0, to: hits.count - 1, by: 2) {
                let from = max(Int((hits[k] - 0.5).rounded(.up)) - box.x0, 0)
                let to = min(Int((hits[k + 1] - 0.5).rounded(.up)) - box.x0, box.width)
                if from < to {
                    any = true
                    for i in from..<to { cover[row * box.width + i] = 255 }
                }
            }
        }
        guard any else { return nil }
        bounds = box; coverage = cover
    }

    /// Whether a point on the canvas falls inside the selection.
    public func contains(_ p: Point) -> Bool {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= bounds.x0, x < bounds.x1, y >= bounds.y0, y < bounds.y1 else { return false }
        return contains(x, y)
    }

    @inline(__always) func contains(_ x: Int, _ y: Int) -> Bool {
        guard let coverage else { return true }
        return coverage[(y - bounds.y0) * bounds.width + x - bounds.x0] != 0
    }
}

/// Where a floating piece sits on the canvas.
public struct Placement: Equatable, Sendable {
    public var center: Point
    public var scale: Double
    public var rotation: Double
    public init(center: Point, scale: Double = 1, rotation: Double = 0) {
        self.center = center; self.scale = scale; self.rotation = rotation
    }
}

extension PaintEngine {
    /// Copies the selected part of the active layer, trimmed to actual paint.
    /// Returns nil when the selection has nothing in it.
    public func copyPixels(_ sel: Selection) -> (bitmap: Bitmap, center: Point)? {
        let r = sel.bounds.intersection(bounds)
        let src = activeLayer.bitmap
        var used = IntRect.empty
        for y in r.y0..<max(r.y0, r.y1) {
            for x in r.x0..<r.x1 where src.pixels[y * width + x] != 0 && sel.contains(x, y) {
                used = used.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
            }
        }
        guard !used.isEmpty else { return nil }
        let out = Bitmap(width: used.width, height: used.height)
        for y in used.y0..<used.y1 {
            for x in used.x0..<used.x1 where sel.contains(x, y) {
                out.pixels[(y - used.y0) * used.width + x - used.x0] = src.pixels[y * width + x]
            }
        }
        return (out, Point(Double(used.x0 + used.x1) / 2, Double(used.y0 + used.y1) / 2))
    }

    /// Erases the selected part of the active layer as one undo step.
    public func deletePixels(_ sel: Selection) {
        guard transaction == nil else { return }
        begin()
        erase(sel)
        commit()
    }

    private func erase(_ sel: Selection) {
        let r = sel.bounds.intersection(bounds)
        willChange(activeLayer, r)
        let px = activeLayer.bitmap.pixels
        for y in r.y0..<max(r.y0, r.y1) {
            for x in r.x0..<r.x1 where sel.contains(x, y) { px[y * width + x] = 0 }
        }
    }

    public var isLifting: Bool { transaction != nil && stroke == nil }

    /// Cuts the selection out so it can be dragged about. Finish with `drop` or
    /// `cancelLift`; until then the lift is part of an open undo step.
    public func lift(_ sel: Selection) -> (bitmap: Bitmap, center: Point)? {
        guard transaction == nil, activeLayer.isVisible, let piece = copyPixels(sel) else { return nil }
        begin()
        erase(sel)
        return piece
    }

    public func cancelLift() {
        guard isLifting else { return }
        rollback()
    }

    /// Stamps a piece onto the active layer, together with any lift as one undo step.
    public func drop(_ piece: Bitmap, at place: Placement) {
        guard stroke == nil else { return }
        if transaction == nil { begin() }
        let s = max(place.scale, 0.01)
        let c = cos(place.rotation), sn = sin(place.rotation)
        let hw = Double(piece.width) / 2, hh = Double(piece.height) / 2
        let ex = (abs(c) * hw + abs(sn) * hh) * s + 1, ey = (abs(sn) * hw + abs(c) * hh) * s + 1
        let r = IntRect(x0: Int((place.center.x - ex).rounded(.down)), y0: Int((place.center.y - ey).rounded(.down)),
                        x1: Int((place.center.x + ex).rounded(.up)), y1: Int((place.center.y + ey).rounded(.up))).intersection(bounds)
        if !r.isEmpty {
            willChange(activeLayer, r)
            let px = activeLayer.bitmap.pixels
            // Shrinking averages several samples per pixel, otherwise thin lines break up.
            let taps = min(4, max(1, Int((1 / s).rounded(.up))))
            for y in r.y0..<r.y1 {
                for x in r.x0..<r.x1 {
                    var sum = SIMD4<Float>.zero
                    for j in 0..<taps {
                        for i in 0..<taps {
                            let dx = (Double(x) + (Double(i) + 0.5) / Double(taps) - place.center.x) / s
                            let dy = (Double(y) + (Double(j) + 0.5) / Double(taps) - place.center.y) / s
                            sum += piece.sample(dx * c + dy * sn + hw, dy * c - dx * sn + hh)
                        }
                    }
                    let p = toPixel(sum / Float(taps * taps))
                    if p >> 24 != 0 { px[y * width + x] = over(p, px[y * width + x]) }
                }
            }
        }
        commit()
    }
}
