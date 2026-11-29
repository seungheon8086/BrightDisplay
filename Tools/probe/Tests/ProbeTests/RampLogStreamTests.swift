import Foundation
import Testing
@testable import probe

@Suite("ramp log stream 조기 종료 판단")
struct RampLogStreamTests {
    @Test("멈춤을 요청받기 전에 끝났으면 신호든 코드든 조기 종료")
    func beforeRequest() {
        #expect(RampLogStream.isEarlyExit(stopRequested: false, reason: .uncaughtSignal))
        #expect(RampLogStream.isEarlyExit(stopRequested: false, reason: .exit))
    }

    @Test("멈춤을 요청받은 뒤 신호로 끝난 것(터미널 Ctrl-C가 함께 간 경우)은 조기 종료가 아니다")
    func signalAfterRequest() {
        #expect(!RampLogStream.isEarlyExit(stopRequested: true, reason: .uncaughtSignal))
    }

    @Test("멈춤을 요청받은 뒤라도 코드로 끝났으면 조기 종료")
    func exitCodeAfterRequest() {
        #expect(RampLogStream.isEarlyExit(stopRequested: true, reason: .exit))
    }
}
