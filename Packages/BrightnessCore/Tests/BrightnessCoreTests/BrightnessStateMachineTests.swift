import Testing
@testable import BrightnessCore

/// 테스트용 상태 머신. 기본은 N100 = 500, 따름 끔, 자동 밝기 꺼짐, 엔진 사용 가능.
private func machine(
    at position: Double = 1.0,
    n100: Double = 500,
    follows: Bool = false,
    autoBrightnessOn: Bool = false
) throws -> BrightnessStateMachine {
    var machine = BrightnessStateMachine(
        n100: try NativeMaxNits(n100),
        followsSystemAutoBrightness: follows,
        systemBrightness: min(position, 1.0),
        autoBrightnessOn: autoBrightnessOn,
        engineAvailable: true
    )
    if position > 1.0 { _ = machine.handle(.menuSliderMoved(to: position)) }
    return machine
}

@Suite("BrightnessStateMachine")
struct BrightnessStateMachineTests {
    // MARK: - 기획서 원본 전환 (시작 + 6개)

    @Test("시작: 부스트 없이 macOS 슬라이더 값에서 시작한다 (FR-8, Q3-4)")
    func startsWithoutBoost() throws {
        let m = try machine(at: 0.6)
        #expect(m.state == .normal(position: 0.6))
    }

    @Test("① 일반 16칸에서 ↑ → 부스트 17칸")
    func normalToBoost() throws {
        var m = try machine(at: 1.0)
        let actions = m.handle(.key(.up, fine: false))
        #expect(m.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(actions.count == 2)
        guard case .applyBoost(let nits) = actions.first else { Issue.record("applyBoost 없음: \(actions)"); return }
        #expect(abs(nits - 522) <= 0.5)  // requirements §4 표
        #expect(actions.last == .showOSD(position: 1.0625))
    }

    @Test("② 부스트 17칸에서 ↓ → 일반 16칸")
    func boostToNormal() throws {
        var m = try machine(at: 1.0625)
        let actions = m.handle(.key(.down, fine: false))
        #expect(m.state == .normal(position: 1.0))
        #expect(actions == [.resetBoost, .showOSD(position: 1.0)])
    }

    @Test("③④ 부스트에서 잠자기 → 일시 정지, 깨면 같은 위치로 부스트")
    func sleepAndWake() throws {
        var m = try machine(at: 1.5)
        #expect(m.handle(.willSleep) == [.resetBoost])
        #expect(m.state == .paused(resumePosition: 1.5))
        let actions = m.handle(.didWake)
        #expect(m.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(actions == [.applyBoost(nits: boostFactor(at: 1.5, n100: try NativeMaxNits(500)) * 500)])
    }

    @Test("⑤⑥ 부스트에서 엔진 오류·긴급 해제 → 안전 복귀를 거쳐 일반 1.0")
    func boostToSafeReturn() throws {
        for (event, notice) in [
            (BrightnessEvent.engineStopped(.failure), BrightnessNotice.engineFailed),
            (.emergencyRelease, .emergencyReleased),
        ] {
            var m = try machine(at: 1.75)
            let actions = m.handle(event)
            #expect(m.state == .normal(position: 1.0))
            #expect(actions == [.resetBoost, .showOSD(position: 1.0), .notify(notice)])
        }
    }

    // MARK: - P5

    @Test("P5: 모든 상태에서 긴급 해제·엔진 실패·종료는 resetBoost를 낸다")
    func safeEventsAlwaysReset() throws {
        let events: [BrightnessEvent] = [.emergencyRelease, .engineStopped(.failure), .willTerminate]
        for event in events {
            let normal = try machine(at: 0.5)
            let boosting = try machine(at: 1.5)
            var paused = try machine(at: 1.5)
            _ = paused.handle(.willSleep)
            for var m in [normal, boosting, paused] {
                let actions = m.handle(event)
                #expect(actions.contains(.resetBoost), "\(event)")
                if case .boosting = m.state { Issue.record("\(event) 뒤에도 부스트") }
            }
        }
    }

    // MARK: - NFR-3

    @Test("NFR-3: applyBoost의 nit는 N100 이상 1000 이하다", arguments: [1.0, 450, 500, 999.999])
    func boostNitsWithinCap(n100: Double) throws {
        var positions: [Double] = [Double(1).nextUp, 1.5, 2.0, Double(2).nextUp, 3, .infinity]
        positions += (65...128).map { Double($0) / 64 }
        for position in positions {
            var m = try machine(at: 1.0, n100: n100)
            for action in m.handle(.menuSliderMoved(to: position)) {
                guard case .applyBoost(let nits) = action else { continue }
                #expect(nits >= n100 && nits <= 1000, "위치 \(position): \(nits)nit")
            }
        }
    }

    // MARK: - FR-7

    @Test("FR-7: 따름 끔 + 자동 밝기 켜짐이면 1.0에서 ↑해도 부스트하지 않고 알린다")
    func autoBrightnessBlocksBoost() throws {
        var m = try machine(at: 1.0, autoBrightnessOn: true)
        let actions = m.handle(.key(.up, fine: false))
        #expect(m.state == .normal(position: 1.0))
        #expect(actions == [.showOSD(position: 1.0), .notify(.autoBrightnessOn)])

        var following = try machine(at: 1.0, follows: true, autoBrightnessOn: true)
        _ = following.handle(.key(.up, fine: false))
        #expect(following.state == .boosting(position: 1.0625, hdrYielding: false))
    }

    @Test("FR-7: 부스트 중 자동 밝기가 켜지면 일반 1.0으로 돌아가고 알린다")
    func autoBrightnessEndsBoost() throws {
        var m = try machine(at: 1.5)
        let actions = m.handle(.autoBrightnessChanged(isOn: true))
        #expect(m.state == .normal(position: 1.0))
        #expect(actions == [.resetBoost, .showOSD(position: 1.0), .notify(.autoBrightnessOn)])
    }

    // MARK: - Q7 범위 밖 입력

    @Test("Q7: NaN 사건은 무시하고, 범위 밖은 끝값으로 맞춘다")
    func outOfRangeInputs() throws {
        var m = try machine(at: 1.5)
        #expect(m.handle(.menuSliderMoved(to: .nan)).isEmpty)
        #expect(m.handle(.systemBrightnessChanged(to: .nan)).isEmpty)
        #expect(m.state == .boosting(position: 1.5, hdrYielding: false))

        _ = m.handle(.menuSliderMoved(to: 2.5))
        #expect(m.state.position == 2.0)
        _ = m.handle(.menuSliderMoved(to: -1))
        #expect(m.state == .normal(position: 0.0))

        let nanStart = BrightnessStateMachine(
            n100: try NativeMaxNits(500), followsSystemAutoBrightness: false,
            systemBrightness: .nan, autoBrightnessOn: false, engineAvailable: true
        )
        #expect(nanStart.state == .normal(position: 1.0))
    }
}
