import BoostEngines
import Foundation
import LabSupport
import Testing
@testable import SystemBridge
@testable import direct_engine_lab

// direct-engine-lab 시험 (#46). 실제 엔진(`DirectEngine`)에 가짜 시스템(`FakeDirectSystem`)을 넣는다. 하드웨어는 건드리지 않는다.

@MainActor
final class FakeEngineLabSink: EngineLabSink {
    private(set) var rows: [EngineLabRow] = []
    var failing = false

    struct WriteFailure: Error {}

    func append(_ row: EngineLabRow) throws {
        if failing { throw WriteFailure() }
        rows.append(row)
    }
}

@MainActor
final class FakeScreenHeadroom: ScreenHeadroomReading {
    var value: Double? = 1.2
    func currentHeadroom() -> Double? { value }
}

/// 세션, 실제 엔진, 가짜 시스템을 묶은 시험 장치. 시계는 `fake.advance`로만 흐르고, 도구 타이머도 같은 시계를 쓴다.
@MainActor
final class EngineLabRig {
    let fake = FakeDirectSystem()
    let system: RecordingDirectSystem
    let engine: DirectEngine
    let sink = FakeEngineLabSink()
    let screen = FakeScreenHeadroom()
    private(set) var exits: [Int32] = []
    /// 터미널에 보인 글(`say`)과 오류 글(`sayError`)
    private(set) var said: [String] = []
    private(set) var saidErrors: [String] = []
    var session: EngineLabSession!
    /// `push`가 스냅숏에 넣는 HDR 판단
    var hdrVisible = false

    /// `switchesPreset`가 true면 `--switch-preset`처럼 메모리 저장소로 자동 전환을 켠다(#104).
    let store: InMemoryPresetRestoreStore?

    init(
        nativeMax: Double = 500, hdrPolicy: HDRPolicyChoice = .backOff, checksHeadroom: Bool = true, switchesPreset: Bool = false,
        pretendModel: String? = nil, presets: [DisplayPreset]? = nil
    ) {
        system = RecordingDirectSystem(base: fake, pretendModel: pretendModel)
        if let presets { fake.presets.list = presets }
        store = switchesPreset ? InMemoryPresetRestoreStore() : nil
        engine = DirectEngine(
            configuration: DirectEngineConfiguration(
                nativeMaxNits: nativeMax, checksHeadroomAgreement: checksHeadroom, makeHDRPolicy: { hdrPolicy.makePolicy() },
                switchesPresetWhileBoosting: switchesPreset, presetRestoreStore: store),
            system: system
        )
        let fake = fake
        session = EngineLabSession(
            engine: engine, system: system, screen: screen, sink: sink, hdrPolicy: hdrPolicy,
            schedule: { fake.schedule(after: $0, $1) },
            say: { [unowned self] in said.append($0) }, sayError: { [unowned self] in saidErrors.append($0) },
            onExit: { [unowned self] in exits.append($0) }
        )
    }

    var events: [String] { sink.rows.map(\.event.name) }
    func rows(_ name: String) -> [EngineLabRow] { sink.rows.filter { $0.event.name == name } }

    func start() async {
        #expect(await session.start(pid: 1, outputPath: "/tmp/x/events.csv"))
    }

    /// 지금 가짜 시스템 값으로 스냅숏 하나를 넣는다(엔진이 켜져 있을 때만 받는 곳이 있다).
    func push(slider: Float? = nil) {
        let now = fake.now()
        fake.source.deliver(DisplaySnapshot(
            takenAt: now, level: fake.framebuffer.level, nitsCap: fake.framebuffer.cap, screenHeadroom: 1.2,
            sliderPosition: slider ?? fake.slider.value, hdrVisible: hdrVisible,
            brightnessCap: Timed(1600, readAt: now), cbdHeadroom: Timed(1.2, readAt: now),
            cbdRequestedHeadroom: Timed(1.2, readAt: now), autoBrightness: Timed(false, readAt: now),
            cbdEffectiveHeadroom: Timed(1.2, readAt: now)
        ))
    }

    /// probe → `nits <n>` → 스냅숏 → 램프 끝까지
    func boost(_ nits: Double = 1000) async {
        await start()
        session.handle(line: "nits \(nits)")
        push()
        fake.advance(.milliseconds(300))
        #expect(fake.framebuffer.level == nits * 1.2)
    }
}

// MARK: - 인자

@Suite("direct-engine-lab 시작 인자")
struct EngineLabOptionsTests {
    @Test("받는 인자")
    func accepted() {
        #expect(EngineLabInvocation.parse(["--native-max", "500"]) == .success(.run(EngineLabOptions(nativeMaxNits: 500))))
        #expect(EngineLabInvocation.parse(["--out", "~/a", "--follow-auto-brightness", "--native-max", "480.5"])
            == .success(.run(EngineLabOptions(nativeMaxNits: 480.5, followsAutoBrightness: true, outputFolder: "~/a"))))
        #expect(EngineLabInvocation.parse(["--help"]) == .success(.help))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "-h"]) == .success(.help))
        // 범위 검사는 probe()가 한다
        if case .success(.run(let options)) = EngineLabInvocation.parse(["--native-max", "nan"]) {
            #expect(options.nativeMaxNits.isNaN)
        } else {
            Issue.record("nan을 받아야 한다")
        }
        #expect(EngineLabInvocation.parse(["--native-max", "2000"]) == .success(.run(EngineLabOptions(nativeMaxNits: 2000))))
    }

    @Test("--hdr-policy: 기본은 back-off, 두 값 모두 받고 다른 인자와 순서를 섞어도 같다")
    func hdrPolicyAccepted() {
        func policy(_ arguments: [String]) -> HDRPolicyChoice? {
            if case .success(.run(let options)) = EngineLabInvocation.parse(arguments) { return options.hdrPolicy }
            return nil
        }
        #expect(policy(["--native-max", "500"]) == .backOff)
        #expect(policy(["--native-max", "500", "--hdr-policy", "back-off"]) == .backOff)
        #expect(policy(["--native-max", "500", "--hdr-policy", "stay"]) == .stay)
        #expect(policy(["--hdr-policy", "stay", "--native-max", "500"]) == .stay)
        #expect(EngineLabInvocation.parse(["--out", "~/a", "--hdr-policy", "stay", "--follow-auto-brightness", "--native-max", "480.5"])
            == .success(.run(EngineLabOptions(
                nativeMaxNits: 480.5, followsAutoBrightness: true, hdrPolicy: .stay, outputFolder: "~/a"))))
        // --follow-auto-brightness와 독립이다
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--follow-auto-brightness", "--hdr-policy", "back-off"])
            == .success(.run(EngineLabOptions(nativeMaxNits: 500, followsAutoBrightness: true, hdrPolicy: .backOff))))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--hdr-policy", "stay", "-h"]) == .success(.help))
    }

    @Test("--switch-preset: 없으면 끔, 있으면 켬, 다른 인자와 순서를 섞어도 독립이고 값을 붙이면 거부")
    func switchPreset() {
        func switches(_ arguments: [String]) -> Bool? {
            if case .success(.run(let options)) = EngineLabInvocation.parse(arguments) { return options.switchesPreset }
            return nil
        }
        #expect(switches(["--native-max", "500"]) == false)
        #expect(switches(["--native-max", "500", "--switch-preset"]) == true)
        #expect(switches(["--switch-preset", "--hdr-policy", "stay", "--native-max", "500", "--skip-headroom-check"]) == true)
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--switch-preset", "--out", "~/a"])
            == .success(.run(EngineLabOptions(nativeMaxNits: 500, switchesPreset: true, outputFolder: "~/a"))))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--switch-preset", "-h"]) == .success(.help))
        for bad in [["--native-max", "500", "--switch-preset", "--switch-preset"], ["--native-max", "500", "--switch-preset", "true"]] {
            guard case .failure = EngineLabInvocation.parse(bad) else {
                Issue.record("거부해야 한다: \(bad)")
                continue
            }
        }
    }

    @Test("도움말: --switch-preset, 메모리 저장소 경고, 되돌리는 명령, --hdr-policy가 XDR 정책만 바꾼다는 설명")
    func usageMentionsPreset() {
        let usage = EngineLabInvocation.usage
        #expect(usage.contains("--switch-preset"))
        #expect(usage.contains("swift run probe preset set <XDR 프리셋 ID>"))
        #expect(usage.contains("XDR 프리셋"))
    }

    @Test("--pretend-model: 없으면 nil, 있으면 그 글자 그대로, 다른 인자와 순서를 섞어도 독립이고 두 번이나 값 없음은 거부")
    func pretendModel() {
        func pretend(_ arguments: [String]) -> String?? {
            if case .success(.run(let options)) = EngineLabInvocation.parse(arguments) { return .some(options.pretendModel) }
            return nil
        }
        #expect(pretend(["--native-max", "500"]) == .some(nil))
        #expect(pretend(["--native-max", "500", "--pretend-model", "Mac17,6"]) == .some("Mac17,6"))
        #expect(pretend(["--pretend-model", "Mac14,7", "--switch-preset", "--native-max", "500"]) == .some("Mac14,7"))
        #expect(pretend(["--native-max", "500", "--pretend-model", ""]) == .some(""))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--pretend-model", "Mac17,6", "--out", "~/a"])
            == .success(.run(EngineLabOptions(nativeMaxNits: 500, pretendModel: "Mac17,6", outputFolder: "~/a"))))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--pretend-model", "Mac17,6", "-h"]) == .success(.help))
        #expect(EngineLabInvocation.usage.contains("--pretend-model"))
        for bad in [["--native-max", "500", "--pretend-model"], ["--native-max", "500", "--pretend-model", "a", "--pretend-model", "b"]] {
            guard case .failure = EngineLabInvocation.parse(bad) else {
                Issue.record("거부해야 한다: \(bad)")
                continue
            }
        }
    }

    @Test("--skip-headroom-check: 없으면 확인 켬, 있으면 끔, --hdr-policy와 순서를 섞어도 독립")
    func skipHeadroomCheck() {
        func checks(_ arguments: [String]) -> Bool? {
            if case .success(.run(let options)) = EngineLabInvocation.parse(arguments) { return options.checksHeadroomAgreement }
            return nil
        }
        #expect(checks(["--native-max", "500"]) == true)
        #expect(checks(["--native-max", "500", "--skip-headroom-check"]) == false)
        #expect(checks(["--skip-headroom-check", "--native-max", "500"]) == false)
        #expect(EngineLabInvocation.parse(["--skip-headroom-check", "--hdr-policy", "stay", "--native-max", "500", "--follow-auto-brightness"])
            == .success(.run(EngineLabOptions(
                nativeMaxNits: 500, followsAutoBrightness: true, checksHeadroomAgreement: false, hdrPolicy: .stay))))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--hdr-policy", "stay", "--skip-headroom-check", "--out", "~/a"])
            == .success(.run(EngineLabOptions(
                nativeMaxNits: 500, checksHeadroomAgreement: false, hdrPolicy: .stay, outputFolder: "~/a"))))
        #expect(EngineLabInvocation.parse(["--native-max", "500", "--skip-headroom-check", "-h"]) == .success(.help))
    }

    @Test("거부하는 인자", arguments: [
        [String](), ["--native-max"], ["--native-max", "abc"], ["--native-max", "500", "--native-max", "500"],
        ["--native-max", "500", "--follow-auto-brightness", "--follow-auto-brightness"], ["--native-max", "500", "--out"],
        ["--native-max", "500", "--stage", "1"], ["--follow-auto-brightness"], ["500"],
        ["--native-max", "500", "--out", "a", "--out", "b"],
        // --hdr-policy: 모르는 값, 대소문자·공백이 다른 값, 값 빠짐, 두 번(같은 값이어도)
        ["--native-max", "500", "--hdr-policy", "maybe"], ["--native-max", "500", "--hdr-policy", "Stay"],
        ["--native-max", "500", "--hdr-policy", "BACK-OFF"], ["--native-max", "500", "--hdr-policy", "backOff"],
        ["--native-max", "500", "--hdr-policy", " stay"], ["--native-max", "500", "--hdr-policy", ""],
        ["--native-max", "500", "--hdr-policy"], ["--hdr-policy", "--native-max", "500"],
        ["--native-max", "500", "--hdr-policy", "stay", "--hdr-policy", "back-off"],
        ["--native-max", "500", "--hdr-policy", "stay", "--hdr-policy", "stay"],
        ["--hdr-policy", "stay"],
        ["--native-max", "500", "--skip-headroom-check", "--skip-headroom-check"],
        ["--native-max", "500", "--skip-headroom-check", "true"],
    ])
    func rejected(arguments: [String]) {
        guard case .failure = EngineLabInvocation.parse(arguments) else {
            Issue.record("거부해야 한다: \(arguments)")
            return
        }
    }
}

// MARK: - 명령

@Suite("direct-engine-lab 명령")
struct EngineLabCommandTests {
    @Test("받는 명령")
    func accepted() {
        #expect(EngineLabCommand.parse("nits 1000") == .success(.nits(1000)))
        #expect(EngineLabCommand.parse("  NITS   750.5 ") == .success(.nits(750.5)))
        #expect(EngineLabCommand.parse("off") == .success(.off))
        #expect(EngineLabCommand.parse("release") == .success(.release))
        #expect(EngineLabCommand.parse("  RELEASE ") == .success(.release))
        #expect(EngineLabCommand.parse("Status") == .success(.status))
        #expect(EngineLabCommand.parse(" SUSPEND ") == .success(.suspend))
        #expect(EngineLabCommand.parse("EXTEND") == .success(.extend))
        #expect(EngineLabCommand.parse("") == .success(.extend))
        #expect(EngineLabCommand.parse("   ") == .success(.extend))
        #expect(EngineLabCommand.parse("quit") == .success(.quit))
        #expect(EngineLabCommand.parse("note  사진 3장, 200%  ") == .success(.note("사진 3장, 200%")))
        #expect(EngineLabCommand.parse("Note A b") == .success(.note("A b")))
        #expect(EngineLabCommand.parse("xdr on") == .success(.xdr(true)))
        #expect(EngineLabCommand.parse("  XDR   Off ") == .success(.xdr(false)))
        #expect(EngineLabCommand.parse("preset") == .success(.preset))
        #expect(EngineLabCommand.parse("PRESET") == .success(.preset))
    }

    @Test("거부하는 명령")
    func rejected() {
        #expect(EngineLabCommand.parse("nits") == .failure(.missingNumber(command: "nits")))
        #expect(EngineLabCommand.parse("nits x") == .failure(.notANumber(command: "nits", text: "x")))
        #expect(EngineLabCommand.parse("nits 1 2") == .failure(.extraArguments(command: "nits")))
        #expect(EngineLabCommand.parse("off now") == .failure(.extraArguments(command: "off")))
        #expect(EngineLabCommand.parse("release x") == .failure(.extraArguments(command: "release")))
        #expect(EngineLabCommand.parse("suspend now") == .failure(.extraArguments(command: "suspend")))
        #expect(EngineLabCommand.parse("note") == .failure(.missingText(command: "note")))
        #expect(EngineLabCommand.parse("level 600") == .failure(.unknownCommand("level")))
        #expect(EngineLabCommand.parse("xdr") == .failure(.missingOnOff(command: "xdr")))
        #expect(EngineLabCommand.parse("xdr maybe") == .failure(.notOnOff(command: "xdr", text: "maybe")))
        #expect(EngineLabCommand.parse("xdr on now") == .failure(.extraArguments(command: "xdr")))
        #expect(EngineLabCommand.parse("preset on") == .failure(.extraArguments(command: "preset")))
    }
}

// MARK: - CSV 줄과 사건 이름

@Suite("direct-engine-lab events.csv")
struct EngineLabRowTests {
    private let formatter = TimestampFormatter(timeZone: TimeZone(secondsFromGMT: 9 * 3600)!)
    private let time = Date(timeIntervalSince1970: 1_795_000_000.123)

    @Test("엔진 스냅숏 줄: 모든 열")
    func fullRow() {
        let now = ContinuousClock.now
        let snapshot = DisplaySnapshot(
            takenAt: now, level: 1200, nitsCap: 1200, screenHeadroom: 1.2, sliderPosition: 0.984375, hdrVisible: false,
            brightnessCap: Timed(1600, readAt: now), cbdHeadroom: Timed(1.2, readAt: now),
            cbdRequestedHeadroom: Timed(16, readAt: now), autoBrightness: Timed(true, readAt: now),
            cbdEffectiveHeadroom: Timed(1.2, readAt: now)
        )
        let row = EngineLabRow(time: time, event: .sample, targetNits: 1000, snapshot: snapshot, detail: "source=engine", preset: .sdr)
        #expect(row.line(formatter: formatter)
            == "2026-11-18T20:06:40.123+09:00,sample,1000.0,1200.0,1200.0,1.2,1.2,16.0,1600.0,0.984375,0,1,source=engine,1.2,sdr")
        #expect(EngineLabRow.columns.count == 15)
        #expect(row.line(formatter: formatter).split(separator: ",", omittingEmptySubsequences: false).count == 15)
        // #104: 새 열 둘은 맨 뒤다. 앞 열의 위치는 그대로다.
        #expect(EngineLabRow.columns.suffix(2) == ["cbd_effective_headroom", "preset"])
        #expect(EngineLabRow.columns[12] == "detail")
    }

    @Test("직접 읽은 줄: CoreBrightness 열은 빈 칸, 쉼표가 든 detail은 따옴표")
    func directRow() {
        let snapshot = DisplaySnapshot(takenAt: .now, level: 600, nitsCap: 600, screenHeadroom: 1.2, sliderPosition: 1)
        let row = EngineLabRow(time: time, event: .engine(.turnedOff(.sliderBelowTop)), targetNits: nil, snapshot: snapshot,
                               detail: "a, \"b\"")
        #expect(row.line(formatter: formatter)
            == "2026-11-18T20:06:40.123+09:00,turnedOff,,600.0,600.0,1.2,,,,1.0,,,\"a, \"\"b\"\"\",,")
        let empty = EngineLabRow(time: time, event: .start, targetNits: .infinity, snapshot: nil)
        #expect(empty.line(formatter: formatter) == "2026-11-18T20:06:40.123+09:00,start,inf,,,,,,,,,,,,")
    }

    @Test("사건 이름: 도구 사건과 DirectEngineEvent 케이스 이름 그대로")
    func names() {
        let engineEvents: [DirectEngineEvent] = [
            .backedOffForHDR, .resumedAfterHDR, .osCapLimited(capNits: 900), .overwritten(level: 600, cap: nil),
            .reapplied(countInWindow: 2), .autoBrightnessActive, .turnedOff(.reapplyLimit), .resetUnverified(level: nil, cap: 600),
            .presetSwitched(to: .sdr), .presetSwitchUnconfirmed(target: .xdr),
        ]
        #expect(engineEvents.map { EngineLabEvent.engine($0).name } == [
            "backedOffForHDR", "resumedAfterHDR", "osCapLimited", "overwritten",
            "reapplied", "autoBrightnessActive", "turnedOff", "resetUnverified",
            "presetSwitched", "presetSwitchUnconfirmed",
        ])
        let toolEvents: [EngineLabEvent] = [.start, .command, .reject, .sample, .note, .quit, .timeout, .hotkey, .signal, .error]
        #expect(toolEvents.map(\.name) == EngineLabEvent.toolNames)
        #expect(Set(EngineLabEvent.toolNames).isDisjoint(with: engineEvents.map(\.caseName)))
    }

    @Test("연관값은 설명 열에")
    func values() {
        #expect(DirectEngineEvent.osCapLimited(capNits: 900).valuesText == "capNits=900.0")
        #expect(DirectEngineEvent.overwritten(level: 600, cap: nil).valuesText == "level=600.0 cap=")
        #expect(DirectEngineEvent.reapplied(countInWindow: 2).valuesText == "countInWindow=2")
        #expect(DirectEngineEvent.turnedOff(.readbackMismatch(key: "BLNitsCap", wrote: 1200, read: nil)).valuesText
            == "readbackMismatch key=BLNitsCap wrote=1200.0 read=")
        #expect(DirectEngineEvent.turnedOff(.sliderBelowTop).valuesText == "sliderBelowTop")
        #expect(DirectEngineEvent.backedOffForHDR.valuesText == "")
        #expect(DirectEngineEvent.presetSwitched(to: .sdr).valuesText == "to=sdr")
        #expect(DirectEngineEvent.presetSwitchUnconfirmed(target: .xdr).valuesText == "target=xdr")
        #expect(DirectEngineEvent.turnedOff(.presetSwitchFailed).valuesText == "presetSwitchFailed")
        #expect(DirectEngineEvent.turnedOff(.presetChangedOutside).valuesText == "presetChangedOutside")
        #expect(BoostEngineError.unavailable(.sliderNotAtTop).caseText == "unavailable.sliderNotAtTop")
        #expect(BoostEngineError.unavailable(.unsupportedModel("Mac14,7")).caseText == "unavailable.unsupportedModel(Mac14,7)")
        #expect(BoostEngineError.targetOutOfRange(1200).caseText == "targetOutOfRange(1200.0)")
    }
}

// MARK: - HDR 정책 (#102 시험)

@MainActor
@Suite("direct-engine-lab HDR 정책")
struct EngineLabHDRPolicyTests {
    @Test("StayWhileHDR는 HDR이 보였다 안 보였다 해도 늘 .stay")
    func stayAlways() {
        var policy = StayWhileHDR()
        let t0 = ContinuousClock.now
        let visibility = [true, true, false, true, false, false, true, false, false, false, true]
        for (index, visible) in visibility.enumerated() {
            #expect(policy.update(hdrVisible: visible, at: t0 + .seconds(index * 2)) == .stay)
        }
    }

    @Test("고른 값이 만드는 정책: back-off는 물러나라고 하고, stay는 아니다")
    func makePolicy() {
        var backOff = HDRPolicyChoice.backOff.makePolicy()
        var stay = HDRPolicyChoice.stay.makePolicy()
        let now = ContinuousClock.now
        #expect(backOff.update(hdrVisible: true, at: now) == .backOff)
        #expect(stay.update(hdrVisible: true, at: now) == .stay)
        #expect(HDRPolicyChoice.allCases.map(\.rawValue) == ["back-off", "stay"])
        #expect(HDRPolicyChoice.stay.startupText.contains("물러나지 않음"))
    }

    @Test("start 줄 detail 끝에 hdr_policy=…", arguments: [(HDRPolicyChoice.backOff, "back-off"), (.stay, "stay")])
    func startRow(choice: HDRPolicyChoice, text: String) async {
        let rig = EngineLabRig(hdrPolicy: choice)
        await rig.start()
        let detail = rig.sink.rows[0].detail
        #expect(rig.sink.rows[0].event.name == "start")
        #expect(detail.hasSuffix(" hdr_policy=\(text)"))
        #expect(detail.contains("out=/tmp/x/events.csv headroom_check=1 hdr_policy="))  // 다른 항목은 그대로
        #expect(detail.contains("follow_auto_brightness=0"))
    }

    @Test("start 줄: headroom_check=…가 hdr_policy=… 바로 앞이고 hdr_policy가 끝", arguments: [
        (true, HDRPolicyChoice.backOff), (false, .stay), (false, .backOff), (true, .stay),
    ])
    func startRowHeadroomCheck(checks: Bool, choice: HDRPolicyChoice) async {
        let rig = EngineLabRig(hdrPolicy: choice, checksHeadroom: checks)
        await rig.start()
        let detail = rig.sink.rows[0].detail
        #expect(detail.hasSuffix(" headroom_check=\(checks ? 1 : 0) hdr_policy=\(choice.rawValue)"))
        #expect(detail.contains("out=/tmp/x/events.csv headroom_check="))
    }

    @Test("status 줄: 확인을 끈 때만 hdr 정책 앞에 ` | headroom 확인 끔`")
    func statusHeadroomOff() async {
        let off = EngineLabRig(hdrPolicy: .stay, checksHeadroom: false)
        await off.start()
        off.session.handle(line: "status")
        #expect(off.rows("command").last?.detail.hasSuffix(" | 직접 읽음(CoreBrightness 없음) | headroom 확인 끔 | HDR 정책 stay") == true)
        let on = EngineLabRig(hdrPolicy: .stay)
        await on.start()
        on.session.handle(line: "status")
        #expect(on.rows("command").last?.detail.contains("headroom 확인") == false)
    }

    @Test("status 줄: SDR 프리셋이면 `stay(SDR 프리셋)`, XDR이면 옵션 값")
    func statusPolicyFollowsPreset() async {
        let rig = EngineLabRig(hdrPolicy: .backOff)
        await rig.start()
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.hasSuffix(" | HDR 정책 back-off") == true)
        rig.fake.presets.active = FakePresetAccess.sdr
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.hasSuffix(" | HDR 정책 stay(SDR 프리셋)") == true)
        rig.fake.presets.active = FakePresetAccess.adobe
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.hasSuffix(" | HDR 정책 stay(SDR 프리셋)") == true)
    }

    @Test("확인을 끄면 NSScreen 1.0·CoreBrightness 1.2 스냅숏에서도 엔진이 꺼지지 않는다(lab 경유)")
    func engineStaysOnWithoutCheck() async {
        for checks in [true, false] {
            let rig = EngineLabRig(checksHeadroom: checks)
            await rig.start()
            rig.session.handle(line: "nits 1000")
            for _ in 0..<5 {
                let now = rig.fake.now()
                rig.fake.source.deliver(DisplaySnapshot(
                    takenAt: now, level: rig.fake.framebuffer.level, nitsCap: rig.fake.framebuffer.cap, screenHeadroom: 1.0,
                    sliderPosition: rig.fake.slider.value, hdrVisible: false,
                    brightnessCap: Timed(1600, readAt: now), cbdHeadroom: Timed(1.2, readAt: now),
                    cbdRequestedHeadroom: Timed(1.2, readAt: now), autoBrightness: Timed(false, readAt: now),
                    cbdEffectiveHeadroom: Timed(1.2, readAt: now)
                ))
                rig.fake.advance(.milliseconds(250))
            }
            if checks {
                #expect(rig.rows("turnedOff").count == 1)
                #expect(rig.rows("turnedOff").first?.detail == "headroomMismatch")
            } else {
                #expect(rig.rows("turnedOff").isEmpty)
                #expect(rig.session.target == 1000)
                #expect(rig.fake.framebuffer.level == 1000)
            }
        }
    }

    @Test("status 줄 끝에 ` | HDR 정책 <값>`: 꺼져 있을 때와 켜져 있을 때 모두", arguments: [(HDRPolicyChoice.backOff, "back-off"), (.stay, "stay")])
    func statusRow(choice: HDRPolicyChoice, text: String) async {
        let rig = EngineLabRig(hdrPolicy: choice)
        await rig.start()
        rig.session.handle(line: "status")
        let off = rig.rows("command").last?.detail
        #expect(off?.hasPrefix("status; 엔진 꺼짐") == true)
        #expect(off?.hasSuffix(" | 직접 읽음(CoreBrightness 없음) | HDR 정책 \(text)") == true)

        rig.session.handle(line: "nits 1000")
        rig.push()
        rig.fake.advance(.milliseconds(300))
        rig.session.handle(line: "status")
        let on = rig.rows("command").last?.detail
        #expect(on?.hasPrefix("status; 엔진 켜짐(목표 1000.0nit)") == true)
        #expect(on?.hasSuffix(" | HDR 정책 \(text)") == true)
        #expect(on?.contains("| cbd headroom") == true)  // 스냅숏 값이 있는 쪽
    }

    @Test("HDR이 보이면 back-off는 backedOffForHDR 사건을 쓰고 레벨을 내리고, stay는 사건도 없고 부스트를 유지한다")
    func engineBehavior() async {
        for choice in HDRPolicyChoice.allCases {
            let rig = EngineLabRig(hdrPolicy: choice)
            // 흔든 뒤 macOS가 자기 값을 다시 쓰는 것을 흉내
            let fake = rig.fake
            fake.slider.onSet = { value in
                if value == 1 { fake.framebuffer.level = 600; fake.framebuffer.cap = 600 }
            }
            await rig.boost()
            rig.hdrVisible = true
            for _ in 0..<8 {
                rig.push()
                rig.fake.advance(.milliseconds(250))
            }
            switch choice {
            case .backOff:
                #expect(rig.rows("backedOffForHDR").count == 1)
                #expect(rig.session.backedOffForHDR)
            case .stay:
                #expect(rig.rows("backedOffForHDR").isEmpty)
                #expect(rig.rows("turnedOff").isEmpty)
                #expect(!rig.session.backedOffForHDR)
                #expect(rig.fake.framebuffer.level == 1200)  // 물러나지 않아 부스트 그대로
                #expect(rig.session.target == 1000)
            }
            // 감지는 두 정책 모두 그대로 돌아 hdr_visible 열이 채워진다.
            let samples = rig.rows("sample").filter { $0.detail == "source=engine" }
            #expect(samples.last?.snapshot?.hdrVisible == true)
            #expect(samples.last?.line(formatter: TimestampFormatter()).split(separator: ",", omittingEmptySubsequences: false)[10] == "1")
        }
    }
}

// MARK: - 세션

@MainActor
@Suite("direct-engine-lab 세션")
struct EngineLabSessionTests {
    @Test("probe가 사용 불가면 이유를 기록하고 아무것도 쓰지 않고 코드 1")
    func unavailable() async {
        let rig = EngineLabRig()
        rig.fake.model = "Mac14,7"
        #expect(await rig.session.start(pid: 1, outputPath: "x") == false)
        #expect(rig.exits == [LabExitCode.failure])
        #expect(rig.events == ["error"])
        #expect(rig.sink.rows[0].detail.contains("unsupportedModel(Mac14,7)"))
        #expect(rig.fake.framebuffer.writes.isEmpty)
        #expect(rig.fake.slider.sets.isEmpty)
    }

    @Test("시작 줄에 기종 지원 수준과 설정")
    func startRow() async {
        let rig = EngineLabRig()
        await rig.start()
        #expect(rig.events == ["start"])
        #expect(rig.sink.rows[0].detail.contains("support=supported"))
        #expect(rig.sink.rows[0].detail.contains("native_max=500.0"))
        #expect(rig.sink.rows[0].snapshot?.level == 600)  // 꺼져 있으면 직접 읽는다
    }

    @Test("켜져 있으면 엔진이 받는 스냅숏을 그대로 기록하고, 주기 읽기를 하나 더 돌리지 않는다")
    func samplesFromEngine() async {
        let rig = EngineLabRig()
        await rig.boost()
        #expect(rig.fake.source.startCount == 1)
        for _ in 0..<8 {
            rig.fake.advance(.milliseconds(250))
            rig.push()
        }
        let samples = rig.rows("sample").filter { $0.detail == "source=engine" }
        #expect(samples.count == 3)  // 0초, 1초, 2초(0.25초마다 받은 9개 중)
        #expect(samples.allSatisfy { $0.snapshot?.brightnessCap?.value == 1600 && $0.targetNits == 1000 })
        #expect(samples.last?.snapshot?.level == 1200)
        #expect(rig.rows("sample").allSatisfy { $0.detail == "source=engine" })  // 켜진 동안 직접 읽기는 멈춘다
    }

    @Test("꺼져 있으면 1초마다 직접 읽는다(CoreBrightness 열 없음)")
    func samplesDirect() async {
        let rig = EngineLabRig()
        await rig.start()
        rig.fake.advance(.milliseconds(3100))
        let samples = rig.rows("sample")
        #expect(samples.count == 3)
        #expect(samples.allSatisfy { $0.detail == "source=direct" && $0.snapshot?.cbdHeadroom == nil && $0.snapshot?.level == 600 })
        #expect(samples.allSatisfy { $0.snapshot?.screenHeadroom == 1.2 && $0.snapshot?.sliderPosition == 1 })
    }

    @Test("apply가 거부되면 케이스 이름을 reject로 기록하고 꺼진 상태")
    func reject() async {
        let rig = EngineLabRig()
        await rig.start()
        rig.session.handle(line: "nits 1200")
        let reject = rig.rows("reject")
        #expect(reject.count == 1)
        #expect(reject[0].targetNits == 1200)
        #expect(reject[0].detail.hasPrefix("targetOutOfRange(1200.0)"))
        #expect(rig.session.target == nil)
        rig.fake.slider.value = 0.5
        rig.session.handle(line: "nits 800")
        #expect(rig.rows("reject").last?.detail.hasPrefix("unavailable.sliderNotAtTop") == true)
        #expect(rig.fake.framebuffer.writes.isEmpty)
    }

    @Test("엔진 사건은 케이스 이름으로 기록하고, turnedOff면 꺼진 상태")
    func engineEvents() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.push(slider: 0.5)
        let off = rig.rows("turnedOff")
        #expect(off.count == 1)
        #expect(off[0].detail == "sliderBelowTop")
        #expect(off[0].snapshot?.sliderPosition == 0.5)  // 엔진이 판단한 그 스냅숏 값
        #expect(rig.session.target == nil)
    }

    @Test("켜진 채 nits를 바꿨는데 첫 램프 단계 다시 읽기가 달라 apply 안에서 꺼지면: 꺼짐, 줄 순서 command → turnedOff")
    func turnedOffInsideApplyWhileOn() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.fake.framebuffer.applyWrites = false  // 쓰기는 성공을 돌려주지만 값이 안 바뀐다
        let before = rig.sink.rows.count
        rig.session.handle(line: "nits 800")
        assertTurnedOffInsideApply(rig, from: before, nits: 800, key: "IOMFBBrightnessLevel")
    }

    @Test("처음 켤 때 cap 쓰기가 apply 안에서 실패해도 같다(소스 첫 틱이 start 안에서 옴)")
    func turnedOffInsideApplyOnFirstWrite() async {
        let rig = EngineLabRig()
        await rig.start()
        rig.fake.framebuffer.applyWrites = false
        rig.fake.source.onStart = { rig.push() }
        let before = rig.sink.rows.count
        rig.session.handle(line: "nits 1000")
        assertTurnedOffInsideApply(rig, from: before, nits: 1000, key: "BLNitsCap")
    }

    private func assertTurnedOffInsideApply(_ rig: EngineLabRig, from start: Int, nits: Double, key: String) {
        let added = rig.sink.rows[start...].map(\.event.name).filter { $0 != "sample" }
        #expect(added == ["command", "turnedOff"])
        #expect(rig.sink.rows[start].event.name == "command")  // apply 안의 sample도 command 뒤
        #expect(rig.rows("command").last?.targetNits == nits)
        let off = rig.rows("turnedOff").last
        #expect(off?.detail.hasPrefix("readbackMismatch key=\(key)") == true)
        #expect(off?.targetNits == nil)
        #expect(rig.session.target == nil)
        let times = rig.sink.rows[start...].map(\.time)
        #expect(times == times.sorted())

        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.hasPrefix("status; 엔진 꺼짐") == true)
        rig.fake.advance(.milliseconds(1100))
        let sample = rig.rows("sample").last
        #expect(sample?.detail == "source=direct")
        #expect(sample?.targetNits == nil)
        #expect(sample?.line(formatter: TimestampFormatter()).split(separator: ",", omittingEmptySubsequences: false)[2] == "")
    }

    // MARK: 프리셋 (#104)

    /// 실제 소스처럼 250ms마다 스냅숏을 넣으며 시계를 흘린다.
    private func run(_ rig: EngineLabRig, _ duration: Duration) {
        var left = duration
        while left > .zero {
            let step = min(left, .milliseconds(250))
            rig.fake.advance(step)
            rig.push()
            left -= step
        }
    }

    @Test("start 줄과 시작 출력: 진짜 기종, 덮어쓴 값, 지원 수준, 프리셋 짝, N100 판정")
    func modelPairAndN100InStart() async {
        let plain = EngineLabRig()
        await plain.start()
        let detail = plain.rows("start").first?.detail ?? ""
        #expect(detail.contains(" support=supported "))
        #expect(detail.contains(" model=MacBookPro18,1 pretend_model=- pair=found n100_decision=preset(500.0) out="))
        let text = plain.said.joined(separator: "\n")
        #expect(text.contains("기종: MacBookPro18,1\n"))
        #expect(text.contains("프리셋 짝: 찾음 — XDR Apple XDR Display (P3-1600 nits) / SDR Apple Display (P3-500 nits)"))
        #expect(text.contains("N100 판정(보여 주기만, lab은 --native-max를 씀): 프리셋 값 500.0nit"))

        let pretend = EngineLabRig(pretendModel: "Mac17,6")
        await pretend.start()
        let pretended = pretend.rows("start").first?.detail ?? ""
        #expect(pretended.contains(" support=experimental "))
        #expect(pretended.contains(" model=MacBookPro18,1 pretend_model=Mac17,6 "))
        let pretendText = pretend.said.joined(separator: "\n")
        #expect(pretendText.contains("기종: 진짜 MacBookPro18,1, --pretend-model로 Mac17,6를 덮어씀(엔진은 Mac17,6로 판정)"))
        #expect(pretendText.contains("기종 지원 experimental (시험하지 않은 기종)"))
    }

    @Test("--pretend-model로 목록 밖 기종을 주면 unsupportedModel로 시작하지 않는다")
    func pretendUnsupportedModel() async {
        let rig = EngineLabRig(pretendModel: "Mac14,7")
        #expect(await rig.session.start(pid: 1, outputPath: "x") == false)
        #expect(rig.saidErrors.joined().contains("기종 허용 목록 밖이다(Mac14,7)"))
        #expect(rig.rows("quit").isEmpty == false || rig.sink.rows.isEmpty == false)
        #expect(rig.sink.rows[0].detail.contains("unsupportedModel(Mac14,7)"))
        #expect(rig.fake.framebuffer.writes.isEmpty)
    }

    @Test("프리셋 짝을 못 찾으면 시작 출력과 start 줄이 못 찾음·fallback이다")
    func noPairInStart() async {
        let rig = EngineLabRig(presets: [])
        await rig.start()
        #expect(rig.rows("start").first?.detail.contains(" pair=none n100_decision=fallback ") == true)
        let text = rig.said.joined(separator: "\n")
        #expect(text.contains("프리셋 짝: 못 찾음(자동 전환 없음, 부스트는 막지 않음)"))
        #expect(text.contains("프리셋에서 읽지 못함(앱은 기본값 500nit를 씀)"))
    }

    @Test("N100 판정이 1000 이상이면 시작 출력이 넓힐 구간이 없다고 보여 준다(lab은 막지 않고 보여 주기만)")
    func noBoostRangeInStart() async {
        var list = FakePresetAccess.makeList(.thisMac)
        list = list.map {
            DisplayPreset(index: $0.index, id: $0.id, name: $0.name, maxSDRNits: $0.id == FakePresetIDs.thisMac.xdr ? 1000 : $0.maxSDRNits,
                          maxHDRNits: $0.maxHDRNits, colorKeys: $0.colorKeys)
        }
        let rig = EngineLabRig(presets: list)
        await rig.start()
        #expect(rig.rows("start").first?.detail.contains(" n100_decision=noBoostRange(1000.0) ") == true)
        #expect(rig.said.joined(separator: "\n").contains("넓힐 구간이 없음"))
    }

    @Test("--switch-preset 경고에 되돌리는 명령이 찾은 XDR ID로 나온다. 짝이 없으면 전환하지 않는다고 알린다")
    func restoreCommandUsesFoundID() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        #expect(rig.said.joined(separator: "\n").contains("swift run probe preset set \(FakePresetIDs.thisMac.xdr)"))

        let none = EngineLabRig(switchesPreset: true, presets: [])
        await none.start()
        let text = none.said.joined(separator: "\n")
        #expect(!text.contains("swift run probe preset set"))
        #expect(text.contains("XDR·SDR 짝을 못 찾아 전환하지 않는다"))
    }

    @Test("start 줄에 switch_preset=…과 preset=…이 있고, 새 열 preset은 줄을 쓰는 순간의 프리셋이다")
    func presetInStartAndColumn() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        let detail = rig.rows("start").first?.detail ?? ""
        #expect(detail.contains(" switch_preset=1 preset=xdr "))
        #expect(detail.hasSuffix(" hdr_policy=back-off"))
        #expect(rig.rows("start").first?.preset == .xdr)

        let off = EngineLabRig()
        await off.start()
        #expect(off.rows("start").first?.detail.contains(" switch_preset=0 preset=xdr ") == true)
    }

    @Test("xdr off / xdr on / preset 명령: 엔진의 setXDR와 presetKind를 부르고 기록한다")
    func xdrAndPresetCommands() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        rig.session.handle(line: "preset")
        #expect(rig.rows("command").last?.detail == "preset; xdr")
        rig.session.handle(line: "xdr off")
        #expect(rig.rows("command").last?.detail.hasPrefix("xdr off; 전환 시작") == true)
        #expect(rig.fake.presets.selects == [FakePresetAccess.sdr])
        rig.fake.advance(.seconds(1))
        #expect(rig.rows("presetSwitched").count == 1)
        #expect(rig.rows("presetSwitched").first?.detail == "to=sdr")
        #expect(rig.rows("presetSwitched").first?.preset == .sdr)
        rig.session.handle(line: "preset")
        #expect(rig.rows("command").last?.detail == "preset; sdr")
        rig.session.handle(line: "xdr on")
        rig.fake.advance(.seconds(1))
        #expect(rig.rows("presetSwitched").last?.detail == "to=xdr")
    }

    @Test("프리셋을 모르거나 그 밖의 프리셋이면 xdr 명령은 아무것도 하지 않고 알린다")
    func xdrCommandRejected() async {
        let rig = EngineLabRig(switchesPreset: true)
        rig.fake.presets.active = FakePresetAccess.adobe
        await rig.start()
        rig.session.handle(line: "xdr on")
        #expect(rig.rows("command").last?.detail.contains("아무것도 하지 않음") == true)
        #expect(rig.fake.presets.selects.isEmpty)
    }

    @Test("status 줄: 프리셋 종류와 전환 대기 여부(HDR 정책은 그대로 끝)")
    func statusShowsPreset() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        rig.session.handle(line: "status")
        let idle = rig.rows("command").last?.detail
        #expect(idle?.contains(" | 프리셋 XDR 프리셋 | ") == true)
        #expect(idle?.contains("전환 대기 중") == false)
        #expect(idle?.hasSuffix(" | HDR 정책 back-off") == true)

        rig.session.handle(line: "nits 1000")
        rig.push()
        rig.session.handle(line: "status")
        let switching = rig.rows("command").last?.detail
        #expect(switching?.contains("프리셋 XDR 프리셋(전환 대기 중)") == true)  // select는 했고 아직 바뀌기 전
        #expect(switching?.contains("effective") == true)
    }

    @Test("suspend 명령은 resetKeepingPreset()을 부른다: 프리셋과 저장소 ID는 두고, status가 저장된 원래 프리셋을 보여 준다 (#104 G1)")
    func suspendKeepsPreset() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.contains("저장된 원래 프리셋: 없음") == true)

        rig.session.handle(line: "nits 1000")
        run(rig, .seconds(4))
        #expect(rig.fake.presets.active == FakePresetAccess.sdr)
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.contains("저장된 원래 프리셋: XDR") == true)

        rig.session.handle(line: "suspend")
        #expect(rig.rows("command").last?.detail == "suspend")
        #expect(rig.session.target == nil)
        #expect(!rig.fake.slider.sets.isEmpty)  // 레벨·cap은 흔든다
        run(rig, .seconds(3))
        #expect(rig.fake.presets.selects.map { FakePresetAccess.name($0) } == ["sdr"])  // 되돌리기 select 없음
        #expect(rig.store?.savedPresetID == FakePresetAccess.xdr)
        rig.session.handle(line: "status")
        #expect(rig.rows("command").last?.detail.contains("저장된 원래 프리셋: XDR") == true)
    }

    @Test("hdrVisibilityChanged 사건이 사건 기록에 나온다")
    func hdrVisibilityRow() async {
        let rig = EngineLabRig()
        rig.hdrVisible = true
        await rig.start()
        rig.session.handle(line: "nits 1000")
        rig.push()
        let row = rig.rows("hdrVisibilityChanged").first
        #expect(row?.detail == "visible=1")
    }

    @Test("종료: 저장소에 원래 프리셋이 있으면 되돌리기와 흔들기가 끝날 때까지 기다렸다가 끝낸다")
    func exitWaitsForRestore() async {
        let rig = EngineLabRig(switchesPreset: true)
        await rig.start()
        rig.session.handle(line: "nits 1000")
        rig.push()
        run(rig, .seconds(3))
        #expect(rig.fake.presets.active == FakePresetAccess.sdr)
        #expect(rig.store?.savedPresetID == FakePresetAccess.xdr)

        rig.session.handle(line: "quit")
        run(rig, .seconds(1))
        #expect(rig.exits.isEmpty)  // 아직 되돌리는 중(확인 + 2.5초 안정 대기)
        run(rig, .seconds(5))
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.fake.presets.active == FakePresetAccess.xdr)
        #expect(rig.store?.savedPresetID == nil)
        #expect(rig.sink.rows.last?.detail.contains("되돌리기·흔들기 끝남") == true)
    }

    @Test("release 명령은 reset()이 아니라 release()를 부른다: 흔들지 않고 램프로 내려온다. off는 바로 흔든다")
    func releaseCommandCallsRelease() async {
        let released = EngineLabRig()
        await released.boost()
        let writesBefore = released.fake.framebuffer.writes.count
        released.session.handle(line: "release")
        #expect(released.rows("command").last?.detail == "release")
        #expect(released.session.target == nil)
        #expect(released.fake.slider.sets.isEmpty)  // reset()이면 바로 슬라이더를 흔든다
        #expect(released.fake.framebuffer.writes.count > writesBefore)  // 램프 첫 단계를 바로 쓴다
        released.fake.advance(.milliseconds(400))
        #expect(released.fake.framebuffer.level == 600)  // N100 500 × headroom 1.2
        #expect(released.fake.slider.sets.isEmpty)  // 확인되면 흔들지 않는다

        let off = EngineLabRig()
        await off.boost()
        off.session.handle(line: "off")
        #expect(!off.fake.slider.sets.isEmpty)  // 비교: off는 reset()이라 바로 흔든다
    }

    @Test("거부되면 reject 한 줄만 남고 command는 없다")
    func rejectOnly() async {
        let rig = EngineLabRig()
        await rig.start()
        let before = rig.sink.rows.count
        rig.session.handle(line: "nits 1200")
        #expect(rig.sink.rows[before...].map(\.event.name) == ["reject"])
    }

    @Test("한 번도 안 썼으면 quit은 기다리지 않고 바로 끝난다")
    func quitIdle() async {
        let rig = EngineLabRig()
        await rig.start()
        rig.session.handle(line: "quit")
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.events.last == "quit")
        #expect(rig.fake.slider.sets.isEmpty)
    }

    @Test("쓴 뒤 quit: reset → 흔들기가 끝날 때까지 기다림 → quit 줄 → 코드 0")
    func quitWaitsForWiggle() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.session.handle(line: "quit")
        #expect(rig.exits.isEmpty)
        #expect(rig.fake.slider.sets.count == 1)  // 흔들기 시작
        rig.session.handle(line: "nits 1000")  // 기다리는 동안 명령은 받지 않는다
        rig.fake.advance(.milliseconds(600))
        #expect(rig.exits.isEmpty)
        rig.fake.advance(.milliseconds(500))
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.fake.slider.sets == [1 - 1.0 / 64, 1])
        #expect(rig.events.last == "quit")
        #expect(rig.sink.rows.last?.detail.contains("흔들기 끝남") == true)
        #expect(rig.rows("command").filter { $0.detail == "nits" }.count == 1)
        rig.fake.advance(.seconds(5))
        #expect(rig.exits.count == 1)  // 3초 상한 타이머가 다시 끝내지 않는다
    }

    @Test("기다리는 동안 두 번째 신호·긴급 키는 바로 끝낸다", arguments: [
        (EngineLabSession.ExitReason.signal(SIGINT), LabExitCode.signal(SIGINT), "signal"),
        (.hotkey, LabExitCode.hotkey, "hotkey"),
    ])
    func secondSignalCutsWait(second: EngineLabSession.ExitReason, code: Int32, event: String) async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.session.terminate(.signal(SIGTERM))
        rig.session.terminate(.eof)  // 다른 이유는 기다림을 끊지 않는다
        #expect(rig.exits.isEmpty)
        rig.fake.advance(.milliseconds(200))
        rig.session.terminate(second)
        #expect(rig.exits == [code])
        #expect(rig.events.last == event)
        rig.fake.advance(.seconds(5))
        #expect(rig.exits.count == 1)
    }

    @Test("되돌리기·흔들기가 12초 안에 끝나지 않으면 12초에 끝낸다")
    func exitWaitLimit() async {
        let rig = EngineLabRig()
        await rig.start()
        // 끝나지 않는 엔진 예약을 흉내 낸다(감싼 시스템에 계속 다시 건다).
        func loop() { _ = rig.system.schedule(after: .milliseconds(400)) { loop() } }
        loop()
        rig.session.handle(line: "quit")
        rig.fake.advance(.milliseconds(11900))
        #expect(rig.exits.isEmpty)
        rig.fake.advance(.milliseconds(200))
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.sink.rows.last?.detail.contains("12초 안에 끝나지 않음") == true)
    }

    @Test("자동 종료는 마지막 명령 뒤 120초, 명령이 시계를 처음부터 돌린다")
    func autoExit() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.fake.advance(.seconds(100))
        rig.session.handle(line: "extend")
        rig.fake.advance(.seconds(100))
        #expect(rig.exits.isEmpty)
        rig.session.handle(line: "bogus")  // 해석할 수 없는 줄은 연장하지 않는다
        rig.fake.advance(.seconds(21))
        #expect(rig.exits == [LabExitCode.timeout])
        #expect(rig.events.last == "timeout")
        #expect(rig.fake.slider.sets.count == 2)  // 종료 전에 reset(흔들기)
    }

    @Test("기록 쓰기가 실패하면 reset 후 코드 1")
    func logFailure() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.sink.failing = true
        rig.session.handle(line: "note x")
        #expect(rig.fake.slider.sets.count == 1)  // reset 흔들기 시작
        rig.fake.advance(.milliseconds(1100))
        #expect(rig.exits == [LabExitCode.failure])
    }

    @Test("probe 도중 신호가 오면 시작하지 않는다")
    func signalDuringProbe() async {
        let rig = EngineLabRig()
        rig.session.terminate(.signal(SIGINT))
        #expect(rig.exits == [LabExitCode.signal(SIGINT)])
        #expect(await rig.session.start(pid: 1, outputPath: "x") == false)
        #expect(rig.exits.count == 1)
    }

    @Test("off는 reset이고, 흔들기 동안에도 직접 읽기로 기록한다")
    func off() async {
        let rig = EngineLabRig()
        await rig.boost()
        rig.session.handle(line: "off")
        #expect(rig.session.target == nil)
        #expect(!rig.system.engineWorkIsIdle)
        rig.fake.advance(.milliseconds(1100))
        #expect(rig.system.engineWorkIsIdle)
        #expect(rig.rows("sample").last?.detail == "source=direct")
        #expect(rig.exits.isEmpty)
    }
}
