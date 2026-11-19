// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeterCore",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [.library(name: "MeterCore", targets: ["MeterCore"])],
    targets: [.target(name: "MeterCore"), .testTarget(name: "MeterCoreTests", dependencies: ["MeterCore"])]
)
