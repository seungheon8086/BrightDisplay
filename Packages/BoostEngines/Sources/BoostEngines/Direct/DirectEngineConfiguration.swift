import SystemBridge

/// D 엔진 설정. 앱이 만든다. (R5)
public struct DirectEngineConfiguration {
    /// N100: macOS 슬라이더 맨 위의 SDR 흰색(nit). `apply`가 받는 하한이고 끔(reset)과 같은 값이다. (D1 ②)
    ///
    /// 기종마다 다를 수 있어 측정값을 받는다(M1 Pro 16"은 약 500으로 예상, 0단계 측정으로 정함).
    /// 유한하고 0보다 크고 `DirectEngine.sdrNitsCap`(1000)보다 작아야 한다. 아니면 `probe()`가 사용 불가를 돌려준다.
    public var nativeMaxNits: Double
    /// true면 macOS 자동 밝기가 켜져 있어도 부스트한다(D6 ③). macOS가 레벨을 덮어쓰면 다시 적용 규칙(D5)이 처리하고,
    /// 사건(`autoBrightnessActive`)과 통합 로그를 남겨 나중에 정책을 다시 정할 자료로 쓴다.
    /// false면 자동 밝기가 켜져 있는 동안 부스트하지 않는다(D6 ①). 기본은 false다.
    public var followsSystemAutoBrightness: Bool
    /// true(기본)면 쓰기 전에 NSScreen headroom과 CoreBrightness `min(Headroom, AvailableHeadroom)`
    /// (`DisplaySnapshot.cbdEffectiveHeadroom`)이 맞는지 확인한다(D2: 1%를 넘게 다르면 그번 쓰기를 미루고 서로 다른 스냅숏 3번 연속이면 끈다).
    /// `AvailableHeadroom`이 없으면 `Headroom`만 쓴다. P3-500에서는 `Headroom`이 1.2로 남아 있어 `Available`(1.0)까지 봐야 맞는다.
    ///
    /// false는 **시험용**이다(#102 SDR 프리셋). 앱은 `true`만 쓴다. false면 일치 확인을 하지 않고 NSScreen 값만 쓴다.
    /// NSScreen 값이 틀려도 막을 장치가 레벨 절대 상한(1200, P6)뿐이다. 레벨 상한, `DisplayBrightnessCap` 존중, 덮어쓰기·다시 적용 한도(D5),
    /// 다시 읽기 확인, reset 흔들기는 그대로 동작한다.
    public var checksHeadroomAgreement: Bool
    /// XDR 프리셋(엔진이 키로 찾은 짝의 XDR 쪽, `DirectEngine.presetPair`)일 때의 HDR 대응 정책을 만든다. 켤 때, `reset()` 때, 프리셋이 바뀐 뒤마다 새로 만든다. (S3-1 A)
    /// 프리셋을 읽지 못할 때(`presetKind()`가 nil)도 이 정책을 쓴다.
    public var makeHDRPolicy: @MainActor () -> any HDRResponsePolicy

    // MARK: 프리셋 자동 전환 (#104)

    /// true면 부스트를 켤 때 XDR 프리셋을 SDR 프리셋으로 바꾸고, 끌 때 되돌린다(결정 9). 기본은 false다. (E3, N5)
    /// XDR·SDR 프리셋은 ID가 아니라 목록의 키로 찾는다(`PresetPairing.find`, 기종마다 ID가 다를 수 있다).
    /// false면 프리셋을 건드리지 않는다. 앱은 사용자 설정 값을 그대로 넘긴다.
    /// true여도 `presetRestoreStore`가 nil이면 전환하지 않는다(크래시 뒤 복원을 못 하므로). 프리셋 함수를 못 쓰거나 짝을 못 찾을 때도
    /// 전환만 못 쓰고 부스트는 된다(S4, Q2-1).
    public var switchesPresetWhileBoosting: Bool
    /// SDR 프리셋(키로 찾은 짝의 SDR 쪽)일 때의 HDR 대응 정책을 만든다. 기본은 늘 `.stay`다. (E5, N7, 결정 8)
    /// 그 밖의 프리셋(`DisplayPresetKind.other`)에서는 켤 때 부스트하지 않는다(#104 R1). 이 정책은 그 프리셋을 읽은 채 부스트 중이 된 경우(부스트 중 바뀜)와,
    /// 다음 버전에서 그 프리셋을 지원할 때를 위해 `.other`에도 남겨 둔다.
    public var makeSDRPresetHDRPolicy: @MainActor () -> any HDRResponsePolicy
    /// 자동 전환 전의 프리셋 ID를 적어 두는 곳. nil이면 자동 전환을 하지 않는다. (E2, N3)
    public var presetRestoreStore: (any PresetRestoreStore)?


    public init(
        nativeMaxNits: Double,
        followsSystemAutoBrightness: Bool = false,
        checksHeadroomAgreement: Bool = true,
        makeHDRPolicy: @escaping @MainActor () -> any HDRResponsePolicy = { BackOffWhileHDR() },
        switchesPresetWhileBoosting: Bool = false,
        makeSDRPresetHDRPolicy: @escaping @MainActor () -> any HDRResponsePolicy = { StayWhileHDR() },
        presetRestoreStore: (any PresetRestoreStore)? = nil
    ) {
        self.nativeMaxNits = nativeMaxNits
        self.followsSystemAutoBrightness = followsSystemAutoBrightness
        self.checksHeadroomAgreement = checksHeadroomAgreement
        self.makeHDRPolicy = makeHDRPolicy
        self.switchesPresetWhileBoosting = switchesPresetWhileBoosting
        self.makeSDRPresetHDRPolicy = makeSDRPresetHDRPolicy
        self.presetRestoreStore = presetRestoreStore
    }
}

/// 기종 지원 수준. (D8 ①, NFR-4)
public enum ModelSupport: Sendable, Equatable {
    /// 시험한 기종(`MacBookPro18,1`, M1 Pro 16")
    case supported
    /// 내장 디스플레이가 XDR 계열이라 될 것으로 보지만 시험하지 않은 기종. 사용자 피드백으로 고친다.
    case experimental

    /// 시험하지 않은 XDR MacBook Pro의 모델 식별자. 글자 전체가 같을 때만 맞는다(`Mac18,1` ≠ `MacBookPro18,1`).
    /// 출처: Apple "Identify your MacBook Pro model" https://support.apple.com/108052 (2026-12-03 확인).
    /// 내장 디스플레이가 Liquid Retina XDR 또는 PROLED XDR인 모델 전부다. 13" M2(`Mac14,7`)는 XDR이 아니라 뺀다.
    static let experimentalModels: Set<String> = [
        "MacBookPro18,2",                               // 16" 2021 (M1 Max)
        "MacBookPro18,3", "MacBookPro18,4",             // 14" 2021 (M1 Pro, M1 Max)
        "Mac14,5", "Mac14,9",                           // 14" 2023 (M2 Pro, M2 Max)
        "Mac14,6", "Mac14,10",                          // 16" 2023 (M2 Pro, M2 Max)
        "Mac15,3",                                      // 14" Nov 2023 (M3)
        "Mac15,6", "Mac15,8", "Mac15,10",               // 14" Nov 2023 (M3 Pro, M3 Max)
        "Mac15,7", "Mac15,9", "Mac15,11",               // 16" Nov 2023 (M3 Pro, M3 Max)
        "Mac16,1",                                      // 14" 2024 (M4)
        "Mac16,6", "Mac16,8",                           // 14" 2024 (M4 Pro, M4 Max)
        "Mac16,5", "Mac16,7",                           // 16" 2024 (M4 Pro, M4 Max)
        "Mac17,2",                                      // 14" (M5)
        "Mac17,7", "Mac17,9",                           // 14" (M5 Pro, M5 Max)
        "Mac17,6", "Mac17,8",                           // 16" (M5 Pro, M5 Max)
        "Mac17,11", "Mac17,13",                         // 14" PROLED XDR (M5 Pro, M5 Max)
        "Mac17,10", "Mac17,12",                         // 16" PROLED XDR (M5 Pro, M5 Max)
        "Mac18,1",                                      // 14" (M6), Liquid Retina XDR
    ]

    /// 기종 허용 목록. 목록 밖이면 nil이다.
    public static func of(model: String) -> ModelSupport? {
        if model == "MacBookPro18,1" { return .supported }
        return experimentalModels.contains(model) ? .experimental : nil
    }
}

/// D 엔진을 끈 이유
public enum DirectTurnOffReason: Sendable, Equatable {
    /// 1분 안에 3번 다시 적용했는데 또 덮어쓰였다(D5)
    case reapplyLimit
    /// NSScreen headroom과 CoreBrightness headroom이 1%를 넘게 다른 것이 3번 연속이다(D2)
    case headroomMismatch
    /// 쓴 뒤 다시 읽은 값이 다르다(Q2)
    case readbackMismatch(key: String, wrote: Double, read: Double?)
    /// 쓰기 호출이 실패했다
    case writeFailed(String)
    /// 사용자가 슬라이더를 맨 위 아래로 내렸다(D5, FR-2: 100% 아래 = 부스트 끝)
    case sliderBelowTop
    /// 자동 밝기가 켜졌다(`followsSystemAutoBrightness`가 false일 때, D6 ①)
    case autoBrightnessOn
    /// 켤 때 SDR 프리셋으로 바꾸는 것이 확인되지 않았다. 부스트하지 않는다(#104 결정 7). 원래 프리셋으로 되돌리기를 시작한다.
    case presetSwitchFailed
    /// 부스트 중 다른 곳(시스템 설정 등)에서 프리셋이 바뀌었다. 되돌리지 않고 끈다(#104 결정 5).
    case presetChangedOutside
}

/// D 엔진이 앱에 알리는 사건. 앱은 메뉴바 표시와 기록에 쓴다. (D7 ①)
public enum DirectEngineEvent: Sendable, Equatable {
    /// HDR이 보여 물러났다
    case backedOffForHDR
    /// HDR이 끝나 다시 올렸다
    case resumedAfterHDR
    /// `DisplayBrightnessCap`이 쓸 레벨보다 낮아 레벨을 cap으로 낮춰 썼다(D3 ①). 값은 쓴 cap(nit)
    case osCapLimited(capNits: Double)
    /// macOS가 쓴 값을 덮어썼다. 디바운스 뒤 다시 적용한다
    case overwritten(level: Double?, cap: Double?)
    /// 덮어쓰인 뒤 다시 적용했다. 값은 1분 안에서 몇 번째인지
    case reapplied(countInWindow: Int)
    /// 자동 밝기가 켜진 채 부스트 중이다(`followsSystemAutoBrightness`가 true일 때, 부스트 한 번에 한 번)
    case autoBrightnessActive
    /// 엔진을 껐다(reset 포함)
    case turnedOff(DirectTurnOffReason)
    /// reset 뒤 관계식 `BLNitsCap` ≈ max(레벨, N100)이 두 번 흔든 뒤에도 맞지 않는다(D4 ①). 읽은 값을 담는다
    case resetUnverified(level: Double?, cap: Double?)
    /// 프리셋 바꾸기를 확인했다(자동 전환, 되돌리기, 메뉴 모두). 메뉴 표시를 고치는 데 쓴다. 이미 그 프리셋이라 `select`를 하지 않았으면 나오지 않는다. (#104)
    case presetSwitched(to: DisplayPresetKind)
    /// 한 번 더 시도해도 프리셋 바꾸기가 확인되지 않았다(#104 결정 6). 앱은 경고를 띄운다. 되돌리기라면 저장소의 ID는 그대로라 다음 실행이 다시 시도한다.
    case presetSwitchUnconfirmed(target: DisplayPresetKind)
    /// 부스트 중 HDR 감지 값이 바뀌었다(모든 프리셋, 표시용). 켤 때 "마지막으로 알린 값"은 false라 HDR이 이미 보이면 첫 스냅숏에서 true가 나온다.
    /// 끌 때는 사건을 내지 않는다(앱이 부스트가 끝나면 스스로 false로 둔다). 물러나는 정책(`backedOffForHDR`)과 따로 돈다. (#104 F7)
    case hdrVisibilityChanged(visible: Bool)
}
