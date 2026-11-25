// swift-tools-version: 6.0
import PackageDescription

// 메뉴바 앱 연결 로직(R6 C1). BrightnessCore의 상태 머신, SystemBridge의 시스템 연동, BoostEngines의 D 엔진을 잇는다.
// - 앱 타깃에는 SwiftUI 화면과 @main만 두고, 사건 받기·할 일 실행·안전 장치는 모두 여기 둔다. 그래야 `swift test`로 확인할 수 있다.
// - 비공개 API는 직접 부르지 않는다(P3). 슬라이더·자동 밝기는 SystemBridge의 공개 타입으로만 만진다.
// - Tools/에 의존하지 않는다.
let package = Package(
    name: "AppIntegration",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "AppIntegration", targets: ["AppIntegration"]),
    ],
    dependencies: [
        .package(path: "../BrightnessCore"),
        .package(path: "../SystemBridge"),
        .package(path: "../BoostEngines"),
    ],
    targets: [
        .target(
            name: "AppIntegration",
            dependencies: ["BrightnessCore", "SystemBridge", "BoostEngines"]
        ),
        .testTarget(
            name: "AppIntegrationTests",
            dependencies: ["AppIntegration", "BrightnessCore", "SystemBridge", "BoostEngines"]
        ),
    ]
)
