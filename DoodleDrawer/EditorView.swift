import DoodleEngine
import SwiftUI

extension Color {
    init(_ c: PaintColor) {
        self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }
}

extension ToolKind {
    var title: String {
        switch self {
        case .pencil: "Pencil"
        case .pen: "Pen"
        case .marker: "Marker"
        case .paint: "Paint"
        case .sparkle: "Sparkle"
        case .shape: "Shapes"
        case .eraser: "Eraser"
        case .blend: "Blend"
        case .fill: "Fill"
        case .select: "Select"
        }
    }
    var symbol: String {
        switch self {
        case .pencil: "pencil"
        case .pen: "pencil.tip"
        case .marker: "highlighter"
        case .paint: "paintbrush.fill"
        case .sparkle: "sparkles"
        case .shape: "square.on.circle"
        case .eraser: "eraser.fill"
        case .blend: "hand.draw.fill"
        case .fill: "drop.fill"
        case .select: "lasso"
        }
    }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    let close: () async -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var showLayers = false
    @State private var showColors = false
    @State private var shared: SharedPicture?
    @State private var isClosing = false
    @State private var confirmClear = false
    @State private var showShapes = false
    @State private var showLineStyles = false

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                topBar
                HStack(spacing: 0) {
                    toolRail
                    CanvasView(model: model)
                        .overlay(alignment: .top) { hint }
                        .overlay(alignment: .bottom) { selectionBar }
                    colorRail
                }
                optionsBar(isTall: g.size.height > g.size.width)
            }
        }
        .background(Color(red: 0.96, green: 0.95, blue: 0.99).ignoresSafeArea())
        // The first swipe from an edge shouldn't leave the app mid-stroke.
        .defersSystemGestures(on: .all)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.saveInBackground() }
        }
        .alert("Clear the whole page?", isPresented: $confirmClear) {
            Button("Clear it", role: .destructive, action: model.clearAll)
            Button("Keep drawing", role: .cancel) {}
        } message: { Text("This wipes every layer. You can still tap Undo to get it back.") }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .alert("Oh no!", isPresented: Binding(get: { model.saveProblem != nil }, set: { if !$0 { model.dismissSaveProblem() } })) {
            Button("OK") {}
        } message: { Text(model.saveProblem ?? "") }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 6) {
            BarButton("My Doodles", symbol: "square.grid.2x2.fill") {
                guard !isClosing else { return }
                isClosing = true
                Task { await close(); isClosing = false }
            }
            Spacer()
            BarButton("Undo", symbol: "arrow.uturn.backward", action: model.undo)
                .disabled(!model.canUndo && model.floating == nil)
                .keyboardShortcut("z")
            BarButton("Redo", symbol: "arrow.uturn.forward", action: model.redo)
                .disabled(!model.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            BarButton("Clear", symbol: "trash") { confirmClear = true }
            Spacer()
            BarButton("Paste", symbol: "doc.on.clipboard", action: model.paste)
                .keyboardShortcut("v")
            if model.pencilSeen {
                BarButton(model.fingerDraws ? "Finger draws" : "Pencil only",
                          symbol: model.fingerDraws ? "hand.point.up.left.fill" : "pencil.and.outline") {
                    model.fingerDraws.toggle()
                }
            }
            BarButton("Share", symbol: "square.and.arrow.up") {
                if let url = model.exportPicture() { shared = SharedPicture(url: url) }
            }
            BarButton("Layers", symbol: "square.3.layers.3d") { showLayers.toggle() }
                .popover(isPresented: $showLayers) { LayersPanel(model: model) }
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
    }

    // MARK: Sides

    private var toolRail: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(ToolKind.allCases, id: \.self) { tool in
                    let isOn = model.tool == tool
                    Button { model.tool = tool } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tool.symbol).font(.system(size: 22, weight: .semibold)).frame(height: 28)
                            Text(tool.title).font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .frame(width: 66, height: 56)
                        .foregroundStyle(isOn ? .white : .purple)
                        .background(isOn ? Color.purple : .white, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(width: 78)
    }

    private var colorRail: some View {
        VStack(spacing: 6) {
            Button { showColors.toggle() } label: {
                Circle().fill(Color(model.color))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 4))
                    .overlay(Circle().strokeBorder(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 3).padding(-3))
                    .frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose colour")
            .popover(isPresented: $showColors, arrowEdge: .trailing) { ColorPanel(model: model) { showColors = false } }
            Button { model.isPickingColor.toggle() } label: {
                Image(systemName: "eyedropper").font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 40)
                    .foregroundStyle(model.isPickingColor ? .white : .purple)
                    .background(model.isPickingColor ? Color.purple : .white, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pick a colour from the picture")
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(Palette.quick, id: \.self) { Swatch(color: $0, isOn: $0 == model.color, side: 38) { model.color = $0 } }
                }
                .padding(4)
            }
        }
        .padding(.top, 6)
        .frame(width: 62)
    }

    // MARK: Bottom

    /// One row when the iPad is wide, two when it's tall. The height is the same for
    /// every tool, so switching tools never resizes the canvas and loses her zoom.
    private func optionsBar(isTall: Bool) -> some View {
        // Swapping the layout rather than the views keeps an open popover in place through a turn.
        let layout = isTall ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            HStack(spacing: 14) { toolOptions }
                .frame(maxWidth: .infinity, alignment: isTall ? .center : .leading)
            if model.tool != .select {
                HStack(spacing: isTall ? 28 : 14) { sliders(maxWidth: isTall ? 320 : 220) }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: isTall ? 116 : 64)
    }

    @ViewBuilder private var toolOptions: some View {
        if model.tool == .select {
            Picker("Shape", selection: $model.selectMode) {
                Label("Lasso", systemImage: "lasso").tag(SelectMode.lasso)
                Label("Box", systemImage: "rectangle.dashed").tag(SelectMode.rectangle)
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
            BarButton("Select all", symbol: "checkmark.rectangle.stack", action: model.selectAll)
            Text("Circle something, then drag it to move it.")
                .font(.system(.callout, design: .rounded)).foregroundStyle(.secondary)
        } else {
            ForEach(model.tips) { tip in
                TipButton(name: tip.name, isOn: model.brush?.id == tip.id) { model.brush = tip }
            }
            if model.tool == .shape { shapeOptions }
            if model.tool == .fill {
                TipButton(name: "Plain", isOn: model.fillFinish == nil) { model.fillFinish = nil }
                ForEach(Finish.allCases, id: \.self) { finish in
                    TipButton(name: finish.rawValue.capitalized, isOn: model.fillFinish == finish) { model.fillFinish = finish }
                }
            }
        }
    }

    @ViewBuilder private func sliders(maxWidth: CGFloat) -> some View {
        if let brush = model.brush {
            // Squared, so small sizes get most of the slider's travel.
            let range = brush.sizeRange, span = range.upperBound - range.lowerBound
            LabeledSlider(title: "Size", low: "circle.fill", high: "circle.fill", lowSize: 6, highSize: 20, maxWidth: maxWidth, value: Binding(
                get: { ((model.size - range.lowerBound) / span).squareRoot() },
                set: { model.size = range.lowerBound + span * $0 * $0 }))
        }
        LabeledSlider(title: model.tool == .blend ? "How blendy" : "How solid", low: model.tool == .blend ? "drop" : "circle.dotted",
                      high: model.tool == .blend ? "drop.fill" : "circle.fill", lowSize: 16, highSize: 16, maxWidth: maxWidth,
                      value: Binding(get: { model.opacity }, set: { model.opacity = max($0, 0.03) }))
    }

    @ViewBuilder private var shapeOptions: some View {
        PickerButton(title: "Shape", value: model.shape.name) {
            ShapeIcon(kind: model.shape)
                .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
        } action: { showShapes.toggle() }
            .popover(isPresented: $showShapes) { ShapePanel(model: model) { showShapes = false } }
        PickerButton(title: "Line style", value: model.shapeBrush.name) {
            Image(systemName: ToolKind.coloring.first { Brush.tips(for: $0).contains { $0.id == model.shapeBrush.id } }?.symbol ?? "pencil")
                .font(.system(size: 18, weight: .semibold))
        } action: { showLineStyles.toggle() }
            .popover(isPresented: $showLineStyles) { LineStylePanel(model: model) { showLineStyles = false } }
        Picker("Inside", selection: $model.shapeIsFilled) {
            Text("Outline").tag(false)
            Text("Filled").tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: 160)
        .disabled(model.shape.isOpen)
    }

    // MARK: Over the canvas

    @ViewBuilder private var hint: some View {
        if let text = model.hint ?? (model.isPickingColor ? "Tap the picture to grab a colour" : nil) {
            Text(text).font(.system(.headline, design: .rounded))
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 14)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var selectionBar: some View {
        if model.floating != nil {
            HStack(spacing: 6) {
                BarButton("Cancel", symbol: "xmark", action: model.cancelFloating)
                Text("Drag to move. Pinch to resize or turn.").font(.system(.callout, design: .rounded)).foregroundStyle(.secondary)
                BarButton("Done", symbol: "checkmark", action: model.dropFloating)
            }
            .modifier(FloatingBar())
        } else if model.selection != nil {
            HStack(spacing: 6) {
                BarButton("Cut", symbol: "scissors", action: model.cut).keyboardShortcut("x")
                BarButton("Copy", symbol: "doc.on.doc") { model.copy() }.keyboardShortcut("c")
                BarButton("Move", symbol: "arrow.up.and.down.and.arrow.left.and.right", action: model.liftSelection)
                BarButton("Duplicate", symbol: "plus.square.on.square", action: model.duplicateSelection)
                BarButton("Delete", symbol: "trash", action: model.deleteSelection)
                BarButton("Unselect", symbol: "xmark", action: model.deselect)
            }
            .modifier(FloatingBar())
        }
    }
}

private struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).padding(.bottom, 14)
    }
}

struct BarButton: View {
    let title: String, symbol: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                Text(title).font(.system(size: 11, weight: .medium, design: .rounded)).lineLimit(1)
            }
            .frame(minWidth: 58, minHeight: 46)
            .contentShape(Rectangle())
            .foregroundStyle(.purple.opacity(isEnabled ? 1 : 0.3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct TipButton: View {
    let name: String
    let isOn: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Text(name).font(.system(size: 15, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(minWidth: 56, minHeight: 44)
                .foregroundStyle(isOn ? .white : .purple)
                .background(isOn ? Color.purple : .white, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) tip")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Shows the current choice and opens a panel to change it.
private struct PickerButton<Icon: View>: View {
    let title: String, value: String
    @ViewBuilder let icon: Icon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon.frame(width: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .foregroundStyle(.purple)
            .background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

private struct LabeledSlider: View {
    let title: String, low: String, high: String
    let lowSize: CGFloat, highSize: CGFloat, maxWidth: CGFloat
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            Slider(value: $value, in: 0...1) { Text(title) } minimumValueLabel: {
                Image(systemName: low).font(.system(size: lowSize))
            } maximumValueLabel: {
                Image(systemName: high).font(.system(size: highSize))
            }
            .foregroundStyle(.purple)
        }
        .frame(minWidth: 110, maxWidth: maxWidth)
    }
}

struct SharedPicture: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
