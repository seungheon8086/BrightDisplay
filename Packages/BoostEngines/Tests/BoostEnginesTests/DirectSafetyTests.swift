import Carbon
import Foundation
import SystemBridge
import Testing
@testable import direct_lab

/// 신호 소스와 긴급 키가 설치 함수가 끝난 뒤에도 살아 있는지 (#34, 11-24 Run D)
///
/// 실제 신호와 키는 보내지 않는다. 신호는 SIGINT·SIGTERM 대신 테스트 프로세스에 영향이 없는 SIGUSR2를 쓰고,
/// 긴급 키는 실제 전역 단축키를 등록하지 않는 가짜 등록 함수로 바꿔 넣는다.
@Suite("direct-lab 안전 장치 수명", .serialized)
@MainActor
struct DirectSafetyTests {
    private struct WeakRefs {
        weak var safety: DirectSafety?
        weak var hotKey: EmergencyHotKey?
        var sources: [Weak] = []
    }

    private struct Weak {
        weak var value: AnyObject?
    }

    /// 시작 절차처럼 지역 범위 안에서 설치하고, 약한 참조만 들고 나온다.
    private func installInLocalScope(status: OSStatus) -> (OSStatus, WeakRefs) {
        var refs = WeakRefs()
        let result = DirectSafety.install(
            signals: [SIGUSR2],
            registerHotKey: { hotKey, _ in
                refs.hotKey = hotKey
                return status
            },
            onHotKey: {},
            onSignal: { _ in }
        )
        refs.safety = DirectSafety.installed
        refs.sources = (DirectSafety.installed?.signalSources ?? []).map { Weak(value: $0 as AnyObject) }
        return (result, refs)
    }

    @Test("설치 함수가 돌아온 뒤에도 신호 소스와 긴급 키가 살아 있다")
    func keepsHandlesAlive() {
        let (status, refs) = installInLocalScope(status: noErr)
        #expect(status == noErr)
        #expect(refs.safety != nil)
        #expect(refs.hotKey != nil)
        #expect(refs.sources.count == 1)
        #expect(refs.sources.allSatisfy { $0.value != nil })
        #expect(refs.sources.allSatisfy { ($0.value as? any DispatchSourceSignal)?.isCancelled == false })
    }

    @Test("긴급 키 등록이 실패하면 설치하지 않고 상태를 돌려준다")
    func hotKeyFailureInstallsNothing() {
        let before = DirectSafety.installed
        let (status, refs) = installInLocalScope(status: OSStatus(eventHotKeyExistsErr))
        #expect(status == OSStatus(eventHotKeyExistsErr))
        #expect(DirectSafety.installed === before)
        #expect(refs.hotKey == nil)
    }
}
