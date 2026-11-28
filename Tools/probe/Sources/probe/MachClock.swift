import Darwin
import Foundation

/// `ramp`의 모든 시각이 쓰는 한 시계: `mach_absolute_time`을 나노초로 바꾼 값(부팅 뒤 흐른 시간, 잠자는 동안은 안 셈).
/// osd-lab `MachClock`과 같은 풀이다(출처 `docs/research/brightness-keys.md` §2).
/// 구조 규칙상 osd-lab과 코드를 공유하지 않아 probe 안에 따로 둔다.
/// CGEvent의 시각은 같은 시계라고 확정할 수 없어서, 키 시각은 이벤트 탭 콜백에서 읽은 이 시계의 값을 쓴다.
enum MachClock {
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(info.denom, 1)))
    }()

    /// mach 시간 단위(tick)를 나노초로. 곱셈이 넘치지 않게 128비트로 계산한다.
    static func nanoseconds(fromTicks ticks: UInt64) -> UInt64 {
        let product = ticks.multipliedFullWidth(by: timebase.numer)
        return timebase.denom.dividingFullWidth(product).quotient
    }

    static func nowNanoseconds() -> UInt64 {
        nanoseconds(fromTicks: mach_absolute_time())
    }
}

/// 기록 시작을 0으로 한 ms와 벽시계 글자. 시작할 때 (mach, 벽시계) 짝을 한 번 잡고 그 차이로 계산한다.
/// 벽시계를 줄마다 읽지 않으므로 4ms 읽기 루프에 영향이 없고, 시계가 중간에 조정돼도 `t_ms`와 `wall`이 어긋나지 않는다.
/// 포맷터를 들고 있어서 메인에서 파일을 쓸 때만 쓴다(읽기 스레드는 ns만 모은다).
struct RampClock {
    let startNs: UInt64
    private let startEpochMicroseconds: Int64
    private let formatter: DateFormatter

    init(startNs: UInt64, startEpochMicroseconds: Int64, timeZone: TimeZone = .current) {
        self.startNs = startNs
        self.startEpochMicroseconds = startEpochMicroseconds
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    /// 지금을 시작으로 잡는다.
    static func begin() -> RampClock {
        let ns = MachClock.nowNanoseconds()
        let micros = Int64((Date().timeIntervalSince1970 * 1_000_000).rounded())
        return RampClock(startNs: ns, startEpochMicroseconds: micros)
    }

    /// 시작보다 앞이면 음수. 단위 ms.
    func milliseconds(_ ns: UInt64) -> Double {
        Double(Int64(bitPattern: ns &- startNs)) / 1_000_000
    }

    /// 벽시계 시각(1970년부터 마이크로초)을 기록 시작 기준 ms로. 통합 로그의 timestamp를 이 시계에 맞출 때 쓴다.
    func milliseconds(epochMicroseconds: Int64) -> Double {
        Double(epochMicroseconds - startEpochMicroseconds) / 1000
    }

    /// `t_ms` 칸 글자. 소수 첫째 자리.
    func tMsText(_ ns: UInt64) -> String {
        String(format: "%.1f", milliseconds(ns))
    }

    /// `wall` 칸 글자. 예: `2026-11-28 14:30:05.123456` (로컬 시간대, 로그의 timestamp와 맞추는 용도)
    func wallText(_ ns: UInt64) -> String {
        let deltaMicros = Int64((Double(Int64(bitPattern: ns &- startNs)) / 1000).rounded())
        return text(epochMicroseconds: startEpochMicroseconds + deltaMicros)
    }

    func text(epochMicroseconds: Int64) -> String {
        let seconds = Self.floorDivide(epochMicroseconds, 1_000_000)
        let micros = epochMicroseconds - seconds * 1_000_000
        let whole = formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
        return whole + String(format: ".%06d", Int(micros))
    }

    private static func floorDivide(_ a: Int64, _ b: Int64) -> Int64 {
        let quotient = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? quotient - 1 : quotient
    }
}
