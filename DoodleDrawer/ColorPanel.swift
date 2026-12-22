import DoodleEngine
import SwiftUI

enum Palette {
    static let quick = [0x000000, 0xFFFFFF, 0xE53935, 0xFB8C00, 0xFDD835, 0x43A047, 0x29B6F6, 0x1E57D8, 0x7B3FE4, 0xF06FB0, 0x8D5A34]
        .map { PaintColor(hex: $0) }

    /// Ten hues across, light to dark, then skin and hair tones, then greys.
    static let full: [PaintColor] = {
        let hues = [0.0, 0.06, 0.12, 0.17, 0.33, 0.46, 0.55, 0.62, 0.75, 0.9]
        let shades = [(0.25, 1.0), (0.55, 1.0), (0.85, 0.95), (0.95, 0.65), (0.9, 0.38)]
        let bright = shades.flatMap { s, b in hues.map { PaintColor(hue: $0, saturation: s, brightness: b) } }
        let people: [UInt32] = [0xFFE3D0, 0xF7CDAA, 0xE8B088, 0xD29468, 0xB37548, 0x8F5733, 0x6B3E22, 0x4A2A18, 0xF2D16B, 0xB5482A]
        let greys = (0..<10).map { PaintColor(hue: 0, saturation: 0, brightness: 1 - Double($0) / 9) }
        return bright + people.map { PaintColor(hex: $0) } + greys
    }()
}

struct Swatch: View {
    let color: PaintColor
    let isOn: Bool
    let side: CGFloat
    let choose: (PaintColor) -> Void

    var body: some View {
        Button { choose(color) } label: {
            Circle().fill(Color(color))
                .overlay(Circle().strokeBorder(.black.opacity(0.15)))
                .overlay(Circle().strokeBorder(.purple, lineWidth: isOn ? 3 : 0).padding(-3))
                .frame(width: side, height: side)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "Colour %02X%02X%02X", color.r, color.g, color.b))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct ColorPanel: View {
    let model: EditorModel
    let done: () -> Void

    // Kept apart from the colour itself: black and grey have no hue to read back,
    // so the handles would jump around while dragging.
    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double

    init(model: EditorModel, done: @escaping () -> Void) {
        self.model = model
        self.done = done
        let c = model.color.hsb
        _hue = State(initialValue: c.hue)
        _saturation = State(initialValue: c.saturation)
        _brightness = State(initialValue: c.brightness)
    }

    var body: some View {
        VStack(spacing: 14) {
            square.frame(height: 170)
            hueBar.frame(height: 30)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 10), spacing: 6) {
                ForEach(Array(Palette.full.enumerated()), id: \.offset) { _, c in
                    Swatch(color: c, isOn: c == model.color, side: 28, choose: choose)
                }
            }
            if !model.recentColors.isEmpty {
                HStack(spacing: 8) {
                    Text("Recent").font(.system(.caption, design: .rounded)).foregroundStyle(.secondary)
                    ForEach(model.recentColors, id: \.self) { Swatch(color: $0, isOn: $0 == model.color, side: 28, choose: choose) }
                    Spacer()
                }
            }
        }
        .padding(18)
        .frame(width: 390)
    }

    private func choose(_ c: PaintColor) {
        model.color = c
        done()
    }

    private func apply() { model.color = PaintColor(hue: hue, saturation: saturation, brightness: brightness) }

    private var square: some View {
        GeometryReader { g in
            ZStack {
                Rectangle().fill(Color(PaintColor(hue: hue, saturation: 1, brightness: 1)))
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { handle.position(x: saturation * g.size.width, y: (1 - brightness) * g.size.height) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                saturation = min(max($0.location.x / g.size.width, 0), 1)
                brightness = 1 - min(max($0.location.y / g.size.height, 0), 1)
                apply()
            })
        }
        .accessibilityLabel("Shade")
    }

    private var hueBar: some View {
        GeometryReader { g in
            LinearGradient(colors: (0...12).map { Color(PaintColor(hue: Double($0) / 12, saturation: 1, brightness: 1)) },
                           startPoint: .leading, endPoint: .trailing)
                .clipShape(Capsule())
                .overlay { handle.position(x: hue * g.size.width, y: g.size.height / 2) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    hue = min(max($0.location.x / g.size.width, 0), 0.999)
                    apply()
                })
        }
        .accessibilityLabel("Rainbow")
    }

    private var handle: some View {
        Circle().fill(Color(model.color)).frame(width: 26, height: 26)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(radius: 2)
            .allowsHitTesting(false)
    }
}
