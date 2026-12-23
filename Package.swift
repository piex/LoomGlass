// swift-tools-version:5.9
import PackageDescription

let runtime: [Target.Dependency] = [
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomCompiler", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
]
let gallery: [Target.Dependency] = runtime + [
    "LoomGlass",
    .product(name: "LoomTools", package: "Loom"),
]

let package = Package(
    name: "LoomGlass",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LoomGlass", targets: ["LoomGlass"]),
        .executable(name: "LoomGlassDemo", targets: ["LoomGlassDemo"]),
    ],
    dependencies: [.package(path: "Vendor/Loom")],
    targets: [
        .target(name: "LoomGlass", dependencies: runtime, resources: [.copy("Resources")]),
        .target(name: "LoomGlassGallery", dependencies: gallery, path: "Demo/Gallery",
                resources: [.copy("Resources")]),
        .executableTarget(name: "LoomGlassDemo", dependencies: gallery + ["LoomGlassGallery"],
                          path: "Demo/App"),
        .testTarget(name: "LoomGlassTests", dependencies: runtime + ["LoomGlass"]),
        .testTarget(name: "LoomLiquidGlassTests", dependencies: gallery + ["LoomGlassGallery"]),
    ]
)
