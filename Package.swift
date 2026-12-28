// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "FreeboxBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FreeboxBar", path: "Sources/FreeboxBar"),
        .testTarget(name: "FreeboxBarTests", dependencies: ["FreeboxBar"])
    ]
)
