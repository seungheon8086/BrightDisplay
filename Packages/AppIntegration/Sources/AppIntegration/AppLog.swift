import os

/// 통합 로그(Q16). 하위 시스템은 엔진과 같은 `AlwaysBrightDisplay`이고 범주만 다르다.
/// 값은 밝기·사건 이름뿐이라 `privacy: .public`으로 남겨 `log show`에서 보이게 한다.
///
/// 단계 규칙(#60):
/// - 디스크에 남아야 하는 줄(사건, 할 일, apply, 엔진 사건, 종료 같은 흐름)은 `notice` 이상으로 쓴다.
///   macOS는 `info`를 메모리에만 잠깐 두고 디스크에 남기지 않아서, 시험이 끝난 뒤 `log show`로 볼 수 없다.
///   `error`는 원래 디스크에 남는다.
/// - 자주 반복되는 줄은 `info`로 둔다. 예: 키 하나하나의 판단 줄(반복 입력은 약 33ms마다 와서 양이 많다),
///   "방금 데웠음" 같은 거른 줄.
///
/// 블랙박스(엔진 문제 사건 앞뒤 값)와 맥락 줄:
/// - `BlackBox`: 엔진이 기록을 부르는 사건(`overwritten`, `turnedOff`, `resetUnverified`)이 나면 덩어리 하나를 남긴다.
///   머리 줄 → 사건 앞 10초의 스냅숏 → 사건 뒤 10초의 스냅숏 → 끝 줄. 스냅숏 하나가 한 줄이고 `#N`은 덩어리 번호다.
/// - `Context`: Space 바뀜과 앞 앱 바뀜(번들 ID만)을 부스트와 상관없이 날 때마다 한 줄. 열린 덩어리가 있으면 그 안에도 한 줄 넣는다.
/// - 한 사건을 같이 보려면: `... AND (category == "BlackBox" OR category == "EngineEvents" OR category == "Context")`
///
/// 확인할 때: `/usr/bin/log show --predicate 'subsystem == "AlwaysBrightDisplay"' --last 30m --style compact`
/// (zsh에서는 `log`가 셸 내장 명령과 겹쳐서 `/usr/bin/log`로 써야 한다.)
enum AppLog {
    static let controller = Logger(subsystem: "AlwaysBrightDisplay", category: "Controller")
    static let runner = Logger(subsystem: "AlwaysBrightDisplay", category: "Runner")
    static let keys = Logger(subsystem: "AlwaysBrightDisplay", category: "Keys")
    static let prewarm = Logger(subsystem: "AlwaysBrightDisplay", category: "Prewarm")
    static let sleep = Logger(subsystem: "AlwaysBrightDisplay", category: "Sleep")
    static let shutdown = Logger(subsystem: "AlwaysBrightDisplay", category: "Shutdown")
    static let settings = Logger(subsystem: "AlwaysBrightDisplay", category: "Settings")
    static let osd = Logger(subsystem: "AlwaysBrightDisplay", category: "OSD")
    static let engineEvents = Logger(subsystem: "AlwaysBrightDisplay", category: "EngineEvents")
    static let blackBox = Logger(subsystem: "AlwaysBrightDisplay", category: "BlackBox")
    static let context = Logger(subsystem: "AlwaysBrightDisplay", category: "Context")
    static let loginItem = Logger(subsystem: "AlwaysBrightDisplay", category: "LoginItem")
    /// HDR 표시(#84): 읽기 시작·멈춤(이유)과 값이 바뀐 때만. 0.5초마다 찍지 않는다
    static let hdr = Logger(subsystem: "AlwaysBrightDisplay", category: "HDR")
    /// 진단(#101): 확인이 끝날 때 결론과 `.ok`가 아닌 항목 이름, 저장한 파일
    static let diagnostics = Logger(subsystem: "AlwaysBrightDisplay", category: "Diagnostics")
    /// 시작할 때 밝기(#84): 고른 설정과 한 일, 복원·취소·막힘
    static let startBrightness = Logger(subsystem: "AlwaysBrightDisplay", category: "StartBrightness")
}
