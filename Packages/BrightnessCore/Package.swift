// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrightnessCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BrightnessCore", targets: ["BrightnessCore"]),
    ],
    targets: [
        .target(name: "BrightnessCore"),
        .testTarget(name: "BrightnessCoreTests", dependencies: ["BrightnessCore"]),
    ]
)
