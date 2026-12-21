import Foundation

/// Tileable value noise that stands in for paper tooth. 256x256, values 0...1.
let paperGrain: [Float] = {
    let n = 256
    var rng = FastRandom(seed: 0x5EED_CAFE)
    func octave(_ cell: Int) -> [Float] {
        let c = n / cell
        let lattice = (0..<(c * c)).map { _ in Float(rng.unit()) }
        var out = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let cx = x / cell, cy = y / cell
                let tx = Float(x % cell) / Float(cell), ty = Float(y % cell) / Float(cell)
                let a = lattice[cy * c + cx], b = lattice[cy * c + (cx + 1) % c]
                let d = lattice[(cy + 1) % c * c + cx], e = lattice[(cy + 1) % c * c + (cx + 1) % c]
                out[y * n + x] = (a + (b - a) * tx) * (1 - ty) + (d + (e - d) * tx) * ty
            }
        }
        return out
    }
    let coarse = octave(4), mid = octave(2), fine = octave(1)
    let mixed = (0..<(n * n)).map { coarse[$0] * 0.3 + mid[$0] * 0.4 + fine[$0] * 0.3 }
    // Stretch the contrast: averaged noise bunches up around the middle.
    return mixed.map { clamp01(($0 - 0.25) / 0.5) }
}()

/// Paint density across a bristle brush, 128 streaks from edge to edge.
let bristleStreaks: [Float] = {
    var rng = FastRandom(seed: 0xB215_71E5)
    let raw = (0..<128).map { _ in Float(rng.unit()) }
    return raw.indices.map { i in
        0.25 + 0.75 * (raw[max(i - 1, 0)] + raw[i] * 2 + raw[min(i + 1, 127)]) / 4
    }
}()

/// One placement of a brush tip.
struct Stamp {
    var x: Double, y: Double
    var radius: Double
    var angle: Double
    var flow: Double
    /// Paper tooth strength at this pressure.
    var grain: Double
}

/// Coverage 0...1 of a tip at an offset from the stamp's centre.
struct TipEvaluator {
    let shape: TipShape
    let r: Float, halfThick: Float, hardness: Float
    let cosA: Float, sinA: Float
    let feather: Float

    init(brush: Brush, stamp: Stamp) {
        shape = brush.shape
        // Below half a pixel a tip would vanish between pixel centres.
        r = Float(max(stamp.radius, 0.5))
        halfThick = max(r * Float(brush.aspect), 0.5)
        hardness = Float(brush.hardness)
        cosA = Float(cos(stamp.angle)); sinA = Float(sin(stamp.angle))
        feather = max(1, r * (1 - Float(brush.hardness)))
    }

    @inline(__always) func coverage(_ dx: Float, _ dy: Float) -> Float {
        switch shape {
        case .round, .spray:
            return radial((dx * dx + dy * dy).squareRoot())
        case .chisel:
            let u = abs(dx * cosA + dy * sinA), v = abs(dy * cosA - dx * sinA)
            return clamp01(r + 0.5 - u) * clamp01(halfThick + 0.5 - v)
        case .bristle:
            // u runs along the stroke, v across it.
            let u = dx * cosA + dy * sinA, v = dy * cosA - dx * sinA
            let edge: Float
            if halfThick < r * 0.99 {
                edge = clamp01(halfThick + 0.5 - abs(u)) * clamp01((r + 0.5 - abs(v)) / max(1, feather * 0.5))
            } else {
                edge = radial((dx * dx + dy * dy).squareRoot())
            }
            if edge <= 0 { return 0 }
            let s = min(max((v / r + 1) * 63.5, 0), 126.99)
            let i = Int(s), f = s - Float(i)
            return bristleStreaks.withUnsafeBufferPointer { edge * ($0[i] * (1 - f) + $0[i + 1] * f) }
        }
    }

    /// The edge is centred on the radius for hard tips, so thin lines keep their width.
    @inline(__always) private func radial(_ d: Float) -> Float {
        let t = clamp01((r + 0.5 - d) / feather)
        return feather <= 1 ? t : t * t * (3 - 2 * t)
    }
}

/// Coverage of a sparkle sprite, in unit coordinates (-1...1).
@inline(__always) func spriteCoverage(_ sprite: Sprite, _ x: Float, _ y: Float, pixel: Float) -> Float {
    switch sprite {
    case .star:
        // Astroid: |x|^(2/3) + |y|^(2/3) <= 1 gives the classic four-point twinkle.
        let ax = abs(x), ay = abs(y)
        let d = pow(ax, 0.5) + pow(ay, 0.5)
        return clamp01((1 - d) / max(pixel, 0.05) * 0.7)
    case .glitter:
        return clamp01((1 - (abs(x) + abs(y))) / pixel)
    case .heart:
        // Heart curve x² + y² - |x|^⅔·y = 1, flipped because y points down.
        let hx = x * 1.2, hy = -y * 1.2 + 0.1
        let g = hx * hx + hy * hy - 1 - pow(abs(hx), 2.0 / 3.0) * hy
        return clamp01(0.5 - g / (pixel * 2.4))
    }
}
