import DoodleEngine
import Foundation
import UIKit

struct DoodleManifest: Codable, Sendable {
    struct LayerInfo: Codable, Sendable {
        var id: UUID
        var name: String
        var isVisible: Bool
        var opacity: Double
        var file: String
    }
    var version = 1
    var id: UUID
    var width: Int
    var height: Int
    var activeIndex: Int
    var modified: Date
    var layers: [LayerInfo]
    /// Missing in doodles saved before the bucket could pour sparkle.
    var sparkles: [SparkleUse]?
}

struct DoodleSummary: Identifiable, Sendable {
    let id: UUID
    let modified: Date
    let thumbnail: UIImage?
}

struct LoadedDoodle: Sendable {
    let manifest: DoodleManifest
    /// Raw pixels, one per layer.
    let pixels: [Data]
}

/// Keeps each doodle in its own folder: a manifest, a thumbnail and one compressed
/// file per layer. Layer files are never overwritten. New ones are written first and
/// the manifest is swapped in last, so a crash mid-save leaves the old version intact.
actor DoodleStore {
    enum StoreError: LocalizedError {
        case damaged
        var errorDescription: String? { "Its file is damaged." }
    }

    private let root = URL.documentsDirectory.appending(path: "Doodles")
    private let files = FileManager.default

    private func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString) }

    func list() -> [DoodleSummary] {
        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            guard let manifest = try? readManifest(url) else { return nil }
            return DoodleSummary(id: manifest.id, modified: manifest.modified,
                                 thumbnail: UIImage(contentsOfFile: url.appending(path: "thumbnail.png").path))
        }
        .sorted { $0.modified > $1.modified }
    }

    private func readManifest(_ folder: URL) throws -> DoodleManifest {
        try JSONDecoder().decode(DoodleManifest.self, from: Data(contentsOf: folder.appending(path: "manifest.json")))
    }

    func load(_ id: UUID) throws -> LoadedDoodle {
        let folder = folder(id)
        let manifest = try readManifest(folder)
        guard (1...8192).contains(manifest.width), (1...8192).contains(manifest.height),
              (1...PaintEngine.maxLayers).contains(manifest.layers.count) else { throw StoreError.damaged }
        let pixels = try manifest.layers.map { layer in
            let packed = try Data(contentsOf: folder.appending(path: layer.file)) as NSData
            let raw = try packed.decompressed(using: .lz4) as Data
            guard raw.count == manifest.width * manifest.height * 4 else { throw StoreError.damaged }
            return raw
        }
        return LoadedDoodle(manifest: manifest, pixels: pixels)
    }

    /// `newPixels` holds raw data for the layer files that don't exist yet, keyed by file name.
    func save(_ manifest: DoodleManifest, newPixels: [String: Data], picture: Data) throws {
        let folder = folder(manifest.id)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in newPixels {
            try (data as NSData).compressed(using: .lz4).write(to: folder.appending(path: name), options: .atomic)
        }
        if let image = UIImage(rgba: picture, width: manifest.width, height: manifest.height),
           let small = image.preparingThumbnail(of: CGSize(width: 640, height: 640 * manifest.height / manifest.width)) {
            try small.pngData()?.write(to: folder.appending(path: "thumbnail.png"), options: .atomic)
        }
        try JSONEncoder().encode(manifest).write(to: folder.appending(path: "manifest.json"), options: .atomic)

        let wanted = Set(manifest.layers.map(\.file))
        for url in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "layer" && !wanted.contains(url.lastPathComponent) {
            try? files.removeItem(at: url)
        }
    }

    func delete(_ id: UUID) throws { try files.removeItem(at: folder(id)) }
}

extension UIImage {
    /// Wraps premultiplied RGBA bytes.
    convenience init?(rgba: Data, width: Int, height: Int) {
        guard let provider = CGDataProvider(data: rgba as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        self.init(cgImage: image)
    }

    convenience init?(_ bitmap: Bitmap) { self.init(rgba: bitmap.data, width: bitmap.width, height: bitmap.height) }

    /// Decodes into an engine bitmap, shrinking anything larger than `limit`.
    func bitmap(limit: CGSize) -> Bitmap? {
        guard size.width > 0, size.height > 0 else { return nil }
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        let fit = min(1, limit.width / pixelSize.width, limit.height / pixelSize.height)
        let w = max(1, Int(pixelSize.width * fit)), h = max(1, Int(pixelSize.height * fit))
        let result = Bitmap(width: w, height: h)
        guard let context = CGContext(data: result.pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // UIKit draws top-down.
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        UIGraphicsPopContext()
        return result
    }
}
