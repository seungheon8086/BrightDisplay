import AppKit

/// `state [초]`: 앱이 공개 API로 "전체 화면이다", "메뉴 막대가 가려져 있다"를 알 수 있는 신호를 찾으려고
/// 후보 값들을 상태별로 기록한다. 읽기만 한다. 키·밝기·설정·화면을 건드리지 않고 창도 띄우지 않는다.
extension Lab {
    func watchState(seconds: Double) async {
        let trusted = AXIsProcessTrusted()
        record(EventLog.Row(event: "state-start", detail: "seconds=\(seconds) interval=0.25 accessibilityTrusted=\(trusted)"))
        Console.line("state \(Self.trimmed(seconds))초: 0.25초마다 읽어 바뀐 값만 낸다. 손쉬운 사용 권한: \(trusted ? "있음" : "없음(맨 앞 앱·제어 센터 값은 읽기 실패로 남는다)")")
        if trusted == false {
            Console.line("  권한이 필요하면 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 터미널을 허용한 뒤 터미널을 다시 시작하라")
        }
        Console.line("지금 전체 화면 앱으로 가거나 메뉴 막대 설정을 바꿔 보라")

        var changeRows = 0
        let watcher = StateWatcher { [self] changes, elapsed, isInitial in
            changeRows += 1
            let text = StateDiff.line(changes)
            let stamp = isInitial ? "시작" : String(format: "+%.2f초", elapsed)
            record(EventLog.Row(event: "state", detail: (isInitial ? "initial " : "") + text))
            Console.line("[\(stamp)] \(text)")
        }
        await watcher.run(seconds: seconds)
        record(EventLog.Row(event: "state-done", detail: "rows=\(changeRows)"))
        Console.line("state 끝: 줄 \(changeRows)개(시작 포함). 기록: \(log.url.path)")
    }
}
