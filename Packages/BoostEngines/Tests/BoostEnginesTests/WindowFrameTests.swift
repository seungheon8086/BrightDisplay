import CoreGraphics
import Testing
@testable import BoostEngines

/// 흰 화면 시험 옵션 `--inset`의 창 크기 계산. 화면을 띄우지 않는 순수 함수만 본다. (#22)
@Suite("창 크기 계산")
struct WindowFrameTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    @Test("inset 0은 덮는 범위 그대로")
    func noInset() {
        #expect(WindowOverlaySystem.windowFrame(screenFrame: screen, area: .full, inset: false) == screen)
        #expect(WindowOverlaySystem.windowFrame(screenFrame: screen, area: .left, inset: false)
            == CGRect(x: 0, y: 0, width: 864, height: 1117))
    }

    @Test("inset 1은 가장자리마다 1pt씩 작게")
    func withInset() {
        #expect(WindowOverlaySystem.windowFrame(screenFrame: screen, area: .full, inset: true)
            == CGRect(x: 1, y: 1, width: 1726, height: 1115))
        #expect(WindowOverlaySystem.windowFrame(screenFrame: screen, area: .left, inset: true)
            == CGRect(x: 1, y: 1, width: 862, height: 1115))
    }

    @Test("왼쪽 절반의 너비는 내림하고, 그 범위에서 inset을 뺀다")
    func oddWidthRoundsDownBeforeInset() {
        let odd = CGRect(x: 0, y: 0, width: 1727, height: 1117)
        #expect(WindowOverlaySystem.windowFrame(screenFrame: odd, area: .left, inset: false).width == 863)
        #expect(WindowOverlaySystem.windowFrame(screenFrame: odd, area: .left, inset: true).width == 861)
    }

    @Test("화면 원점이 0이 아니어도 원점 기준으로 줄인다")
    func offsetOrigin() {
        let shifted = CGRect(x: -1728, y: 40, width: 1728, height: 1117)
        #expect(WindowOverlaySystem.windowFrame(screenFrame: shifted, area: .full, inset: true)
            == CGRect(x: -1727, y: 41, width: 1726, height: 1115))
        #expect(WindowOverlaySystem.windowFrame(screenFrame: shifted, area: .left, inset: true)
            == CGRect(x: -1727, y: 41, width: 862, height: 1115))
    }
}
