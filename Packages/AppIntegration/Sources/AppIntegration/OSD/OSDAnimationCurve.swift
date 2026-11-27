import Foundation

/// 애니메이션 한 순간의 세 값.
struct OSDAnimationValues: Equatable {
    /// 창 투명도 0…1
    var opacity: Double
    /// 캡슐 가운데 기준 크기 배율(1 이하)
    var scale: Double
    /// 기준 위치에서 위로 올라간 만큼(pt)
    var lift: Double

    /// 다 나타나 머무는 모습
    static let shown = OSDAnimationValues(opacity: 1, scale: 1, lift: 0)
    /// 나타나기 직전 모습: 투명하고, 조금 작고, 조금 위에 있다.
    static let appearStart = OSDAnimationCurve.appear(at: 0)
}

/// 진짜 macOS 밝기 OSD를 잰 값(`anim-results-1.md`)에 맞춘 나타남·사라짐 곡선. 계산만 한다.
/// 시각 `t`는 애니메이션 시작을 0으로 한 **밀리초**다.
///
/// 투명도는 임계 감쇠 스프링 꼴이다. 나타남은 `1 − (1 + t/τ)e^(−t/τ)`(τ = 83ms),
/// 사라짐은 `(1 + t/τ)e^(−t/τ)`(τ = 48ms)이다. 크기와 위치는 ease-out 꼴이다.
enum OSDAnimationCurve {
    // MARK: 나타남
    static let appearOpacityTau = 83.0
    /// 이 시각에 투명도를 1로 맞춘다(그때 식의 값은 0.990이다).
    static let appearOpacityEnd = 550.0
    static let appearScaleStart = 0.92
    static let appearScaleDuration = 410.0
    static let appearLiftStart = 3.25
    static let appearLiftDuration = 360.0

    // MARK: 사라짐
    static let disappearOpacityTau = 48.0
    /// 이 시각에 투명도를 0으로 맞춘다. 애니메이션은 여기서 끝난다.
    static let disappearOpacityEnd = 400.0
    static let disappearScaleDelay = 40.0
    static let disappearScaleDuration = 450.0
    static let disappearScaleDrop = 0.095
    static let disappearLiftDelay = 25.0
    static let disappearLiftDuration = 310.0
    static let disappearLiftTotal = 3.75

    // MARK: 값

    static func appear(at t: Double) -> OSDAnimationValues {
        let t = max(t, 0)
        return OSDAnimationValues(
            opacity: t >= appearOpacityEnd ? 1 : appearOpacity(raw: t),
            scale: appearScaleStart + (1 - appearScaleStart) * appearScaleEase(t),
            lift: appearLiftStart * appearLiftRemaining(t)
        )
    }

    static func disappear(at t: Double) -> OSDAnimationValues {
        let t = max(t, 0)
        let scaleU = clamp((t - disappearScaleDelay) / disappearScaleDuration)
        let liftU = clamp((t - disappearLiftDelay) / disappearLiftDuration)
        return OSDAnimationValues(
            opacity: t >= disappearOpacityEnd ? 0 : disappearOpacity(raw: t),
            scale: 1 - disappearScaleDrop * easeOutCubic(scaleU),
            lift: disappearLiftTotal * (1 - (1 - liftU) * (1 - liftU))
        )
    }

    /// 나타남 투명도가 `opacity`가 되는 시각(0…550ms). 이분법으로 찾는다. 0 이하는 0, 0.99쯤 이상은 550이다.
    static func appearTime(forOpacity opacity: Double) -> Double {
        guard opacity > 0 else { return 0 }
        guard opacity < appearOpacity(raw: appearOpacityEnd) else { return appearOpacityEnd }
        var low = 0.0, high = appearOpacityEnd
        for _ in 0..<60 {
            let mid = (low + high) / 2
            if appearOpacity(raw: mid) < opacity { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    // MARK: 다시 나타남

    /// 사라지는 중에 다시 나타날 때의 애니메이션. 시작 순간에 값이 튀지 않는다. (A7)
    ///
    /// 투명도는 나타남 곡선에서 지금 투명도와 같은 시각 `t0`부터 이어 간다.
    /// 크기와 위치는 지금 값에서 1과 0으로, 나타남 곡선의 남은 구간(`t0`부터)의 정규화된 모양으로 간다.
    struct Reappear: Equatable {
        let start: OSDAnimationValues
        let t0: Double

        init(from start: OSDAnimationValues) {
            self.start = start
            t0 = OSDAnimationCurve.appearTime(forOpacity: start.opacity)
        }

        /// 다시 나타남이 끝날 때까지(ms)
        var duration: Double { OSDAnimationCurve.appearOpacityEnd - t0 }

        /// 시작에서 `elapsed` ms 뒤의 값
        func values(after elapsed: Double) -> OSDAnimationValues {
            let t = t0 + max(elapsed, 0)
            // 크기: 지금 값 → 1. 나타남 크기 곡선의 남은 부분을 0…1로 늘린다.
            let scaleNow = OSDAnimationCurve.appearScaleEase(t0)
            let scaleRemain = 1 - scaleNow
            let progress = scaleRemain > 1e-9 ? (OSDAnimationCurve.appearScaleEase(t) - scaleNow) / scaleRemain : 1
            // 위치: 지금 값 → 0. 나타남 위치 곡선의 남은 비율을 곱한다.
            let liftNow = OSDAnimationCurve.appearLiftRemaining(t0)
            let lift = liftNow > 1e-9 ? start.lift * OSDAnimationCurve.appearLiftRemaining(t) / liftNow : 0
            return OSDAnimationValues(
                opacity: t >= OSDAnimationCurve.appearOpacityEnd ? 1 : OSDAnimationCurve.appearOpacity(raw: t),
                scale: start.scale + (1 - start.scale) * progress,
                lift: lift
            )
        }
    }

    // MARK: 식

    /// 550ms에 1로 맞추기 전의 나타남 투명도(단조 증가)
    private static func appearOpacity(raw t: Double) -> Double {
        let x = t / appearOpacityTau
        return 1 - (1 + x) * exp(-x)
    }

    private static func disappearOpacity(raw t: Double) -> Double {
        let x = t / disappearOpacityTau
        return (1 + x) * exp(-x)
    }

    /// 나타남 크기의 진행(0…1)
    private static func appearScaleEase(_ t: Double) -> Double {
        easeOutCubic(clamp(t / appearScaleDuration))
    }

    /// 나타남 위치에서 남은 비율(1 → 0)
    private static func appearLiftRemaining(_ t: Double) -> Double {
        let u = clamp(t / appearLiftDuration)
        return (1 - u) * (1 - u)
    }

    private static func easeOutCubic(_ u: Double) -> Double {
        1 - (1 - u) * (1 - u) * (1 - u)
    }

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
}
