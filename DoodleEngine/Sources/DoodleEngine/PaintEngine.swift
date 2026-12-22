import Foundation

/// A layered raster canvas. Not thread-safe: use it from one thread.
///
/// Changes are grouped into transactions. The first time a transaction touches a
/// tile, the tile's old pixels are saved; those serve both as the undo record and
/// as the "before" image that a stroke's coverage mask is re-blended against.
public final class PaintEngine {
    public static let maxLayers = 8
    static let tileSize = 128

    public let width: Int, height: Int
    public private(set) var layers: [Layer]
    public private(set) var activeIndex = 0
    /// The flattened, opaque picture. Refreshed by `flushDisplay`.
    public let display: Bitmap

    public var undoByteLimit = 200 << 20
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    var transaction: HistoryEntry?

    /// Sparkly paints used so far, newest first. Save these with the picture.
    public var sparkles: [SparkleUse] = []

    private var dirty: IntRect
    var stroke: StrokeState?
    /// Coverage of the stroke in progress, all zero between strokes.
    let mask: UnsafeMutablePointer<UInt16>
    private let tilesAcross: Int

    public init(width: Int, height: Int, layers initial: [Layer] = [], activeIndex: Int = 0) {
        precondition(initial.allSatisfy { $0.bitmap.width == width && $0.bitmap.height == height })
        self.width = width; self.height = height
        layers = initial.isEmpty ? [Layer(name: "Layer 1", bitmap: Bitmap(width: width, height: height))] : initial
        self.activeIndex = min(max(activeIndex, 0), layers.count - 1)
        display = Bitmap(width: width, height: height)
        mask = .allocate(capacity: width * height)
        mask.initialize(repeating: 0, count: width * height)
        tilesAcross = (width + Self.tileSize - 1) / Self.tileSize
        dirty = IntRect(x0: 0, y0: 0, x1: width, y1: height)
    }

    deinit { mask.deallocate() }

    public var bounds: IntRect { IntRect(x0: 0, y0: 0, x1: width, y1: height) }
    public var activeLayer: Layer { layers[activeIndex] }
    public var canUndo: Bool { !undoStack.isEmpty && transaction == nil }
    public var canRedo: Bool { !redoStack.isEmpty && transaction == nil }

    func noteSparkle(_ finish: Finish, _ color: PaintColor, _ opacity: Double) {
        let use = SparkleUse(finish: finish, color: color, opacity: opacity)
        sparkles.removeAll { $0 == use }
        sparkles.insert(use, at: 0)
        if sparkles.count > 60 { sparkles.removeLast() }
    }

    // MARK: Transactions

    func begin() {
        precondition(transaction == nil, "transactions do not nest")
        transaction = HistoryEntry()
    }

    func commit() {
        guard let entry = transaction else { return }
        transaction = nil
        guard !entry.isEmpty else { return }
        redoStack.removeAll()
        undoStack.append(entry)
        var total = undoStack.reduce(0) { $0 + $1.byteCount }
        // The latest step always stays undoable, however big it is.
        while total > undoByteLimit, undoStack.count > 1 { total -= undoStack.removeFirst().byteCount }
    }

    func rollback() {
        guard let entry = transaction else { return }
        transaction = nil
        exchange(entry)
    }

    @discardableResult public func undo() -> Bool {
        guard canUndo, let e = undoStack.popLast() else { return false }
        exchange(e); redoStack.append(e)
        return true
    }

    @discardableResult public func redo() -> Bool {
        guard canRedo, let e = redoStack.popLast() else { return false }
        exchange(e); undoStack.append(e)
        return true
    }

    private func exchange(_ entry: HistoryEntry) {
        for key in Array(entry.tiles.keys) {
            let tile = entry.tiles[key]!
            let current = readPixels(tile.layer.bitmap, tile.rect)
            tile.pixels.withUnsafeBufferPointer { src in
                for y in 0..<tile.rect.height {
                    (tile.layer.bitmap.pixels + (tile.rect.y0 + y) * width + tile.rect.x0)
                        .update(from: src.baseAddress! + y * tile.rect.width, count: tile.rect.width)
                }
            }
            entry.tiles[key]!.pixels = current
            tile.layer.revision += 1
            invalidate(tile.rect)
        }
        if let old = entry.structure {
            entry.structure = snapshotStructure()
            layers = old.layers.map {
                $0.layer.name = $0.name; $0.layer.isVisible = $0.isVisible; $0.layer.opacity = $0.opacity
                return $0.layer
            }
            activeIndex = old.activeIndex
            invalidate(bounds)
        }
    }

    private func readPixels(_ b: Bitmap, _ r: IntRect) -> [Pixel] {
        [Pixel](unsafeUninitializedCapacity: r.area) { out, count in
            for y in 0..<r.height {
                (out.baseAddress! + y * r.width).initialize(from: b.pixels + (r.y0 + y) * b.width + r.x0, count: r.width)
            }
            count = r.area
        }
    }

    private func snapshotStructure() -> HistoryEntry.Structure {
        .init(layers: layers.map { .init(layer: $0, name: $0.name, isVisible: $0.isVisible, opacity: $0.opacity) },
              activeIndex: activeIndex)
    }

    /// Must be called before changing pixels of `layer` inside `rect`.
    func willChange(_ layer: Layer, _ rect: IntRect) {
        let r = rect.intersection(bounds)
        guard !r.isEmpty, let entry = transaction else { return }
        forEachTile(in: r) { index, tileRect in
            let key = HistoryEntry.TileKey(layer: ObjectIdentifier(layer), index: index)
            if entry.tiles[key] == nil {
                entry.tiles[key] = .init(layer: layer, rect: tileRect, pixels: readPixels(layer.bitmap, tileRect))
            }
        }
        layer.revision += 1
        invalidate(r)
    }

    private func forEachTile(in r: IntRect, _ body: (Int, IntRect) -> Void) {
        let t = Self.tileSize
        for ty in (r.y0 / t)...((r.y1 - 1) / t) {
            for tx in (r.x0 / t)...((r.x1 - 1) / t) {
                body(ty * tilesAcross + tx, IntRect(x0: tx * t, y0: ty * t, x1: min((tx + 1) * t, width), y1: min((ty + 1) * t, height)))
            }
        }
    }

    // MARK: Layers

    /// Runs a change to the layer list as one undoable step.
    private func changeStructure(_ change: () -> Void) {
        begin()
        transaction!.structure = snapshotStructure()
        let before = layers.count
        change()
        // Whichever direction the step goes, up to this many layers live only in history.
        transaction!.retainedLayerBytes = abs(layers.count - before) * display.byteCount
        invalidate(bounds)
        commit()
    }

    private var isIdle: Bool { transaction == nil }

    public func selectLayer(_ index: Int) {
        guard isIdle, layers.indices.contains(index) else { return }
        activeIndex = index
    }

    private func nextLayerName() -> String {
        let used = Set(layers.map(\.name))
        return (1...).lazy.map { "Layer \($0)" }.first { !used.contains($0) }!
    }

    /// Adds an empty layer above the active one. Returns false at the limit.
    @discardableResult public func addLayer() -> Bool {
        guard isIdle, layers.count < Self.maxLayers else { return false }
        changeStructure {
            layers.insert(Layer(name: nextLayerName(), bitmap: Bitmap(width: width, height: height)), at: activeIndex + 1)
            activeIndex += 1
        }
        return true
    }

    @discardableResult public func duplicateLayer(_ index: Int) -> Bool {
        guard isIdle, layers.indices.contains(index), layers.count < Self.maxLayers else { return false }
        changeStructure {
            let src = layers[index]
            let copy = Layer(name: nextLayerName(), bitmap: src.bitmap.copy())
            copy.opacity = src.opacity; copy.isVisible = src.isVisible
            layers.insert(copy, at: index + 1)
            activeIndex = index + 1
        }
        return true
    }

    /// The last remaining layer cannot be deleted.
    @discardableResult public func deleteLayer(_ index: Int) -> Bool {
        guard isIdle, layers.indices.contains(index), layers.count > 1 else { return false }
        changeStructure {
            layers.remove(at: index)
            if activeIndex > index || activeIndex == layers.count { activeIndex -= 1 }
        }
        return true
    }

    /// Moves a layer so that it ends up at `target`.
    public func moveLayer(from index: Int, to target: Int) {
        guard isIdle, layers.indices.contains(index), layers.indices.contains(target), index != target else { return }
        changeStructure {
            let active = activeLayer
            layers.insert(layers.remove(at: index), at: target)
            activeIndex = layers.firstIndex { $0 === active }!
        }
    }

    /// Flattens a layer onto the one beneath it.
    @discardableResult public func mergeDown(_ index: Int) -> Bool {
        guard isIdle, index > 0, layers.indices.contains(index) else { return false }
        changeStructure {
            let top = layers[index], bottom = layers[index - 1]
            willChange(bottom, bounds)
            let topAlpha = top.isVisible ? alpha255(top.opacity) : 0
            let bottomAlpha = bottom.isVisible ? alpha255(bottom.opacity) : 0
            let t = top.bitmap.pixels, b = bottom.bitmap.pixels
            for i in 0..<(width * height) { b[i] = over(scale(t[i], topAlpha), scale(b[i], bottomAlpha)) }
            bottom.opacity = 1
            bottom.isVisible = true
            layers.remove(at: index)
            activeIndex = index - 1
        }
        return true
    }

    public func setVisible(_ visible: Bool, layer index: Int) {
        guard isIdle, layers.indices.contains(index), layers[index].isVisible != visible else { return }
        changeStructure { layers[index].isVisible = visible }
    }

    /// Live preview while a slider moves. Call `commitOpacity` once when it stops.
    public func previewOpacity(_ value: Double, layer index: Int) {
        guard isIdle, layers.indices.contains(index) else { return }
        layers[index].opacity = clamp01(value)
        invalidate(bounds)
    }

    /// Records an opacity change that started from `original` as one undo step.
    public func commitOpacity(from original: Double, layer index: Int) {
        guard isIdle, layers.indices.contains(index), layers[index].opacity != original else { return }
        let value = layers[index].opacity
        layers[index].opacity = original
        changeStructure { layers[index].opacity = value }
    }

    public func clearLayer(_ index: Int) {
        guard isIdle, layers.indices.contains(index) else { return }
        begin()
        willChange(layers[index], bounds)
        layers[index].bitmap.pixels.update(repeating: 0, count: width * height)
        commit()
    }

    /// Wipes every layer as one undo step. The layers themselves stay.
    public func clearAll() {
        guard isIdle else { return }
        begin()
        for layer in layers {
            willChange(layer, bounds)
            layer.bitmap.pixels.update(repeating: 0, count: width * height)
        }
        commit()
    }

    // MARK: Compositing

    func invalidate(_ r: IntRect) { dirty = dirty.union(r.intersection(bounds)) }

    /// Recomposites whatever changed. Returns the rect of `display` that was refreshed.
    public func flushDisplay() -> IntRect {
        let r = dirty
        dirty = .empty
        guard !r.isEmpty else { return .empty }
        composite(r)
        return r
    }

    /// Brings `display` up to date without losing track of what the screen still needs.
    public func refreshDisplay() {
        if !dirty.isEmpty { composite(dirty) }
    }

    private func composite(_ r: IntRect) {
        let visible = layers.filter { $0.isVisible && $0.opacity > 0 }
            .map { (pixels: $0.bitmap.pixels, alpha: alpha255($0.opacity)) }
        let out = display.pixels, w = width
        func rows(_ range: Range<Int>) {
            for y in range {
                let row = out + y * w
                for x in r.x0..<r.x1 { row[x] = 0xFFFF_FFFF }
                for layer in visible {
                    let src = layer.pixels + y * w
                    if layer.alpha == 255 {
                        for x in r.x0..<r.x1 { row[x] = over(src[x], row[x]) }
                    } else {
                        for x in r.x0..<r.x1 { row[x] = over(scale(src[x], layer.alpha), row[x]) }
                    }
                }
            }
        }
        // Splitting small rects costs more than it saves.
        guard r.area > 200_000 else { return rows(r.y0..<r.y1) }
        let bands = 4
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            rows((r.y0 + r.height * i / bands)..<(r.y0 + r.height * (i + 1) / bands))
        }
    }

    /// The colour you see at a point, for the eyedropper.
    public func visibleColor(x: Int, y: Int) -> PaintColor? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        composite(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
        let p = display[x, y]
        return PaintColor(r: UInt8(p & 255), g: UInt8((p >> 8) & 255), b: UInt8((p >> 16) & 255))
    }
}

@inline(__always) func alpha255(_ v: Double) -> UInt32 { UInt32((clamp01(v) * 255).rounded()) }
