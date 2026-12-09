// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LumaView",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "LumaView", targets: ["LumaView"])],
    targets: [
        .target(name: "FolderCore"),
        .target(name: "VLCBridge"),
        .executableTarget(name: "LumaView", dependencies: ["FolderCore", "VLCBridge"]),
        .testTarget(name: "FolderCoreTests", dependencies: ["FolderCore"]),
        .testTarget(name: "MediaTests", dependencies: ["LumaView"])
    ]
)
