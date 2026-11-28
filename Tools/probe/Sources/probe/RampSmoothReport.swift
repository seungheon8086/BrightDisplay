import Foundation

// `probe ramp-smooth`의 요약 글: 호출 통계, 되돌림 확인, 자동 밝기. 순수 함수라 시험한다. (#88)

enum RampSmoothReport {
    /// 되돌린 뒤 읽은 슬라이더가 원하는 값과 같다고 볼 오차.
    static let restoreTolerance = 1e-3

    /// 되돌림 확인 결과. 못 읽었으면 `read`가 nil이다.
    struct RestoreVerdict: Equatable, Sendable {
        let wanted: Float
        let read: Double?
        let status: Int32?

        /// 호출이 성공(0)했고, 읽은 값이 오차 안이면 true.
        var matches: Bool {
            guard status == 0, let read else { return false }
            return abs(read - Double(wanted)) <= RampSmoothReport.restoreTolerance
        }

        var text: String {
            let statusText = status.map { "반환값 \($0)" } ?? "호출하지 못함"
            guard let read else { return "되돌림 확인 못 함: 시작 값 \(wanted)로 쓴 뒤(\(statusText)) 슬라이더를 읽지 못함" }
            let result = matches ? "확인됨" : "다름"
            return "되돌림 \(result): 시작 값 \(wanted), 쓴 뒤 읽은 값 \(read) (\(statusText), 오차 기준 \(restoreTolerance))"
        }
    }

    /// `ProbeValue` 하나(`cbd.AutoBrightness.CBAutoBrightnessEnabled`)를 글로. 없으면 "알 수 없음".
    static func autoBrightnessText(_ value: ProbeValue?) -> String {
        switch value {
        case .bool(let on)?: on ? "켜짐" : "꺼짐"
        case .integer(let number)?: number != 0 ? "켜짐" : "꺼짐"
        default: "알 수 없음"
        }
    }

    /// 함수마다 호출 수, 반환값이 0이 아닌 수, 돌아오기까지 걸린 시간(call_us)의 중앙값·최대.
    static func callLines(_ records: [RampSmoothRecord]) -> [String] {
        var out = ["## 호출 (\(records.count)개)"]
        for function in [RampSmoothFunction.set, .smooth] {
            let own = records.filter { $0.function == function }
            guard !own.isEmpty else { continue }
            let durations = own.map(\.callMicroseconds)
            let failed = own.filter { $0.status != 0 }.count
            out.append(
                "\(function.rawValue): \(own.count)번, 반환값이 0이 아닌 것 \(failed)번, 돌아오기까지 중앙값 \(micro(median(durations))) µs · 최대 \(micro(durations.max())) µs"
            )
        }
        return out
    }

    private static func micro(_ value: Double?) -> String {
        value.map { String(format: "%.0f", $0) } ?? "-"
    }
}
