// swift-tools-version: 6.0
import PackageDescription

// 부스트 엔진. 0-5에서는 B 엔진(EDR 오버레이) 시제품과 시험 도구 overlay-lab만 있다. (#22)
// BrightnessCore에 의존하지 않는다. 엔진은 상한을 자기 상수로 확인하고, 앱이 둘을 잇는다.
let package = Package(
    name: "BoostEngines",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BoostEngines", targets: ["BoostEngines"]),
    ],
    targets: [
        .target(name: "BoostEngines"),
        // 화면을 바꾸는 시험 도구. 사용자가 화면을 보며 직접 실행한다.
        .executableTarget(name: "overlay-lab", dependencies: ["BoostEngines"]),
        .testTarget(name: "BoostEnginesTests", dependencies: ["BoostEngines", "overlay-lab"]),
    ]
)
