import SystemBridge
import Testing
@testable import BoostEngines

/// D 엔진 시험 도우미: 가짜 시스템, 엔진, 받은 사건
@MainActor
final class DirectHarness {
    let system = FakeDirectSystem()
    let engine: DirectEngine
    private(set) var events: [DirectEngineEvent] = []

    var headroom: Double? = 1.2
    var cbdHeadroom: Double? = 1.2
    /// CoreBrightness `AvailableHeadroom`(#104). nil이면 키가 없는 것이다.
    var cbdAvailableHeadroom: Double?
    var brightnessCap: Double? = 1600
    var autoBrightness: Bool? = false
    var hdrVisible: Bool? = false

    init(nativeMax: Double = 500, follows: Bool = false, checksHeadroom: Bool = true) {
        engine = DirectEngine(
            configuration: DirectEngineConfiguration(
                nativeMaxNits: nativeMax, followsSystemAutoBrightness: follows, checksHeadroomAgreement: checksHeadroom
            ),
            system: system
        )
        engine.onEvent = { [unowned self] in events.append($0) }
    }

    var framebuffer: FakeFramebuffer { system.framebuffer }
    var slider: FakeSlider { system.slider }

    /// 지금 가짜 시스템 값으로 스냅숏 하나를 넣는다.
    func push() {
        let now = system.now()
        system.source.deliver(DisplaySnapshot(
            takenAt: now, level: framebuffer.level, nitsCap: framebuffer.cap, screenHeadroom: headroom,
            sliderPosition: slider.value, hdrVisible: hdrVisible,
            brightnessCap: brightnessCap.map { Timed($0, readAt: now) },
            cbdHeadroom: cbdHeadroom.map { Timed($0, readAt: now) },
            cbdRequestedHeadroom: nil,
            autoBrightness: autoBrightness.map { Timed($0, readAt: now) },
            cbdEffectiveHeadroom: effectiveHeadroom.map { Timed($0, readAt: now) }
        ))
    }

    /// SystemBridge가 계산하는 `min(Headroom, AvailableHeadroom)`을 같은 규칙으로 흉내 낸다(계산 자체의 시험은 SystemBridge 쪽에 있다).
    private var effectiveHeadroom: Double? {
        guard let cbdHeadroom else { return nil }
        guard let available = cbdAvailableHeadroom, available.isFinite, available > 0 else { return cbdHeadroom }
        return min(cbdHeadroom, available)
    }

    /// probe → apply → 스냅숏 → 램프 끝까지
    func boost(_ target: Double) async throws {
        #expect(await engine.probe() == .available)
        try engine.apply(targetNits: target)
        push()
        system.advance(.milliseconds(300))
    }

    func applyError(_ target: Double) -> BoostEngineError? {
        do throws(BoostEngineError) {
            try engine.apply(targetNits: target)
            return nil
        } catch {
            return error
        }
    }

    /// 흔들기(0.5초 + 0.5초)가 끝날 때까지
    func finishWiggle() { system.advance(.milliseconds(1100)) }
}

@MainActor
@Suite("D 엔진 probe")
struct DirectProbeTests {
    @Test("다 갖춰지면 available이고 기종 지원 수준을 남긴다")
    func available() async {
        let h = DirectHarness()
        #expect(await h.engine.probe() == .available)
        #expect(h.engine.modelSupport == .supported)
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.slider.sets.isEmpty)
    }

    /// 질문지 "Q1 목록"(Apple https://support.apple.com/108052, 2026-12-03)의 실험적 29개. 표 그대로 따로 적었다(코드의 집합과 견주려고).
    nonisolated fileprivate static let experimentalModels = [
        "MacBookPro18,2", "MacBookPro18,3", "MacBookPro18,4",
        "Mac14,5", "Mac14,9", "Mac14,6", "Mac14,10",
        "Mac15,3", "Mac15,6", "Mac15,8", "Mac15,10", "Mac15,7", "Mac15,9", "Mac15,11",
        "Mac16,1", "Mac16,6", "Mac16,8", "Mac16,5", "Mac16,7",
        "Mac17,2", "Mac17,7", "Mac17,9", "Mac17,6", "Mac17,8", "Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12",
        "Mac18,1",
    ]

    @Test("기종 허용 목록 (D8): 이 Mac만 supported")
    func supportedModel() {
        #expect(ModelSupport.of(model: "MacBookPro18,1") == .supported)
    }

    @Test("기종 허용 목록: 표의 29개는 모두 experimental", arguments: DirectProbeTests.experimentalModels)
    func experimentalModel(model: String) {
        #expect(ModelSupport.of(model: model) == .experimental)
    }

    @Test("기종 허용 목록: 표는 29개이고 코드의 집합과 같다")
    func experimentalSet() {
        #expect(Self.experimentalModels.count == 29)
        #expect(Set(Self.experimentalModels).count == 29)
        #expect(Set(Self.experimentalModels) == ModelSupport.experimentalModels)
    }

    @Test("기종 허용 목록 밖은 nil: 13\" M2(Mac14,7), Air, 없는 번호, 빈 글자, 글자가 조금 다름", arguments: [
        "Mac14,7", "MacBookAir10,1", "Mac18,2", "MacBookPro17,1", "",
        "Mac18,1 ", " Mac18,1", "mac18,1", "macbookpro18,1", "MacBookPro18,10", "Mac17,1", "MacBookPro18,", "Mac18",
    ])
    func unsupportedModel(model: String) {
        #expect(ModelSupport.of(model: model) == nil)
    }

    @Test("Mac18,1(M6 14\")과 MacBookPro18,1(이 Mac)은 다른 글자다")
    func similarIdentifiers() {
        #expect(ModelSupport.of(model: "Mac18,1") == .experimental)
        #expect(ModelSupport.of(model: "MacBookPro18,1") == .supported)
    }

    @Test("probe: 목록 안의 다른 기종은 experimental로 available이다")
    func probeExperimental() async {
        let h = DirectHarness()
        h.system.model = "Mac17,6"
        #expect(await h.engine.probe() == .available)
        #expect(h.engine.modelSupport == .experimental)
    }

    @Test("사용 불가 이유")
    func reasons() async {
        func probe(_ change: (DirectHarness) -> Void, nativeMax: Double = 500) async -> EngineAvailability {
            let h = DirectHarness(nativeMax: nativeMax)
            change(h)
            return await h.engine.probe()
        }
        #expect(await probe({ $0.system.model = "Mac14,7" }) == .unavailable(.unsupportedModel("Mac14,7")))
        #expect(await probe({ $0.system.model = "MacBookAir10,1" }) == .unavailable(.unsupportedModel("MacBookAir10,1")))
        #expect(await probe({ $0.system.model = "" }) == .unavailable(.unsupportedModel("")))
        #expect(await probe({ $0.system.model = nil }) == .unavailable(.unsupportedModel("알 수 없음")))
        #expect(await probe({ $0.system.display = nil }) == .unavailable(.noBuiltInDisplay))
        #expect(await probe({ $0.system.framebufferError = .serviceNotFound }) == .unavailable(.registryKeyMissing("AppleCLCD2")))
        #expect(await probe({ $0.system.sliderError = .symbolMissing("DisplayServicesSetBrightness") })
            == .unavailable(.missingSymbol("DisplayServicesSetBrightness")))
        #expect(await probe({ $0.system.sliderError = .frameworkUnavailable("x") }) == .unavailable(.missingSymbol("DisplayServices")))
        #expect(await probe({ $0.slider.canChangeValue = false }) == .unavailable(.brightnessNotChangeable))
        #expect(await probe({ $0.system.cbd.result = .failure(.toolFailed("x")) }) == .unavailable(.capUnreadable))
        #expect(await probe({ $0.system.cbd.result = .success(CoreBrightnessStatus()) }) == .unavailable(.capUnreadable))
        for bad in [0, -1, 1000, 1200, .nan, .infinity] {
            #expect(await probe({ _ in }, nativeMax: bad) == .unavailable(.invalidNativeMaxNits))
        }
    }
}

@MainActor
@Suite("D 엔진 apply 거부")
struct DirectApplyRejectionTests {
    @Test("범위 밖이면 targetOutOfRange로 거부하고 아무것도 쓰지 않는다 (D1)", arguments: [499.9, 1000.1, .nan, .infinity, -1])
    func outOfRange(target: Double) async {
        let h = DirectHarness()
        _ = await h.engine.probe()
        #expect(h.applyError(target).map { if case .targetOutOfRange = $0 { true } else { false } } == true)
        #expect(h.framebuffer.writes.isEmpty)
        #expect(!h.system.source.isRunning)
    }

    @Test("하한은 설정의 N100이다")
    func lowerBoundIsNativeMax() async {
        let h = DirectHarness(nativeMax: 450)
        _ = await h.engine.probe()
        #expect(h.applyError(460) == nil)
        #expect(h.applyError(449) == .targetOutOfRange(449))
    }

    @Test("probe 전에는 notProbed")
    func notProbed() {
        let h = DirectHarness()
        #expect(h.applyError(800) == .unavailable(.notProbed))
    }

    @Test("N100이면 끔이고 쓰지 않는다")
    func nativeMaxIsOff() async {
        let h = DirectHarness()
        _ = await h.engine.probe()
        #expect(h.applyError(500) == nil)
        #expect(!h.system.source.isRunning)
        #expect(h.framebuffer.writes.isEmpty)
    }

    @Test("슬라이더가 맨 위가 아니면 sliderNotAtTop")
    func sliderNotAtTop() async {
        let h = DirectHarness()
        _ = await h.engine.probe()
        h.slider.value = 0.9
        #expect(h.applyError(800) == .unavailable(.sliderNotAtTop))
    }

    @Test("자동 밝기가 켜져 있고 따름이 아니면 autoBrightnessOn (D6 ①)")
    func autoBrightness() async {
        let h = DirectHarness()
        h.system.cbd.result = .success(CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, autoBrightnessEnabled: true))
        _ = await h.engine.probe()
        #expect(h.applyError(800) == .unavailable(.autoBrightnessOn))

        let follows = DirectHarness(follows: true)
        follows.system.cbd.result = h.system.cbd.result
        _ = await follows.engine.probe()
        #expect(follows.applyError(800) == nil)
    }
}

@MainActor
@Suite("D 엔진 쓰기")
struct DirectWriteTests {
    @Test("1000nit: cap을 먼저 1200으로 쓰고 레벨을 32단계로 1200까지 올린다 (Q1, Q2)")
    func fullBoost() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        let writes = h.framebuffer.writes
        #expect(writes.first?.key == .cap)
        #expect(writes.first?.nits == 1200)
        let levels = writes.filter { $0.key == .level }.map(\.nits)
        #expect(levels.count == DirectEngine.rampSteps)
        #expect(levels.last == 1200)
        #expect(levels == levels.sorted())
        #expect(writes.allSatisfy { $0.nits <= DirectEngine.levelLimitNits })
        #expect(h.framebuffer.level == 1200)
        #expect(h.events.isEmpty)
    }

    @Test("레벨 = 목표 × headroom, 절대 상한 1200을 넘지 않는다")
    func levelFormula() async throws {
        let h = DirectHarness()
        try await h.boost(750)
        #expect(h.framebuffer.level == 900)

        let high = DirectHarness()
        high.headroom = 1.5
        high.cbdHeadroom = 1.5
        try await high.boost(1000)
        #expect(high.framebuffer.level == 1200)
        #expect(high.framebuffer.writes.allSatisfy { $0.nits <= 1200 })
    }

    @Test("DisplayBrightnessCap이 레벨보다 낮으면 cap으로 낮춰 쓰고 알린다 (D3 ①)")
    func osCapLimited() async throws {
        let h = DirectHarness()
        h.brightnessCap = 1000
        try await h.boost(1000)
        #expect(h.framebuffer.cap == 1000)
        #expect(h.framebuffer.level == 1000)
        #expect(h.events == [.osCapLimited(capNits: 1000)])
    }

    @Test("부스트 중 DisplayBrightnessCap이 내려가면 레벨을 먼저 내리고 cap을 낮춘다 (P2)")
    func capLoweredWhileBoosting() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.brightnessCap = 900
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 900)
        #expect(h.framebuffer.cap == 900)
        #expect(h.framebuffer.writes.last?.key == .cap)
        #expect(h.events == [.osCapLimited(capNits: 900)])
    }

    @Test("목표가 바뀌면 레벨만 램프로 움직인다")
    func changeTarget() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        let before = h.framebuffer.writes.count
        try h.engine.apply(targetNits: 750)
        h.system.advance(.milliseconds(300))
        let after = h.framebuffer.writes.dropFirst(before)
        #expect(after.allSatisfy { $0.key == .level })
        #expect(h.framebuffer.level == 900)
    }

    @Test("headroom이 1%를 넘게 다르면 쓰지 않고, 3번 연속이면 끈다 (D2 ①)")
    func headroomMismatch() async throws {
        let h = DirectHarness()
        h.cbdHeadroom = 1.3
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        h.push()
        h.system.advance(.milliseconds(250))  // 실제 스냅숏은 250ms 간격이라 `takenAt`이 서로 다르다(스냅숏마다 한 번만 센다, #95)
        h.push()
        #expect(h.framebuffer.writes.isEmpty)
        h.system.advance(.milliseconds(250))
        h.push()
        #expect(h.events == [.turnedOff(.headroomMismatch)])
        #expect(!h.system.source.isRunning)
    }

    @Test("설정의 기본값은 일치 확인을 켠다(앱 동작)")
    func headroomCheckDefaultsOn() {
        #expect(DirectEngineConfiguration(nativeMaxNits: 500).checksHeadroomAgreement)
    }

    @Test("확인을 끄면(시험용) NSScreen 1.0·CoreBrightness 1.2여도 꺼지지 않고 레벨 = 목표 × 1.0을 쓴다 (#102)")
    func headroomCheckOff() async throws {
        let h = DirectHarness(checksHeadroom: false)
        h.headroom = 1.0
        h.cbdHeadroom = 1.2
        try await h.boost(1000)
        #expect(h.framebuffer.level == 1000)
        #expect(h.events.isEmpty)
        for _ in 0..<8 {  // 서로 다른 스냅숏 5번 넘게
            h.system.advance(.milliseconds(250))
            h.push()
        }
        #expect(h.events.isEmpty)
        #expect(h.system.source.isRunning)
        #expect(h.framebuffer.level == 1000)
    }

    @Test("확인을 꺼도 레벨 절대 상한 1200은 그대로다: NSScreen 3.2 × 목표 1000 → 1200")
    func headroomCheckOffKeepsLevelLimit() async throws {
        let h = DirectHarness(checksHeadroom: false)
        h.headroom = 3.2
        h.cbdHeadroom = 1.2
        try await h.boost(1000)
        #expect(h.framebuffer.level == 1200)
        #expect(h.framebuffer.writes.allSatisfy { $0.nits <= DirectEngine.levelLimitNits })
        #expect(h.events.isEmpty)
    }

    // D2 새 규칙: min(Headroom, AvailableHeadroom) (#104 E6, d2-p3500 측정)
    @Test("P3-500 값(NSScreen 1.0, Headroom 1.2, Available 1.0)에서 꺼지지 않고 레벨 = 목표 × 1.0을 쓴다. HDR 값(Headroom 5)에서도 (D2 새 규칙)")
    func p3500ValuesAgree() async throws {
        let h = DirectHarness()
        h.headroom = 1.0
        h.cbdHeadroom = 1.2
        h.cbdAvailableHeadroom = 1.0
        try await h.boost(1000)
        #expect(h.framebuffer.level == 1000)
        #expect(h.framebuffer.cap == 1200)
        for _ in 0..<8 {  // 서로 다른 스냅숏 5번 넘게
            h.system.advance(.milliseconds(250))
            h.push()
        }
        #expect(h.events.isEmpty)

        // HDR이 보이는 동안 Headroom만 5까지 오른다. 새 목표를 쓰려면 비교가 필요하므로 목표를 바꿔 본다.
        h.cbdHeadroom = 5.0
        try h.engine.apply(targetNits: 800)
        for _ in 0..<8 {
            h.system.advance(.milliseconds(250))
            h.push()
        }
        #expect(h.events.isEmpty)
        #expect(h.framebuffer.level == 800)
        #expect(h.system.source.isRunning)
    }

    @Test("XDR 값(NSScreen 1.2, Headroom 1.2, Available 7.09)은 지금처럼 맞는다")
    func xdrValuesAgree() async throws {
        let h = DirectHarness()
        h.cbdAvailableHeadroom = 7.09
        try await h.boost(1000)
        #expect(h.framebuffer.level == 1200)
        for _ in 0..<8 {
            h.system.advance(.milliseconds(250))
            h.push()
        }
        #expect(h.events.isEmpty)
    }

    @Test("XDR에서도 어긋나면 지금처럼 쓰지 않고 3번 연속이면 끈다: NSScreen 1.3, Headroom 1.2, Available 7.09")
    func xdrValuesStillMismatch() async throws {
        let h = DirectHarness()
        h.headroom = 1.3
        h.cbdAvailableHeadroom = 7.09
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        for _ in 0..<3 {
            h.push()
            h.system.advance(.milliseconds(250))
        }
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.events == [.turnedOff(.headroomMismatch)])
    }

    @Test("Available이 없으면 지금 규칙(Headroom만): P3-500 값에서 3번 뒤 headroomMismatch")
    func availableMissingKeepsOldRule() async throws {
        let h = DirectHarness()
        h.headroom = 1.0
        h.cbdHeadroom = 1.2
        h.cbdAvailableHeadroom = nil
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        for _ in 0..<3 {
            h.push()
            h.system.advance(.milliseconds(250))
        }
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.events == [.turnedOff(.headroomMismatch)])
    }

    @Test("CoreBrightness headroom이 없으면 NSScreen 값만 쓴다")
    func noCoreBrightnessHeadroom() async throws {
        let h = DirectHarness()
        h.cbdHeadroom = nil
        try await h.boost(1000)
        #expect(h.framebuffer.level == 1200)
    }

    @Test("쓸 수 있는 DisplayBrightnessCap이 없으면 기다린다")
    func waitsForCap() async throws {
        let h = DirectHarness()
        h.brightnessCap = nil
        _ = await h.engine.probe()
        h.system.advance(.seconds(4))  // probe 값이 오래됨
        try h.engine.apply(targetNits: 1000)
        h.push()
        #expect(h.framebuffer.writes.isEmpty)
        h.brightnessCap = 1600
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 1200)
    }

    @Test("다시 읽은 값이 다르면 끄고 되돌린다 (Q2)")
    func readbackMismatch() async throws {
        let h = DirectHarness()
        h.framebuffer.applyWrites = false
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        h.push()
        #expect(h.events == [.turnedOff(.readbackMismatch(key: "BLNitsCap", wrote: 1200, read: 600))])
        #expect(h.slider.sets.count == 1)  // 흔들기 시작
    }

    @Test("쓰기 호출이 실패하면 끈다")
    func writeFailed() async throws {
        let h = DirectHarness()
        h.framebuffer.rejectStatus = -1
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        h.push()
        guard case .turnedOff(.writeFailed)? = h.events.first else {
            Issue.record("writeFailed가 아니다: \(h.events)")
            return
        }
    }
}

@MainActor
@Suite("D 엔진 지켜보기")
struct DirectWatchTests {
    /// macOS가 덮어쓴 것처럼 바꾼다
    func overwrite(_ h: DirectHarness) {
        h.framebuffer.level = 600
        h.framebuffer.cap = 600
    }

    @Test("덮어쓰이면 0.5초 디바운스 뒤 cap부터 다시 적용한다 (D5 ①)")
    func reapply() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        overwrite(h)
        h.push()
        #expect(h.events == [.overwritten(level: 600, cap: 600)])
        h.system.advance(.milliseconds(250))
        h.push()
        #expect(h.framebuffer.level == 600)
        h.system.advance(.milliseconds(250))
        let before = h.framebuffer.writes.count
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.events.last == .reapplied(countInWindow: 1))
        #expect(h.framebuffer.writes.dropFirst(before).first?.key == .cap)
        #expect(h.framebuffer.level == 1200)
    }

    @Test("디바운스 중 값이 또 바뀌면 다시 기다린다")
    func debounceRestarts() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        overwrite(h)
        h.push()
        h.system.advance(.milliseconds(400))
        h.framebuffer.level = 610
        h.push()
        h.system.advance(.milliseconds(400))
        h.push()
        #expect(!h.events.contains { if case .reapplied = $0 { true } else { false } })
        h.system.advance(.milliseconds(100))
        h.push()
        #expect(h.events.last == .reapplied(countInWindow: 1))
    }

    @Test("1분 안에 3번 다시 적용한 뒤 또 덮어쓰이면 끈다")
    func reapplyLimit() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        for _ in 0..<4 {
            overwrite(h)
            h.push()
            h.system.advance(.milliseconds(500))
            h.push()
            h.system.advance(.milliseconds(300))
        }
        #expect(h.events.last == .turnedOff(.reapplyLimit))
        #expect(h.events.filter { if case .reapplied = $0 { true } else { false } }.count == 3)
    }

    @Test("1분이 지난 다시 적용은 세지 않는다")
    func reapplyWindow() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        for _ in 0..<5 {
            overwrite(h)
            h.push()
            h.system.advance(.milliseconds(500))
            h.push()
            h.system.advance(.seconds(25))
        }
        #expect(!h.events.contains(.turnedOff(.reapplyLimit)))
    }

    @Test("슬라이더가 맨 위 아래로 내려가면 다시 적용하지 않고 끈다 (D5)")
    func sliderBelowTop() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.slider.value = 0.8
        h.push()
        #expect(h.events == [.turnedOff(.sliderBelowTop)])
        #expect(!h.system.source.isRunning)
    }

    @Test("자동 밝기: 따름이 아니면 켜지는 순간 끄고, 따름이면 한 번 알리고 계속한다 (D6)")
    func autoBrightness() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.autoBrightness = true
        h.push()
        #expect(h.events == [.turnedOff(.autoBrightnessOn)])

        let follows = DirectHarness(follows: true)
        try await follows.boost(1000)
        follows.autoBrightness = true
        follows.push()
        follows.push()
        #expect(follows.events == [.autoBrightnessActive])
        #expect(follows.system.source.isRunning)
    }

    @Test("HDR이 보이면 물러나고, 3초 동안 안 보이면 다시 올린다 (Q7)")
    func hdr() async throws {
        let h = DirectHarness()
        // 흔든 뒤 macOS가 자기 값을 다시 쓰는 것을 흉내
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        try await h.boost(1000)
        h.hdrVisible = true
        h.push()
        // 부스트 중 HDR 표시 사건(F7)이 물러남 사건 앞에 나온다
        #expect(h.events == [.hdrVisibilityChanged(visible: true), .backedOffForHDR])
        h.finishWiggle()
        #expect(h.framebuffer.level == 600)

        h.hdrVisible = false
        h.headroom = 1.2
        h.push()
        h.system.advance(.seconds(2))
        h.push()
        #expect(h.framebuffer.level == 600)
        h.system.advance(.seconds(1))
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.events == [.hdrVisibilityChanged(visible: true), .backedOffForHDR, .hdrVisibilityChanged(visible: false), .resumedAfterHDR])
        #expect(h.framebuffer.level == 1200)
    }
}

@MainActor
@Suite("D 엔진 reset (P5)")
struct DirectResetTests {
    @Test("쓴 적이 없으면 흔들지 않는다. 여러 번 불러도 안전하다")
    func untouched() async {
        let h = DirectHarness()
        h.engine.reset()
        _ = await h.engine.probe()
        h.engine.reset()
        h.engine.reset()
        #expect(h.slider.sets.isEmpty)
        #expect(h.system.pendingWork == 0)
    }

    @Test("reset의 흔들기는 set(바로 쓰기)만 부르고 setSmoothly는 부르지 않는다 (#91)")
    func wiggleUsesSetNotSmooth() async throws {
        let h = DirectHarness()
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        try await h.boost(1000)
        h.engine.reset()
        h.finishWiggle()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta, 1])
        #expect(h.slider.smoothSets.isEmpty)  // 흔들기는 바로 쓰기다 (Q2)
    }

    @Test("쓴 뒤에는 슬라이더를 흔들고 관계식으로 확인한다 (D4 ①)")
    func wiggleVerified() async throws {
        let h = DirectHarness()
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        try await h.boost(1000)
        h.engine.reset()
        #expect(!h.system.source.isRunning)
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta])
        h.finishWiggle()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta, 1])
        #expect(h.events.isEmpty)
        // 다시 reset해도 흔들지 않는다
        h.engine.reset()
        #expect(h.slider.sets.count == 2)
    }

    @Test("restoreSystemValues: probe 전에는 아무것도 하지 않고, probe 뒤에는 쓴 적이 없어도 흔들고, 흔드는 중에는 한 번만 흔든다 (R6 C1 Q13)")
    func restoreSystemValues() async {
        let h = DirectHarness()
        h.engine.restoreSystemValues()
        #expect(h.slider.sets.isEmpty)
        #expect(h.system.pendingWork == 0)

        _ = await h.engine.probe()
        h.engine.restoreSystemValues()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta])
        #expect(h.system.pendingWork == 1)

        h.engine.restoreSystemValues()  // 흔드는 중이다
        #expect(h.slider.sets.count == 1)
        #expect(h.system.pendingWork == 1)

        h.finishWiggle()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta, 1])
    }

    @Test("흔드는 중 사용자가 슬라이더를 움직이면 되돌리지 않고 끝낸다 (R6 C1 A2)")
    func userMovesDuringWiggle() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.engine.reset()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta])  // 첫 흔들기
        h.slider.value = 0.3  // 사용자가 끌어 내렸다
        h.finishWiggle()
        #expect(h.slider.value == 0.3)
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta])  // 엔진이 쓴 것은 첫 흔들기 하나뿐
        #expect(h.events.isEmpty)  // resetUnverified 없음
        #expect(h.system.pendingWork == 0)
    }

    @Test("되돌린 뒤 사용자가 슬라이더를 움직이면 관계식을 보지 않고 두 번째 흔들기도 하지 않는다 (R6 C1 A2)")
    func userMovesAfterReturn() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.framebuffer.cap = 1300  // 관계식이 틀려서, 사용자가 움직이지 않았다면 두 번째 흔들기가 일어난다
        h.engine.reset()
        h.system.advance(DirectEngine.wiggleStep)  // 되돌리기까지
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta, 1])
        h.slider.value = 0.3
        h.system.advance(DirectEngine.wiggleStep)  // 확인 차례
        #expect(h.slider.sets.count == 2)  // 두 번째 흔들기 없음
        #expect(h.slider.value == 0.3)
        #expect(h.events.isEmpty)
        #expect(h.system.pendingWork == 0)
    }

    @Test("restoreSystemValues의 흔들기에도 같은 규칙이 적용된다 (R6 C1 A2)")
    func restoreUserMoves() async {
        let h = DirectHarness()
        _ = await h.engine.probe()
        h.engine.restoreSystemValues()
        h.slider.value = 0.3
        h.finishWiggle()
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta])
        #expect(h.slider.value == 0.3)
        #expect(h.events.isEmpty)
        #expect(h.system.pendingWork == 0)
    }

    @Test("슬라이더를 읽지 못하면 원래 동작대로 되돌린다")
    func unreadableSliderStillReturns() async throws {
        let h = DirectHarness()
        try await h.boost(1000)
        h.engine.reset()
        h.slider.getFails = true
        h.system.advance(DirectEngine.wiggleStep)
        #expect(h.slider.sets == [1 - DirectEngine.sliderDelta, 1])
    }

    @Test("관계식이 틀리면 한 번 더 흔들고, 그래도 틀리면 알린다")
    func wiggleUnverified() async throws {
        let h = DirectHarness()
        try await h.boost(1000)  // 가짜 macOS가 값을 되돌리지 않는다: 레벨 1200, cap 1200은 관계식에는 맞다
        h.framebuffer.cap = 1300
        h.engine.reset()
        h.finishWiggle()
        h.finishWiggle()
        #expect(h.slider.sets.count == 4)
        #expect(h.events == [.resetUnverified(level: 1200, cap: 1300)])
    }

    @Test("램프 도중 reset하면 남은 단계를 쓰지 않는다")
    func resetDuringRamp() async throws {
        let h = DirectHarness()
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        h.push()
        let written = h.framebuffer.writes.count
        h.engine.reset()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count == written)
    }

    @Test("흔드는 동안 들어온 apply는 흔들기가 끝난 뒤 쓴다")
    func applyDuringWiggle() async throws {
        let h = DirectHarness()
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        try await h.boost(1000)
        h.engine.reset()
        try h.engine.apply(targetNits: 1000)
        h.push()
        let during = h.framebuffer.writes.count
        h.finishWiggle()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count > during)
        #expect(h.framebuffer.level == 1200)
    }
}

@Suite("HDR 대응 정책 BackOffWhileHDR")
struct HDRPolicyTests {
    @Test("보이면 바로 물러나고, 3초 동안 계속 안 보여야 다시 올린다")
    func backOffAndResume() {
        var policy = BackOffWhileHDR()
        let t0 = ContinuousClock.now
        #expect(policy.update(hdrVisible: false, at: t0) == .stay)
        #expect(policy.update(hdrVisible: true, at: t0) == .backOff)
        #expect(policy.update(hdrVisible: true, at: t0 + .seconds(1)) == .stay)
        #expect(policy.update(hdrVisible: false, at: t0 + .seconds(2)) == .stay)
        #expect(policy.update(hdrVisible: true, at: t0 + .seconds(4)) == .stay)  // 다시 보임: 시계 처음부터
        #expect(policy.update(hdrVisible: false, at: t0 + .seconds(5)) == .stay)
        #expect(policy.update(hdrVisible: false, at: t0 + .milliseconds(7999)) == .stay)
        #expect(policy.update(hdrVisible: false, at: t0 + .seconds(8)) == .resume)
        #expect(policy.update(hdrVisible: false, at: t0 + .seconds(9)) == .stay)
    }

    @Test("디바운스는 init 인자로 바꾼다")
    func customDelay() {
        var policy = BackOffWhileHDR(resumeDelay: .zero)
        let t0 = ContinuousClock.now
        _ = policy.update(hdrVisible: true, at: t0)
        #expect(policy.update(hdrVisible: false, at: t0) == .stay)
        #expect(policy.update(hdrVisible: false, at: t0) == .resume)
    }
}
