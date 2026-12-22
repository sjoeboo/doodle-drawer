import Foundation

/// Premultiplied RGBA, 8 bits each, R in the lowest byte (R,G,B,A in memory).
public typealias Pixel = UInt32

/// A plain, non-premultiplied colour.
public struct PaintColor: Equatable, Hashable, Codable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) { self.r = r; self.g = g; self.b = b }

    public init(hex: UInt32) {
        self.init(r: UInt8((hex >> 16) & 255), g: UInt8((hex >> 8) & 255), b: UInt8(hex & 255))
    }

    /// All components 0...1; hue wraps.
    public init(hue: Double, saturation: Double, brightness: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        let s = clamp01(saturation), v = clamp01(brightness)
        let f = h - h.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        let (r, g, b): (Double, Double, Double)
        switch Int(h) % 6 {
        case 0: (r, g, b) = (v, t, p)
        case 1: (r, g, b) = (q, v, p)
        case 2: (r, g, b) = (p, v, t)
        case 3: (r, g, b) = (p, q, v)
        case 4: (r, g, b) = (t, p, v)
        default: (r, g, b) = (v, p, q)
        }
        self.init(r: UInt8((r * 255).rounded()), g: UInt8((g * 255).rounded()), b: UInt8((b * 255).rounded()))
    }

    public var hsb: (hue: Double, saturation: Double, brightness: Double) {
        let R = Double(r) / 255, G = Double(g) / 255, B = Double(b) / 255
        let mx = max(R, G, B), mn = min(R, G, B), d = mx - mn
        guard d > 0 else { return (0, 0, mx) }
        var h: Double
        if mx == R { h = (G - B) / d } else if mx == G { h = 2 + (B - R) / d } else { h = 4 + (R - G) / d }
        h /= 6
        if h < 0 { h += 1 }
        return (h, d / mx, mx)
    }

    public var opaquePixel: Pixel { UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | 0xFF00_0000 }
}

/// Scales all four channels by a/255, correctly rounded.
@inline(__always) func scale(_ p: Pixel, _ a: UInt32) -> Pixel {
    var lo = (p & 0x00FF_00FF) &* a &+ 0x0080_0080
    lo = ((lo &+ ((lo >> 8) & 0x00FF_00FF)) >> 8) & 0x00FF_00FF
    var hi = ((p >> 8) & 0x00FF_00FF) &* a &+ 0x0080_0080
    hi = (hi &+ ((hi >> 8) & 0x00FF_00FF)) & 0xFF00_FF00
    return lo | hi
}

/// Adds premultiplied pixels, saturating each channel. Rounding in `scale` can
/// overshoot by one, and a wrapped channel would show up as a bright speck.
@inline(__always) func addSat(_ a: Pixel, _ b: Pixel) -> Pixel {
    var lo = (a & 0x00FF_00FF) &+ (b & 0x00FF_00FF)
    var hi = ((a >> 8) & 0x00FF_00FF) &+ ((b >> 8) & 0x00FF_00FF)
    lo |= ((lo >> 8) & 0x0001_0001) &* 0xFF
    hi |= ((hi >> 8) & 0x0001_0001) &* 0xFF
    return (lo & 0x00FF_00FF) | ((hi & 0x00FF_00FF) << 8)
}

/// Source-over for premultiplied pixels.
@inline(__always) func over(_ src: Pixel, _ dst: Pixel) -> Pixel {
    let a = src >> 24
    if a == 255 { return src }
    if a == 0 { return dst }
    return addSat(src, scale(dst, 255 - a))
}

@inline(__always) func toFloat(_ p: Pixel) -> SIMD4<Float> {
    SIMD4<Float>(Float(p & 255), Float((p >> 8) & 255), Float((p >> 16) & 255), Float(p >> 24))
}

@inline(__always) func toPixel(_ v: SIMD4<Float>) -> Pixel {
    let a = min(max(v.w + 0.5, 0), 255)
    // Colour may never exceed alpha in premultiplied form.
    let r = min(max(v.x + 0.5, 0), a), g = min(max(v.y + 0.5, 0), a), b = min(max(v.z + 0.5, 0), a)
    return UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | UInt32(a) << 24
}

/// A fixed-size pixel buffer, initially transparent.
public final class Bitmap {
    public let width: Int, height: Int
    public let pixels: UnsafeMutablePointer<Pixel>

    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width; self.height = height
        pixels = .allocate(capacity: width * height)
        pixels.initialize(repeating: 0, count: width * height)
    }

    deinit { pixels.deallocate() }

    public var bounds: IntRect { IntRect(x0: 0, y0: 0, x1: width, y1: height) }
    public var byteCount: Int { width * height * 4 }

    public func copy() -> Bitmap {
        let b = Bitmap(width: width, height: height)
        b.pixels.update(from: pixels, count: width * height)
        return b
    }

    public subscript(x: Int, y: Int) -> Pixel {
        get { precondition(x >= 0 && y >= 0 && x < width && y < height); return pixels[y * width + x] }
        set { precondition(x >= 0 && y >= 0 && x < width && y < height); pixels[y * width + x] = newValue }
    }

    /// Raw RGBA bytes, for saving.
    public var data: Data { Data(bytes: pixels, count: byteCount) }

    /// Returns false when the data is the wrong size for this bitmap.
    public func load(_ data: Data) -> Bool {
        guard data.count == byteCount else { return false }
        data.withUnsafeBytes { UnsafeMutableRawPointer(pixels).copyMemory(from: $0.baseAddress!, byteCount: byteCount) }
        return true
    }

    /// Bilinear sample at continuous coordinates; transparent outside.
    func sample(_ x: Double, _ y: Double) -> SIMD4<Float> {
        let fx = x - 0.5, fy = y - 0.5
        let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
        if ix < -1 || iy < -1 || ix >= width || iy >= height { return .zero }
        let tx = Float(fx - Double(ix)), ty = Float(fy - Double(iy))
        @inline(__always) func at(_ x: Int, _ y: Int) -> SIMD4<Float> {
            x < 0 || y < 0 || x >= width || y >= height ? .zero : toFloat(pixels[y * width + x])
        }
        let top = at(ix, iy) * (1 - tx) + at(ix + 1, iy) * tx
        let bottom = at(ix, iy + 1) * (1 - tx) + at(ix + 1, iy + 1) * tx
        return top * (1 - ty) + bottom * ty
    }
}
