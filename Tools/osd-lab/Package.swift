// swift-tools-version: 6.0
import PackageDescription

// macOS 밝기 OSD와 똑같이 생긴 앱 OSD를 맞추는 비교 도구 (#63 2단계).
// 진짜 OSD를 캡처해 기준으로 삼고, 앱 OSD를 같은 자리에 그려 픽셀 차이로 맞춘다.
// 화면에 창을 띄우고 화면을 캡처하므로 사용자가 직접 실행한다.
// Packages/와 서로 의존하지 않는다. 기본은 공개 API(AppKit, CoreGraphics, ScreenCaptureKit)다.
// 2차(#63)부터 Liquid Glass 느낌을 시험하려고 비공개 API를 쓴다(CLAUDE.md가 Tools/osd-lab 안에서 허용).
// 비공개 API는 Sources/OSDLabKit/PrivateWindowTricks.swift 한 파일에만 있고, 기록은 docs/research/private-apis.md에 있다.
let package = Package(
    name: "osd-lab",
    platforms: [.macOS("27.0")],
    targets: [
        // 화면 없이 시험할 수 있는 로직과 창 코드. 실행 파일은 main.swift 한 줄이다.
        // `record`가 프레임마다 화소를 세는데, 디버그 빌드(`swift run` 기본)에서는 한 프레임에 15ms쯤 걸려 120fps를 못 따라간다.
        // 이 타깃만 디버그에서도 최적화(-O)한다. 루트 패키지라 unsafeFlags를 쓸 수 있다.
        .target(name: "OSDLabKit", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "osd-lab", dependencies: ["OSDLabKit"]),
        .testTarget(name: "OSDLabKitTests", dependencies: ["OSDLabKit"]),
    ]
)
