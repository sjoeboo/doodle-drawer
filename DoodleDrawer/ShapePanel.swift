import DoodleEngine
import SwiftUI

/// Shows a shape using the same outline the engine draws.
struct ShapeIcon: Shape {
    let kind: ShapeKind

    func path(in rect: CGRect) -> Path {
        var r = rect
        // Stretchy shapes get a wide box, so an oval doesn't look like a circle.
        switch kind {
        case .oval, .rectangle, .roundedRectangle, .cloud, .speechBubble: r = rect.insetBy(dx: 0, dy: rect.height * 0.17)
        case .moon, .lightning: r = rect.insetBy(dx: rect.width * 0.14, dy: 0)
        default: break
        }
        return Path { path in
            for points in kind.outline(from: Point(r.minX, r.minY), to: Point(r.maxX, r.maxY)) {
                path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            }
        }
    }
}

struct ShapePanel: View {
    let model: EditorModel
    let done: () -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 8), count: 5), spacing: 8) {
            ForEach(ShapeKind.allCases, id: \.self) { kind in
                let isOn = model.shape == kind
                Button {
                    model.shape = kind
                    done()
                } label: {
                    VStack(spacing: 6) {
                        ShapeIcon(kind: kind)
                            .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .frame(width: 36, height: 36)
                        Text(kind.name).font(.system(size: 11, weight: .semibold, design: .rounded)).lineLimit(1)
                    }
                    .frame(width: 76, height: 70)
                    .foregroundStyle(isOn ? .white : .purple)
                    .background(isOn ? Color.purple : .purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(kind.name) shape")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(16)
    }
}

/// Every drawing tip, each shown as a real stroke in the current colour.
struct LineStylePanel: View {
    let model: EditorModel
    let done: () -> Void
    @State private var samples: [String: UIImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ToolKind.coloring, id: \.self) { tool in
                HStack(spacing: 8) {
                    Label(tool.title, systemImage: tool.symbol)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                    ForEach(Brush.tips(for: tool)) { tip in button(tip) }
                }
            }
        }
        .padding(16)
        .onAppear {
            for tip in ToolKind.coloring.flatMap(Brush.tips) { samples[tip.id] = sample(tip) }
        }
    }

    private func button(_ tip: Brush) -> some View {
        let isOn = model.shapeBrush.id == tip.id
        return Button {
            model.shapeBrush = tip
            done()
        } label: {
            VStack(spacing: 2) {
                Group {
                    if let image = samples[tip.id] { Image(uiImage: image).resizable() } else { Color.white }
                }
                .frame(width: 84, height: 34)
                Text(tip.name).font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOn ? .white : .purple)
            }
            .padding(4)
            // White behind the sample, as on the page, so colours read true.
            .background(alignment: .top) { RoundedRectangle(cornerRadius: 8).fill(.white).frame(height: 38) }
            .background(isOn ? Color.purple : .purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tip.name) \(model.title(of: tip)) line")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func sample(_ tip: Brush) -> UIImage? {
        let engine = PaintEngine(width: 168, height: 68)
        let points = (0...20).map { i -> StrokePoint in
            let t = Double(i) / 20
            return StrokePoint(Point(22 + 124 * t, 34 + 12 * sin(t * 2 * .pi)), pressure: 0.7)
        }
        engine.beginStroke(brush: tip, color: model.color, size: min(tip.defaultSize, 30), opacity: tip.defaultOpacity, at: points[0])
        for p in points.dropFirst() { engine.continueStroke(to: p) }
        engine.endStroke()
        return UIImage(engine.activeLayer.bitmap)
    }
}
