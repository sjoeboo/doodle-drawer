import Foundation

public final class Layer {
    public let id: UUID
    public var name: String
    public var isVisible = true
    public var opacity = 1.0
    public let bitmap: Bitmap
    /// Bumped on every pixel change, so saving can skip untouched layers.
    public internal(set) var revision = 0

    public init(id: UUID = UUID(), name: String, bitmap: Bitmap) {
        self.id = id; self.name = name; self.bitmap = bitmap
    }
}

/// Reversible change. Undoing swaps the stored state with the live one, which
/// turns the same object into its own redo.
final class HistoryEntry {
    struct TileKey: Hashable { let layer: ObjectIdentifier; let index: Int }
    struct Tile { let layer: Layer; let rect: IntRect; var pixels: [Pixel] }
    struct Properties { let layer: Layer; let name: String; let isVisible: Bool; let opacity: Double }
    struct Structure { let layers: [Properties]; let activeIndex: Int }

    var tiles: [TileKey: Tile] = [:]
    var structure: Structure?
    /// Memory held by layers which only this entry keeps alive.
    var retainedLayerBytes = 0

    var isEmpty: Bool { tiles.isEmpty && structure == nil }
    var byteCount: Int { tiles.values.reduce(retainedLayerBytes) { $0 + $1.pixels.count * 4 } }
}
