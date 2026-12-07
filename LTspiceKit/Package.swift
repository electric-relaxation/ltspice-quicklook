// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LTspiceKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LTspiceKit", targets: ["LTspiceKit"]),
        .executable(name: "ltrender", targets: ["ltrender"]),
    ],
    targets: [
        .target(name: "LTspiceKit"),
        .executableTarget(name: "ltrender", dependencies: ["LTspiceKit"]),
        .testTarget(name: "LTspiceKitTests", dependencies: ["LTspiceKit"]),
    ]
)
