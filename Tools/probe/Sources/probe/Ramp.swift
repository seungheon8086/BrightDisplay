import Foundation

/// `probe ramp [초]`: 밝기가 바뀔 때 백라이트 지시(`IOMFBBrightnessLevel`)가 언제, 몇 번에, 어떤 모양으로 바뀌는지 시간순으로 남긴다. (#88)
///
/// 읽기만 한다. 레지스트리·슬라이더에 쓰지 않고, 키를 삼키거나 바꾸지 않는다.
/// 기록은 저장소 밖 `~/bright-data/probe-ramp/<yyyyMMdd-HHmmss>/`에만 쓴다:
/// `run.txt`, `levels.csv`, `slider.csv`, `keys.csv`, `log.ndjson`, `log-stderr.txt`, `summary.txt`.
/// 읽는 법과 한계는 `docs/research/brightness-ramp.md`.
@MainActor
enum Ramp {
    static func run(seconds: Int) -> Int32 {
        // 1. 내장 디스플레이와 AppleCLCD2 항목을 한 번만 찾는다.
        guard let target = RampTarget.find(command: "ramp") else { return 1 }
        guard let folder = RampFiles.makeFolder(command: "ramp") else { return 1 }
        installRampStopSignals()

        // 2–3. 키 탭, 로그, 읽기를 시작하고 run.txt를 쓴다. (`RampRecorder`)
        let recorder = RampRecorder(
            target: target, folder: folder, seconds: seconds, command: "ramp",
            stopRequested: { rampStopRequested.load(ordering: .relaxed) }
        )
        Output.line("지금부터 \(seconds)초 기록. 밝기 키를 누르세요. Ctrl-C로 일찍 끝냄")

        // 메인 런 루프를 돌려 슬라이더 타이머(메인 큐)를 처리한다. 키 탭은 자기 스레드에서 돈다.
        // 타이머를 하나 걸어 두어, 처리할 입력원이 없어도 run(mode:before:)이 바로 돌아오지 않게 한다.
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in }
        let endNs = recorder.clock.startNs + UInt64(seconds) * 1_000_000_000
        while !rampStopRequested.load(ordering: .relaxed), MachClock.nowNanoseconds() < endNs {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        keepAlive.invalidate()

        // 4. 모두 멈추고 저장한다. 신호로 끝나도 같은 순서다.
        let summary = recorder.finish().summaryLines
        Output.line("")
        for line in summary { Output.line(line) }
        return 0
    }
}
