import DoodleEngine
import MetalKit
import SwiftUI

struct CanvasView: UIViewRepresentable {
    let model: EditorModel

    func makeUIView(context: Context) -> CanvasUIView { CanvasUIView(model: model) }
    func updateUIView(_ view: CanvasUIView, context: Context) {}
}

/// Shows the engine's picture with Metal and turns touches into drawing.
final class CanvasUIView: UIView, MTKViewDelegate, UIGestureRecognizerDelegate {
    private let model: EditorModel
    private var engine: PaintEngine { model.engine }

    // View points per canvas pixel, and where the canvas' top-left corner sits.
    private var zoom: CGFloat = 1
    private var origin = CGPoint.zero
    private var lastSize = CGSize.zero

    private let metalView: MTKView
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let texture: MTLTexture
    /// One frame at a time, so the texture is never rewritten while being shown.
    private let frameDone = DispatchSemaphore(value: 1)

    private let floatingView = UIImageView()
    private let shapePreview = CAShapeLayer()
    private let outlineBack = CAShapeLayer(), outlineFront = CAShapeLayer()

    private enum Action { case stroke, fill, pick, shape(Point, Point), outline([Point]), drag(Point) }
    private var activeTouch: UITouch?
    private var action: Action?
    private var lastFinger: (position: CGPoint, time: TimeInterval)?
    private var fingerPressure = 0.5

    init(model: EditorModel) {
        self.model = model
        // Every iPad that runs iPadOS 17 has Metal, so these can't fail in practice.
        let device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        metalView = MTKView(frame: .zero, device: device)
        metalView.colorPixelFormat = .bgra8Unorm
        // Compiled at launch: a .metal file would need Xcode's separate Metal toolchain download.
        let library = try! device.makeLibrary(source: Self.shader, options: nil)
        let description = MTLRenderPipelineDescriptor()
        description.vertexFunction = library.makeFunction(name: "canvasVertex")
        description.fragmentFunction = library.makeFunction(name: "canvasFragment")
        description.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        pipeline = try! device.makeRenderPipelineState(descriptor: description)
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: model.engine.width,
                                                         height: model.engine.height, mipmapped: false)
        t.usage = .shaderRead
        texture = device.makeTexture(descriptor: t)!
        super.init(frame: .zero)

        isMultipleTouchEnabled = true
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityIdentifier = "canvas"
        accessibilityLabel = "Canvas"
        accessibilityValue = model.engine.height > model.engine.width ? "Tall page" : "Wide page"
        // Lets VoiceOver users and UI tests touch the canvas directly.
        accessibilityTraits = .allowsDirectInteraction

        metalView.delegate = self
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = true
        metalView.isUserInteractionEnabled = false
        metalView.clearColor = MTLClearColor(red: 0.87, green: 0.85, blue: 0.92, alpha: 1)
        (metalView.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        addSubview(metalView)

        floatingView.isHidden = true
        floatingView.layer.borderColor = UIColor.systemPurple.cgColor
        addSubview(floatingView)

        shapePreview.lineJoin = .round
        shapePreview.lineCap = .round
        layer.addSublayer(shapePreview)

        for (line, color) in [(outlineBack, UIColor.white), (outlineFront, UIColor.systemPurple)] {
            line.fillColor = nil
            line.strokeColor = color.cgColor
            line.lineWidth = 2
            layer.addSublayer(line)
        }
        outlineFront.lineDashPattern = [6, 6]
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = -12
        march.duration = 0.6
        march.repeatCount = .infinity
        march.isRemovedOnCompletion = false
        outlineFront.add(march, forKey: "march")

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(rotated))
        for g in [pan, pinch, rotate] {
            g.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
            g.delaysTouchesEnded = false
            g.delegate = self
            addGestureRecognizer(g)
        }

        model.onChange = { [weak self] in self?.refresh() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = bounds
        guard bounds.size != lastSize, bounds.width > 0, bounds.height > 0 else { return }
        // Turning the iPad moves the page under her finger, so finish up rather than streak across it.
        switch action {
        case .fill, .pick: finish(cancelled: true)
        case .stroke, .shape, .outline, .drag: finish(cancelled: false)
        case nil: break
        }
        lastSize = bounds.size
        let margin: CGFloat = 10
        zoom = max(0.05, min((bounds.width - margin * 2) / CGFloat(engine.width), (bounds.height - margin * 2) / CGFloat(engine.height)))
        origin = CGPoint(x: (bounds.width - CGFloat(engine.width) * zoom) / 2, y: (bounds.height - CGFloat(engine.height) * zoom) / 2)
        refresh()
    }

    private func toCanvas(_ p: CGPoint) -> Point { Point(Double((p.x - origin.x) / zoom), Double((p.y - origin.y) / zoom)) }
    private func toView(_ p: Point) -> CGPoint { CGPoint(x: CGFloat(p.x) * zoom + origin.x, y: CGFloat(p.y) * zoom + origin.y) }

    private func refresh() {
        metalView.setNeedsDisplay()

        if let piece = model.floating {
            if floatingView.image !== piece.image { floatingView.image = piece.image }
            floatingView.isHidden = false
            let s = CGFloat(piece.placement.scale) * zoom
            floatingView.bounds = CGRect(x: 0, y: 0, width: CGFloat(piece.bitmap.width) * s, height: CGFloat(piece.bitmap.height) * s)
            floatingView.center = toView(piece.placement.center)
            floatingView.transform = CGAffineTransform(rotationAngle: CGFloat(piece.placement.rotation))
            floatingView.layer.borderWidth = 1.5
        } else {
            floatingView.isHidden = true
            floatingView.image = nil
        }

        var outline: [Point] = [], closed = true
        if case .outline(let points) = action {
            if model.selectMode == .rectangle, let a = points.first, let b = points.last {
                outline = [a, Point(b.x, a.y), b, Point(a.x, b.y)]
            } else {
                outline = points
                closed = false
            }
        } else if model.selection != nil {
            outline = model.selectionOutline
        }
        let path = UIBezierPath()
        for (i, p) in outline.enumerated() { i == 0 ? path.move(to: toView(p)) : path.addLine(to: toView(p)) }
        if closed, !outline.isEmpty { path.close() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outlineBack.path = path.cgPath
        outlineFront.path = path.cgPath
        updateShapePreview()
        CATransaction.commit()
    }

    /// A plain version of the shape that follows the finger. The real brush is applied on release.
    private func updateShapePreview() {
        guard case .shape(let a, let b) = action else {
            shapePreview.path = nil
            return
        }
        let (start, end) = model.shapeCorners(from: a, to: b)
        let path = CGMutablePath()
        for points in model.shape.outline(from: start, to: end) { path.addLines(between: points.map(toView)) }
        let color = UIColor(Color(model.color)).cgColor
        shapePreview.path = path
        shapePreview.strokeColor = color
        shapePreview.fillColor = model.shapeIsFilled && !model.shape.isOpen ? color : nil
        shapePreview.lineWidth = max(1.5, CGFloat(model.size) * zoom)
        shapePreview.opacity = Float(max(model.opacity, 0.25))
    }

    // MARK: Drawing the picture

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer() else { return }
        frameDone.wait()
        let dirty = engine.flushDisplay()
        if !dirty.isEmpty {
            texture.replace(region: MTLRegionMake2D(dirty.x0, dirty.y0, dirty.width, dirty.height), mipmapLevel: 0,
                            withBytes: engine.display.pixels + dirty.y0 * engine.width + dirty.x0,
                            bytesPerRow: engine.width * 4)
        }
        let done = frameDone
        commands.addCompletedHandler { _ in done.signal() }
        if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            // Canvas rectangle in clip space: left, top, right, bottom.
            let left = origin.x / bounds.width * 2 - 1, top = 1 - origin.y / bounds.height * 2
            var rect = SIMD4<Float>(Float(left), Float(top),
                                    Float(left + CGFloat(engine.width) * zoom / bounds.width * 2),
                                    Float(top - CGFloat(engine.height) * zoom / bounds.height * 2))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&rect, length: MemoryLayout.size(ofValue: rect), index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
        }
        commands.present(drawable)
        commands.commit()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Corner { float4 position [[position]]; float2 uv; };
    vertex Corner canvasVertex(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
        float2 uv = float2(id & 1, id >> 1);
        Corner out;
        out.position = float4(mix(rect.x, rect.z, uv.x), mix(rect.y, rect.w, uv.y), 0, 1);
        out.uv = uv;
        return out;
    }
    fragment float4 canvasFragment(Corner in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        return float4(picture.sample(smooth, in.uv).rgb, 1);
    }
    """

    // MARK: Touches

    private func sample(_ t: UITouch) -> StrokePoint {
        let p = toCanvas(t.preciseLocation(in: self))
        guard t.type == .pencil else { return StrokePoint(p, pressure: pressureFromSpeed(t)) }
        // Everyday pressure is about 1; this puts it mid-range with room to press harder.
        return StrokePoint(p, pressure: pow(min(Double(t.force) / 2.2, 1), 0.7),
                           tilt: 1 - Double(t.altitudeAngle) / (.pi / 2))
    }

    /// Fingers report no force, so speed stands in for it: slow is bold, quick is light.
    /// That gives ink and paint strokes some life without a Pencil.
    private func pressureFromSpeed(_ t: UITouch) -> Double {
        let here = t.preciseLocation(in: self)
        if let last = lastFinger {
            let elapsed = t.timestamp - last.time
            guard elapsed > 0 else { return fingerPressure }
            let speed = Double(hypot(here.x - last.position.x, here.y - last.position.y)) / elapsed
            let target = 0.85 - 0.6 * min(speed / 1400, 1)
            // Eased over about a tenth of a second, so width never jumps.
            fingerPressure += (target - fingerPressure) * (1 - exp(-elapsed / 0.1))
        } else {
            fingerPressure = 0.5
        }
        lastFinger = (here, t.timestamp)
        return fingerPressure
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencil = touches.first { $0.type == .pencil }
        if pencil != nil, !UserDefaults.standard.bool(forKey: "pencilSeen") {
            // First Pencil ever: from now on resting hands shouldn't draw.
            UserDefaults.standard.set(true, forKey: "pencilSeen")
            model.pencilSeen = true
            model.fingerDraws = false
        }
        guard let touch = pencil ?? touches.first else { return }
        if let current = activeTouch {
            // The Pencil outranks a finger or palm that landed first.
            guard touch.type == .pencil, current.type != .pencil else { return }
            finish(cancelled: true)
        }
        let isMoving = model.floating != nil
        guard touch.type == .pencil || model.fingerDraws || isMoving || model.tool == .select || model.isPickingColor else { return }

        lastFinger = nil
        let p = sample(touch)
        if isMoving {
            action = .drag(p.position)
        } else if model.isPickingColor {
            action = .pick
            model.pickColor(at: p.position)
        } else if model.tool == .fill {
            // Waits for the finger to lift, in case this turns into a pinch.
            action = .fill
        } else if model.tool == .shape {
            guard model.requireVisibleLayer() else { return }
            action = .shape(p.position, p.position)
            refresh()
        } else if model.tool == .select {
            if model.selection?.contains(p.position) == true {
                model.liftSelection()
                guard model.floating != nil else { return }
                action = .drag(p.position)
            } else {
                action = .outline([p.position])
            }
        } else {
            guard model.beginStroke(p) else { return }
            action = .stroke
        }
        activeTouch = touch
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch), let current = action else { return }
        let position = toCanvas(touch.preciseLocation(in: self))
        switch current {
        case .stroke:
            // The Pencil samples faster than the screen refreshes; use every point.
            model.continueStroke((event?.coalescedTouches(for: touch) ?? [touch]).map(sample))
        case .fill:
            break
        case .pick:
            model.pickColor(at: position)
        case .shape(let start, _):
            action = .shape(start, position)
            refresh()
        case .outline(let points):
            action = .outline(points + [position])
            refresh()
        case .drag(let last):
            action = .drag(position)
            guard var place = model.floating?.placement else { return }
            place.center.x += position.x - last.x
            place.center.y += position.y - last.y
            model.placeFloating(place)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        if case .stroke = action { model.continueStroke([sample(touch)]) }
        finish(cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        // A finger is cancelled when it becomes a pinch. The Pencil only when the
        // system steps in, and then the line she drew should stay.
        finish(cancelled: touch.type != .pencil)
    }

    private func finish(cancelled: Bool) {
        let ending = action, touch = activeTouch
        action = nil
        activeTouch = nil
        switch ending {
        case .stroke: cancelled ? model.cancelStroke() : model.endStroke()
        case .fill: if !cancelled, let touch { model.fill(at: toCanvas(touch.preciseLocation(in: self))) }
        case .pick: if !cancelled { model.isPickingColor = false }
        case .shape(let a, let b):
            if !cancelled { model.drawShape(from: a, to: b) }
            refresh()
        case .outline(let points): cancelled ? refresh() : model.select(points)
        case .drag, nil: break
        }
    }

    // MARK: Two-finger gestures: move the canvas, or whatever is floating

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        // Never let a resting palm interrupt the Pencil.
        activeTouch?.type != .pencil
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        if var place = model.floating?.placement {
            place.center.x += Double(d.x / zoom)
            place.center.y += Double(d.y / zoom)
            model.placeFloating(place)
        } else {
            moveCanvas(to: CGPoint(x: origin.x + d.x, y: origin.y + d.y))
        }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard g.numberOfTouches >= 2 else { return }
        let factor = g.scale
        g.scale = 1
        if var place = model.floating?.placement {
            place.scale *= Double(factor)
            model.placeFloating(place)
        } else {
            let anchor = g.location(in: self)
            let new = min(max(zoom * factor, 0.15), 8)
            let k = new / zoom
            zoom = new
            moveCanvas(to: CGPoint(x: anchor.x - (anchor.x - origin.x) * k, y: anchor.y - (anchor.y - origin.y) * k))
        }
    }

    @objc private func rotated(_ g: UIRotationGestureRecognizer) {
        let turn = g.rotation
        g.rotation = 0
        guard var place = model.floating?.placement else { return }
        place.rotation += Double(turn)
        model.placeFloating(place)
    }

    /// Keeps part of the canvas under the middle of the view, so it can't get lost.
    private func moveCanvas(to p: CGPoint) {
        let w = CGFloat(engine.width) * zoom, h = CGFloat(engine.height) * zoom
        origin = CGPoint(x: min(max(p.x, bounds.midX - w), bounds.midX), y: min(max(p.y, bounds.midY - h), bounds.midY))
        refresh()
    }
}
