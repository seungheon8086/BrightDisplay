import Foundation

/// 밝기 위치(0.0–2.0)에서 부스트 배율을 구한다. (FR-3, #4)
///
/// - 1.0 이하: 1.0 (부스트 없음)
/// - 1.0–2.0: (1000/N100)^(위치 − 1). 부스트 16칸이 같은 EV 간격이 된다.
/// - 범위 밖 위치는 가장 가까운 끝값으로 맞추고, NaN은 1.0(부스트 끔, P5)으로 본다.
/// - 어떤 입력에서도 배율 × N100 ≤ 1000이다 (NFR-3의 Core 쪽 확인).
public func boostFactor(at position: Double, n100: NativeMaxNits) -> Double {
    guard !position.isNaN else { return 1.0 }

    let clamped = min(max(position, 0.0), maxPosition)
    guard clamped > 1.0 else { return 1.0 }

    let cap = maxBoostFactor(n100: n100)
    return min(pow(cap, clamped - 1.0), cap)
}

/// 배율 × N100이 부동소수점 반올림 뒤에도 1000을 넘지 않는 가장 큰 배율.
func maxBoostFactor(n100: NativeMaxNits) -> Double {
    var cap = sdrNitsCap / n100.value
    while cap * n100.value > sdrNitsCap {
        cap = cap.nextDown
    }
    return cap
}
