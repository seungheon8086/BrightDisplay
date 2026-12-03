import Foundation
import SystemBridge

// N100(macOS 최대 밝기에서의 SDR 흰색, nit)을 무엇으로 정했는가 (PR 2, Q3·Q3-1·Q3-2)
//
// 정하는 순서: 설정 창의 덮어쓰기 → 프리셋 값 → 기본값 500.
// 프리셋 값이 1000nit 이상이면 넓힐 구간이 없어 부스트하지 않는다. 다만 덮어쓰기가 있으면 사용자가 정한 값이 이긴다.
// 이 파일은 순수한 계산이다. 프리셋을 읽는 것은 SystemBridge(`PresetReading`)가 하고, 여기서는 그 결과를 받아 판단한다.

/// 프리셋에서 N100을 못 얻어 기본값을 쓰게 된 이유
public enum N100FallbackReason: Equatable, Sendable {
    /// 짝은 찾았는데 XDR 프리셋에 `PresetMaxSDRLuminance`가 없거나 쓸 수 없는 값이다
    case keyMissing
    /// 유효한 프리셋 목록에서 XDR·SDR 짝을 찾지 못했다
    case pairNotFound
    /// 프리셋 목록을 읽지 못했다. 이유 글은 진단의 프리셋 줄에 있다.
    case unreadable(String)
}

/// 프리셋이 말하는 N100. 덮어쓰기와 상관없이, 시작 때 한 번 읽은 결과다.
public enum N100PresetBasis: Equatable, Sendable {
    /// XDR 프리셋의 `PresetMaxSDRLuminance`(nit)
    case preset(Double)
    /// 프리셋에서 값을 얻지 못했다. 기본값을 쓴다.
    case fallback(N100FallbackReason)
    /// 값이 1000nit 이상이라 넓힐 구간이 없다. 값(nit)을 담는다.
    case noBoostRange(Double)

    /// SystemBridge의 판정(`NativeMaxDecision`)을 앱이 쓰는 모양으로 바꾼다.
    /// `.fallback`은 SystemBridge가 이유를 나누지 않으므로, 짝이 있는지로 "짝 없음"과 "키 없음"을 가른다.
    public init(reading: PresetReading) {
        switch reading {
        case .unreadable(let reason):
            self = .fallback(.unreadable(reason))
        case .read(let overview):
            switch overview.nativeMax {
            case .preset(let nits): self = .preset(nits)
            case .noBoostRange(let nits): self = .noBoostRange(nits)
            case .fallback: self = .fallback(overview.pair == nil ? .pairNotFound : .keyMissing)
            }
        }
    }

    /// 시작 때 프리셋을 읽지 않은 경우(테스트, 읽을 부품을 안 넘김)
    public static let notRead = N100PresetBasis.fallback(.unreadable("읽지 않음"))
}

/// 지금 쓰는 N100이 어디서 왔는가
public enum N100Source: Equatable, Sendable {
    /// 설정 창에 사용자가 넣은 값
    case override
    /// XDR 프리셋의 값
    case preset
    /// 기본값(500). 이유를 담는다.
    case defaultValue(N100FallbackReason)
    /// 넓힐 구간이 없다(프리셋 값이 1000nit 이상, 덮어쓰기 없음). 값(nit)을 담는다. 부스트하지 않는다.
    case noBoostRange(Double)
}

/// N100을 정한 결과. 컨트롤러가 읽기 전용으로 보인다.
public struct N100Resolution: Equatable, Sendable {
    /// 기본값. `AppSettings.defaultNativeMaxNits`가 원본이다.
    public static var defaultNits: Double { AppSettings.defaultNativeMaxNits }

    /// 상태 머신과 엔진에 넘기는 값(nit). 부스트하지 않는 경우에도 기본값이 들어 있다(상태 머신을 만들려면 값이 필요하다).
    public let nits: Double
    /// 설정 창에 사용자가 넣은 값. 없으면 nil(자동)
    public let overrideNits: Double?
    /// 프리셋이 말한 값. 덮어쓰기가 있어도 진단과 설정 창이 보이려고 같이 든다.
    public let basis: N100PresetBasis

    /// 덮어쓰기 → 프리셋 → 기본값 순서로 정한다. `overrideNits`는 이미 범위 검사를 마친 값이어야 한다(`AppSettings`와 `setNativeMaxNits`가 한다).
    public init(basis: N100PresetBasis, overrideNits: Double?) {
        self.basis = basis
        self.overrideNits = overrideNits
        if let overrideNits {
            nits = overrideNits
        } else if case .preset(let value) = basis {
            nits = value
        } else {
            nits = Self.defaultNits
        }
    }

    public var source: N100Source {
        if overrideNits != nil { return .override }
        switch basis {
        case .preset: return .preset
        case .fallback(let reason): return .defaultValue(reason)
        case .noBoostRange(let value): return .noBoostRange(value)
        }
    }

    /// 넓힐 구간이 없어 부스트를 막는 경우의 프리셋 값(nit). 덮어쓰기가 있으면 막지 않으므로 nil이다.
    public var noBoostRangeNits: Double? {
        if overrideNits == nil, case .noBoostRange(let value) = basis { return value }
        return nil
    }

    /// 지금 값이나 막힘이 `other`와 다른가. 다르면 엔진과 상태 머신을 새로 만들어야 한다.
    func differsInEffect(from other: N100Resolution) -> Bool {
        nits != other.nits || noBoostRangeNits != other.noBoostRangeNits
    }

    // MARK: - 글

    /// 진단 글의 "N100:" 뒤, 그리고 문제 알리기 주소의 `n100` 값.
    /// - `500 (프리셋)` / `520 (덮어쓰기, 프리셋 500)` / `500 (기본값, 프리셋 키 없음)` / `사용 불가 (프리셋 SDR 1000)`
    public var reportText: String {
        if let overrideNits {
            return "\(Self.format(overrideNits)) (덮어쓰기, \(basisText))"
        }
        switch basis {
        case .preset: return "\(Self.format(nits)) (프리셋)"
        case .fallback(let reason): return "\(Self.format(nits)) (기본값, \(Self.reasonText(reason)))"
        case .noBoostRange: return "사용 불가 (\(basisText))"
        }
    }

    /// 덮어쓰기와 나란히 보이는 프리셋 쪽 설명: `프리셋 500` / `프리셋 SDR 1000` / `프리셋 키 없음` …
    private var basisText: String {
        switch basis {
        case .preset(let value): "프리셋 \(Self.format(value))"
        case .noBoostRange(let value): "프리셋 SDR \(Self.format(value))"
        case .fallback(let reason): Self.reasonText(reason)
        }
    }

    private static func reasonText(_ reason: N100FallbackReason) -> String {
        switch reason {
        case .keyMissing: "프리셋 키 없음"
        case .pairNotFound: "프리셋 짝 없음"
        case .unreadable: "프리셋 읽기 실패"
        }
    }

    /// 정수면 소수점 없이(`500`), 아니면 `%g`(`500.5`)
    static func format(_ value: Double) -> String {
        String(format: "%g", value)
    }
}
