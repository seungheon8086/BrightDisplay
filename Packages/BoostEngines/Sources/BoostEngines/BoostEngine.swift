/// 엔진 종류. D는 직접 하드웨어 밝기 제어, B는 EDR 오버레이다.
public enum EngineKind: Sendable, Equatable {
    case direct
    case overlay
}

/// 엔진이 지키는 성질. 앱이 엔진을 고르거나 사용자에게 한계를 알릴 때 쓴다.
public struct EngineCapabilities: Sendable, Equatable {
    /// 픽셀 값이 그대로인가(스크린샷·스포이드)
    public let keepsPixelValues: Bool
    /// 엔진을 쓰는 동안 HDR 감지가 되는가
    public let canDetectHDR: Bool

    public init(keepsPixelValues: Bool, canDetectHDR: Bool) {
        self.keepsPixelValues = keepsPixelValues
        self.canDetectHDR = canDetectHDR
    }
}

/// 이 기기·OS에서 엔진을 쓸 수 있는지. 이유는 D(0-6)를 아직 몰라 문자열로 둔다.
public enum EngineAvailability: Sendable, Equatable {
    case available
    case unavailable(reason: String)
}

/// 엔진이 던지는 오류. 어떤 오류 뒤에도 엔진은 꺼진 상태다 (P5).
public enum BoostEngineError: Error, Sendable, Equatable {
    /// 받는 범위 밖의 목표 nit. 받은 값을 그대로 담는다.
    case targetOutOfRange(Double)
    /// 지금 엔진을 쓸 수 없다(probe 전, 내장 디스플레이 없음 등).
    case unavailable(reason: String)
    /// 시스템 API가 실패했다.
    case systemFailure(reason: String)
}

/// 부스트 엔진. 기획서 "엔진 인터페이스" 초안에 `@MainActor`와 typed throws를 더했다. (#22)
@MainActor
public protocol BoostEngine {
    var kind: EngineKind { get }
    var capabilities: EngineCapabilities { get }
    /// 이 기기·OS에서 쓸 수 있는지. 화면을 바꾸지 않는다.
    func probe() async -> EngineAvailability
    /// SDR 흰색을 targetNits로 만든다. 받는 범위 밖이면 거부하고 끈다 (상한 2차 확인, NFR-3).
    func apply(targetNits: Double) throws(BoostEngineError)
    /// 원래 밝기로 바로 돌아간다. 어떤 상태에서 불러도 안전하고 던지지 않는다 (P5).
    func reset()
}
