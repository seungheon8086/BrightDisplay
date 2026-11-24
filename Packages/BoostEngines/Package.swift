// swift-tools-version: 6.0
import PackageDescription

// 부스트 엔진. B 엔진(EDR 오버레이) 시제품과 시험 도구 overlay-lab(#22), D 엔진 쓰기 실험 도구 direct-lab(#34)이 있다.
// BrightnessCore에 의존하지 않는다. 엔진은 상한을 자기 상수로 확인하고, 앱이 둘을 잇는다.
let package = Package(
    name: "BoostEngines",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BoostEngines", targets: ["BoostEngines"]),
    ],
    targets: [
        .target(name: "BoostEngines"),
        // 시험 도구 둘이 함께 쓰는 코드(긴급 키, CSV, 사건 기록 파일, 콘솔, 종료 코드). products에 없어서 앱에서는 안 보인다.
        .target(name: "LabSupport"),
        // 화면을 바꾸는 시험 도구. 사용자가 화면을 보며 직접 실행한다.
        .executableTarget(name: "overlay-lab", dependencies: ["BoostEngines", "LabSupport"]),
        .executableTarget(name: "direct-lab", dependencies: ["BoostEngines", "LabSupport"]),
        .testTarget(name: "BoostEnginesTests", dependencies: ["BoostEngines", "LabSupport", "overlay-lab", "direct-lab"]),
    ]
)
