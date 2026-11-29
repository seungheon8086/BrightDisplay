/// D 엔진 램프의 모양. 시작 레벨에서 끝 레벨까지 "시간이 얼마나 지났을 때 몇 %를 왔는가"를 정한다. (#95, #88 ②)
///
/// 표는 macOS 밝기 키를 한 번 누를 때의 실측 평균이다(`suite-20261129-180419` 1·2번, 한 번 누름 각 10번 평균).
/// 오름은 거의 고르게 휘고, 내림은 앞쪽에 더 몰린다. 그래서 방향별로 표가 따로 있다.
/// 이 표는 엔진 자기 상수다. probe나 다른 패키지의 값을 가져다 쓰지 않는다.
enum DirectRampCurve {
    /// 시간 비율 0, 0.1, 0.2 … 1.0에서의 진행률(11칸). 양 끝은 0과 1이다.
    static let rising: [Double] = [0, 0.15, 0.31, 0.46, 0.59, 0.73, 0.84, 0.92, 0.97, 0.99, 1]
    static let falling: [Double] = [0, 0.20, 0.45, 0.62, 0.77, 0.88, 0.94, 0.98, 0.99, 1.00, 1]

    /// 시간 비율(0…1)에서의 진행률. 표의 두 칸 사이는 선형으로 잇는다. 범위 밖 비율은 양 끝으로 맞춘다.
    static func progress(at ratio: Double, rising isRising: Bool) -> Double {
        let table = isRising ? rising : falling
        let position = min(max(ratio, 0), 1) * Double(table.count - 1)
        let lower = min(Int(position), table.count - 2)
        return table[lower] + (table[lower + 1] - table[lower]) * (position - Double(lower))
    }

    /// 시작에서 끝까지 `steps`단계의 레벨. 단계 i(1…steps)는 시간 비율 i/steps에서의 진행률 위치다.
    /// - 끝이 시작보다 크면 오름 표, 작으면 내림 표를 쓴다.
    /// - 마지막 단계는 정확히 끝 값이다. 중간 값은 시작과 끝 사이로 맞춘다(부동소수 오차로 넘치지 않게).
    /// - 시작과 끝이 같으면 램프가 없으므로 빈 배열이다.
    static func levels(from start: Double, to end: Double, steps: Int) -> [Double] {
        guard start != end, steps > 0 else { return [] }
        let isRising = end > start
        let low = min(start, end), high = max(start, end)
        return (1...steps).map { step in
            guard step < steps else { return end }
            let value = start + (end - start) * progress(at: Double(step) / Double(steps), rising: isRising)
            return min(max(value, low), high)
        }
    }
}
