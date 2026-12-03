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

/// 엔진을 쓸 수 없는 이유. B와 D가 함께 쓴다. (R5 S2)
///
/// 사용자에게 보일 문장은 여기 두지 않는다. 케이스에 담긴 값(기종, 심볼·키 이름)은 진단과 기록용이다.
public enum UnavailableReason: Sendable, Equatable {
    /// 내장 디스플레이를 찾지 못했다(덮개를 닫음, 외장만 연결 등). B·D 공통
    case noBuiltInDisplay
    /// 기종 허용 목록(`ModelSupport`) 밖이다. 기종 식별자(예: `Mac14,7`)를 담는다. D
    case unsupportedModel(String)
    /// 비공개 프레임워크나 심볼을 불러오지 못했다. 심볼(또는 프레임워크) 이름을 담는다. D
    case missingSymbol(String)
    /// `DisplayServicesCanChangeBrightness`가 false다. D
    case brightnessNotChangeable
    /// `AppleCLCD2`를 못 찾았거나(이때 값은 "AppleCLCD2") 밝기 키가 없거나 숫자가 아니다. 이름을 담는다. D
    case registryKeyMissing(String)
    /// `DisplayBrightnessCap`을 읽지 못했다. 이 값 없이는 cap을 쓰지 않는다(P2). D
    case capUnreadable
    /// `probe()`가 available을 돌려준 적이 없는데 `apply`가 불렸다. B·D 공통
    case notProbed
    /// 설정의 N100(`DirectEngineConfiguration.nativeMaxNits`)이 쓸 수 없는 값이다. D (R5 D1)
    case invalidNativeMaxNits
    /// macOS 자동 밝기가 켜져 있고, 설정이 "자동 밝기를 따름"이 아니다. D (R5 D6 ①)
    case autoBrightnessOn
    /// 슬라이더가 맨 위가 아니다. D는 슬라이더 맨 위에서만 부스트한다(FR-2). D
    case sliderNotAtTop
    /// 지금 프리셋이 XDR·P3-500이 아니다(Photography 같은 레퍼런스 프리셋 등). D는 이 프리셋들의 기준 밝기를 모르므로 부스트하지 않는다(#104 R1). D
    case unsupportedPreset
    /// N100(macOS 최대 밝기)이 이미 1000nit 이상이라 넓힐 구간이 없다. 값(nit)을 담는다. 엔진은 이 케이스를 내지 않고, 앱이 프리셋의 `PresetMaxSDRLuminance`를 읽고 정한다. (Q3-2)
    case noBoostRange(Double)
}

/// 이 기기·OS에서 엔진을 쓸 수 있는지.
public enum EngineAvailability: Sendable, Equatable {
    case available
    case unavailable(UnavailableReason)
}

/// 엔진이 던지는 오류. 어떤 오류 뒤에도 엔진은 꺼진 상태다 (P5).
public enum BoostEngineError: Error, Sendable, Equatable {
    /// 받는 범위 밖의 목표 nit. 받은 값을 그대로 담는다.
    case targetOutOfRange(Double)
    /// 지금 엔진을 쓸 수 없다(probe 전, 내장 디스플레이 없음 등).
    case unavailable(UnavailableReason)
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
    /// 사용자가 부스트를 보통으로 끌 때. macOS 100% 값까지 곡선으로 내려오고, 확인되면 흔들지 않는다.
    /// 확인이 안 되면 `reset()`과 같은 되돌리기를 한다. 던지지 않는다. (#97)
    func release()
}
