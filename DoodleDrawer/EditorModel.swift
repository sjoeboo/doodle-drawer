import DoodleEngine
import Observation
import SwiftUI
import UIKit

struct LayerInfo: Identifiable, Equatable {
    let id: UUID
    let name: String
    let isVisible: Bool
    let opacity: Double
    let revision: Int
}

/// A cut or pasted piece that is still being positioned.
struct FloatingPiece {
    let bitmap: Bitmap
    let image: UIImage
    var placement: Placement
}

enum SelectMode { case lasso, rectangle }

@MainActor @Observable
final class EditorModel {
    /// The iPad mini's own screen, long side and short side.
    private static let pageSize = (long: 2048, short: 1536)

    @ObservationIgnored let engine: PaintEngine
    @ObservationIgnored private let store: DoodleStore
    @ObservationIgnored private let id: UUID
    /// Set by the canvas view, called when the picture needs redrawing.
    @ObservationIgnored var onChange: () -> Void = {}

    // MARK: Tools

    var tool = ToolKind.pencil {
        didSet {
            guard tool != oldValue else { return }
            // Shapes start out in whatever she was just drawing with.
            if tool == .shape, ToolKind.coloring.contains(oldValue), let last = brush(for: oldValue) { shapeBrush = last }
            isPickingColor = false
            settle()
            if tool != .select { selection = nil }
        }
    }
    private var tipIDs: [ToolKind: String] = [:]
    private var sizes: [String: Double] = [:]
    private var opacities: [String: Double] = [:]
    var fillOpacity = 1.0
    /// nil pours plain colour.
    var fillFinish: Finish?
    var color = PaintColor(hex: 0x7B3FE4)
    private(set) var recentColors: [PaintColor] = []
    var isPickingColor = false
    var selectMode = SelectMode.lasso
    /// The finger/Pencil switch only matters, and only appears, once a Pencil has been used.
    var pencilSeen = UserDefaults.standard.bool(forKey: "pencilSeen")
    var fingerDraws = UserDefaults.standard.object(forKey: "fingerDraws") as? Bool ?? true {
        didSet { UserDefaults.standard.set(fingerDraws, forKey: "fingerDraws") }
    }

    var shape = ShapeKind.star
    var shapeIsFilled = false
    /// The line style shapes are drawn in.
    var shapeBrush = Brush.tips(for: .pen)[0]

    private func brush(for tool: ToolKind) -> Brush? {
        let tips = Brush.tips(for: tool)
        return tips.first { $0.id == tipIDs[tool] } ?? tips.first
    }

    /// The tool a tip belongs to, e.g. "Paint" for Watercolor.
    func title(of tip: Brush) -> String {
        ToolKind.coloring.first { Brush.tips(for: $0).contains { $0.id == tip.id } }?.title ?? ""
    }

    var tips: [Brush] { Brush.tips(for: tool) }
    var brush: Brush? {
        get { tool == .shape ? shapeBrush : brush(for: tool) }
        set { tipIDs[tool] = newValue?.id }
    }
    var size: Double {
        get { brush.map { sizes[$0.id] ?? $0.defaultSize } ?? 1 }
        set { if let brush { sizes[brush.id] = newValue } }
    }
    var opacity: Double {
        get { brush.map { opacities[$0.id] ?? $0.defaultOpacity } ?? fillOpacity }
        set { if let brush { opacities[brush.id] = newValue } else { fillOpacity = newValue } }
    }

    // MARK: Picture state mirrored for the interface

    private(set) var layers: [LayerInfo] = []
    private(set) var activeIndex = 0
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var selection: Selection?
    private(set) var selectionOutline: [Point] = []
    private(set) var floating: FloatingPiece?
    private(set) var hint: String?
    private(set) var saveProblem: String?

    // MARK: Lifecycle

    init(store: DoodleStore, tall: Bool) {
        self.store = store
        id = UUID()
        engine = PaintEngine(width: tall ? Self.pageSize.short : Self.pageSize.long,
                             height: tall ? Self.pageSize.long : Self.pageSize.short)
        mirror()
    }

    init(store: DoodleStore, loaded: LoadedDoodle) throws {
        self.store = store
        let m = loaded.manifest
        id = m.id
        let layers = try zip(m.layers, loaded.pixels).map { info, data in
            let bitmap = Bitmap(width: m.width, height: m.height)
            guard bitmap.load(data) else { throw DoodleStore.StoreError.damaged }
            let layer = Layer(id: info.id, name: info.name, bitmap: bitmap)
            layer.isVisible = info.isVisible
            layer.opacity = info.opacity
            return layer
        }
        engine = PaintEngine(width: m.width, height: m.height, layers: layers, activeIndex: m.activeIndex)
        engine.sparkles = m.sparkles ?? []
        for (layer, info) in zip(layers, m.layers) { savedFiles[layer.id] = (layer.revision, info.file) }
        mirror()
    }

    private func mirror() {
        layers = engine.layers.map {
            LayerInfo(id: $0.id, name: $0.name, isVisible: $0.isVisible, opacity: $0.opacity, revision: $0.revision)
        }
        activeIndex = engine.activeIndex
        canUndo = engine.canUndo
        canRedo = engine.canRedo
        onChange()
    }

    /// Call after anything that alters the picture.
    private func changed() {
        mirror()
        changeCount += 1
        scheduleAutosave()
    }

    private func showHint(_ text: String) {
        hint = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if hint == text { hint = nil }
        }
    }

    func requireVisibleLayer() -> Bool {
        if engine.activeLayer.isVisible { return true }
        showHint("This layer is hidden. Tap its eye to show it.")
        return false
    }

    // MARK: Drawing

    func beginStroke(_ p: StrokePoint) -> Bool {
        guard let brush, requireVisibleLayer() else { return false }
        switch brush.effect {
        case .color, .sparkle: rememberColor()
        case .erase, .smudge, .soften: break
        }
        guard engine.beginStroke(brush: brush, color: color, size: size, opacity: opacity, at: p,
                                 seed: .random(in: 1...UInt64.max)) else { return false }
        onChange()
        return true
    }

    func continueStroke(_ points: [StrokePoint]) {
        for p in points { engine.continueStroke(to: p) }
        onChange()
    }

    func endStroke() { engine.endStroke(); changed() }
    func cancelStroke() { engine.cancelStroke(); mirror() }

    func fill(at p: Point) {
        guard requireVisibleLayer() else { return }
        rememberColor()
        if engine.fill(x: Int(p.x.rounded(.down)), y: Int(p.y.rounded(.down)), color: color,
                       finish: fillFinish, opacity: fillOpacity) { changed() }
    }

    /// Where a shape goes for a drag. A tap, or nearly one, drops a handy-sized shape on the spot.
    func shapeCorners(from a: Point, to b: Point) -> (Point, Point) {
        guard abs(a.x - b.x) < 16, abs(a.y - b.y) < 16 else { return (a, b) }
        let half = 150.0
        return shape.isOpen ? (Point(a.x - half, a.y), Point(a.x + half, a.y))
            : (Point(a.x - half, a.y - half), Point(a.x + half, a.y + half))
    }

    func drawShape(from a: Point, to b: Point) {
        guard requireVisibleLayer() else { return }
        rememberColor()
        let (start, end) = shapeCorners(from: a, to: b)
        if engine.drawShape(shape, from: start, to: end, filled: shapeIsFilled, brush: shapeBrush, color: color,
                            size: size, opacity: opacity, seed: .random(in: 1...UInt64.max)) { changed() }
    }

    func pickColor(at p: Point) {
        if let c = engine.visibleColor(x: Int(p.x.rounded(.down)), y: Int(p.y.rounded(.down))) { color = c }
    }

    private func rememberColor() {
        guard recentColors.first != color else { return }
        recentColors.removeAll { $0 == color }
        recentColors.insert(color, at: 0)
        if recentColors.count > 8 { recentColors.removeLast() }
    }

    func undo() {
        // Undoing mid-move means "put it back".
        if floating != nil { return cancelFloating() }
        if engine.undo() { changed() }
    }

    func redo() {
        guard floating == nil else { return }
        if engine.redo() { changed() }
    }

    // MARK: Layers

    func selectLayer(_ i: Int) { settle(); engine.selectLayer(i); changed() }

    func addLayer() {
        settle()
        if engine.addLayer() { changed() } else { showLayerLimit() }
    }

    func duplicateLayer(_ i: Int) {
        settle()
        if engine.duplicateLayer(i) { changed() } else { showLayerLimit() }
    }

    private func showLayerLimit() { showHint("That's all \(PaintEngine.maxLayers) layers! Merge or delete one first.") }

    func deleteLayer(_ i: Int) { settle(); if engine.deleteLayer(i) { changed() } }
    func mergeDown(_ i: Int) { settle(); if engine.mergeDown(i) { changed() } }
    func clearLayer(_ i: Int) { settle(); engine.clearLayer(i); changed() }
    func clearAll() {
        // A piece being moved belongs to the page too, so it goes as well.
        settle()
        selection = nil
        engine.clearAll()
        changed()
    }

    func moveLayer(from: Int, to: Int) { settle(); engine.moveLayer(from: from, to: to); changed() }
    func toggleLayer(_ i: Int) { settle(); engine.setVisible(!engine.layers[i].isVisible, layer: i); changed() }

    @ObservationIgnored private var opacityBefore: Double?

    func setLayerOpacity(_ value: Double) {
        settle()
        if opacityBefore == nil { opacityBefore = engine.activeLayer.opacity }
        engine.previewOpacity(value, layer: engine.activeIndex)
        mirror()
    }

    func finishLayerOpacity() {
        guard let before = opacityBefore else { return }
        opacityBefore = nil
        engine.commitOpacity(from: before, layer: engine.activeIndex)
        changed()
    }

    @ObservationIgnored private var thumbnails: [UUID: (revision: Int, image: UIImage)] = [:]

    func thumbnail(_ info: LayerInfo) -> UIImage? {
        if let hit = thumbnails[info.id], hit.revision == info.revision { return hit.image }
        guard let source = engine.layers.first(where: { $0.id == info.id })?.bitmap else { return nil }
        let step = max(1, source.width / 160)
        let small = Bitmap(width: source.width / step, height: source.height / step)
        for y in 0..<small.height {
            for x in 0..<small.width { small.pixels[y * small.width + x] = source.pixels[y * step * source.width + x * step] }
        }
        guard let image = UIImage(small) else { return nil }
        thumbnails[info.id] = (info.revision, image)
        return image
    }

    // MARK: Selecting

    func select(_ outline: [Point]) {
        settle()
        selection = nil
        if selectMode == .rectangle, let a = outline.first, let b = outline.last {
            let r = IntRect(x0: Int(min(a.x, b.x)), y0: Int(min(a.y, b.y)), x1: Int(max(a.x, b.x)), y1: Int(max(a.y, b.y)))
                .intersection(engine.bounds)
            if r.width > 4, r.height > 4 { selectRect(r) }
        } else if outline.count > 8, let s = Selection(lasso: outline, within: engine.bounds) {
            selection = s
            selectionOutline = outline
        }
        onChange()
    }

    private func selectRect(_ r: IntRect) {
        selection = Selection(rect: r)
        let x0 = Double(r.x0), y0 = Double(r.y0), x1 = Double(r.x1), y1 = Double(r.y1)
        selectionOutline = [Point(x0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1)]
    }

    func selectAll() { settle(); selectRect(engine.bounds); onChange() }
    func deselect() { selection = nil; onChange() }

    // MARK: Cut, copy, paste

    /// Shared by all doodles, so things can be pasted from one into another.
    private static var clipboard: (bitmap: Bitmap, center: Point, changeCount: Int)?

    @discardableResult func copy() -> Bool {
        guard let selection else { return false }
        guard let piece = engine.copyPixels(selection) else {
            showHint("Nothing to copy here on this layer.")
            return false
        }
        // Also offer it to other apps.
        UIPasteboard.general.image = UIImage(piece.bitmap)
        Self.clipboard = (piece.bitmap, piece.center, UIPasteboard.general.changeCount)
        return true
    }

    func cut() {
        guard let selection, requireVisibleLayer(), copy() else { return }
        engine.deletePixels(selection)
        self.selection = nil
        changed()
    }

    func deleteSelection() {
        guard let selection, requireVisibleLayer() else { return }
        engine.deletePixels(selection)
        self.selection = nil
        changed()
    }

    func duplicateSelection() {
        guard let selection, requireVisibleLayer(), let piece = engine.copyPixels(selection) else { return }
        // Nudged, so it's obvious there are now two.
        float(piece.bitmap, at: Placement(center: Point(piece.center.x + 60, piece.center.y + 60)))
    }

    func paste() {
        settle()
        guard requireVisibleLayer() else { return }
        let board = UIPasteboard.general
        if let clip = Self.clipboard, clip.changeCount == board.changeCount || !board.hasImages {
            tool = .select
            float(clip.bitmap, at: Placement(center: clip.center))
        } else if board.hasImages,
                  let image = board.image?.bitmap(limit: CGSize(width: engine.width * 3 / 4, height: engine.height * 3 / 4)) {
            tool = .select
            float(image, at: Placement(center: Point(Double(engine.width) / 2, Double(engine.height) / 2)))
        } else {
            showHint("Nothing to paste yet. Copy something first!")
        }
    }

    private func float(_ bitmap: Bitmap, at placement: Placement) {
        guard let image = UIImage(bitmap) else { return }
        selection = nil
        floating = FloatingPiece(bitmap: bitmap, image: image, placement: placement)
        onChange()
    }

    /// Picks the selected paint up so it can be dragged.
    func liftSelection() {
        guard let selection, requireVisibleLayer() else { return }
        guard let piece = engine.lift(selection) else { return showHint("Nothing to move here on this layer.") }
        guard let image = UIImage(piece.bitmap) else { return engine.cancelLift() }
        self.selection = nil
        floating = FloatingPiece(bitmap: piece.bitmap, image: image, placement: Placement(center: piece.center))
        mirror()
    }

    func placeFloating(_ placement: Placement) {
        var p = placement
        p.scale = min(max(p.scale, 0.05), 10)
        // Keep hold of it: the centre can't leave the canvas.
        p.center.x = min(max(p.center.x, 0), Double(engine.width))
        p.center.y = min(max(p.center.y, 0), Double(engine.height))
        floating?.placement = p
        onChange()
    }

    func dropFloating() {
        guard let piece = floating else { return }
        floating = nil
        engine.drop(piece.bitmap, at: piece.placement)
        changed()
    }

    func cancelFloating() {
        guard floating != nil else { return }
        floating = nil
        engine.cancelLift()
        mirror()
    }

    /// Finishes anything half-done, so other operations start clean.
    private func settle() { dropFloating() }

    // MARK: Saving

    @ObservationIgnored private var savedFiles: [UUID: (revision: Int, file: String)] = [:]
    @ObservationIgnored private var changeCount = 0
    @ObservationIgnored private var savedChangeCount = 0
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var autosave: Task<Void, Never>?

    private func scheduleAutosave() {
        autosave?.cancel()
        autosave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    func close() async {
        if engine.isStroking { endStroke() }
        settle()
        autosave?.cancel()
        await save()
    }

    /// Finishes saving even though the app is leaving the screen.
    func saveInBackground() {
        let app = UIApplication.shared
        var token = UIBackgroundTaskIdentifier.invalid
        let finish = {
            app.endBackgroundTask(token)
            token = .invalid
        }
        token = app.beginBackgroundTask(expirationHandler: finish)
        Task {
            await close()
            if token != .invalid { finish() }
        }
    }

    func save() async {
        while let running = saveTask { await running.value }
        // Mid-stroke or mid-move the layer is incomplete; wait for it to finish.
        if engine.isStroking || engine.isLifting { return scheduleAutosave() }
        guard changeCount != savedChangeCount else { return }
        let task = Task { await writeSnapshot() }
        saveTask = task
        await task.value
    }

    private func writeSnapshot() async {
        defer { saveTask = nil }
        let count = changeCount
        var files: [UUID: (revision: Int, file: String)] = [:]
        var newPixels: [String: Data] = [:]
        for layer in engine.layers {
            if let saved = savedFiles[layer.id], saved.revision == layer.revision {
                files[layer.id] = saved
            } else {
                let name = "\(UUID().uuidString).layer"
                files[layer.id] = (layer.revision, name)
                newPixels[name] = layer.bitmap.data
            }
        }
        engine.refreshDisplay()
        let manifest = DoodleManifest(
            id: id, width: engine.width, height: engine.height, activeIndex: engine.activeIndex, modified: .now,
            layers: engine.layers.map {
                .init(id: $0.id, name: $0.name, isVisible: $0.isVisible, opacity: $0.opacity, file: files[$0.id]!.file)
            }, sparkles: engine.sparkles)
        do {
            try await store.save(manifest, newPixels: newPixels, picture: engine.display.data)
            savedFiles = files
            savedChangeCount = count
            saveProblem = nil
        } catch {
            saveProblem = "This doodle couldn't be saved. \(error.localizedDescription)"
        }
    }

    func dismissSaveProblem() { saveProblem = nil }

    /// Writes the finished picture as a PNG for sharing.
    func exportPicture() -> URL? {
        settle()
        engine.refreshDisplay()
        let url = URL.temporaryDirectory.appending(path: "My Doodle.png")
        guard let png = UIImage(engine.display)?.pngData(), (try? png.write(to: url)) != nil else {
            showHint("Couldn't make the picture to share.")
            return nil
        }
        return url
    }
}
