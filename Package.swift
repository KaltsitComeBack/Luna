// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LumaView",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LumaView", targets: ["LumaView"])],
    targets: [
        .target(name: "FolderCore"),
        .executableTarget(name: "LumaView", dependencies: ["FolderCore"]),
        .testTarget(name: "FolderCoreTests", dependencies: ["FolderCore"]),
        .testTarget(name: "MediaTests", dependencies: ["LumaView"])
    ]
)
