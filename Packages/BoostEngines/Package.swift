// swift-tools-version: 6.0
import PackageDescription

// 부스트 엔진. B 엔진(EDR 오버레이) 시제품과 시험 도구 overlay-lab(#22), D 엔진 쓰기 실험 도구 direct-lab(#34), D 엔진 실측 도구 direct-engine-lab(#46), 밝기 키 입력 시험 도구 key-lab(R6 B)이 있다.
// 시스템 호출은 SystemBridge에 있다(R5 S0). BrightnessCore에 의존하지 않는다. 엔진은 상한을 자기 상수로 확인하고, 앱이 둘을 잇는다.
let package = Package(
    name: "BoostEngines",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BoostEngines", targets: ["BoostEngines"]),
    ],
    dependencies: [
        .package(path: "../SystemBridge"),
    ],
    targets: [
        .target(name: "BoostEngines", dependencies: ["SystemBridge"]),
        // 시험 도구 둘이 함께 쓰는 코드(긴급 키, CSV, 사건 기록 파일, 콘솔, 종료 코드). products에 없어서 앱에서는 안 보인다.
        .target(name: "LabSupport"),
        // 화면을 바꾸는 시험 도구. 사용자가 화면을 보며 직접 실행한다.
        .executableTarget(name: "overlay-lab", dependencies: ["BoostEngines", "LabSupport", "SystemBridge"]),
        .executableTarget(name: "direct-lab", dependencies: ["BoostEngines", "LabSupport", "SystemBridge"]),
        // DirectEngine 실측 도구(#46). 엔진의 public API만 쓰고, 쓰기는 모두 엔진을 거친다.
        .executableTarget(name: "direct-engine-lab", dependencies: ["BoostEngines", "LabSupport", "SystemBridge"]),
        // 밝기 키 입력 시험 도구(R6 B). SystemBridge 공개 API와 LabSupport만 쓴다. 엔진은 쓰지 않는다.
        .executableTarget(name: "key-lab", dependencies: ["LabSupport", "SystemBridge"]),
        .testTarget(
            name: "BoostEnginesTests",
            dependencies: ["BoostEngines", "LabSupport", "SystemBridge", "overlay-lab", "direct-lab", "direct-engine-lab", "key-lab"]
        ),
    ]
)
