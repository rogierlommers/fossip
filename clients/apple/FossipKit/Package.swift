// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FossipKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FossipKit", targets: ["FossipKit"])
    ],
    targets: [
        .target(name: "FossipKit"),
        .testTarget(name: "FossipKitTests", dependencies: ["FossipKit"])
    ]
)
