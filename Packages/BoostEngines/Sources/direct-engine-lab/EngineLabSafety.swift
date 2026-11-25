import Carbon
import Foundation
import SystemBridge

/// 긴급 키 ⌃⌥⌘B와 SIGINT·SIGTERM 소스를 프로세스가 끝날 때까지 붙잡아 둔다. (P5, #46)
///
/// direct-lab `DirectSafety`와 같은 방식이다: 디스패치 신호 소스는 아무도 붙잡지 않으면 해제되어 신호를 받지 못하므로
/// (11-24 Run D), 설치한 객체를 타입 속성에 강하게 붙잡은 뒤에야 신호의 기본 동작을 끈다.
@MainActor
final class EngineLabSafety {
    private(set) static var installed: EngineLabSafety?

    let hotKey: EmergencyHotKey
    let signalSources: [any DispatchSourceSignal]

    private init(hotKey: EmergencyHotKey, signalSources: [any DispatchSourceSignal]) {
        self.hotKey = hotKey
        self.signalSources = signalSources
    }

    /// 긴급 키 등록이 실패하면 신호는 건드리지 않고 OSStatus를 돌려준다(성공은 noErr).
    static func install(
        signals: [Int32] = [SIGINT, SIGTERM],
        registerHotKey: (EmergencyHotKey, @escaping @MainActor () -> Void) -> OSStatus = { $0.register(onPress: $1) },
        onHotKey: @escaping @MainActor () -> Void,
        onSignal: @escaping @MainActor (Int32) -> Void
    ) -> OSStatus {
        let hotKey = EmergencyHotKey()
        let status = registerHotKey(hotKey, onHotKey)
        guard status == noErr else { return status }

        let sources: [any DispatchSourceSignal] = signals.map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { onSignal(number) } }
            source.resume()
            return source
        }
        installed = EngineLabSafety(hotKey: hotKey, signalSources: sources)
        for number in signals {
            signal(number, SIG_IGN)
        }
        return noErr
    }
}
