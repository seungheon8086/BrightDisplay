import SystemBridge
import BoostEngines
import Foundation
@testable import direct_lab

/// 가짜 프레임버퍼. 실제 IORegistry를 건드리지 않는다. (#34 테스트)
@MainActor
final class FakeFramebuffer: FramebufferAccess {
    var level: Double
    var cap: Double
    /// 쓴 기록(키, nit)
    private(set) var writes: [(key: FramebufferKey, nits: Double)] = []
    /// nil이 아니면 쓰기가 이 상태로 거부된다.
    var rejectStatus: Int32?
    /// false이면 쓰기가 성공을 돌려줘도 값이 바뀌지 않는다(DCP가 받지 않은 경우).
    var applyWrites = true
    /// nil이 아니면 `IORegistryEntrySetCFProperty`를 부르기 전에 막힌 것처럼 이 오류를 던진다(쓰기 기록도 남기지 않는다).
    var throwBeforeCall: FramebufferError?
    /// true이면 실제 프레임버퍼처럼 쓴 값을 16.16 고정소수 눈금으로 반올림해 저장한다(#97, release-check에서 본 문제).
    var storesFixedPoint = false
    /// 쓴 값을 저장한 뒤 부른다. "쓴 직후 macOS가 다른 값을 씀"을 흉내 낸다.
    var afterWrite: ((FramebufferKey, Double) -> Void)?

    init(level: Double, cap: Double) {
        self.level = level
        self.cap = cap
    }

    func read(_ key: FramebufferKey) throws(FramebufferError) -> Double {
        key == .level ? level : cap
    }

    func write(_ key: FramebufferKey, nits: Double) throws(FramebufferError) {
        if let error = throwBeforeCall { throw error }
        writes.append((key, nits))
        if let status = rejectStatus { throw .writeRejected(key, status: status) }
        guard applyWrites else { return }
        let stored = storesFixedPoint ? Self.fixedPoint(nits) : nits
        if key == .level { level = stored } else { cap = stored }
        afterWrite?(key, nits)
    }

    /// 실제 프레임버퍼가 저장하는 값: nit × 65536을 가장 가까운 정수로(`FixedPoint1616`과 같은 규칙)
    nonisolated static func fixedPoint(_ nits: Double) -> Double {
        FixedPoint1616.nits(fromRaw: FixedPoint1616.raw(fromNits: nits) ?? 0)
    }
}

/// 가짜 슬라이더. `onSet`으로 "macOS가 값을 다시 보냄"을 흉내 낸다.
@MainActor
final class FakeSlider: SliderAccess {
    var value: Float
    var canChangeValue = true
    var getFails = false
    private(set) var sets: [Float] = []
    /// `setSmoothly` 호출. 엔진은 부르지 않아야 한다. (#91)
    private(set) var smoothSets: [Float] = []
    var onSet: ((Float) -> Void)?
    /// `setSmoothly` 뒤에 부른다. release-check 테스트가 "macOS가 슬라이더를 따라 값을 다시 씀"을 흉내 낸다.
    var onSmoothSet: ((Float) -> Void)?

    init(_ value: Float) {
        self.value = value
    }

    func canChange() -> Bool { canChangeValue }

    func get() throws(SliderError) -> Float {
        if getFails { throw .callFailed(symbol: "DisplayServicesGetBrightness", status: -1) }
        return value
    }

    func set(_ newValue: Float) throws(SliderError) {
        sets.append(newValue)
        value = newValue
        onSet?(newValue)
    }

    func setSmoothly(_ target: Float) throws(SliderError) -> SliderWriteMode {
        smoothSets.append(target)
        value = target
        onSmoothSet?(target)
        return .smooth
    }
}

/// 가짜 `DisplayBrightnessCap` 읽기. `holds`가 true이면 `release()`를 부를 때까지 결과를 주지 않는다(다른 큐에서 읽는 중을 흉내).
@MainActor
final class FakeCapReader: DisplayBrightnessCapReading {
    var result: Result<Double, DisplayBrightnessCapError>
    var holds = false
    private(set) var readCount = 0
    private var waiting: [@MainActor (Result<Double, DisplayBrightnessCapError>) -> Void] = []

    init(_ value: Double) {
        result = .success(value)
    }

    func read(completion: @escaping @MainActor (Result<Double, DisplayBrightnessCapError>) -> Void) {
        readCount += 1
        if holds { waiting.append(completion) } else { completion(result) }
    }

    func release() {
        let pending = waiting
        waiting = []
        pending.forEach { $0(result) }
    }
}

@MainActor
final class FakeSink: DirectEventSink {
    private(set) var rows: [DirectEventRow] = []
    var failing = false

    struct WriteFailure: Error {}

    func write(_ row: DirectEventRow) throws {
        if failing { throw WriteFailure() }
        rows.append(row)
    }
}

final class FakeClock {
    var seconds: TimeInterval = 0
}

/// 세션과 가짜들을 묶어 둔 시험 장치. 시계는 `advance`로만 흐른다.
@MainActor
final class Rig {
    let framebuffer: FakeFramebuffer
    let slider: FakeSlider
    let caps: FakeCapReader
    let sink = FakeSink()
    let clock = FakeClock()
    private(set) var exits: [Int32] = []
    private(set) var said: [String] = []
    var session: DirectSession!

    init(stage: LabStage, level: Double = 600, cap: Double = 600, slider: Float = 0.5, displayBrightnessCap: Double = 1000) {
        framebuffer = FakeFramebuffer(level: level, cap: cap)
        self.slider = FakeSlider(slider)
        caps = FakeCapReader(displayBrightnessCap)
        let clock = clock
        session = DirectSession(
            stage: stage,
            baseline: DirectBaseline(level: level, cap: cap, slider: slider, displayBrightnessCap: displayBrightnessCap),
            framebuffer: framebuffer, slider: self.slider, capReader: caps, sink: sink,
            now: { clock.seconds }, date: { Date(timeIntervalSince1970: 0) },
            say: { [unowned self] in said.append($0) }, sayError: { [unowned self] in said.append($0) },
            onExit: { [unowned self] in exits.append($0) }
        )
    }

    /// 시계를 `seconds`만큼 50ms씩 흘리며 tick을 부른다.
    func advance(_ seconds: TimeInterval) {
        let steps = Int((seconds / 0.05).rounded())
        for _ in 0..<steps {
            clock.seconds += 0.05
            session.tick()
        }
    }

    /// 기록된 사건(1초마다 나오는 sample은 뺀다)
    var events: [DirectEvent] { sink.rows.map(\.event).filter { $0 != .sample } }

    var allEvents: [DirectEvent] { sink.rows.map(\.event) }

    func count(_ event: DirectEvent) -> Int { allEvents.filter { $0 == event }.count }

    /// `level`/`cap` 명령을 넣고 안정 시간이 지나도록 시계를 흘려 쓰기까지 가게 한다.
    func write(_ line: String) {
        session.handle(line: line)
        advance(0.6)
    }

    /// 쓴 값을 macOS가 지우는 것을 흉내 낸다: 슬라이더를 제자리로 돌릴 때 값이 원래대로 돌아온다.
    func resendOriginalOnSliderReturn(level: Double, cap: Double) {
        let home = slider.value
        slider.onSet = { [framebuffer] value in
            if value == home {
                framebuffer.level = level
                framebuffer.cap = cap
            }
        }
    }
}
