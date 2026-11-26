// 앱 타깃은 AppIntegration 하나만 연결한다. 메뉴 화면이 쓰는 타입(BrightnessNotice, UnavailableReason,
// BrightnessKeyTapStatus 등)이 보이도록 세 패키지를 다시 내보낸다.
// 두 모듈에 같은 이름이 있는 `BrightnessKeyDirection`은 화면이 쓰지 않는다. 바꿔 넣기는 EventTranslation.swift 한 곳에서 한다.
@_exported import BoostEngines
@_exported import BrightnessCore
@_exported import SystemBridge
