// swift-tools-version: 6.3
import PackageDescription

// Keep the helper's macOS 26 deployment target isolated from RecRec's macOS 15 app.
let package = Package(
    name: "RecRecParakeet",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "recrec-parakeet", targets: ["RecRecParakeet"])
    ],
    dependencies: [
        .package(url: "https://github.com/mattt/AnySpeechRecognizer", exact: "0.5.1")
    ],
    targets: [
        .executableTarget(
            name: "RecRecParakeet",
            dependencies: [.product(name: "AnySpeechRecognizer", package: "AnySpeechRecognizer")]
        ),
        .testTarget(name: "RecRecParakeetTests", dependencies: ["RecRecParakeet"])
    ]
)
