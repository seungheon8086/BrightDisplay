import Carbon
import Foundation
import SystemBridge

/// direct-lab의 긴급 키 ⌃⌥⌘B와 SIGINT·SIGTERM 소스를 프로세스가 끝날 때까지 붙잡아 둔다. (P5, #34)
///
/// 디스패치 신호 소스는 아무도 붙잡지 않으면 해제되고, 해제되면 신호를 받지 못한다.
/// 기본 동작은 `SIG_IGN`으로 꺼 두므로, 소스가 사라지면 Ctrl+C·SIGTERM이 그냥 무시된다(11-24 Run D).
/// 그래서 설치한 객체를 타입 속성 `installed`에 강하게 붙잡는다.
@MainActor
final class DirectSafety {
    /// 설치된 안전 장치. 프로세스가 끝날 때까지 놓지 않는다.
    private(set) static var installed: DirectSafety?

    let hotKey: EmergencyHotKey
    let signalSources: [any DispatchSourceSignal]

    private init(hotKey: EmergencyHotKey, signalSources: [any DispatchSourceSignal]) {
        self.hotKey = hotKey
        self.signalSources = signalSources
    }

    /// 긴급 키를 등록하고 신호 소스를 만든 뒤, `installed`에 붙잡고 나서 신호의 기본 동작을 끈다.
    /// 긴급 키 등록이 실패하면 신호는 건드리지 않고 OSStatus를 돌려준다(성공은 noErr).
    /// - Parameters:
    ///   - signals: 받을 신호. 실제 도구는 SIGINT, SIGTERM이다. 테스트는 다른 신호를 넘긴다.
    ///   - registerHotKey: 긴급 키 등록. 테스트는 실제 전역 단축키를 등록하지 않으려고 바꿔 넣는다.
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
        installed = DirectSafety(hotKey: hotKey, signalSources: sources)

        // 붙잡은 뒤에야 기본 동작(즉시 종료)을 끈다. 이제 신호는 위 소스가 받는다.
        for number in signals {
            signal(number, SIG_IGN)
        }
        return noErr
    }
}
