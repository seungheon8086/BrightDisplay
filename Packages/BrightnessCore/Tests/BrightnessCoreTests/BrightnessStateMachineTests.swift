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
        #expect(actions == [.releaseBoost, .showOSD(position: 1.0)])  // 보통 끄기(#97)
    }

    @Test("③④ 부스트에서 잠자기 → 일시 정지, 깨면 같은 위치로 부스트")
    func sleepAndWake() throws {
        var m = try machine(at: 1.5)
        #expect(m.handle(.willSleep) == [.suspendBoost])  // 프리셋은 두고 레벨만 되돌린다 (G2)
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

    // MARK: - 보통 끄기 releaseBoost (#97, Q13)

    @Test("부스트 → 키로 100%: releaseBoost, 세밀 조절도 같다")
    func keyReleases() throws {
        var m = try machine(at: 1.0625)
        #expect(m.handle(.key(.down, fine: false)) == [.releaseBoost, .showOSD(position: 1.0)])
        var fine = try machine(at: 1.015625)
        #expect(fine.handle(.key(.down, fine: true)) == [.releaseBoost, .showOSD(position: 1.0)])
    }

    @Test("부스트 → 메뉴 슬라이더로 50%·100%: releaseBoost 뒤 슬라이더 쓰기(100%면 쓰기 없음)")
    func menuReleases() throws {
        var m = try machine(at: 1.5)
        #expect(m.handle(.menuSliderMoved(to: 0.5)) == [.releaseBoost, .setSystemBrightness(0.5)])
        #expect(m.state == .normal(position: 0.5))
        var top = try machine(at: 1.5)
        #expect(top.handle(.menuSliderMoved(to: 1.0)) == [.releaseBoost])
    }

    @Test("부스트가 아니면 releaseBoost를 내지 않는다")
    func noReleaseWhenNormal() throws {
        var m = try machine(at: 1.0)
        #expect(!m.handle(.key(.down, fine: false)).contains(.releaseBoost))
        #expect(!m.handle(.menuSliderMoved(to: 0.3)).contains(.releaseBoost))
    }

    @Test("긴급 해제·엔진 실패·종료·자동 밝기·엔진 사용 불가·macOS 슬라이더 내려감은 지금처럼 resetBoost", arguments: [
        BrightnessEvent.emergencyRelease, .engineStopped(.failure), .willTerminate,
        .autoBrightnessChanged(isOn: true), .engineAvailabilityChanged(isAvailable: false),
        .engineStopped(.autoBrightnessOn), .engineStopped(.unavailable),
        .engineStopped(.systemSliderMoved(to: 0.6)), .systemBrightnessChanged(to: 0.6),
        .engineStopped(.presetSwitchFailed), .engineStopped(.presetChangedOutside), .engineStopped(.unsupportedPreset),
    ])
    func otherExitsReset(event: BrightnessEvent) throws {
        var m = try machine(at: 1.5)
        let actions = m.handle(event)
        #expect(actions.contains(.resetBoost), "\(event)")
        #expect(!actions.contains(.releaseBoost), "\(event)")
    }

    // MARK: - 잠자기·깨어남 (G2, G3)

    @Test("G2: 부스트 중 willSleep → suspendBoost, 일시 정지. resetBoost는 내지 않는다")
    func sleepSuspendsBoost() throws {
        var m = try machine(at: 1.5)
        let actions = m.handle(.willSleep)
        #expect(actions == [.suspendBoost])
        #expect(!actions.contains(.resetBoost))
        #expect(m.state == .paused(resumePosition: 1.5))
    }

    @Test("G2: 일반에서 willSleep → 할 일 없음")
    func sleepWhileNormalDoesNothing() throws {
        var m = try machine(at: 0.5)
        #expect(m.handle(.willSleep).isEmpty)
        #expect(m.state == .normal(position: 0.5))
    }

    @Test("G3: 일시 정지에서 didWake, 슬라이더가 1.0 아래 → resetBoost, 일반(그 값)")
    func wakeWithLoweredSliderResets() throws {
        var m = try machine(at: 1.5)
        _ = m.handle(.willSleep)
        _ = m.handle(.systemBrightnessChanged(to: 0.6))  // 일시 정지 중에는 값만 기억한다
        #expect(m.state == .paused(resumePosition: 1.5))
        #expect(m.handle(.didWake) == [.resetBoost])
        #expect(m.state == .normal(position: 0.6))
    }

    @Test("G3: 일시 정지에서 didWake, 막는 이유 있음 → resetBoost 뒤 알림")
    func wakeWithBlockerResets() throws {
        var m = try machine(at: 1.5)
        _ = m.handle(.willSleep)
        _ = m.handle(.autoBrightnessChanged(isOn: true))
        #expect(m.handle(.didWake) == [.resetBoost, .notify(.autoBrightnessOn)])
        #expect(m.state == .normal(position: 1.0))

        var unavailable = try machine(at: 1.5)
        _ = unavailable.handle(.willSleep)
        _ = unavailable.handle(.engineAvailabilityChanged(isAvailable: false))
        #expect(unavailable.handle(.didWake) == [.resetBoost, .notify(.engineUnavailable)])
    }

    @Test("G3: 일시 정지에서 didWake, 막는 것 없음 → 지금처럼 applyBoost만")
    func wakeWithoutBlockerStillBoosts() throws {
        var m = try machine(at: 1.5)
        _ = m.handle(.willSleep)
        let actions = m.handle(.didWake)
        #expect(!actions.contains(.resetBoost))
        #expect(actions.count == 1)
        guard case .applyBoost = actions.first else { Issue.record("applyBoost 없음: \(actions)"); return }
        #expect(m.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("P5: 일시 정지에서 긴급 해제·종료는 suspendBoost가 아니라 resetBoost")
    func pausedExitsStillReset() throws {
        for event in [BrightnessEvent.emergencyRelease, .willTerminate] {
            var m = try machine(at: 1.5)
            _ = m.handle(.willSleep)
            let actions = m.handle(event)
            #expect(actions.contains(.resetBoost), "\(event)")
            #expect(!actions.contains(.suspendBoost), "\(event)")
            #expect(m.state == .normal(position: 1.0))
        }
    }

    // MARK: - 프리셋 멈춤 (H1)

    @Test("H1: 부스트 중 프리셋 이유로 멈추면 resetBoost와 같은 이름의 알림, 일반 1.0", arguments: [
        (BoostStopReason.presetSwitchFailed, BrightnessNotice.presetSwitchFailed),
        (.presetChangedOutside, .presetChangedOutside),
    ])
    func presetStopWhileBoosting(reason: BoostStopReason, notice: BrightnessNotice) throws {
        var m = try machine(at: 1.5)
        let actions = m.handle(.engineStopped(reason))
        #expect(actions == [.resetBoost, .showOSD(position: 1.0), .notify(notice)])
        #expect(m.state == .normal(position: 1.0))
    }

    @Test("H1: 부스트 중이 아니면(일반·일시 정지) 프리셋 이유는 아무것도 하지 않는다", arguments: [
        BoostStopReason.presetSwitchFailed, .presetChangedOutside,
    ])
    func presetStopOutsideBoostIsIgnored(reason: BoostStopReason) throws {
        var normal = try machine(at: 0.5)
        #expect(normal.handle(.engineStopped(reason)).isEmpty)
        #expect(normal.state == .normal(position: 0.5))

        var paused = try machine(at: 1.5)
        _ = paused.handle(.willSleep)
        #expect(paused.handle(.engineStopped(reason)).isEmpty)
        #expect(paused.state == .paused(resumePosition: 1.5))
    }

    // MARK: - 지원하지 않는 프리셋 (#104 R1)

    @Test("R1: 부스트 중 engineStopped(.unsupportedPreset) → 일반 1.0, 알림. 엔진 사용 가능은 그대로다")
    func unsupportedPresetWhileBoosting() throws {
        var m = try machine(at: 1.5)
        let actions = m.handle(.engineStopped(.unsupportedPreset))
        #expect(actions == [.resetBoost, .showOSD(position: 1.0), .notify(.unsupportedPreset)])
        #expect(m.state == .normal(position: 1.0))
        #expect(m.boostBlocker == nil)
        // XDR로 돌아간 뒤 바로 다시 부스트할 수 있다(`unavailable`이었다면 다음 probe까지 막힌다).
        #expect(m.handle(.key(.up, fine: false)).contains { if case .applyBoost = $0 { true } else { false } })
    }

    @Test("R1: 부스트 중이 아니면(일반·일시 정지) engineStopped(.unsupportedPreset)은 아무것도 하지 않는다")
    func unsupportedPresetOutsideBoostIsIgnored() throws {
        var normal = try machine(at: 0.5)
        #expect(normal.handle(.engineStopped(.unsupportedPreset)).isEmpty)
        #expect(normal.state == .normal(position: 0.5))
        #expect(normal.boostBlocker == nil)

        var paused = try machine(at: 1.5)
        _ = paused.handle(.willSleep)
        #expect(paused.handle(.engineStopped(.unsupportedPreset)).isEmpty)
        #expect(paused.state == .paused(resumePosition: 1.5))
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

    // MARK: - 쓴 슬라이더 값 기억 (#58)

    /// 잠자기와 깨기를 차례로 처리하고 깨기의 할 일을 돌려준다.
    private func sleepAndWake(_ m: inout BrightnessStateMachine) -> (sleep: [BrightnessAction], wake: [BrightnessAction]) {
        let sleep = m.handle(.willSleep)
        let wake = m.handle(.didWake)
        return (sleep, wake)
    }

    @Test("일반 0.5에서 메뉴로 부스트에 들어가고 잠자기·깨기 → 부스트로 깬다 (#58)")
    func wakesBoostAfterEnteringFromBelow() throws {
        var m = try machine(at: 0.5)
        _ = m.handle(.menuSliderMoved(to: 1.8))
        let result = sleepAndWake(&m)
        #expect(m.state == .boosting(position: 1.8, hdrYielding: false))
        #expect(result.wake == [.applyBoost(nits: boostFactor(at: 1.8, n100: try NativeMaxNits(500)) * 500)])
    }

    @Test("부스트에서 1.0 아래로 내려가 잠자기·깨기 → 일반으로 깬다 (#58)")
    func wakesNormalAfterLeavingBoost() throws {
        var m = try machine(at: 1.5)
        let move = m.handle(.menuSliderMoved(to: 0.7))
        #expect(move == [.releaseBoost, .setSystemBrightness(0.7)])
        let result = sleepAndWake(&m)
        #expect(result.sleep.isEmpty)
        #expect(result.wake.isEmpty)
        #expect(m.state == .normal(position: 0.7))
    }

    @Test("부스트 → 1.0 아래 → 다시 부스트 뒤 잠자기·깨기 → 부스트로 깬다 (#58)")
    func wakesBoostAfterReentering() throws {
        var m = try machine(at: 0.5)
        _ = m.handle(.menuSliderMoved(to: 1.5))
        _ = m.handle(.menuSliderMoved(to: 0.7))
        _ = m.handle(.menuSliderMoved(to: 1.5))
        _ = sleepAndWake(&m)
        #expect(m.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("막힘 자리에서 1.0으로 쓴 값을 기억한다 (#58)")
    func remembersWriteWhenBlocked() throws {
        var m = try machine(at: 0.5, autoBrightnessOn: true)
        let blocked = m.handle(.menuSliderMoved(to: 1.5))
        #expect(blocked == [.setSystemBrightness(1.0), .notify(.autoBrightnessOn)])
        #expect(m.state == .normal(position: 1.0))
        _ = m.handle(.autoBrightnessChanged(isOn: false))
        _ = m.handle(.key(.up, fine: false))
        _ = sleepAndWake(&m)
        #expect(m.state == .boosting(position: 1.0625, hdrYielding: false))
    }

    @Test("HDR 물러남 중 들은 슬라이더 값이 남아도, 이후 부스트에 들어가면 1.0으로 본다 (#58)")
    func enteringBoostOverwritesStaleSystemBrightness() throws {
        var m = try machine(at: 1.5)
        _ = m.handle(.engineYieldedToHDR)
        _ = m.handle(.systemBrightnessChanged(to: 0.8))
        #expect(m.state == .boosting(position: 1.5, hdrYielding: true))
        _ = m.handle(.autoBrightnessChanged(isOn: true))
        _ = m.handle(.autoBrightnessChanged(isOn: false))
        _ = m.handle(.key(.up, fine: false))
        _ = sleepAndWake(&m)
        #expect(m.state == .boosting(position: 1.0625, hdrYielding: false))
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
