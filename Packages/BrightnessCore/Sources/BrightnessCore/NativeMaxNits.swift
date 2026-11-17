import Foundation

/// `NativeMaxNits`를 만들 수 없는 이유.
public enum NativeMaxNitsError: Error, Equatable, Sendable {
    /// 값이 NaN이다.
    case notANumber
    /// 값이 0 이하다.
    case notPositive(Double)
    /// 값이 1000nit 이상이다.
    case notBelowCap(Double)
}

/// macOS 최대 밝기(100% 위치)의 실제 밝기 N100 (nit).
/// 0 < N100 < 1000인 값만 만들어진다. (#4)
public struct NativeMaxNits: Equatable, Sendable {
    public let value: Double

    public init(_ value: Double) throws(NativeMaxNitsError) {
        if value.isNaN { throw .notANumber }
        if value <= 0 { throw .notPositive(value) }
        if value >= sdrNitsCap { throw .notBelowCap(value) }
        self.value = value
    }
}
