import Foundation

extension PaintEngine {
    /// Bucket fill on the active layer. The area is found from the visible picture,
    /// so outlines on any layer hold the colour in. Returns false if nothing was filled.
    @discardableResult
    public func fill(x: Int, y: Int, color: PaintColor, opacity: Double = 1, tolerance: Double = 0.2) -> Bool {
        guard transaction == nil, activeLayer.isVisible,
              x >= 0, y >= 0, x < width, y < height else { return false }
        refreshDisplay()
        let w = width, h = height, n = w * h
        let view = display.pixels
        let seed = view[y * w + x]
        let limit = Int32((clamp01(tolerance) * 255).rounded())

        @inline(__always) func difference(_ p: Pixel) -> Int32 {
            let dr = abs(Int32(p & 255) - Int32(seed & 255))
            let dg = abs(Int32((p >> 8) & 255) - Int32((seed >> 8) & 255))
            let db = abs(Int32((p >> 16) & 255) - Int32((seed >> 16) & 255))
            return max(dr, dg, db)
        }

        // 0 = outside, 1 = filled, 2... = fringe ring around it.
        let region = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        region.initialize(repeating: 0, count: n)
        defer { region.deallocate() }

        // Scanline flood fill.
        var box = IntRect.empty
        var stack = [(x, y)]
        while let (sx, sy) = stack.popLast() {
            let row = sy * w
            if region[row + sx] != 0 { continue }
            var left = sx, right = sx
            while left > 0, region[row + left - 1] == 0, difference(view[row + left - 1]) <= limit { left -= 1 }
            while right < w - 1, region[row + right + 1] == 0, difference(view[row + right + 1]) <= limit { right += 1 }
            for i in left...right { region[row + i] = 1 }
            box = box.union(IntRect(x0: left, y0: sy, x1: right + 1, y1: sy + 1))
            for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                let nrow = ny * w
                var open = false
                for i in left...right {
                    let ok = region[nrow + i] == 0 && difference(view[nrow + i]) <= limit
                    if ok && !open { stack.append((i, ny)) }
                    open = ok
                }
            }
        }

        // Grow two pixels under the soft edge of outlines, or a pale halo remains.
        let rings: UInt8 = 2
        for ring in 0..<rings {
            let mark = ring + 2, from = ring + 1
            let grown = box.insetBy(-1).intersection(bounds)
            for py in grown.y0..<grown.y1 {
                for px in grown.x0..<grown.x1 where region[py * w + px] == 0 {
                    let i = py * w + px
                    if (px > 0 && region[i - 1] == from) || (px < w - 1 && region[i + 1] == from)
                        || (py > 0 && region[i - w] == from) || (py < h - 1 && region[i + w] == from) {
                        region[i] = mark
                    }
                }
            }
            box = grown
        }

        begin()
        let layer = activeLayer
        willChange(layer, box)
        let out = layer.bitmap.pixels
        let paint = scale(color.opaquePixel, alpha255(opacity))
        // On bare canvas, paint goes behind this layer's own lines and keeps them crisp.
        let behind = out[y * w + x] >> 24 == 0
        let above = layers[(activeIndex + 1)...].filter { $0.isVisible && $0.opacity > 0 }.map(\.bitmap.pixels)
        for py in box.y0..<box.y1 {
            for px in box.x0..<box.x1 {
                let i = py * w + px
                let kind = region[i]
                if kind == 0 { continue }
                let old = out[i]
                if behind && old >> 24 > 0 {
                    out[i] = over(old, paint)
                } else if kind == 1 || (behind && above.contains { $0[i] >> 24 > 0 }) {
                    out[i] = over(paint, old)
                } else {
                    // Fade out as the edge pixel turns into the outline.
                    let near = 255 - UInt32(min(difference(view[i]), 255))
                    out[i] = over(scale(paint, near), old)
                }
            }
        }
        commit()
        return true
    }
}
