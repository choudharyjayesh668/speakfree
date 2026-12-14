// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SpeakFree",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "SpeakFree", targets: ["SpeakFree"])],
    targets: [
        .target(name: "SpeakFreeCore"),
        .executableTarget(name: "SpeakFree", dependencies: ["SpeakFreeCore"]),
        .testTarget(name: "SpeakFreeCoreTests", dependencies: ["SpeakFreeCore", "SpeakFree"])
    ]
)
