// swift-tools-version: 6.0
import PackageDescription

// 밝기 관련 값을 읽어 기록하는 조사 도구. 앱과 Packages/는 이 패키지에 의존하지 않는다. (#8)
let package = Package(
    name: "probe",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "probe"),
        .testTarget(name: "ProbeTests", dependencies: ["probe"]),
    ]
)
