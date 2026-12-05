// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iOSparkle",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "iOSparkle", targets: ["iOSparkle"]),
    ],
    targets: [
        .target(name: "iOSparkle"),
        .testTarget(name: "iOSparkleTests", dependencies: ["iOSparkle"]),
    ]
)
