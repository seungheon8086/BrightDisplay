import os

/// 통합 로그(Q16). 하위 시스템은 엔진과 같은 `AlwaysBrightDisplay`이고 범주만 다르다.
/// 값은 밝기·사건 이름뿐이라 `privacy: .public`으로 남겨 `log show`에서 보이게 한다.
enum AppLog {
    static let controller = Logger(subsystem: "AlwaysBrightDisplay", category: "Controller")
    static let runner = Logger(subsystem: "AlwaysBrightDisplay", category: "Runner")
    static let keys = Logger(subsystem: "AlwaysBrightDisplay", category: "Keys")
    static let prewarm = Logger(subsystem: "AlwaysBrightDisplay", category: "Prewarm")
    static let sleep = Logger(subsystem: "AlwaysBrightDisplay", category: "Sleep")
    static let shutdown = Logger(subsystem: "AlwaysBrightDisplay", category: "Shutdown")
    static let settings = Logger(subsystem: "AlwaysBrightDisplay", category: "Settings")
    static let engineEvents = Logger(subsystem: "AlwaysBrightDisplay", category: "EngineEvents")
}
