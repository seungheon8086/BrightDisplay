import Testing
@testable import SystemBridge

/// `DisplayServicesSlider.setSmoothly`의 계산과 물러남 (#91). 실제 dlsym 없이 `Calls`를 가짜로 바꿔 시험한다.
@MainActor
final class CallRecorder {
    /// 부른 순서: `get`, `set(x)`, `smooth(x)`
    private(set) var log: [String] = []
    var position: Float
    var getStatus: Int32 = 0
    var setStatus: Int32 = 0
    var smoothStatus: Int32 = 0
    var hasSmooth = true

    init(position: Float) {
        self.position = position
    }

    var smoothDeltas: [Float] {
        log.compactMap { $0.hasPrefix("smooth(") ? Float($0.dropFirst(7).dropLast()) : nil }
    }
    var setValues: [Float] {
        log.compactMap { $0.hasPrefix("set(") ? Float($0.dropFirst(4).dropLast()) : nil }
    }

    func makeSlider() -> DisplayServicesSlider {
        DisplayServicesSlider(calls: .init(
            canChange: { true },
            get: { [self] in
                log.append("get")
                return (getStatus, position)
            },
            set: { [self] value in
                log.append("set(\(value))")
                return setStatus
            },
            smooth: hasSmooth ? { [self] delta in
                log.append("smooth(\(delta))")
                return smoothStatus
            } : nil
        ))
    }
}

@Suite("setSmoothly 계산")
struct SmoothStepTests {
    @Test("변화량은 목표 − 지금 값이다 (올림)")
    func deltaUp() {
        #expect(SmoothStep.plan(target: 0.5625, current: 0.5) == .send(clamped: 0.5625, delta: 0.0625))
    }

    @Test("변화량은 목표 − 지금 값이다 (내림)")
    func deltaDown() {
        #expect(SmoothStep.plan(target: 0.5, current: 0.5625) == .send(clamped: 0.5, delta: -0.0625))
    }

    @Test("0–1 밖 목표는 잘린다")
    func clamps() {
        #expect(SmoothStep.plan(target: 1.2, current: 0.5) == .send(clamped: 1.0, delta: 0.5))
        #expect(SmoothStep.plan(target: -0.1, current: 0.5) == .send(clamped: 0, delta: -0.5))
    }

    @Test("잘린 뒤의 변화량은 지금 값에 더해도 0 아래가 되지 않는다")
    func neverBelowZero() {
        for current: Float in [0, 0.01, 0.3, 0.5625, 0.999, 1] {
            for target: Float in [-5, -0.1, -Float.leastNonzeroMagnitude, 0] {
                guard case .send(_, let delta) = SmoothStep.plan(target: target, current: current) else {
                    // 이미 0이라 보낼 것이 없는 경우뿐이다
                    #expect(current < SmoothStep.unchangedTolerance)
                    continue
                }
                #expect(current + delta >= 0)
            }
        }
    }

    @Test("이미 목표면 보내지 않는다. 허용 오차 안도 같다")
    func unchanged() {
        #expect(SmoothStep.plan(target: 0.5, current: 0.5) == .unchanged)
        #expect(SmoothStep.plan(target: 1.0, current: 1.0) == .unchanged)
        #expect(SmoothStep.plan(target: 1.5, current: 1.0) == .unchanged)  // 잘리면 이미 목표
        #expect(SmoothStep.plan(target: 0.5 + 1e-7, current: 0.5) == .unchanged)
        #expect(SmoothStep.plan(target: 0.5 + 1e-4, current: 0.5) != .unchanged)
    }

    @Test("NaN·무한은 무효다")
    func invalid() {
        #expect(SmoothStep.plan(target: .nan, current: 0.5) == .invalid)
        #expect(SmoothStep.plan(target: .infinity, current: 0.5) == .invalid)
        #expect(SmoothStep.plan(target: -.infinity, current: 0.5) == .invalid)
    }
}

@Suite("DisplayServicesSlider.setSmoothly")
@MainActor
struct SetSmoothlyTests {
    @Test("올림: 읽고 변화량을 Smooth로 보낸다. set은 부르지 않는다")
    func smoothUp() throws {
        let calls = CallRecorder(position: 0.5)
        let mode = try calls.makeSlider().setSmoothly(0.5625)
        #expect(mode == .smooth)
        #expect(calls.log == ["get", "smooth(0.0625)"])
    }

    @Test("내림: 음수 변화량을 보낸다")
    func smoothDown() throws {
        let calls = CallRecorder(position: 0.5625)
        let mode = try calls.makeSlider().setSmoothly(0.5)
        #expect(mode == .smooth)
        #expect(calls.smoothDeltas == [-0.0625])
        #expect(calls.setValues.isEmpty)
    }

    @Test("0–1 밖 목표는 잘려서 보낸다")
    func clamped() throws {
        let top = CallRecorder(position: 0.5)
        #expect(try top.makeSlider().setSmoothly(1.2) == .smooth)
        #expect(top.smoothDeltas == [0.5])

        let bottom = CallRecorder(position: 0.5)
        #expect(try bottom.makeSlider().setSmoothly(-0.1) == .smooth)
        #expect(bottom.smoothDeltas == [-0.5])
        #expect(0.5 + bottom.smoothDeltas[0] >= 0)  // 0 아래로 넘기지 않는다
    }

    @Test("이미 목표면 아무것도 부르지 않고 unchanged다")
    func unchanged() throws {
        let calls = CallRecorder(position: 0.5)
        let mode = try calls.makeSlider().setSmoothly(0.5)
        #expect(mode == .unchanged)
        #expect(calls.log == ["get"])  // 읽기만 했다. 쓰기는 없다
    }

    @Test("NaN·무한은 아무것도 부르지 않고 invalidValue를 던진다")
    func invalidValue() {
        for bad: Float in [.nan, .infinity, -.infinity] {
            let calls = CallRecorder(position: 0.5)
            let slider = calls.makeSlider()
            do {
                try slider.setSmoothly(bad)
                Issue.record("던져야 한다: \(bad)")
            } catch {
                switch error {
                case .invalidValue(let value): #expect(value.isNaN == bad.isNaN && (value.isNaN || value == bad))
                default: Issue.record("다른 오류: \(error)")
                }
            }
            #expect(calls.log.isEmpty)
        }
    }

    @Test("Smooth 심볼이 없으면 set(target)으로 물러난다. 읽지 않는다")
    func smoothUnavailable() throws {
        let calls = CallRecorder(position: 0.5)
        calls.hasSmooth = false
        let mode = try calls.makeSlider().setSmoothly(0.75)
        #expect(mode == .instant(.smoothUnavailable))
        #expect(calls.log == ["set(0.75)"])
    }

    @Test("Smooth가 0이 아닌 값을 돌려주면 set(target)으로 물러난다")
    func smoothFailed() throws {
        let calls = CallRecorder(position: 0.5)
        calls.smoothStatus = 1000
        let mode = try calls.makeSlider().setSmoothly(0.75)
        #expect(mode == .instant(.smoothFailed(status: 1000)))
        #expect(calls.log == ["get", "smooth(0.25)", "set(0.75)"])
    }

    @Test("get이 실패하면 set(target)으로 물러난다. Smooth는 부르지 않는다")
    func readFailed() throws {
        let calls = CallRecorder(position: 0.5)
        calls.getStatus = -1
        let mode = try calls.makeSlider().setSmoothly(0.75)
        #expect(mode == .instant(.readFailed))
        #expect(calls.log == ["get", "set(0.75)"])
    }

    @Test("물러날 때도 잘린 값을 쓴다")
    func fallbackUsesClampedValue() throws {
        let calls = CallRecorder(position: 0.5)
        calls.hasSmooth = false
        _ = try calls.makeSlider().setSmoothly(-0.2)
        #expect(calls.setValues == [0])
    }

    @Test("물러난 set까지 실패하면 그 오류를 던진다")
    func fallbackSetFails() {
        let unavailable = CallRecorder(position: 0.5)
        unavailable.hasSmooth = false
        unavailable.setStatus = -1
        #expect(throws: SliderError.callFailed(symbol: DisplayServicesSlider.setSymbol, status: -1)) {
            try unavailable.makeSlider().setSmoothly(0.75)
        }

        let failed = CallRecorder(position: 0.5)
        failed.smoothStatus = 1000
        failed.setStatus = -2
        #expect(throws: SliderError.callFailed(symbol: DisplayServicesSlider.setSymbol, status: -2)) {
            try failed.makeSlider().setSmoothly(0.75)
        }

        let unreadable = CallRecorder(position: 0.5)
        unreadable.getStatus = -1
        unreadable.setStatus = -3
        #expect(throws: SliderError.callFailed(symbol: DisplayServicesSlider.setSymbol, status: -3)) {
            try unreadable.makeSlider().setSmoothly(0.75)
        }
    }
}
