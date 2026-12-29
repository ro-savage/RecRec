// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecRec",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "RecCore", targets: ["RecCore"]),
        .executable(name: "RecRec", targets: ["RecRec"]),
        .executable(name: "recrec-cli", targets: ["recrec-cli"])
    ],
    targets: [
        .target(name: "RecCore"),
        .executableTarget(name: "RecRec", dependencies: ["RecCore"]),
        .executableTarget(name: "recrec-cli", dependencies: ["RecCore"]),
        .testTarget(name: "RecCoreTests", dependencies: ["RecCore"]),
        .testTarget(name: "RecCaptureTests", dependencies: ["RecRec"])
    ],
    swiftLanguageModes: [.v5]
)
