import Foundation

/// A finish turns one flat colour into something that looks like it catches light.
public enum Finish: String, CaseIterable, Codable, Sendable { case metallic, glitter, shimmer, rainbow }

/// How a finish varies across the page, independent of colour. Tiles every 512 pixels.
/// It is fixed to the page, so going over the same spot doesn't churn the pattern.
struct FinishPattern {
    static let side = 512
    /// 0 = deepest shadow, 127 = the plain colour, 255 = white glint.
    let tone: [UInt8]
    /// Picks one of 64 hue variations.
    let tint: [UInt8]

    static func pattern(for finish: Finish) -> FinishPattern {
        switch finish {
        case .metallic: return metallic
        case .glitter: return glitter
        case .shimmer: return shimmer
        case .rainbow: return rainbow
        }
    }

    // Each is built once, on first use.
    private static let metallic = FinishPattern(seed: 11, flake: 2, sheen: 0.62, sparkle: 0.16, glints: 14)
    private static let glitter = FinishPattern(seed: 23, flake: 6, sheen: 0.1, sparkle: 0.85, glints: 110)
    private static let shimmer = FinishPattern(seed: 37, flake: 3, sheen: 0.3, sparkle: 0.3, glints: 30)
    private static let rainbow = FinishPattern(seed: 51, flake: 5, sheen: 0.15, sparkle: 0.7, glints: 90, bands: true)

    /// - Parameters:
    ///   - flake: flake size in pixels.
    ///   - sheen: strength of the broad, foil-like bands of light.
    ///   - sparkle: contrast between neighbouring flakes.
    ///   - glints: number of white twinkles per tile.
    private init(seed: UInt64, flake: Int, sheen: Float, sparkle: Float, glints: Int, bands: Bool = false) {
        let n = Self.side
        var rng = FastRandom(seed: seed &* 0x9E37_79B9_7F4A_7C15)
        // A whole number of cells, so the edges match up.
        let cells = n / flake, cell = Float(n) / Float(cells)
        let flakes = (0..<(cells * cells)).map { _ in
            (x: Float(rng.unit()), y: Float(rng.unit()), light: Float(rng.unit()), hue: Float(rng.unit()))
        }
        var tone = [UInt8](repeating: 0, count: n * n), tint = tone
        let turn = 2 * Float.pi / Float(n)
        for y in 0..<n {
            for x in 0..<n {
                // The nearest scattered centre decides which flake a pixel belongs to.
                let px = (Float(x) + 0.5) / cell, py = (Float(y) + 0.5) / cell
                let cx = Int(px), cy = Int(py)
                var best = Float.infinity, light: Float = 0, hue: Float = 0
                for j in (cy - 1)...(cy + 1) {
                    for i in (cx - 1)...(cx + 1) {
                        let f = flakes[(j + cells) % cells * cells + (i + cells) % cells]
                        let dx = Float(i) + f.x - px, dy = Float(j) + f.y - py
                        let d = dx * dx + dy * dy
                        if d < best { best = d; light = f.light; hue = f.hue }
                    }
                }
                let u = Float(x) * turn, v = Float(y) * turn
                let wave = sin(3 * u + 4 * v + 1.3 * sin(u - 2 * v) + 0.8 * sin(2 * u + v))
                // Cubing keeps most of the band near the plain colour, with tight highlights.
                let band = 0.35 * wave + 0.65 * wave * wave * wave
                let t = 0.5 + 0.5 * (sheen * band + sparkle * (light * 2 - 1))
                tone[y * n + x] = UInt8(clamp01(t) * 250)
                let drift = bands ? (u + v) / (2 * .pi) + 0.06 * hue : hue
                tint[y * n + x] = UInt8(Int(drift * 63.99) & 63)
            }
        }
        for _ in 0..<glints {
            let gx = rng.unit() * Double(n), gy = rng.unit() * Double(n)
            let pick = rng.unit(), radius = 3 + 9 * pick * pick
            let r = Int(radius.rounded(.up)) + 1
            for j in -r...r {
                for i in -r...r {
                    let x = Int(gx) + i, y = Int(gy) + j
                    let dx = Float((Double(x) + 0.5 - gx) / radius), dy = Float((Double(y) + 0.5 - gy) / radius)
                    let c = twinkle(dx, dy, pixel: Float(1 / radius))
                    let k = ((y + n) % n) * n + (x + n) % n
                    tone[k] = max(tone[k], UInt8(Float(tone[k]) + (255 - Float(tone[k])) * c))
                }
            }
        }
        self.tone = tone
        self.tint = tint
    }

    /// Every pixel this finish can produce for a colour: 64 tints of 256 tones.
    static func colors(for finish: Finish, _ color: PaintColor) -> [Pixel] {
        var table: [Pixel] = []
        table.reserveCapacity(64 * 256)
        for tint in 0..<64 {
            let mid = middle(finish, color, tint: tint)
            for tone in 0..<256 { table.append(shade(mid, tone: tone)) }
        }
        return table
    }

    /// The colour before light and shadow.
    static func middle(_ finish: Finish, _ color: PaintColor, tint: Int) -> SIMD4<Float> {
        let k = Double(tint) / 64
        if finish == .rainbow { return toFloat(PaintColor(hue: k, saturation: 0.8, brightness: 0.95).opaquePixel) }
        let base = color.hsb
        // White has no room for highlights and would vanish on paper; start from silver.
        let brightness = min(base.brightness, 0.78 + 0.22 * min(base.saturation * 3, 1))
        return toFloat(PaintColor(hue: base.hue + (k - 0.5) * 0.035, saturation: base.saturation, brightness: brightness).opaquePixel)
    }

    static func shade(_ m: SIMD4<Float>, tone: Int) -> Pixel {
        let white = SIMD4<Float>(repeating: 255)
        // Metals keep their colour in shadow: gold goes to bronze, white to silver.
        let shadow = SIMD4<Float>(m.x * 0.42, m.y * 0.38, m.z * 0.42, 255)
        let light = m + (white - m) * 0.72
        let t = Float(tone) / 255
        if t < 0.5 { return toPixel(shadow + (m - shadow) * (t * 2)) }
        if t < 0.9 { return toPixel(m + (light - m) * ((t - 0.5) / 0.4)) }
        return toPixel(light + (white - light) * ((t - 0.9) / 0.1))
    }
}

/// A finish in one particular colour, ready to look up pixel by pixel.
struct FinishPaint {
    private let pattern: FinishPattern
    private let colors: [Pixel]

    init(_ finish: Finish, _ color: PaintColor) {
        pattern = .pattern(for: finish)
        colors = FinishPattern.colors(for: finish, color)
    }

    @inline(__always) func pixel(_ x: Int, _ y: Int) -> Pixel {
        let n = FinishPattern.side, i = (y & (n - 1)) * n + (x & (n - 1))
        return colors[Int(pattern.tint[i]) << 8 | Int(pattern.tone[i])]
    }
}

/// A sparkly paint that has been used on a picture. The bucket needs these to see a
/// glittery area as one area, not thousands of differently coloured flakes.
public struct SparkleUse: Codable, Hashable, Sendable {
    public let finish: Finish
    public let color: PaintColor
    public let opacity: Double

    /// How this paint looks on white paper.
    func expected(_ x: Int, _ y: Int) -> Pixel {
        let n = FinishPattern.side, i = (y & (n - 1)) * n + (x & (n - 1)), p = FinishPattern.pattern(for: finish)
        let lit = FinishPattern.shade(FinishPattern.middle(finish, color, tint: Int(p.tint[i])), tone: Int(p.tone[i]))
        return over(scale(lit, alpha255(opacity)), 0xFFFF_FFFF)
    }
}

/// Coverage of a four-point twinkle in unit coordinates (-1...1).
private func twinkle(_ x: Float, _ y: Float, pixel: Float) -> Float {
    clamp01((1 - abs(x).squareRoot() - abs(y).squareRoot()) / max(pixel, 0.05) * 0.7)
}
