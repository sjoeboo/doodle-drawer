import Foundation

final class StrokeState {
    let brush: Brush
    let layer: Layer
    let color: PaintColor
    let size: Double
    let opacity: Double
    var rng: FastRandom

    var points: [StrokePoint] = []
    /// Distance still to travel before the next stamp.
    var untilNext = 0.0
    var stampCount = 0
    var angle = 0.0
    var maskBounds = IntRect.empty
    /// When set, stamps are saved up here for `applyQueuedStamps` rather than drawn one by one.
    var queue: [(stamp: Stamp, rect: IntRect)]?
    var flowBoost = 1.0
    /// Set for sparkle brushes: where the light falls, and the colours to show there.
    let finish: FinishPaint?

    // Smudge: paint currently on the finger, premultiplied floats.
    var carry: [SIMD4<Float>] = []
    var carrySide = 0

    init(brush: Brush, layer: Layer, color: PaintColor, size: Double, opacity: Double, seed: UInt64) {
        self.brush = brush; self.layer = layer; self.color = color
        self.size = size; self.opacity = clamp01(opacity)
        rng = FastRandom(seed: seed)
        if case .sparkle(let f) = brush.effect {
            finish = FinishPaint(f, color)
        } else {
            finish = nil
        }
    }
}

extension PaintEngine {
    public var isStroking: Bool { stroke != nil }

    /// Starts a stroke on the active layer. For blend brushes `opacity` is the strength.
    /// Returns false when drawing isn't possible, e.g. the layer is hidden.
    @discardableResult
    public func beginStroke(brush: Brush, color: PaintColor, size: Double, opacity: Double,
                            at point: StrokePoint, seed: UInt64 = 1) -> Bool {
        guard transaction == nil, activeLayer.isVisible else { return false }
        begin()
        let s = StrokeState(brush: brush, layer: activeLayer, color: color, size: max(size, 0.5), opacity: opacity, seed: seed)
        stroke = s
        if case .sparkle(let finish) = brush.effect { noteSparkle(finish, color, s.opacity) }
        s.points = [point]
        // A tip that follows the stroke has no direction yet, so it waits for movement.
        if case .followStroke = brush.angle { return true }
        emit(s, point)
        s.untilNext = spacing(s, point)
        return true
    }

    /// Adds a sample. The curve runs through midpoints, so it trails by half a segment.
    public func continueStroke(to point: StrokePoint) {
        guard let s = stroke, let last = s.points.last else { return }
        // Ignore jitter: a zero-length segment has no direction.
        guard last.position.distance(to: point.position) > 0.25 else { return }
        let start = s.points.count == 1 ? last : StrokePoint.mid(s.points[s.points.count - 2], last)
        let end = StrokePoint.mid(last, point)
        trace(s, start, last, end)
        s.points.append(point)
        if s.points.count > 2 { s.points.removeFirst() }
    }

    public func endStroke() {
        guard let s = stroke, let last = s.points.last else { return }
        if s.points.count > 1 {
            let start = StrokePoint.mid(s.points[0], last)
            trace(s, start, StrokePoint.mid(start, last), last)
        }
        // A tap must always leave a mark.
        if s.stampCount == 0 { emit(s, last) }
        finish(s)
        commit()
    }

    /// Abandons the stroke, e.g. when a second finger lands to pinch.
    public func cancelStroke() {
        guard let s = stroke else { return }
        finish(s)
        rollback()
    }

    func finish(_ s: StrokeState) {
        for y in s.maskBounds.y0..<max(s.maskBounds.y0, s.maskBounds.y1) {
            (mask + y * width + s.maskBounds.x0).update(repeating: 0, count: s.maskBounds.width)
        }
        stroke = nil
    }

    /// Walks a quadratic curve, dropping stamps at even distances.
    func trace(_ s: StrokeState, _ a: StrokePoint, _ c: StrokePoint, _ b: StrokePoint) {
        let length = a.position.distance(to: c.position) + c.position.distance(to: b.position)
        guard length > 0 else { return }
        let steps = max(1, Int((length / 2).rounded(.up)))
        var prev = a
        for i in 1...steps {
            let next = StrokePoint.curve(a, c, b, Double(i) / Double(steps))
            let d = prev.position.distance(to: next.position)
            if d > 0 {
                s.angle = atan2(next.position.y - prev.position.y, next.position.x - prev.position.x)
                var travelled = s.untilNext
                while travelled <= d {
                    let p = StrokePoint.lerp(prev, next, travelled / d)
                    emit(s, p)
                    travelled += spacing(s, p)
                }
                s.untilNext = travelled - d
            }
            prev = next
        }
    }

    private func radius(_ s: StrokeState, _ p: StrokePoint) -> Double {
        let b = s.brush
        // Pencils only start shading sideways past a natural writing angle.
        let lean = clamp01((p.tilt - 0.45) / 0.45)
        return s.size / 2 * (b.minSize + (1 - b.minSize) * p.pressure) * (1 + b.tiltWiden * lean)
    }

    private func spacing(_ s: StrokeState, _ p: StrokePoint) -> Double {
        max(0.5, radius(s, p) * 2 * s.brush.spacing)
    }

    func emit(_ s: StrokeState, _ p: StrokePoint) {
        s.stampCount += 1
        let b = s.brush
        let angle: Double
        switch b.angle {
        case .fixed(let a): angle = a
        case .followStroke: angle = s.angle
        }
        let stamp = Stamp(x: p.position.x, y: p.position.y, radius: radius(s, p), angle: angle,
                          flow: min(b.flow * (b.minFlow + (1 - b.minFlow) * p.pressure) * s.flowBoost, 1),
                          // Pressing harder pushes pigment into the paper's valleys.
                          grain: b.grain * (1 - 0.6 * p.pressure))
        switch b.effect {
        case .color, .erase, .sparkle: stampMask(s, stamp)
        case .smudge: smudge(s, stamp)
        case .soften: soften(s, stamp)
        }
    }

    // MARK: Colour and eraser

    private func stampMask(_ s: StrokeState, _ st: Stamp) {
        let full = IntRect(centerX: st.x, centerY: st.y, radius: max(st.radius, 0.5) * 1.42 + 1)
        let r = full.intersection(bounds)
        guard !r.isEmpty else { return }
        s.maskBounds = s.maskBounds.union(r)
        willChange(s.layer, r)
        if s.queue != nil {
            s.queue!.append((st, r))
        } else {
            cover(r, with: st, brush: s.brush, rng: &s.rng)
            blendMask(s, r)
        }
    }

    /// Draws all queued stamps. Each core takes a band of rows and applies every stamp to
    /// it in order, so the result is the same as drawing them one after another.
    func applyQueuedStamps(_ s: StrokeState) {
        guard let queue = s.queue, !s.maskBounds.isEmpty else { return }
        let area = s.maskBounds, bands = min(16, max(1, area.height / 32)), brush = s.brush
        let seeds = (0..<bands).map { _ in s.rng.next() }
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            var rng = FastRandom(seed: seeds[i])
            let band = IntRect(x0: area.x0, y0: area.y0 + area.height * i / bands,
                               x1: area.x1, y1: area.y0 + area.height * (i + 1) / bands)
            for (stamp, rect) in queue {
                let r = rect.intersection(band)
                if !r.isEmpty { cover(r, with: stamp, brush: brush, rng: &rng) }
            }
        }
        blendMask(s, area)
    }

    /// Adds one stamp's coverage to the mask within `r`.
    private func cover(_ r: IntRect, with st: Stamp, brush: Brush, rng: inout FastRandom) {
        let tip = TipEvaluator(brush: brush, stamp: st)
        let flow = Float(st.flow), grain = Float(st.grain)
        let solid = brush.flow >= 1
        let spray = brush.shape == .spray, bristle = brush.shape == .bristle
        paperGrain.withUnsafeBufferPointer { paper in
            for y in r.y0..<r.y1 {
                let row = mask + y * width
                let dy = Float(Double(y) + 0.5 - st.y)
                for x in r.x0..<r.x1 {
                    var c = tip.coverage(Float(Double(x) + 0.5 - st.x), dy)
                    if c <= 0 { continue }
                    if spray {
                        // Each droplet is an all-or-nothing speck; density falls off outward.
                        if Float(rng.next() >> 40) / Float(1 << 24) > c * flow * 0.06 { continue }
                        row[x] = 65535
                        continue
                    }
                    if grain > 0 {
                        let tooth = paper[(y & 255) << 8 | (x & 255)]
                        c *= clamp01((tooth - grain * 0.6) * 3 + (1 - grain))
                    }
                    let old = Float(row[x])
                    let new: Float
                    if solid {
                        // Max, so overlapping stamps keep a clean anti-aliased edge.
                        new = max(old, c * 65535)
                    } else if bristle {
                        // Build up to each streak's own density, not to solid, so streaks survive.
                        new = old + max(0, min(c * 1.4, 1) * 65535 - old) * flow
                    } else {
                        new = old + (65535 - old) * c * flow
                    }
                    row[x] = UInt16(min(new, 65535))
                }
            }
        }
    }

    /// Recomputes layer pixels as "before + colour through mask".
    func blendMask(_ s: StrokeState, _ r: IntRect) {
        guard !r.isEmpty, let entry = transaction else { return }
        let t = Self.tileSize, across = (width + t - 1) / t
        let color = s.color.opaquePixel
        let opacity = UInt32((s.opacity * 65536).rounded())
        let erase = s.brush.effect == .erase
        let id = ObjectIdentifier(s.layer)
        for ty in (r.y0 / t)...((r.y1 - 1) / t) {
            for tx in (r.x0 / t)...((r.x1 - 1) / t) {
                guard let tile = entry.tiles[.init(layer: id, index: ty * across + tx)] else { continue }
                let part = r.intersection(tile.rect)
                tile.pixels.withUnsafeBufferPointer { before in
                    for y in part.y0..<part.y1 {
                        let m = mask + y * width, out = s.layer.bitmap.pixels + y * width
                        let src = before.baseAddress! + (y - tile.rect.y0) * tile.rect.width - tile.rect.x0
                        for x in part.x0..<part.x1 where m[x] != 0 {
                            let a = min((((UInt32(m[x]) &* (opacity >> 1)) >> 15) &* 255 &+ 32768) >> 16, 255)
                            if erase {
                                out[x] = scale(src[x], 255 - a)
                            } else if let finish = s.finish {
                                out[x] = over(scale(finish.pixel(x, y), a), src[x])
                            } else {
                                out[x] = over(scale(color, a), src[x])
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Blending

    private func smudge(_ s: StrokeState, _ st: Stamp) {
        // Whole-pixel steps: resampling every stamp would blur the paint by itself.
        let half = max(1, Int(st.radius.rounded(.up)))
        let cx = Int(st.x.rounded(.down)), cy = Int(st.y.rounded(.down))
        let maxHalf = max(1, Int((s.size / 2).rounded(.up))) + 1
        let side = maxHalf * 2 + 1
        let px = s.layer.bitmap.pixels, w = width, h = height

        @inline(__always) func canvas(_ x: Int, _ y: Int) -> SIMD4<Float> {
            // Off-canvas repeats the edge so transparency isn't dragged in.
            toFloat(px[min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)])
        }
        if s.carry.isEmpty {
            s.carrySide = side
            s.carry = [SIMD4<Float>](unsafeUninitializedCapacity: side * side) { out, count in
                for j in 0..<side {
                    for i in 0..<side { (out.baseAddress! + j * side + i).initialize(to: canvas(cx + i - maxHalf, cy + j - maxHalf)) }
                }
                count = side * side
            }
            return
        }
        let r = IntRect(x0: cx - half, y0: cy - half, x1: cx + half + 1, y1: cy + half + 1)
        let visible = r.intersection(bounds)
        guard !visible.isEmpty else { return }
        willChange(s.layer, visible)
        let tip = TipEvaluator(brush: s.brush, stamp: st)
        // How much paint stays on the finger from one stamp to the next.
        let keep = Float(0.2 + 0.77 * s.opacity.squareRoot())
        s.carry.withUnsafeMutableBufferPointer { carry in
            for j in -maxHalf...maxHalf {
                for i in -maxHalf...maxHalf {
                    let x = cx + i, y = cy + j, ci = (j + maxHalf) * side + i + maxHalf
                    let here = canvas(x, y)
                    let mixed = carry[ci] * keep + here * (1 - keep)
                    carry[ci] = mixed
                    guard x >= 0, y >= 0, x < w, y < h else { continue }
                    let c = tip.coverage(Float(i), Float(j))
                    if c > 0 { px[y * w + x] = toPixel(here + (mixed - here) * c) }
                }
            }
        }
    }

    private func soften(_ s: StrokeState, _ st: Stamp) {
        let r = IntRect(centerX: st.x, centerY: st.y, radius: st.radius + 1).intersection(bounds)
        guard !r.isEmpty else { return }
        willChange(s.layer, r)
        let blur = max(1, min(12, Int((s.opacity * st.radius * 0.25).rounded())))
        let src = r.insetBy(-blur).intersection(bounds)
        let px = s.layer.bitmap.pixels
        let sw = src.width, sh = src.height, rw = r.width
        // Separable box blur using running sums, so cost doesn't depend on the radius.
        var horizontal = [SIMD4<Float>](repeating: .zero, count: rw * sh)
        for y in 0..<sh {
            let row = px + (src.y0 + y) * width + src.x0
            @inline(__always) func at(_ i: Int) -> SIMD4<Float> { toFloat(row[min(max(i, 0), sw - 1)]) }
            let off = r.x0 - src.x0
            var sum = SIMD4<Float>.zero
            for i in (off - blur)...(off + blur) { sum += at(i) }
            for x in 0..<rw {
                horizontal[y * rw + x] = sum
                sum += at(off + x + blur + 1) - at(off + x - blur)
            }
        }
        let tip = TipEvaluator(brush: s.brush, stamp: st)
        let norm = 1 / Float((2 * blur + 1) * (2 * blur + 1))
        let off = r.y0 - src.y0
        for x in 0..<rw {
            @inline(__always) func at(_ i: Int) -> SIMD4<Float> { horizontal[min(max(i, 0), sh - 1) * rw + x] }
            var sum = SIMD4<Float>.zero
            for i in (off - blur)...(off + blur) { sum += at(i) }
            let dx = Float(Double(r.x0 + x) + 0.5 - st.x)
            for y in 0..<r.height {
                let c = tip.coverage(dx, Float(Double(r.y0 + y) + 0.5 - st.y)) * Float(0.3 + 0.7 * s.opacity)
                if c > 0 {
                    let i = (r.y0 + y) * width + r.x0 + x
                    let here = toFloat(px[i])
                    px[i] = toPixel(here + (sum * norm - here) * c)
                }
                sum += at(off + y + blur + 1) - at(off + y - blur)
            }
        }
    }
}

extension StrokePoint {
    static func lerp(_ a: StrokePoint, _ b: StrokePoint, _ t: Double) -> StrokePoint {
        StrokePoint(Point(a.position.x + (b.position.x - a.position.x) * t, a.position.y + (b.position.y - a.position.y) * t),
                    pressure: a.pressure + (b.pressure - a.pressure) * t, tilt: a.tilt + (b.tilt - a.tilt) * t)
    }
    static func mid(_ a: StrokePoint, _ b: StrokePoint) -> StrokePoint { lerp(a, b, 0.5) }
    static func curve(_ a: StrokePoint, _ c: StrokePoint, _ b: StrokePoint, _ t: Double) -> StrokePoint {
        lerp(lerp(a, c, t), lerp(c, b, t), t)
    }
}
