import SystemBridge

/// direct-lab 단계. 시작 인자 `--stage`로 정하고 실행 중에는 바꿀 수 없다. (#34)
package enum LabStage: Int, CaseIterable, Sendable {
    /// 레벨만 낮추기
    case one = 1
    /// 레벨만 올리기
    case two = 2
    /// 상한을 먼저 쓰고, 그다음 레벨
    case three = 3
}

/// 쓰기를 거부하는 이유. 거부하면 아무것도 쓰지 않는다.
package enum WriteRejection: Error, Equatable, Sendable, CustomStringConvertible {
    case notFinite
    case outOfRange(nits: Double)
    case keyNotAllowedInStage(FramebufferKey, LabStage)
    case stepTooLarge(FramebufferKey, nits: Double, original: Double)
    case levelNotBelowOriginal(nits: Double, original: Double)
    case levelAboveCap(nits: Double, cap: Double)
    case capAboveDisplayBrightnessCap(nits: Double, limit: Double)

    package var description: String {
        switch self {
        case .notFinite: "유한한 숫자가 아니다"
        case .outOfRange(let nits): "범위 밖: \(nits)nit (\(DirectWriteRules.minNits)–\(DirectWriteRules.maxNits)만 받음)"
        case .keyNotAllowedInStage(let key, let stage): "단계 \(stage.rawValue)에서는 \(key == .level ? "level" : "cap")을 쓸 수 없다"
        case .stepTooLarge(_, let nits, let original): "원래 값 \(original)nit의 ±25%를 넘는다: \(nits)nit"
        case .levelNotBelowOriginal(let nits, let original): "단계 1은 원래 레벨 \(original)nit보다 낮은 값만 받는다: \(nits)nit"
        case .levelAboveCap(let nits, let cap): "레벨이 지금 상한 \(cap)nit보다 크다: \(nits)nit"
        case .capAboveDisplayBrightnessCap(let nits, let limit): "상한이 DisplayBrightnessCap \(limit)nit보다 크다: \(nits)nit"
        }
    }
}

/// 쓰기 검사에 필요한 지금 상태. 값은 모두 nit다.
package struct WriteContext: Equatable, Sendable {
    package var stage: LabStage
    /// 원래 값. 시작 때 기록하고, macOS가 새로 보낸 값으로 바뀐다(덮어쓰기 감지·restore 뒤).
    package var originalLevel: Double
    package var originalCap: Double
    /// 지금 다시 읽은 `BLNitsCap`
    package var currentCap: Double
    /// 지금 다시 읽은 `DisplayBrightnessCap`
    package var displayBrightnessCap: Double

    package init(stage: LabStage, originalLevel: Double, originalCap: Double, currentCap: Double, displayBrightnessCap: Double) {
        self.stage = stage
        self.originalLevel = originalLevel
        self.originalCap = originalCap
        self.currentCap = currentCap
        self.displayBrightnessCap = displayBrightnessCap
    }
}

/// 쓰기 전 검사. 순수 함수라서 하드웨어 없이 시험한다. (#34)
///
/// P6의 계산은 R5 `DirectEngine`이 한다. 여기는 원시 값 실험이라 아래 범위 규칙으로 막는다.
/// 경계값(400, 1000, 원래 값의 ±25%)은 허용한다.
package enum DirectWriteRules {
    package static let minNits: Double = 400
    package static let maxNits: Double = 1000
    /// 한 번 쓰는 값은 원래 값에서 이만큼(비율) 안이다.
    package static let maxRelativeStep: Double = 0.25

    package static func validate(key: FramebufferKey, nits: Double, in context: WriteContext) throws(WriteRejection) {
        guard nits.isFinite else { throw .notFinite }

        // 단계가 허용하는 키
        switch (context.stage, key) {
        case (.one, .cap), (.two, .cap): throw .keyNotAllowedInStage(key, context.stage)
        default: break
        }

        guard nits >= minNits, nits <= maxNits else { throw .outOfRange(nits: nits) }

        let original = key == .level ? context.originalLevel : context.originalCap
        guard abs(nits - original) <= original * maxRelativeStep else {
            throw .stepTooLarge(key, nits: nits, original: original)
        }

        switch (context.stage, key) {
        case (.one, .level):
            guard nits < original else { throw .levelNotBelowOriginal(nits: nits, original: original) }
        case (.three, .level):
            guard nits <= context.currentCap else { throw .levelAboveCap(nits: nits, cap: context.currentCap) }
        case (.three, .cap):
            guard nits <= context.displayBrightnessCap else {
                throw .capAboveDisplayBrightnessCap(nits: nits, limit: context.displayBrightnessCap)
            }
        default:
            break
        }
    }
}
