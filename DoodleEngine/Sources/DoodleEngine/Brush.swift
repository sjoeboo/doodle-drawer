import Foundation

public enum ToolKind: String, CaseIterable, Codable, Sendable {
    case pencil, pen, marker, paint, sparkle, shape, eraser, blend, fill, select

    /// Tools that lay down colour. Shapes can be drawn with any of their tips.
    public static let coloring: [ToolKind] = [.pencil, .pen, .marker, .paint, .sparkle]
}

public enum TipShape: Sendable { case round, chisel, bristle, spray }

public enum BrushEffect: Sendable, Equatable {
    /// Lays colour down through a per-stroke coverage mask.
    case color
    case erase
    /// Drags existing paint along.
    case smudge
    /// Softens existing paint in place.
    case soften
    /// Like `color`, but the paint catches the light.
    case sparkle(Finish)
}

public enum AngleMode: Sendable { case fixed(Double), followStroke }

/// Describes how a tip feels. Size and opacity are chosen by the person drawing.
public struct Brush: Identifiable, Sendable {
    public let id: String
    public let name: String
    public var effect: BrushEffect = .color
    public var shape: TipShape = .round
    /// 0 = fully feathered edge, 1 = crisp.
    public var hardness = 1.0
    /// Thickness relative to width, for chisel and bristle tips.
    public var aspect = 1.0
    public var angle: AngleMode = .fixed(0)
    /// Distance between stamps as a fraction of the size.
    public var spacing = 0.06
    /// Coverage added by one stamp. 1 = solid.
    public var flow = 1.0
    /// How strongly paper texture shows through.
    public var grain = 0.0
    /// Fraction of the size/flow left at zero pressure; 1 ignores pressure.
    public var minSize = 1.0
    public var minFlow = 1.0
    /// How much wider the tip gets when the pencil is laid on its side.
    public var tiltWiden = 0.0
    public var defaultSize = 10.0
    public var sizeRange = 1.0...100.0
    public var defaultOpacity = 1.0

    init(_ id: String, _ name: String, _ configure: (inout Brush) -> Void) {
        self.id = id; self.name = name
        configure(&self)
    }
}

public extension Brush {
    static func tips(for tool: ToolKind) -> [Brush] {
        switch tool {
        case .pencil: return pencils
        case .pen: return pens
        case .marker: return markers
        case .paint: return paints
        case .sparkle: return sparkles
        case .eraser: return erasers
        case .blend: return blenders
        case .shape, .fill, .select: return []
        }
    }

    private static let pencils = [
        Brush("pencil.sharp", "Sharp") {
            $0.hardness = 0.5; $0.grain = 0.65; $0.spacing = 0.12; $0.flow = 0.6
            $0.minSize = 0.6; $0.minFlow = 0.15; $0.tiltWiden = 6
            $0.defaultSize = 6; $0.sizeRange = 2...30
        },
        Brush("pencil.shading", "Shading") {
            $0.hardness = 0.1; $0.grain = 0.85; $0.spacing = 0.08; $0.flow = 0.22
            $0.minFlow = 0.1; $0.tiltWiden = 1.5
            $0.defaultSize = 40; $0.sizeRange = 10...120
        },
        Brush("pencil.crayon", "Crayon") {
            $0.hardness = 0.75; $0.grain = 1; $0.spacing = 0.1; $0.flow = 0.5
            $0.minSize = 0.8; $0.minFlow = 0.35
            $0.defaultSize = 26; $0.sizeRange = 8...90
        },
    ]

    private static let pens = [
        Brush("pen.ball", "Ballpoint") {
            $0.spacing = 0.08
            $0.defaultSize = 7; $0.sizeRange = 2...60
        },
        Brush("pen.ink", "Ink") {
            $0.spacing = 0.05; $0.minSize = 0.12
            $0.defaultSize = 16; $0.sizeRange = 3...80
        },
        Brush("pen.calligraphy", "Fancy") {
            $0.shape = .chisel; $0.aspect = 0.18; $0.angle = .fixed(-.pi / 4); $0.spacing = 0.03
            $0.minSize = 0.7
            $0.defaultSize = 24; $0.sizeRange = 6...90
        },
    ]

    private static let markers = [
        Brush("marker.round", "Round") {
            $0.hardness = 0.92; $0.spacing = 0.06
            $0.defaultSize = 32; $0.sizeRange = 8...140; $0.defaultOpacity = 0.75
        },
        Brush("marker.chisel", "Chisel") {
            $0.shape = .chisel; $0.aspect = 0.35; $0.angle = .fixed(-.pi / 3); $0.spacing = 0.04
            $0.defaultSize = 44; $0.sizeRange = 10...160; $0.defaultOpacity = 0.75
        },
        Brush("marker.highlighter", "Glow") {
            $0.shape = .chisel; $0.aspect = 0.5; $0.angle = .fixed(.pi / 2); $0.spacing = 0.04
            $0.defaultSize = 60; $0.sizeRange = 16...160; $0.defaultOpacity = 0.35
        },
    ]

    private static let paints = [
        Brush("paint.round", "Round") {
            $0.shape = .bristle; $0.hardness = 0.7; $0.angle = .followStroke; $0.spacing = 0.04
            $0.flow = 0.55; $0.minSize = 0.4; $0.minFlow = 0.5
            $0.defaultSize = 46; $0.sizeRange = 8...220
        },
        Brush("paint.flat", "Flat") {
            $0.shape = .bristle; $0.aspect = 0.22; $0.hardness = 0.85; $0.angle = .followStroke
            $0.spacing = 0.03; $0.flow = 0.6; $0.minSize = 0.8; $0.minFlow = 0.4
            $0.defaultSize = 80; $0.sizeRange = 16...260
        },
        Brush("paint.watercolor", "Watercolor") {
            $0.hardness = 0; $0.spacing = 0.05; $0.flow = 0.12; $0.grain = 0.3
            $0.minSize = 0.6; $0.minFlow = 0.25
            $0.defaultSize = 90; $0.sizeRange = 20...300; $0.defaultOpacity = 0.6
        },
        Brush("paint.spray", "Spray") {
            $0.shape = .spray; $0.hardness = 0; $0.spacing = 0.08; $0.flow = 0.9; $0.minFlow = 0.2
            $0.defaultSize = 110; $0.sizeRange = 30...300
        },
    ]

    private static let sparkles = [
        Brush("sparkle.metallic", "Metallic") {
            $0.effect = .sparkle(.metallic); $0.hardness = 0.95; $0.minSize = 0.7
            $0.defaultSize = 40; $0.sizeRange = 6...200
        },
        Brush("sparkle.glitter", "Glitter") {
            $0.effect = .sparkle(.glitter); $0.hardness = 0.95; $0.minSize = 0.7
            $0.defaultSize = 50; $0.sizeRange = 10...220
        },
        Brush("sparkle.shimmer", "Shimmer") {
            $0.effect = .sparkle(.shimmer); $0.hardness = 0.25; $0.spacing = 0.05; $0.flow = 0.3
            $0.minSize = 0.6; $0.minFlow = 0.4
            $0.defaultSize = 80; $0.sizeRange = 16...260
        },
        Brush("sparkle.rainbow", "Rainbow") {
            $0.effect = .sparkle(.rainbow); $0.hardness = 0.95; $0.minSize = 0.7
            $0.defaultSize = 50; $0.sizeRange = 10...220
        },
    ]

    private static let erasers = [
        Brush("eraser.hard", "Hard") {
            $0.effect = .erase; $0.spacing = 0.06
            $0.defaultSize = 40; $0.sizeRange = 4...300
        },
        Brush("eraser.soft", "Soft") {
            $0.effect = .erase; $0.hardness = 0; $0.spacing = 0.06; $0.flow = 0.25; $0.minFlow = 0.2
            $0.defaultSize = 80; $0.sizeRange = 10...300
        },
        Brush("eraser.block", "Block") {
            $0.effect = .erase; $0.shape = .chisel; $0.aspect = 0.5; $0.spacing = 0.04
            $0.defaultSize = 90; $0.sizeRange = 20...300
        },
    ]

    private static let blenders = [
        Brush("blend.smudge", "Smudge") {
            $0.effect = .smudge; $0.hardness = 0.3; $0.spacing = 0.06; $0.minSize = 0.7
            $0.defaultSize = 60; $0.sizeRange = 10...200; $0.defaultOpacity = 0.6
        },
        Brush("blend.soften", "Soften") {
            $0.effect = .soften; $0.hardness = 0; $0.spacing = 0.2; $0.minSize = 0.7
            $0.defaultSize = 80; $0.sizeRange = 10...200; $0.defaultOpacity = 0.6
        },
    ]
}

/// One sample from a finger or Apple Pencil, in canvas pixels.
public struct StrokePoint: Sendable {
    public var position: Point
    /// 0...1
    public var pressure: Double
    /// 0 = upright, 1 = lying flat.
    public var tilt: Double

    public init(_ position: Point, pressure: Double = 0.5, tilt: Double = 0) {
        self.position = position; self.pressure = clamp01(pressure); self.tilt = clamp01(tilt)
    }
}
