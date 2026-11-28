import Testing
@testable import probe

@Suite("ramp-suite 스크립트 펼치기")
struct RampScriptTests {
    private func shape(_ events: [RampScriptEvent]) -> [String] {
        events.map { "\(Int($0.offsetMs)) \($0.key.rawValue) \($0.state.rawValue)\($0.isRepeat ? " repeat" : "") \($0.label)" }
    }

    @Test("한 번 누름: 눌림(반복 0) 80ms 뒤 뗌")
    func single() {
        #expect(shape(RampScript.expand([.single(.up)])) == ["0 up down single", "80 up up single"])
    }

    @Test("warmup은 한 번 누름과 같고 이름만 다르다")
    func warmup() {
        #expect(shape(RampScript.expand([.warmup(.down)])) == ["0 down down warmup", "80 down up warmup"])
    }

    @Test("누르고 있기(반복 6): 눌림, 500ms 뒤 첫 반복, 33ms마다 반복 6번, 마지막 반복 35ms 뒤 뗌")
    func hold() {
        let events = RampScript.expand([.hold(.up, repeats: 6)])
        #expect(shape(events) == [
            "0 up down hold",
            "500 up down repeat hold", "533 up down repeat hold", "566 up down repeat hold",
            "599 up down repeat hold", "632 up down repeat hold", "665 up down repeat hold",
            "700 up up hold",
        ])
        #expect(events.filter(\.isRepeat).count == 6)
        // 눌림에는 반복 비트가 없다.
        #expect(events.first?.isRepeat == false)
    }

    @Test("반복 수가 0이면 한 번 누름 모양이다")
    func holdWithoutRepeats() {
        #expect(shape(RampScript.expand([.hold(.down, repeats: 0)])) == ["0 down down hold", "80 down up hold"])
    }

    @Test("동작 사이 쉼은 앞 동작의 뗌부터 다음 눌림까지(기본 2초)")
    func pause() {
        let events = RampScript.expand([.single(.up), .hold(.down, repeats: 1), .single(.up)])
        // single: 0, 80 → 쉼 2000 → hold 눌림 2080, 첫 반복 2580, 뗌 2615 → 쉼 → 4615, 4695
        #expect(events.map(\.offsetMs) == [0, 80, 2080, 2580, 2615, 4615, 4695])
        #expect(RampScript.durationMs(events) == 4695)
        #expect(RampScript.expand([.single(.up), .single(.up)], pauseMs: 100).map(\.offsetMs) == [0, 80, 180, 260])
    }

    @Test("사건 목록은 시각순이다")
    func sorted() {
        for recording in RampSuitePlan.recordings {
            let offsets = recording.script.map(\.offsetMs)
            #expect(offsets == offsets.sorted())
        }
    }

    @Test("눌림과 뗌이 짝이 맞는다 (눌린 채 끝나는 키가 없다)")
    func balanced() {
        for recording in RampSuitePlan.recordings {
            let presses = recording.script.filter { $0.state == .down && !$0.isRepeat }.count
            let releases = recording.script.filter { $0.state == .up }.count
            #expect(presses == releases)
        }
    }

    @Test("자리 맞추기: 내림 20번 뒤 올림 N번, 120ms 간격, 이름 normalize")
    func placement() {
        let events = RampScript.placement(slot: 4, boosted: false)
        let downs = events.filter { $0.key == .down && $0.state == .down }
        let ups = events.filter { $0.key == .up && $0.state == .down }
        #expect(downs.count == 20)
        #expect(ups.count == 4)
        #expect(events.allSatisfy { $0.label == "normalize" && !$0.isRepeat })
        #expect(downs.map(\.offsetMs).first == 0)
        #expect(downs.map(\.offsetMs).last == 2280.0) // 19 × 120
        #expect(ups.first?.offsetMs == 2400.0) // 20 × 120
        #expect(zip(ups, ups.dropFirst()).allSatisfy { $1.offsetMs - $0.offsetMs == 120 })
        // 눌림마다 뗌이 80ms 뒤에 있다.
        #expect(events.filter { $0.state == .up }.count == 24)
    }

    @Test("부스트 중이면 내림을 20번 더 누른다 (슬라이더 1.0이면 40번)")
    func placementBoosted() {
        let events = RampScript.placement(slot: 16, boosted: true)
        #expect(events.filter { $0.key == .down && $0.state == .down }.count == 40)
        #expect(events.filter { $0.key == .up && $0.state == .down }.count == 16)
    }

    @Test("0칸이면 올림은 누르지 않는다")
    func placementZero() {
        #expect(RampScript.placement(slot: 0, boosted: false).allSatisfy { $0.key == .down })
    }
}

@Suite("ramp-suite 칸 계산과 여섯 기록")
struct RampGridTests {
    private func plan(_ number: Int) -> RampSuiteRecording { RampSuitePlan.recordings[number - 1] }

    private func slots(_ recording: RampSuiteRecording) -> [Int] {
        RampGrid.slotsAfterEachAction(start: recording.startSlot, actions: recording.actions)
    }

    @Test("동작 하나의 칸 수: 한 번 누름 1, 누르고 있기(반복 6)는 7")
    func steps() {
        #expect(RampGrid.stepCount(.single(.up)) == 1)
        #expect(RampGrid.stepCount(.warmup(.down)) == 1)
        #expect(RampGrid.stepCount(.hold(.up, repeats: 6)) == 7)
        #expect(RampGrid.delta(.hold(.down, repeats: 6)) == -7)
    }

    @Test("여섯 기록의 앱 상태와 시작 자리")
    func table() {
        #expect(RampSuitePlan.recordings.map(\.number) == [1, 2, 3, 4, 5, 6])
        #expect(RampSuitePlan.recordings.map(\.appRunning) == [false, false, true, true, true, true])
        #expect(RampSuitePlan.recordings.map(\.startSlot) == [4, 12, 4, 12, 20, 16])
        #expect(RampSuitePlan.recordings.map(\.name) == ["가-아래", "가-위", "나-아래", "나-위", "다-부스트", "라-경계"])
    }

    @Test("1·3: 4 → 7 → 11 → 4칸")
    func low() {
        for number in [1, 3] {
            let recording = plan(number)
            let after = slots(recording)
            // 준비 2번 뒤 4, 올림×3 뒤 7, 내림×3 뒤 4, 올림 누르고 있기 뒤 11, 내림 누르고 있기 뒤 4
            #expect(after == [5, 4, 5, 6, 7, 6, 5, 4, 11, 4])
            #expect(after[4] == 7)
            #expect(after[8] == 11)
            #expect(after.last == 4)
        }
    }

    @Test("2·4: 12 → 15 → 12 → 5 → 12칸")
    func high() {
        for number in [2, 4] {
            let after = slots(plan(number))
            #expect(after == [13, 12, 13, 14, 15, 14, 13, 12, 5, 12])
            #expect(after[4] == 15)
            #expect(after[8] == 5)
            #expect(after.last == 12)
        }
    }

    @Test("5: 125 → 143.75 → 125 → 168.75 → 125%")
    func boost() {
        let recording = plan(5)
        let after = slots(recording)
        #expect(RampGrid.percent(slot: recording.startSlot) == 125)
        #expect(RampGrid.percent(slot: after[4]) == 143.75)
        #expect(RampGrid.percent(slot: after[7]) == 125)
        #expect(RampGrid.percent(slot: after[8]) == 168.75)
        #expect(RampGrid.percent(slot: after[9]) == 125)
    }

    @Test("6: 경계를 오르내리고, 끝의 누르고 있기는 87.5%에서 131.25%까지 갔다가 돌아온다")
    func edge() {
        let recording = plan(6)
        let after = slots(recording)
        // 준비 ↓↑, ↑↓↓↑↑↓↓↓, 올림 누르고 있기, 내림 누르고 있기
        #expect(after == [15, 16, 17, 16, 15, 16, 17, 16, 15, 14, 21, 14])
        #expect(RampGrid.percent(slot: after[9]) == 87.5)
        #expect(RampGrid.percent(slot: after[10]) == 131.25)
        #expect(after.last == after[9])
        #expect(recording.warmupCount == 2)
    }

    @Test("0–100% 기록(1–4)은 0–16칸을 넘지 않는다. 다(5)·라(6)는 부스트를 건드린다")
    func staysWithinNativeRange() {
        for number in 1...4 {
            let recording = plan(number)
            #expect(recording.staysWithinNativeRange)
            let all = [recording.startSlot] + slots(recording)
            #expect(all.max()! <= 16)
            #expect(all.min()! >= 0)
        }
        #expect(!plan(5).staysWithinNativeRange)
        #expect(!plan(6).staysWithinNativeRange)
    }

    @Test("준비 누름(warmup)은 모든 기록 맨 앞의 두 동작이다")
    func warmups() {
        for recording in RampSuitePlan.recordings {
            #expect(recording.warmupCount == 2)
            #expect(recording.actions.prefix(2).allSatisfy { if case .warmup = $0 { true } else { false } })
        }
        #expect(plan(1).actions.prefix(2).map(\.key) == [.up, .down])
        #expect(plan(6).actions.prefix(2).map(\.key) == [.down, .up])
    }

    @Test("기록 시간은 시작 지연 1초 + 스크립트 길이 + 2초를 올림한 초")
    func recordSeconds() {
        let recording = plan(1)
        let script = RampScript.durationMs(recording.script)
        #expect(Double(recording.recordSeconds) * 1000 >= 1000 + script + 2000)
        #expect(Double(recording.recordSeconds - 1) * 1000 < 1000 + script + 2000)
        // 전체 약 4분 안에 들어온다: 여섯 기록 합이 3분 미만.
        #expect(RampSuitePlan.recordings.map(\.recordSeconds).reduce(0, +) < 180)
    }

    @Test("칸에 기대하는 슬라이더 값: k/16, 부스트는 1.0, ±1e-3")
    func expectedSlider() {
        #expect(RampGrid.expectedSlider(slot: 4) == 0.25)
        #expect(RampGrid.expectedSlider(slot: 16) == 1.0)
        #expect(RampGrid.expectedSlider(slot: 20) == 1.0)
        #expect(RampGrid.sliderMatches(slot: 4, reading: 0.2505))
        #expect(!RampGrid.sliderMatches(slot: 4, reading: 0.252))
        #expect(RampGrid.sliderMatches(slot: 20, reading: 1.0))
        #expect(!RampGrid.sliderMatches(slot: 20, reading: 0.9375))
    }

    @Test("슬라이더 값에 가장 가까운 칸: 1.0이면 16")
    func nearestSlot() {
        #expect(RampGrid.nearestSlot(toSlider: 1.0) == 16)
        #expect(RampGrid.nearestSlot(toSlider: 0.0) == 0)
        #expect(RampGrid.nearestSlot(toSlider: 0.26) == 4)
        #expect(RampGrid.nearestSlot(toSlider: 0.5) == 8)
        #expect(RampGrid.nearestSlot(toSlider: 1.2) == 16)
        #expect(RampGrid.nearestSlot(toSlider: -0.1) == 0)
    }
}

@Suite("ramp-suite 보고")
struct RampSuiteReportTests {
    @Test("건너뛴 기록과 자리 다름이 보고에 그대로 나온다")
    func lines() {
        var report = RampSuiteReport()
        report.startLines = ["앱: 꺼져 있었음"]
        var done = RampSuiteReport.Entry(number: 1, name: "가-아래")
        done.folder = "/tmp/x"
        done.placement = "자리 다름: 기대 0.25, 읽음 0.3125 (목표 4/16)"
        done.sentCount = 36
        done.caughtCount = 36
        var skipped = RampSuiteReport.Entry(number: 3, name: "나-아래")
        skipped.skipReason = "앱을 찾을 수 없음"
        report.entries = [done, skipped]
        report.elapsedSeconds = 241.4
        let text = report.lines().joined(separator: "\n")
        #expect(text.contains("기록 1 가-아래"))
        #expect(text.contains("폴더: /tmp/x"))
        #expect(text.contains("자리 다름: 기대 0.25, 읽음 0.3125"))
        #expect(text.contains("보낸 키 사건 36개, 키 탭이 잡은 것 36개"))
        #expect(text.contains("건너뜀: 앱을 찾을 수 없음"))
        #expect(text.contains("걸린 시간: 241초"))
    }
}
