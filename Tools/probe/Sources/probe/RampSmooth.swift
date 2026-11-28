import Foundation

/// `probe ramp-smooth`: `DisplayServicesSetBrightnessSmooth`가 macOS 키 경로의 부드러운 전환을 부르는지 시험한다. (#88)
///
/// **macOS 슬라이더를 직접 써서 화면 밝기를 바꾼다.** 쓰는 함수는 `DisplayServicesSetBrightness`(`Set`, 절대값)와
/// `DisplayServicesSetBrightnessSmooth`(`Smooth`, 1차 시험에서 지금 값에 더하는 변화량으로 나옴) 둘뿐이고,
/// 레지스트리·감마는 건드리지 않는다. 슬라이더는 0–1 안에서만 쓴다. 앱은 꺼져 있어야 한다.
/// 기록하는 동안 정해진 순서(`RampSmoothPlan`)로 슬라이더를 쓴다. 끝날 때와 Ctrl-C 때 시작 값으로 되돌리고 읽어 확인한다.
/// 기록은 `ramp`와 같은 파일에 `calls.csv`(부른 호출마다 한 줄, `call_us` = 돌아오기까지 걸린 시간)가 더해지고,
/// `summary.txt`에 `Smooth` 호출별 표가 붙는다.
@MainActor
enum RampSmooth {
    static let command = "ramp-smooth"

    /// `summary.txt` 맨 위 한 줄. 선언의 뼈대는 디스어셈블로, float의 뜻은 1차 시험의 로그로 정했다(`private-apis.md`).
    static let declarationLine =
        "smooth 시험(변화량), 선언: int DisplayServicesSetBrightnessSmooth(CGDirectDisplayID, float delta). 시간 인자 없음. float는 지금 값에 더하는 변화량(1차 실측, 기록 20261129-050314-smooth)"

    static let autoBrightnessColumn = "cbd.AutoBrightness.CBAutoBrightnessEnabled"

    static func run(_ arguments: RampSmoothArguments) -> Int32 {
        // 시작 전 확인: 하나라도 안 되면 아무것도 쓰기 전에 끝낸다.
        let app = RampAppControl.resolve(appPath: nil)
        guard !app.isRunning else {
            Output.errorLine("probe: \(command): 앱(\(app.bundleID))이 켜져 있음. 앱을 끄고 실행하세요")
            return 1
        }
        guard let target = RampTarget.find(command: command) else { return 1 }
        let functions: DisplayServicesWriter.Functions
        switch DisplayServicesWriter.load() {
        case .success(let loaded): functions = loaded
        case .failure(let failure):
            Output.errorLine("probe: \(command): \(failure.reason)")
            return 1
        }
        // 시작 슬라이더를 읽지 못하면 되돌릴 값을 모르므로 쓰지 않는다.
        guard let startSlider = readRampSlider(function: target.sliderFunction, display: target.display).value,
              startSlider.isFinite, (0...1).contains(startSlider) else {
            Output.errorLine("probe: \(command): 시작 슬라이더 값을 읽지 못했거나 0–1 밖임. 되돌릴 값을 몰라 아무것도 쓰지 않음")
            return 1
        }
        let autoBrightness = RampSmoothReport.autoBrightnessText(CoreBrightnessSource().read(.live).values[autoBrightnessColumn])
        guard let folder = RampFiles.makeFolder(command: command, suffix: "-smooth") else { return 1 }
        let wake: RampWakeLock
        switch RampWakeLock.acquire(reason: "probe ramp-smooth: 슬라이더 시험 중") {
        case .success(let lock): wake = lock
        case .failure(let failure):
            Output.errorLine("probe: \(command): \(failure.reason)")
            return 1
        }
        defer { wake.release() }

        installRampStopSignals()
        // 처리할 입력원이 없어도 run(mode:before:)이 바로 돌아오지 않게 타이머를 하나 걸어 둔다.
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in }
        defer { keepAlive.invalidate() }

        let session = Session(
            target: target, functions: functions, folder: folder, startSlider: Float(startSlider), autoBrightness: autoBrightness
        )
        return session.run()
    }

    @MainActor
    private final class Session {
        let target: RampTarget
        let functions: DisplayServicesWriter.Functions
        let folder: URL
        let startSlider: Float
        let autoBrightness: String
        var records: [RampSmoothRecord] = []

        init(target: RampTarget, functions: DisplayServicesWriter.Functions, folder: URL, startSlider: Float, autoBrightness: String) {
            self.target = target
            self.functions = functions
            self.folder = folder
            self.startSlider = startSlider
            self.autoBrightness = autoBrightness
        }

        func run() -> Int32 {
            let seconds = RampSmoothPlan.recordSeconds
            Output.line("ramp-smooth 시작: 슬라이더 \(startSlider), 자동 밝기 \(autoBrightness). 기록 \(seconds)초. Ctrl-C로 멈추면 시작 값으로 되돌림")
            if autoBrightness == "켜짐" {
                Output.line("주의: 자동 밝기가 켜져 있어 슬라이더 값이 주변광에 따라 바뀔 수 있음")
            }
            let recorder = RampRecorder(
                target: target, folder: folder, seconds: seconds, command: command,
                stopRequested: { rampStopRequested.load(ordering: .relaxed) }
            )
            let clock = recorder.clock
            func at(_ ms: Double) -> UInt64 { clock.startNs + UInt64(max(ms, 0) * 1e6) }

            // 순서를 따라 호출한다. 멈춤 요청이 오면 거기서 그만두고 되돌린다.
            var completed = true
            for call in RampSmoothPlan.schedule() {
                guard waitUntil(at(call.offsetMs)) else {
                    completed = false
                    break
                }
                send(call.function, value: call.value, label: call.label)
            }
            if completed { completed = waitUntil(at(RampSmoothPlan.restoreMs)) }

            // 되돌림: 시작 값을 `Set`으로 쓰고, 1초 뒤 읽어 확인한다. 멈춤 요청이 와도 끝까지 한다.
            let restoreStatus = send(.set, value: startSlider, label: "restore")
            settle(seconds: 1)
            let verdict = RampSmoothReport.RestoreVerdict(
                wanted: startSlider,
                read: readRampSlider(function: target.sliderFunction, display: target.display).value,
                status: restoreStatus
            )
            Output.line(verdict.text)

            // 기록 끝까지 기다린 뒤 닫는다(멈춤 요청이면 바로).
            if completed { _ = waitUntil(clock.startNs + UInt64(seconds) * 1_000_000_000) }
            let result = recorder.finish(headline: declarationLine)

            RampFiles.write(
                lines: [RampSmoothCSV.header] + records.map { RampSmoothCSV.line($0, clock: clock) },
                to: folder.appendingPathComponent("calls.csv"), command: command
            )
            let extra = extraLines(verdict: verdict, completed: completed, result: result, folder: folder, clock: clock)
            for line in extra { RampFiles.append(line: line, to: folder.appendingPathComponent("summary.txt")) }
            Output.line("")
            for line in result.summaryLines + extra { Output.line(line) }
            return verdict.matches ? 0 : 1
        }

        /// 함수를 한 번 부르고 걸린 시간을 기록한다. 반환값(status)을 돌려준다.
        @discardableResult
        func send(_ which: RampSmoothFunction, value: Float, label: String) -> Int32 {
            // `Set`은 0–1, `Smooth`는 −1…1만 넘긴다. 계획의 값과 검사한 시작 값은 이미 범위 안이지만, 쓰기 직전에 한 번 더 막는다.
            guard which.allows(value) else { return -1 }
            let function = functions.function(which)
            let started = MachClock.nowNanoseconds()
            let status = function(target.display, value)
            let ended = MachClock.nowNanoseconds()
            records.append(RampSmoothRecord(startNs: started, endNs: ended, function: which, value: value, status: status, label: label))
            return status
        }

        func extraLines(
            verdict: RampSmoothReport.RestoreVerdict, completed: Bool, result: RampRecorder.Result, folder: URL, clock: RampClock
        ) -> [String] {
            var out = [""]
            out += RampSmoothReport.callLines(records)
            out.append("")
            out += tableLines(result: result, folder: folder, clock: clock)
            out.append("")
            out.append("## smooth 시험")
            out.append("분석에서 뺄 구간: t_ms 0–\(Int(RampSmoothPlan.analysisStartMs)) (첫 `Set`과 기다림)")
            out.append("시작 슬라이더: \(startSlider), 자동 밝기: \(autoBrightness)")
            if !completed { out.append("Ctrl-C로 멈춤. 순서를 다 하지 못함") }
            out.append(verdict.text)
            return out
        }

        /// `## Smooth 호출별` 표. 로그를 못 읽으면 `log_from`·`log_to`는 모두 `-`다.
        func tableLines(result: RampRecorder.Result, folder: URL, clock: RampClock) -> [String] {
            let calls = records.map {
                RampSmoothCallPoint(tMs: clock.milliseconds($0.startNs), function: $0.function, label: $0.label, value: $0.value)
            }
            let sliders = result.sliderRows.compactMap { row in
                row.reading.value.map { RampSliderPoint(tMs: clock.milliseconds(row.ns), value: $0) }
            }
            let logData = (try? Data(contentsOf: folder.appendingPathComponent("log.ndjson"))) ?? Data()
            let transitions = RampSmoothTable.transitions(fromNDJSON: logData, clock: clock)
            var lines = RampSmoothTable.lines(RampSmoothTable.rows(calls: calls, sliders: sliders, transitions: transitions))
            if transitions.isEmpty { lines.append("로그에서 smoothing brightness transition 줄을 하나도 못 찾음(log.ndjson 확인)") }
            return lines
        }

        // MARK: 기다리기

        /// `target`(MachClock ns)까지 런 루프를 돌리며 기다린다. 슬라이더 읽기 타이머가 메인 큐에서 돌아야 해서 잠들지 않는다.
        /// 호출 시각을 몇 ms 안에 맞추려고 2ms 이하로 끊어 돈다. 멈춤 요청이 오면 false.
        func waitUntil(_ target: UInt64) -> Bool {
            while true {
                if RampWait.stopRequested { return false }
                let now = MachClock.nowNanoseconds()
                if now >= target { return true }
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: min(Double(target - now) / 1e9, 0.002)))
            }
        }

        /// 멈춤 요청과 상관없이 초만큼 런 루프를 돈다(되돌린 뒤 값이 자리 잡길 기다림).
        func settle(seconds: Double) {
            let end = MachClock.nowNanoseconds() + UInt64(seconds * 1e9)
            while MachClock.nowNanoseconds() < end { RampWait.step() }
        }
    }
}
