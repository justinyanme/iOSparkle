// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iOSparkleCLI",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "iosparkle", targets: ["iosparkle"]),
    ],
    targets: [
        .target(name: "IOSparkleCLICore"),
        .executableTarget(name: "iosparkle", dependencies: ["IOSparkleCLICore"]),
        .testTarget(name: "IOSparkleCLITests", dependencies: ["IOSparkleCLICore", "iosparkle"]),
    ]
)
