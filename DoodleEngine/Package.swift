// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DoodleEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DoodleEngine", targets: ["DoodleEngine"])],
    targets: [
        // Always optimise: the pixel loops are far too slow to draw with in an
        // unoptimised build, which is what Xcode's Run button gives you.
        .target(name: "DoodleEngine", swiftSettings: [.unsafeFlags(["-O"])]),
        .testTarget(name: "DoodleEngineTests", dependencies: ["DoodleEngine"]),
    ]
)
