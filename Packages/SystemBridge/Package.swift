// swift-tools-version: 6.0
import PackageDescription

// 시스템 연동. 내장 디스플레이 밝기와 관련된 시스템 호출(공개·비공개)을 여기 모은다(P3, R5 S0).
// - 비공개 프레임워크는 dlopen/dlsym으로 불러오고 링크하지 않는다.
// - 다른 로컬 패키지에 의존하지 않는다. BoostEngines가 이 패키지를 쓴다.
// - 감마 테이블·ColorSync를 바꾸는 호출은 두지 않는다(P4).
let package = Package(
    name: "SystemBridge",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "SystemBridge", targets: ["SystemBridge"]),
    ],
    targets: [
        .target(name: "SystemBridge"),
        .testTarget(name: "SystemBridgeTests", dependencies: ["SystemBridge"]),
    ]
)
