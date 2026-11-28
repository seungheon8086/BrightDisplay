import CoreGraphics
import Dispatch
import Foundation

// 레벨·cap(전용 스레드, 4ms)과 슬라이더(메인 스레드, 20ms)를 읽는다. 읽기만 한다. (#88)

/// 레벨과 cap을 읽는다. 키가 없거나 숫자가 아니면 그 이름을 `error`에 쓴다.
func readRampLevel(from entry: RegistryEntry) -> RampLevelReading {
    let level = entry.integerProperty("IOMFBBrightnessLevel")
    let cap = entry.integerProperty("BLNitsCap")
    var failed: [String] = []
    if level == nil { failed.append("IOMFBBrightnessLevel") }
    if cap == nil { failed.append("BLNitsCap") }
    let error = failed.isEmpty ? nil : "읽을 수 없음(키 없음 또는 숫자 아님): " + failed.joined(separator: ", ")
    return RampLevelReading(levelRaw: level, capRaw: cap, error: error)
}

/// 레벨 읽기가 끝난 뒤 넘겨 주는 기록. 바뀐 줄만 `rows`에 있고, 간격과 걸린 시간은 모든 표본의 것이다.
struct RampLevelRecording: Sendable {
    var rows: [RampLevelRow] = []
    var tickCount = 0
    /// 이어진 표본 읽기 시작 사이의 간격(ns).
    var intervalsNs: [UInt64] = []
    /// 한 번 읽는 데 걸린 시간(ns).
    var readDurationsNs: [UInt64] = []
}

/// 일정 간격으로 레벨·cap을 읽는 전용 스레드.
/// 항목(`RegistryEntry`)과 모든 상태는 `queue` 안에서만 만진다(그래서 `@unchecked Sendable`).
/// 읽은 값은 `IORegistryEntryCreateCFProperty`로 가져오므로 레지스트리를 쓰지 않는다.
final class RampLevelReader: @unchecked Sendable {
    private let entry: RegistryEntry
    private let queue = DispatchQueue(label: "probe.ramp.level", qos: .userInteractive)
    private var timer: DispatchSourceTimer?

    // 아래는 queue 안에서만.
    private var filter = ChangeOnlyFilter<RampLevelReading>()
    private var recording = RampLevelRecording()
    private var previousStart: UInt64?
    private var reportedErrors = Set<String>()

    init(entry: RegistryEntry, expectedTicks: Int) {
        self.entry = entry
        recording.intervalsNs.reserveCapacity(expectedTicks)
        recording.readDurationsNs.reserveCapacity(expectedTicks)
    }

    func start() {
        // .strict: 시스템이 타이머를 모아 늦추지 않게 한다. leeway 0.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: rampLevelInterval, leeway: .nanoseconds(0))
        timer.setEventHandler { [self] in tick() }
        self.timer = timer
        timer.resume()
    }

    /// 읽기를 멈추고 기록을 돌려준다. 진행 중이던 읽기는 끝난 뒤에 넘어온다.
    func stop() -> RampLevelRecording {
        timer?.cancel()
        timer = nil
        return queue.sync { recording }
    }

    private func tick() {
        let started = MachClock.nowNanoseconds()
        let reading = readRampLevel(from: entry)
        let finished = MachClock.nowNanoseconds()

        recording.tickCount += 1
        if let previousStart { recording.intervalsNs.append(started &- previousStart) }
        previousStart = started
        recording.readDurationsNs.append(finished &- started)

        guard filter.shouldWrite(reading) else { return }
        recording.rows.append(RampLevelRow(ns: started, reading: reading))
        if let error = reading.error, reportedErrors.insert(error).inserted {
            Output.errorLine("probe: ramp: 레벨 읽기 \(error)")
        }
    }
}

/// 슬라이더 값을 읽는다.
@MainActor
func readRampSlider(function: Result<DisplayServicesSource.GetBrightness, ProbeFailure>, display: CGDirectDisplayID) -> RampSliderReading {
    switch function {
    case .failure(let failure):
        return RampSliderReading(value: nil, error: failure.reason)
    case .success(let getBrightness):
        var brightness: Float = 0
        let status = getBrightness(display, &brightness)
        guard status == 0 else {
            return RampSliderReading(value: nil, error: "DisplayServicesGetBrightness 호출 오류 (반환값 \(status))")
        }
        // Float를 Double로 바꿔도 값은 그대로다.
        return RampSliderReading(value: Double(brightness), error: nil)
    }
}

/// 메인 스레드에서 20ms마다 슬라이더를 읽는다. DisplayServices를 다른 스레드에서 불러도 되는지 몰라서 메인에서만 부른다.
@MainActor
final class RampSliderReader {
    private let function: Result<DisplayServicesSource.GetBrightness, ProbeFailure>
    private let display: CGDirectDisplayID
    private var timer: DispatchSourceTimer?
    private var filter = ChangeOnlyFilter<RampSliderReading>()
    private var rows: [RampSliderRow] = []
    private var reportedErrors = Set<String>()

    init(function: Result<DisplayServicesSource.GetBrightness, ProbeFailure>, display: CGDirectDisplayID) {
        self.function = function
        self.display = display
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: rampSliderInterval, leeway: .nanoseconds(0))
        // 메인 큐에서 불리지만 컴파일러는 모르므로 알려 준다.
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() -> [RampSliderRow] {
        timer?.cancel()
        timer = nil
        return rows
    }

    private func tick() {
        let now = MachClock.nowNanoseconds()
        let reading = readRampSlider(function: function, display: display)
        guard filter.shouldWrite(reading) else { return }
        rows.append(RampSliderRow(ns: now, reading: reading))
        if let error = reading.error, reportedErrors.insert(error).inserted {
            Output.errorLine("probe: ramp: 슬라이더 읽기 \(error)")
        }
    }
}
