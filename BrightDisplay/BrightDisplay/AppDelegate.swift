import AppIntegration
import AppKit

/// 앱이 뜨면 연결을 시작하고, 종료할 때 밝기를 되돌릴 시간을 번다. (R6 C1 Q12-2, P5)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }

    /// 엔진의 되돌리기 흔들기는 약 1초 걸리고 타이머로 돈다. 앱이 바로 끝나면 슬라이더를 되돌리는 단계가 사라진다.
    /// 그래서 `.terminateLater`로 "잠깐 기다려 달라"고 하고, 끝나면 `AppModel`이 `reply`한다.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.applicationShouldTerminate(sender)
    }
}
