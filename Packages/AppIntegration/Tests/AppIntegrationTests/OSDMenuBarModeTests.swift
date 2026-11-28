import CoreGraphics
import Foundation
import Testing
@testable import AppIntegration

// MARK: - 규칙: 화면 가운데에 뜨는 때 (#86)

@Suite("OSD 가운데 규칙")
struct OSDCentersOnScreenTests {
    /// `docs/research/native-osd.md`의 표. 설정 4가지 × 데스크탑/전체 화면.
    /// (이름, `_HIHideMenuBar`, `AppleMenuBarVisibleInFullscreen`, 데스크탑에서 가운데, 전체 화면에서 가운데)
    static let table: [(String, Bool?, Bool?, Bool, Bool)] = [
        ("전체 화면에서만(기본)", false, false, false, true),
        ("전체 화면에서만(키 없음)", nil, nil, false, true),
        ("항상", true, false, true, true),
        ("항상(두 번째 키 없음)", true, nil, true, true),
        ("안 함", false, true, false, false),
        ("데스크탑에서만", true, true, true, false),
    ]

    @Test("표의 설정 4가지: 데스크탑과 전체 화면", arguments: table)
    func matchesTable(row: (String, Bool?, Bool?, Bool, Bool)) {
        let (name, hides, shows, onDesktop, onFullScreen) = row
        #expect(OSDGeometry.centersOnScreen(isFullScreen: false, hidesOnDesktop: hides, showsInFullScreen: shows) == onDesktop, "\(name) 데스크탑")
        #expect(OSDGeometry.centersOnScreen(isFullScreen: true, hidesOnDesktop: hides, showsInFullScreen: shows) == onFullScreen, "\(name) 전체 화면")
    }

    @Test("권한이 없어 전체 화면을 못 읽으면(nil) 데스크탑으로 본다")
    func unreadableFullScreenCountsAsDesktop() {
        for hides in [false, true] {
            for shows in [false, true] {
                #expect(
                    OSDGeometry.centersOnScreen(isFullScreen: nil, hidesOnDesktop: hides, showsInFullScreen: shows)
                        == OSDGeometry.centersOnScreen(isFullScreen: false, hidesOnDesktop: hides, showsInFullScreen: shows)
                )
            }
        }
        #expect(!OSDGeometry.centersOnScreen(isFullScreen: nil, hidesOnDesktop: nil, showsInFullScreen: nil))
    }

    @Test("키가 없으면(nil) false로 본다: 전체 화면이면 가운데, 데스크탑이면 오른쪽")
    func missingKeysCountAsFalse() {
        #expect(OSDGeometry.centersOnScreen(isFullScreen: true, hidesOnDesktop: nil, showsInFullScreen: nil))
        #expect(!OSDGeometry.centersOnScreen(isFullScreen: false, hidesOnDesktop: nil, showsInFullScreen: nil))
        // 전체 화면 규칙은 데스크탑 설정을 보지 않고, 데스크탑 규칙은 전체 화면 설정을 보지 않는다.
        #expect(OSDGeometry.centersOnScreen(isFullScreen: true, hidesOnDesktop: nil, showsInFullScreen: false))
        #expect(!OSDGeometry.centersOnScreen(isFullScreen: true, hidesOnDesktop: false, showsInFullScreen: true))
        #expect(!OSDGeometry.centersOnScreen(isFullScreen: false, hidesOnDesktop: nil, showsInFullScreen: false))
    }
}

// MARK: - 자리: 화면 가운데

@Suite("OSD 화면 가운데 자리")
struct OSDScreenCenterFrameTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let size = OSDGeometry.defaultCapsuleSize

    @Test("가로 가운데는 화면 가운데, 세로는 항목 아래일 때와 같다(위에서 75pt)")
    func centered() {
        let result = OSDGeometry.windowFrame(placement: .screenCenter, screenFrame: screen, capsuleSize: size)
        #expect(result.method == .center)
        #expect(result.frame.midX == screen.midX)
        #expect(result.frame.midX == 864)
        #expect(result.frame.midY == screen.maxY - 75)
        #expect(result.frame.size == size)
        let anchored = OSDGeometry.windowFrame(placement: .anchor(CGRect(x: 1500, y: 1095, width: 30, height: 22)), screenFrame: screen, capsuleSize: size)
        #expect(result.frame.midY == anchored.frame.midY)
    }

    @Test("캡슐 너비 240과 400 모두 가운데는 화면 가운데")
    func wideCapsuleStaysCentered() {
        for width in [240.0, 400.0] {
            let result = OSDGeometry.windowFrame(placement: .screenCenter, screenFrame: screen, capsuleSize: CGSize(width: width, height: 60))
            #expect(result.frame.midX == screen.midX, "너비 \(width)")
            #expect(result.frame.minX >= screen.minX + OSDGeometry.screenEdgeInset)
        }
    }

    @Test("가장자리 자르기는 그대로 적용된다: 캡슐이 안 들어가는 좁은 화면, 딱 맞는 화면")
    func narrowScreenClamp() {
        // 너비 400 캡슐은 화면 너비 422가 최소다(양쪽 11pt). 그 아래면 자르기 범위가 비어 화면 가운데에 둔다.
        let tiny = CGRect(x: 100, y: 0, width: 300, height: 600)
        let result = OSDGeometry.windowFrame(placement: .screenCenter, screenFrame: tiny, capsuleSize: CGSize(width: 400, height: 60))
        #expect(result.method == .center)
        #expect(result.frame.midX == tiny.midX)
        // 너비 422면 양쪽 11pt 여백이 딱 맞는다.
        let roomy = OSDGeometry.windowFrame(placement: .screenCenter, screenFrame: CGRect(x: 100, y: 0, width: 422, height: 600), capsuleSize: CGSize(width: 400, height: 60))
        #expect(roomy.frame.minX == 100 + OSDGeometry.screenEdgeInset)
    }

    @Test("원점이 (0,0)이 아닌 둘째 화면: 그 화면의 가운데")
    func offsetScreen() {
        let second = CGRect(x: 1728, y: -200, width: 1920, height: 1080)
        let result = OSDGeometry.windowFrame(placement: .screenCenter, screenFrame: second, capsuleSize: size)
        #expect(result.frame.midX == second.midX)
        #expect(result.frame.midX == 2688)
        #expect(result.frame.midY == second.maxY - 75)
        #expect(result.frame.midY == 805)
    }

    @Test("방법: 항목을 썼으면 anchor, 못 읽었거나 다른 화면이면 fixed")
    func methods() {
        let item = CGRect(x: 1500, y: 1095, width: 30, height: 22)
        let other = CGRect(x: 2000, y: 1095, width: 30, height: 22)
        #expect(OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: size).method == .anchor)
        #expect(OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: size).method == .fixed)
        #expect(OSDGeometry.windowFrame(placement: .anchor(other), screenFrame: screen, capsuleSize: size).method == .fixed)
    }
}

// MARK: - 읽기: 설정 값

@Suite("메뉴 막대 설정 읽기")
@MainActor
struct SystemMenuBarModeReaderTests {
    /// 이 기기의 전역 설정에 영향받지 않게 시험 전용 키를 쓴다.
    private func withDefaults(_ body: (UserDefaults, String) -> Void) {
        let suite = "osd-menubar-mode-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults, "test-key-\(UUID().uuidString)")
    }

    @Test("키가 없으면 nil")
    func missing() {
        withDefaults { defaults, key in
            #expect(SystemMenuBarModeReader.bool(defaults, key) == nil)
        }
    }

    @Test("불 값과 0/1 숫자를 읽는다")
    func booleansAndNumbers() {
        withDefaults { defaults, key in
            defaults.set(true, forKey: key)
            #expect(SystemMenuBarModeReader.bool(defaults, key) == true)
            defaults.set(false, forKey: key)
            #expect(SystemMenuBarModeReader.bool(defaults, key) == false)
            defaults.set(1, forKey: key)
            #expect(SystemMenuBarModeReader.bool(defaults, key) == true)
            defaults.set(0, forKey: key)
            #expect(SystemMenuBarModeReader.bool(defaults, key) == false)
        }
    }

    @Test("숫자가 아닌 값(문자열)은 nil")
    func wrongType() {
        withDefaults { defaults, key in
            defaults.set("1", forKey: key)
            #expect(SystemMenuBarModeReader.bool(defaults, key) == nil)
        }
    }

    @Test("읽는 키 이름")
    func keyNames() {
        #expect(SystemMenuBarModeReader.hideOnDesktopKey == "_HIHideMenuBar")
        #expect(SystemMenuBarModeReader.showInFullScreenKey == "AppleMenuBarVisibleInFullscreen")
    }

    @Test("읽기만 한다: 읽어도 값이 생기지 않는다")
    func readingDoesNotWrite() {
        withDefaults { defaults, key in
            _ = SystemMenuBarModeReader.bool(defaults, key)
            #expect(defaults.object(forKey: key) == nil)
        }
    }
}

// MARK: - BrightnessOSD: 보이기 시작할 때 자리를 정한다

@MainActor
private final class FakeModeReader: MenuBarModeReading {
    var fullScreen: Bool?
    var hides: Bool?
    var shows: Bool?
    private(set) var fullScreenQueries: [CGRect] = []

    func frontmostWindowIsFullScreen(on screenFrame: CGRect) -> Bool? {
        fullScreenQueries.append(screenFrame)
        return fullScreen
    }

    var hidesMenuBarOnDesktop: Bool? { hides }
    var showsMenuBarInFullScreen: Bool? { shows }
}

@MainActor
private final class FakeAnchorReader: MenuBarAnchorReading {
    /// 손쉬운 사용 좌표(왼쪽 위 원점). 화면 맨 위에 붙은 30 × 24 항목, 가운데 x는 1515다.
    var items: [MenuBarItemInfo] = [
        MenuBarItemInfo(identifier: "com.apple.menuextra.controlcenter", frame: CGRect(x: 1500, y: 0, width: 30, height: 24))
    ]
    private(set) var readCount = 0

    func readItems() -> Result<[MenuBarItemInfo], MenuBarAnchorFailure> {
        readCount += 1
        return .success(items)
    }
}

@Suite("OSD 자리 정하기")
@MainActor
struct BrightnessOSDPlacementTests {
    static let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    @MainActor
    private struct Rig {
        let osd: BrightnessOSD
        let scheduler: FakeScheduler
        let mode: FakeModeReader
        let anchors: FakeAnchorReader

        /// 막대를 보이고 나타나기 시작할 때까지 시계를 움직인다.
        func showAndAppear() {
            osd.show(OSDBar(position: 1))
            scheduler.advance(OSDPhaseMachine.Timing.instant.appearDelay)
        }
    }

    /// 동작 줄이기로 애니메이션 없이(display link 없이) 돌린다.
    private func makeRig(screen: CGRect = BrightnessOSDPlacementTests.screen) -> Rig {
        let scheduler = FakeScheduler()
        let mode = FakeModeReader()
        let anchors = FakeAnchorReader()
        let osd = BrightnessOSD(
            appearance: OSDAppearance(),
            scheduler: scheduler,
            anchorReader: anchors,
            modeReader: mode,
            targetScreen: { _ in OSDTargetScreen(frame: screen, primaryHeight: screen.height) },
            accessibility: { OSDAccessibility(reduceMotion: true) }
        )
        return Rig(osd: osd, scheduler: scheduler, mode: mode, anchors: anchors)
    }

    @Test("전체 화면 + 기본 설정 → 화면 가운데. 제어 센터 항목은 읽지 않는다")
    func fullScreenDefaultCenters() {
        let rig = makeRig()
        rig.mode.fullScreen = true
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == Self.screen.midX)
        #expect(rig.osd.window.baseFrame.midY == Self.screen.maxY - 75)
        #expect(rig.anchors.readCount == 0)
        #expect(rig.mode.fullScreenQueries == [Self.screen])
        rig.osd.hide()
    }

    @Test("데스크탑 + 기본 설정 → 제어 센터 항목 아래")
    func desktopDefaultUsesItem() {
        let rig = makeRig()
        rig.mode.fullScreen = false
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == 1515)
        #expect(rig.osd.window.baseFrame.midY == Self.screen.maxY - 75)
        #expect(rig.anchors.readCount == 1)
        rig.osd.hide()
    }

    @Test("막대 자동 숨김 '항상'이면 데스크탑에서도 가운데")
    func alwaysHideCentersOnDesktop() {
        let rig = makeRig()
        rig.mode.fullScreen = false
        rig.mode.hides = true
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == Self.screen.midX)
        #expect(rig.anchors.readCount == 0)
        rig.osd.hide()
    }

    @Test("전체 화면에서 막대를 보이게 하는 설정이면 전체 화면에서도 항목 아래")
    func showsInFullScreenUsesItem() {
        let rig = makeRig()
        rig.mode.fullScreen = true
        rig.mode.shows = true
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == 1515)
        rig.osd.hide()
    }

    @Test("권한이 없어 전체 화면을 못 읽으면(nil) 지금처럼 항목 아래")
    func unreadableFullScreenUsesItem() {
        let rig = makeRig()
        rig.mode.fullScreen = nil
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == 1515)
        rig.osd.hide()
    }

    @Test("원점이 (0,0)이 아닌 둘째 화면에서도 그 화면 가운데")
    func offsetScreenCenter() {
        let second = CGRect(x: 1728, y: -200, width: 1920, height: 1080)
        let rig = makeRig(screen: second)
        rig.mode.fullScreen = true
        rig.showAndAppear()
        #expect(rig.osd.window.baseFrame.midX == second.midX)
        #expect(rig.osd.window.baseFrame.midY == second.maxY - 75)
        #expect(rig.mode.fullScreenQueries == [second])
        rig.osd.hide()
    }

    @Test("보이는 중 다시 show: 읽지 않고 자리도 안 바뀐다")
    func visibleShowKeepsPlacement() {
        let rig = makeRig()
        rig.mode.fullScreen = true
        rig.showAndAppear()
        let placed = rig.osd.window.baseFrame
        #expect(placed.midX == Self.screen.midX)

        // 떠 있는 동안 상태가 바뀌어도(전체 화면을 나감) 같은 자리에 머문다.
        rig.mode.fullScreen = false
        rig.osd.show(OSDBar(position: 1.5))
        rig.scheduler.advance(OSDPhaseMachine.Timing.instant.appearDelay)
        #expect(rig.osd.window.baseFrame == placed)
        #expect(rig.mode.fullScreenQueries.count == 1)
        #expect(rig.anchors.readCount == 0)
        rig.osd.hide()
    }

    @Test("사라지는 중 다시 show: 자리는 그대로, 완전히 사라진 뒤 다시 보이면 새로 정한다")
    func disappearingShowKeepsPlacement() {
        let rig = makeRig()
        rig.mode.fullScreen = true
        rig.showAndAppear()
        let placed = rig.osd.window.baseFrame

        // 머묾이 끝나 사라지는 중(80ms)에 다시 누른다.
        rig.scheduler.advance(OSDPhaseMachine.Timing.instant.hold)
        rig.mode.fullScreen = false
        rig.osd.show(OSDBar(position: 1.5))
        #expect(rig.osd.window.baseFrame == placed)
        #expect(rig.mode.fullScreenQueries.count == 1)

        // 다 사라진 뒤에는 처음부터다: 이번에는 데스크탑이라 항목 아래.
        rig.scheduler.advance(.seconds(3))
        rig.osd.show(OSDBar(position: 1))
        rig.scheduler.advance(OSDPhaseMachine.Timing.instant.appearDelay)
        #expect(rig.osd.window.baseFrame.midX == 1515)
        #expect(rig.mode.fullScreenQueries.count == 2)
        rig.osd.hide()
    }
}
