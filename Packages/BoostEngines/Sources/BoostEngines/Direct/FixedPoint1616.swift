/// 프레임버퍼 밝기 속성의 값 표기. ioreg의 두 값은 nit × 65536을 정수로 쓴 16.16 고정소수다.
/// 예: R3 원본 39387456 = 601.0nit. 범위 검사는 nit로 하고, 쓸 때만 정수로 바꾼다. (#34)
package enum FixedPoint1616 {
    package static let scale: Double = 65536

    package static func nits(fromRaw raw: Int64) -> Double {
        Double(raw) / scale
    }

    /// nit를 가장 가까운 정수로 바꾼다(.5는 0에서 먼 쪽으로, `Double.rounded()`의 기본 규칙).
    /// 유한하지 않거나 Int64에 들어가지 않으면 nil이다.
    package static func raw(fromNits nits: Double) -> Int64? {
        guard nits.isFinite else { return nil }
        return Int64(exactly: (nits * scale).rounded())
    }
}
