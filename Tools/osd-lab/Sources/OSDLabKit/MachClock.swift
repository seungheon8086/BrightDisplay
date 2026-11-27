import Darwin
import Foundation

/// `record`의 모든 시각이 쓰는 한 시계: `mach_absolute_time`을 나노초로 바꾼 값(부팅 뒤 흐른 시간, 잠자는 동안은 안 셈).
/// ScreenCaptureKit 프레임의 `displayTime`이 "mach absolute time"이라고 SDK 헤더(SCStream.h)에 적혀 있어서 같은 시계다.
/// CGEvent의 시각은 헤더(CGEventTypes.h)에 "roughly, nanoseconds since startup"이라고만 적혀 있어 같은 시계라고 확정할 수 없다.
/// 그래서 키 시각은 이벤트 탭 콜백에서 읽은 이 시계의 값을 쓴다.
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

    /// `start`보다 앞이면 음수. 단위 ms.
    static func milliseconds(_ ns: UInt64, since start: UInt64) -> Double {
        Double(Int64(bitPattern: ns &- start)) / 1_000_000
    }
}

enum RecordFormat {
    /// 시각(ms)을 소수 첫째 자리까지.
    static func ms(_ value: Double) -> String { String(format: "%.1f", value) }
}
