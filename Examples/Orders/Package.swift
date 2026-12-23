// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Orders",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "LoomGlass", path: "../..")],
    targets: [
        .executableTarget(name: "Orders",
            dependencies: [.product(name: "LoomGlass", package: "LoomGlass")],
            resources: [.copy("Orders.loom")])
    ]
)
