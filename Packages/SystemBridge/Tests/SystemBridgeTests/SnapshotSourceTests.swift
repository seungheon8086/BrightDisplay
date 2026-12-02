import Testing
@testable import SystemBridge

@MainActor
@Suite("주기 읽기 스냅숏")
struct SnapshotSourceTests {
    let framebuffer = FakeFramebuffer(level: 600, cap: 600)
    let slider = FakeSlider()
    let screen = FakeScreen()
    let coreBrightness = FakeCoreBrightness()
    let clock = ManualClock()

    func makeSource(framebuffer: Bool = true) -> PeriodicSnapshotSource {
        PeriodicSnapshotSource(
            framebuffer: framebuffer ? self.framebuffer : nil, slider: slider, screen: screen,
            coreBrightness: coreBrightness, now: { [clock] in clock.now }
        )
    }

    let status = CoreBrightnessStatus(displayBrightnessCap: 1000, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: true)

    @Test("시작하자마자 첫 스냅숏을 넘기고, 0.25초 값을 채운다")
    func firstTick() {
        let source = makeSource()
        var got: [DisplaySnapshot] = []
        source.start(mode: .boosting) { got.append($0) }
        #expect(got.count == 1)
        #expect(got[0].level == 600)
        #expect(got[0].nitsCap == 600)
        #expect(got[0].screenHeadroom == 1.2)
        #expect(got[0].sliderPosition == 1)
        #expect(got[0].hdrVisible == false)
        // CoreBrightness는 아직 안 끝났다
        #expect(got[0].brightnessCap == nil)
        #expect(coreBrightness.readCount == 1)
        source.stop()
    }

    @Test("CoreBrightness는 4틱마다 읽고, 사이 틱에는 마지막 값과 읽은 시각을 넘긴다")
    func slowEveryFourTicks() {
        let source = makeSource()
        var got: [DisplaySnapshot] = []
        source.start(mode: .boosting) { got.append($0) }
        let readAt = clock.now
        coreBrightness.finish(.success(status))
        for _ in 0..<3 {
            clock.advance(.milliseconds(250))
            source.tick()
        }
        #expect(coreBrightness.readCount == 1)
        #expect(got[1].brightnessCap == Timed(1000, readAt: readAt))
        #expect(got[3].brightnessCap == Timed(1000, readAt: readAt))
        #expect(got[3].cbdRequestedHeadroom == Timed(1.2, readAt: readAt))
        #expect(got[3].autoBrightness == Timed(true, readAt: readAt))
        clock.advance(.milliseconds(250))
        source.tick() // 5번째 틱 = 4틱 뒤
        #expect(coreBrightness.readCount == 2)
        source.stop()
    }

    @Test("cbdEffectiveHeadroom은 부스트 중에만, cbdHeadroom과 같은 읽은 시각으로 채운다 (#104)")
    func effectiveHeadroomSnapshot() {
        let p3500 = CoreBrightnessStatus(
            displayBrightnessCap: 1000, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: true, availableHeadroom: 1.0)
        let source = makeSource()
        var got: [DisplaySnapshot] = []
        source.start(mode: .boosting) { got.append($0) }
        #expect(got[0].cbdEffectiveHeadroom == nil)   // 첫 틱에는 CoreBrightness 값이 아직 없다
        let readAt = clock.now
        coreBrightness.finish(.success(p3500))
        source.tick()
        #expect(got[1].cbdHeadroom == Timed(1.2, readAt: readAt))
        #expect(got[1].cbdEffectiveHeadroom == Timed(1.0, readAt: readAt))
        #expect(got[1].cbdEffectiveHeadroom?.readAt == got[1].cbdHeadroom?.readAt)
        source.stop()

        // hdrOnly에서는 채우지 않는다.
        let idle = makeSource()
        idle.start(mode: .hdrOnly) { got.append($0) }
        coreBrightness.finish(.success(p3500))
        idle.tick()
        #expect(got.last?.cbdEffectiveHeadroom == nil)
        idle.stop()
    }

    @Test("앞 CoreBrightness 읽기가 안 끝났으면 다음 차례는 건너뛴다")
    func skipWhileInFlight() {
        let source = makeSource()
        source.start(mode: .boosting) { _ in }
        for _ in 0..<8 { source.tick() }
        #expect(coreBrightness.readCount == 1)
        source.stop()
    }

    @Test("CoreBrightness 읽기가 실패하면 1초 값은 nil이다(이전 값을 쓰지 않는다)")
    func slowFailureClears() {
        let source = makeSource()
        var got: [DisplaySnapshot] = []
        source.start(mode: .boosting) { got.append($0) }
        coreBrightness.finish(.success(status))
        for _ in 0..<4 { source.tick() } // 마지막 틱에서 두 번째 읽기 시작
        coreBrightness.finish(.failure(.toolFailed("가짜")))
        source.tick()
        #expect(got[3].brightnessCap != nil)
        #expect(got.last?.brightnessCap == nil)
        #expect(got.last?.cbdRequestedHeadroom == nil)
        source.stop()
    }

    @Test("0.25초 값은 못 읽은 것만 nil이다")
    func fastFailureIsPerField() {
        framebuffer.cap = nil
        slider.position = nil
        let source = makeSource()
        var got: DisplaySnapshot?
        source.start(mode: .boosting) { got = $0 }
        #expect(got?.level == 600)
        #expect(got?.nitsCap == nil)
        #expect(got?.sliderPosition == nil)
        #expect(got?.screenHeadroom == 1.2)
        source.stop()

        let noFramebuffer = makeSource(framebuffer: false)
        noFramebuffer.start(mode: .boosting) { got = $0 }
        #expect(got?.level == nil)
        noFramebuffer.stop()
    }

    @Test("hdrOnly 모드는 HDR 판단 값만 읽는다")
    func hdrOnly() {
        let source = makeSource()
        var got: [DisplaySnapshot] = []
        source.start(mode: .hdrOnly) { got.append($0) }
        coreBrightness.finish(.success(status))
        source.tick()
        let last = got.last!
        #expect(last.screenHeadroom == 1.2)
        #expect(last.cbdRequestedHeadroom?.value == 1.2)
        #expect(last.hdrVisible == false)
        #expect(last.level == nil)
        #expect(last.nitsCap == nil)
        #expect(last.sliderPosition == nil)
        #expect(last.brightnessCap == nil)
        #expect(last.cbdHeadroom == nil)
        #expect(last.autoBrightness == nil)
        source.stop()
    }

    @Test("stop 뒤에는 넘기지 않고, 늦게 온 CoreBrightness 결과는 버린다")
    func stopIgnoresLate() {
        let source = makeSource()
        var count = 0
        source.start(mode: .boosting) { _ in count += 1 }
        source.stop()
        source.tick()
        #expect(count == 1)
        coreBrightness.finish(.success(status))

        var got: [DisplaySnapshot] = []
        source.start(mode: .boosting) { got.append($0) }
        // 새 회차의 첫 읽기가 시작됐고, 이전 회차 결과는 들어오지 않았다
        #expect(coreBrightness.readCount == 2)
        #expect(got[0].brightnessCap == nil)
        source.stop()
        source.stop() // 두 번 불러도 된다
    }
}
