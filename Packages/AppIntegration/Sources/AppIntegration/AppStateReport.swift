import BoostEngines
import Foundation
import SystemBridge

// 진단 글(복사·저장) 끝에 붙는 "앱 상태" 4줄 (PR 2, Q5)
//
// 줄 순서와 문구 틀은 늘 같다. macOS 업데이트 전후나 기종 사이의 글을 `diff`로 비교하려는 것이다.
//   기종: Mac17,6 (실험적)
//   엔진: 사용 가능
//   프리셋: 고른 것 … · 짝 … / … · 유효 11개: …
//   N100: 500 (프리셋)
// 이 파일은 값을 글로 바꾸는 순수한 계산이다. 값은 컨트롤러와 프리셋 읽기가 준다.

/// 프리셋 하나의 이름과 밝기 최대값(진단 글에 쓰는 만큼)
public struct PresetSummary: Equatable, Sendable {
    public let name: String
    /// `PresetMaxSDRLuminance`(nit). 없으면 nil
    public let maxSDRNits: Double?
    /// `PresetMaxHDRLuminance`(nit). 없으면 nil
    public let maxHDRNits: Double?

    public init(name: String, maxSDRNits: Double?, maxHDRNits: Double?) {
        self.name = name
        self.maxSDRNits = maxSDRNits
        self.maxHDRNits = maxHDRNits
    }

    init(_ preset: DisplayPreset) {
        self.init(name: preset.name, maxSDRNits: preset.maxSDRNits, maxHDRNits: preset.maxHDRNits)
    }
}

/// 진단 글의 프리셋 줄이 보이는 상황. SystemBridge의 타입(`DisplayPreset`, `PresetPair`)을 그대로 들지 않는다. 테스트가 값을 만들 수 있게 하려는 것이다.
public enum PresetSituation: Equatable, Sendable {
    /// - active: 지금 고른 프리셋. 모르면 nil
    /// - pair: 키로 찾은 XDR·SDR 짝. 못 찾았으면 nil
    /// - all: 유효한 프리셋 전체(칸 순서)
    case read(active: PresetSummary?, pairXDR: PresetSummary?, pairSDR: PresetSummary?, all: [PresetSummary])
    /// 프리셋을 읽지 못했다. 이유 글
    case unreadable(String)

    /// 목록과 지금 프리셋을 한 번 읽는다. 아무것도 바꾸지 않는다.
    @MainActor
    public static func read(from access: any DisplayPresetAccess) -> PresetSituation {
        do {
            let presets = try access.presets()
            let activeID = try access.activePresetID()
            let active = activeID.flatMap { id in presets.first { $0.id == id } }
            let pair = PresetPairing.find(in: presets)
            return .read(
                active: active.map(PresetSummary.init),
                pairXDR: pair.map { PresetSummary($0.xdr) },
                pairSDR: pair.map { PresetSummary($0.sdr) },
                all: presets.map(PresetSummary.init)
            )
        } catch {
            return .unreadable(String(describing: error))
        }
    }
}

/// 진단 글 끝의 4줄
public struct AppStateReport: Equatable, Sendable {
    public let modelIdentifier: String?
    public let engineStatus: EngineStatus
    public let presets: PresetSituation
    public let n100: N100Resolution

    public init(modelIdentifier: String?, engineStatus: EngineStatus, presets: PresetSituation, n100: N100Resolution) {
        self.modelIdentifier = modelIdentifier
        self.engineStatus = engineStatus
        self.presets = presets
        self.n100 = n100
    }

    /// 늘 4줄이고 순서는 기종, 엔진, 프리셋, N100이다.
    public var lines: [String] {
        [modelLine, engineLine, presetLine, "N100: \(n100.reportText)"]
    }

    /// `기종: Mac17,6 (실험적)` / `(확인됨)` / `(목록 밖)` / `기종 모름`
    var modelLine: String {
        guard let modelIdentifier else { return "기종 모름" }
        let support: String
        switch ModelSupport.of(model: modelIdentifier) {
        case .supported: support = "확인됨"
        case .experimental: support = "실험적"
        case nil: support = "목록 밖"
        }
        return "기종: \(modelIdentifier) (\(support))"
    }

    /// `엔진: 사용 가능` / `엔진: 사용 불가 (unsupportedModel("Mac99,1"))` / `엔진: 확인 중`
    /// 이유는 `UnavailableReason`의 케이스 이름과 값을 그대로 쓴다(문장으로 풀지 않는다). 이슈에 붙여 넣어 읽기 쉽고 `diff`가 잘 된다.
    var engineLine: String {
        switch engineStatus {
        case .checking: "엔진: 확인 중"
        case .ready, .boosting, .yieldedToHDR: "엔진: 사용 가능"
        case .unavailable(let reason): "엔진: 사용 불가 (\(String(describing: reason)))"
        }
    }

    /// `프리셋: 고른 것 <이름> (SDR n/HDR n) · 짝 <X> / <S> · 유효 N개: 이름(SDR/HDR), …` / `짝 못 찾음` / `프리셋: 읽지 못함 (<이유>)`
    var presetLine: String {
        switch presets {
        case .unreadable(let reason):
            return "프리셋: 읽지 못함 (\(reason))"
        case .read(let active, let pairXDR, let pairSDR, let all):
            let chosen = active.map { "\($0.name) (SDR \(Self.nits($0.maxSDRNits))/HDR \(Self.nits($0.maxHDRNits)))" } ?? "모름"
            let pair: String
            if let pairXDR, let pairSDR {
                pair = "짝 \(pairXDR.name) / \(pairSDR.name)"
            } else {
                pair = "짝 못 찾음"
            }
            let list = all.map { "\($0.name)(\(Self.nits($0.maxSDRNits))/\(Self.nits($0.maxHDRNits)))" }.joined(separator: ", ")
            return "프리셋: 고른 것 \(chosen) · \(pair) · 유효 \(all.count)개: \(list)"
        }
    }

    /// 값이 없으면 `-`
    private static func nits(_ value: Double?) -> String {
        value.map(N100Resolution.format) ?? "-"
    }
}
