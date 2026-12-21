// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GalleryLens",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MediaIndex", targets: ["MediaIndex"]),
        .executable(name: "GalleryLens", targets: ["GalleryLens"])
    ],
    targets: [
        .target(name: "MediaIndex"),
        .target(name: "LensKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "GalleryLens", dependencies: ["MediaIndex", "LensKit"]),
        .testTarget(name: "MediaIndexTests", dependencies: ["MediaIndex"]),
        .testTarget(name: "GalleryLensTests", dependencies: ["GalleryLens", "MediaIndex"])
    ]
)
