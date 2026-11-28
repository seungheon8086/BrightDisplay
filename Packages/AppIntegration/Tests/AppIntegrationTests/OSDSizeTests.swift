import AppKit
import SystemBridge
import Testing
@testable import AppIntegration

// OSD 캡슐 너비·높이 설정 (#75)

// MARK: - 저장

@Suite("OSD 캡슐 크기 설정값")
struct OSDCapsuleSizeSettingTests {
    private func decode(_ json: String) throws -> OSDAppearance {
        try JSONDecoder().decode(OSDAppearance.self, from: Data(json.utf8))
    }

    @Test("기본값은 305 × 60, 범위는 너비 240–400, 높이 40–90")
    func defaults() {
        let a = OSDAppearance()
        #expect(a.capsuleWidth == 305 && a.capsuleHeight == 60)
        #expect(a.capsuleSize == CGSize(width: 305, height: 60))
        #expect(OSDAppearance.capsuleWidthRange == 240...400)
        #expect(OSDAppearance.capsuleHeightRange == 40...90)
        #expect(OSDGeometry.defaultCapsuleSize == a.capsuleSize)
    }

    @Test("크기 키가 없는 예전 저장값은 기본 크기로 읽힌다")
    func oldJSONWithoutSize() throws {
        let a = try decode(#"{"glass": "regular", "tint": 0.5, "rim": {"width": 2}, "screen": "mouseScreen"}"#)
        #expect(a.capsuleSize == CGSize(width: 305, height: 60))
        #expect(a.glass == .regular && a.tint == 0.5 && a.screen == .mouseScreen)
        #expect(try decode("{}") == OSDAppearance())
    }

    @Test("범위 안의 값(경계 포함)은 그대로 읽는다")
    func inRange() throws {
        for (width, height) in [(240.0, 40.0), (400.0, 90.0), (305.5, 60.5), (350.0, 75.0)] {
            let a = try decode(#"{"capsuleWidth": \#(width), "capsuleHeight": \#(height)}"#)
            #expect(a.capsuleWidth == width && a.capsuleHeight == height, "\(width) × \(height)")
        }
    }

    @Test("범위 밖 값은 자르지 않고 기본값으로 읽는다. 다른 쪽 값은 그대로다")
    func outOfRangeUsesDefault() throws {
        for width in [239.9, 400.1, 0, -305, 1e9] {
            let a = try decode(#"{"capsuleWidth": \#(width), "capsuleHeight": 80}"#)
            #expect(a.capsuleWidth == 305, "너비 \(width)")
            #expect(a.capsuleHeight == 80)
        }
        for height in [39.9, 90.1, 0, -60, 1e9] {
            let a = try decode(#"{"capsuleWidth": 260, "capsuleHeight": \#(height)}"#)
            #expect(a.capsuleHeight == 60, "높이 \(height)")
            #expect(a.capsuleWidth == 260)
        }
    }

    @Test("숫자가 아닌 저장값은 그 키만 기본값이다")
    func notANumber() throws {
        for bad in [#""wide""#, #""305""#, "null", "true", "[1]", #"{"a": 1}"#] {
            let a = try decode(#"{"capsuleWidth": \#(bad), "capsuleHeight": \#(bad), "tint": 0.5}"#)
            #expect(a.capsuleSize == CGSize(width: 305, height: 60), "\(bad)")
            #expect(a.tint == 0.5)
        }
    }

    @Test("JSON 왕복. 기본 크기도 키로 저장된다")
    func roundTrip() throws {
        let custom = OSDAppearance(capsuleWidth: 312.5, capsuleHeight: 58)
        let data = try JSONEncoder().encode(custom)
        #expect(try JSONDecoder().decode(OSDAppearance.self, from: data) == custom)
        let text = String(decoding: try JSONEncoder().encode(OSDAppearance()), as: UTF8.self)
        #expect(text.contains("capsuleWidth") && text.contains("capsuleHeight"))
    }

    @Test("크기만 기본으로 돌리고 재질·나머지는 그대로 둔다")
    func resetCapsuleSizeOnly() {
        var a = OSDAppearance(glass: .regular, tint: 0.7, screen: .menuBarScreen, capsuleWidth: 380, capsuleHeight: 45)
        #expect(!a.capsuleSizeIsDefault)
        a.resetCapsuleSize()
        #expect(a.capsuleSizeIsDefault)
        #expect(a.capsuleSize == CGSize(width: 305, height: 60))
        #expect(a.glass == .regular && a.tint == 0.7 && a.screen == .menuBarScreen)
    }

    @Test("한 쪽만 달라도 기본 크기가 아니다")
    func eitherDiffers() {
        #expect(OSDAppearance().capsuleSizeIsDefault)
        #expect(!OSDAppearance(capsuleWidth: 305.5).capsuleSizeIsDefault)
        #expect(!OSDAppearance(capsuleHeight: 59.5).capsuleSizeIsDefault)
    }

    @Test("재질 기본으로는 크기를 건드리지 않고, 크기는 재질 기본 여부에 영향을 주지 않는다")
    func materialResetKeepsSize() {
        var a = OSDAppearance(glass: .regular, tint: 0.7, capsuleWidth: 380, capsuleHeight: 45)
        #expect(!a.materialIsDefault)
        a.resetMaterial()
        #expect(a.capsuleSize == CGSize(width: 380, height: 45))
        #expect(a.materialIsDefault)
        #expect(OSDAppearance(capsuleWidth: 380, capsuleHeight: 45).materialIsDefault)
    }
}

// MARK: - 배치 계산

@Suite("OSD 캡슐 크기별 배치")
struct OSDCapsuleSizeGeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    static let sizes: [CGSize] = [
        CGSize(width: 240, height: 40), CGSize(width: 240, height: 90), CGSize(width: 305, height: 60),
        CGSize(width: 400, height: 40), CGSize(width: 400, height: 90), CGSize(width: 317.5, height: 63.5),
    ]

    @Test("막대 틀: 너비만 캡슐 너비를 따르고 왼쪽 위치·오른쪽 여백·두께는 그대로, 세로 가운데", arguments: sizes)
    func barFrame(size: CGSize) {
        let frame = OSDGeometry.barFrame(capsuleSize: size)
        #expect(abs(frame.minX - (18 + OSDGeometry.iconSide + 10)) < 1e-9)
        #expect(abs(size.width - frame.maxX - 30.5) < 1e-9)
        #expect(frame.height == 4.5)
        #expect(abs(frame.midY - size.height / 2) < 1e-9)
        #expect(frame.width > 0)
    }

    @Test("막대 너비 차이는 캡슐 너비 차이와 같다")
    func barWidthFollowsWidth() {
        let narrow = OSDGeometry.barFrame(capsuleSize: CGSize(width: 240, height: 60))
        let wide = OSDGeometry.barFrame(capsuleSize: CGSize(width: 400, height: 60))
        #expect(abs((wide.width - narrow.width) - 160) < 1e-9)
        // 높이는 막대 너비를 바꾸지 않는다
        let tall = OSDGeometry.barFrame(capsuleSize: CGSize(width: 240, height: 90))
        #expect(tall.width == narrow.width && tall.minX == narrow.minX)
    }

    @Test("기본 크기의 막대 틀은 전과 같다(오른쪽 끝 274.5)")
    func barFrameDefault() {
        let frame = OSDGeometry.barFrame(capsuleSize: OSDGeometry.defaultCapsuleSize)
        #expect(abs(frame.maxX - 274.5) < 1e-9)
    }

    @Test("아이콘 틀: 왼쪽 여백 18, 크기는 그대로, 세로 가운데", arguments: sizes)
    func iconFrame(size: CGSize) {
        let frame = OSDGeometry.iconFrame(capsuleSize: size)
        #expect(frame.minX == 18)
        #expect(frame.size == CGSize(width: OSDGeometry.iconSide, height: OSDGeometry.iconSide))
        #expect(abs(frame.midY - size.height / 2) < 1e-9)
    }

    @Test("모서리 반지름은 높이의 절반")
    func cornerRadius() {
        #expect(OSDGeometry.cornerRadius(capsuleSize: CGSize(width: 305, height: 60)) == 30)
        #expect(OSDGeometry.cornerRadius(capsuleSize: CGSize(width: 240, height: 40)) == 20)
        #expect(OSDGeometry.cornerRadius(capsuleSize: CGSize(width: 400, height: 90)) == 45)
    }

    @Test("최소·최대 크기(모서리 조합 전부)에서도 막대가 16칸을 돌려주고 칸 너비가 0보다 크다")
    func cellsAtExtremes() {
        let corners = [240.0, 400.0].flatMap { width in [40.0, 90.0].map { CGSize(width: width, height: $0) } }
        for size in corners {
            let frame = OSDGeometry.barFrame(capsuleSize: size)
            let cells = OSDGeometry.cells(barWidth: frame.width, bar: OSDBar(position: 1.5))
            #expect(cells.count == 16, "\(size)")
            #expect(cells.allSatisfy { $0.width > 0 }, "\(size)")
            #expect(abs(cells[15].x + cells[15].width - frame.width) < 1e-9, "\(size)")
        }
        // 최소 너비의 칸은 약 8.3pt
        let minimum = OSDGeometry.cells(barWidth: OSDGeometry.barFrame(capsuleSize: CGSize(width: 240, height: 60)).width, bar: OSDBar(position: 1))
        #expect(minimum[0].width > 8 && minimum[0].width < 8.5)
    }

    @Test("창 틀은 설정한 크기를 쓰고 가운데 y는 화면 위에서 75pt", arguments: sizes)
    func windowFrameUsesSize(size: CGSize) {
        let item = CGRect(x: 1500, y: 1095, width: 30, height: 22)
        for anchor in [item, nil] {
            let result = OSDGeometry.windowFrame(placement: .anchor(anchor), screenFrame: screen, capsuleSize: size)
            #expect(result.frame.size == size)
            #expect(result.frame.midY == screen.maxY - 75)
        }
        #expect(OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: size).frame.midX == min(item.midX, 1717 - size.width / 2))
    }

    @Test("오른쪽 끝 항목: 너비 240과 400 모두 캡슐 오른쪽 끝이 화면에서 11pt 안쪽")
    func clampedRightForWidths() {
        // 시계를 좁힌 real-002처럼 항목 가운데가 1617이다(AppKit 좌표)
        let item = CGRect(x: 1604, y: 1084, width: 26, height: 33)
        for width in [240.0, 305.0, 400.0] {
            let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: CGSize(width: width, height: 60))
            #expect(result.method == .anchor)
            #expect(screen.maxX - result.frame.maxX == OSDGeometry.screenEdgeInset, "너비 \(width)")
            #expect(Double(result.frame.midX) == 1717 - width / 2, "너비 \(width)")
        }
        let narrow = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: CGSize(width: 240, height: 60))
        #expect(narrow.frame.midX == 1597)
        let wide = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: CGSize(width: 400, height: 60))
        #expect(wide.frame.midX == 1517)
    }

    @Test("왼쪽 끝 항목: 너비 240과 400 모두 왼쪽 끝이 11pt 안쪽")
    func clampedLeftForWidths() {
        let item = CGRect(x: 0, y: 1084, width: 26, height: 33)
        for width in [240.0, 400.0] {
            let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: CGSize(width: width, height: 60))
            #expect(result.frame.minX == 11, "너비 \(width)")
        }
    }

    @Test("항목이 한계 안쪽이면 너비가 바뀌어도 가운데는 항목 가운데")
    func innerItemNotClamped() {
        let item = CGRect(x: 1000, y: 1095, width: 30, height: 22)
        for width in [240.0, 400.0] {
            let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: CGSize(width: width, height: 60))
            #expect(result.frame.midX == item.midX)
        }
    }

    @Test("고정 위치(항목 없음)도 너비가 359pt를 넘으면 가장자리 여백 11pt를 지킨다")
    func fixedPositionClampedWhenWide() {
        // 가운데가 화면 오른쪽에서 190.5pt라서 너비 359까지는 그대로다(오른쪽 끝 = 화면 − 11)
        let atLimit = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: CGSize(width: 359, height: 60))
        #expect(atLimit.method == .fixed)
        #expect(atLimit.frame.midX == screen.maxX - 190.5)
        #expect(screen.maxX - atLimit.frame.maxX == 11)
        for width in [360.0, 400.0] {
            let result = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: CGSize(width: width, height: 60))
            #expect(result.method == .fixed)
            #expect(screen.maxX - result.frame.maxX == 11, "너비 \(width)")
        }
        // 기본 크기는 그대로
        let normal = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: OSDGeometry.defaultCapsuleSize)
        #expect(normal.frame.midX == screen.maxX - 190.5)
    }

    @Test("화면이 캡슐보다 좁으면 화면 가운데에 둔다")
    func screenTooNarrow() {
        let tiny = CGRect(x: 100, y: 0, width: 300, height: 600)
        let result = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: tiny, capsuleSize: CGSize(width: 400, height: 60))
        #expect(result.frame.midX == tiny.midX)
    }
}

// MARK: - 창

@Suite("OSD 창 크기 바꾸기")
@MainActor
struct OSDWindowSizeTests {
    private let glassLook = OSDResolvedLook(showsGlass: true, rim: .off, animates: true)
    private let solidLook = OSDResolvedLook(showsGlass: false, rim: .off, animates: true)
    private let newSize = CGSize(width: 372, height: 74)

    private func icon(_ window: OSDWindow) -> NSView { window.content.subviews[0] }
    private func bar(_ window: OSDWindow) -> NSView { window.content.subviews[1] }
    private func rim(_ window: OSDWindow) -> NSView { window.content.subviews[2] }

    private func expectLaidOut(_ window: OSDWindow, size: CGSize, sourceLocation: SourceLocation = #_sourceLocation) {
        let bounds = CGRect(origin: .zero, size: size)
        let radius = size.height / 2
        #expect(window.capsuleSize == size, sourceLocation: sourceLocation)
        #expect(window.frame.size == size, sourceLocation: sourceLocation)
        #expect(window.glassView.frame == bounds, sourceLocation: sourceLocation)
        #expect(window.solidView.frame == bounds, sourceLocation: sourceLocation)
        #expect(window.content.frame == bounds, sourceLocation: sourceLocation)
        #expect(rim(window).frame == bounds, sourceLocation: sourceLocation)
        #expect(icon(window).frame == OSDGeometry.iconFrame(capsuleSize: size), sourceLocation: sourceLocation)
        #expect(bar(window).frame == OSDGeometry.barFrame(capsuleSize: size), sourceLocation: sourceLocation)
        #expect(window.glassView.cornerRadius == radius, sourceLocation: sourceLocation)
        #expect(window.solidView.layer?.cornerRadius == radius, sourceLocation: sourceLocation)
        #expect(window.cornerRadius == Optional(Double(radius)), sourceLocation: sourceLocation)
    }

    @Test("처음에는 기본 크기로 짜여 있다")
    func initialLayout() {
        expectLaidOut(OSDWindow(), size: OSDGeometry.defaultCapsuleSize)
    }

    @Test("크기를 바꾸면 창 틀·유리·불투명·content·테두리·아이콘·막대 틀과 모서리 반지름이 새 크기를 따른다")
    func resizes() {
        let window = OSDWindow()
        window.setCapsuleSize(newSize)
        expectLaidOut(window, size: newSize)
        #expect(window.cornerMaskImage != nil)
    }

    @Test("0.5pt 단위 크기: 안쪽은 창이 실제로 가진 크기를 따른다(창이 정수로 맞춰도 어긋나지 않는다)")
    func halfPointSize() {
        let window = OSDWindow()
        let size = CGSize(width: 372.5, height: 74.5)
        window.setCapsuleSize(size)
        #expect(window.capsuleSize == size)
        #expect(abs(window.frame.width - size.width) <= 0.5 && abs(window.frame.height - size.height) <= 0.5)
        let actual = window.frame.size
        #expect(window.glassView.frame.size == actual)
        #expect(window.solidView.frame.size == actual)
        #expect(window.content.frame.size == actual)
        #expect(bar(window).frame == OSDGeometry.barFrame(capsuleSize: actual))
        #expect(window.cornerRadius == Optional(Double(actual.height / 2)))
    }

    @Test("최소·최대 크기도 같다", arguments: [
        CGSize(width: 240, height: 40), CGSize(width: 400, height: 90), CGSize(width: 240, height: 90), CGSize(width: 400, height: 40),
    ])
    func extremes(size: CGSize) {
        let window = OSDWindow()
        window.setCapsuleSize(size)
        expectLaidOut(window, size: size)
    }

    @Test("바꿔도 창의 가운데는 그대로다")
    func keepsCenter() {
        let window = OSDWindow()
        window.setFrame(NSRect(x: 1000, y: 900, width: 305, height: 60), display: false)
        window.setCapsuleSize(newSize)
        // 화면이 없는 환경에서는 창 위치가 정수로 맞춰질 수 있어 0.5pt 오차를 허용한다.
        #expect(abs(window.frame.midX - 1152.5) <= 0.5 && abs(window.frame.midY - 930) <= 0.5)
        #expect(window.frame.size == newSize)
    }

    @Test("크기를 바꾸고 불투명 모드로 옮겨도 틀이 맞다")
    func solidAfterResize() {
        let window = OSDWindow()
        window.setCapsuleSize(newSize)
        window.apply(OSDAppearance(capsuleWidth: newSize.width, capsuleHeight: newSize.height), look: solidLook)
        #expect(window.contentView === window.solidView)
        expectLaidOut(window, size: newSize)
    }

    @Test("같은 크기를 다시 주면 아무것도 바뀌지 않는다")
    func sameSizeDoesNothing() {
        let window = OSDWindow()
        window.setCapsuleSize(newSize)
        // 일부러 틀을 어긋나게 해 두면, 다시 짜는 일이 일어났을 때만 되돌아온다.
        let sentinel = CGRect(x: 1, y: 2, width: 3, height: 4)
        bar(window).frame = sentinel
        icon(window).frame = sentinel
        window.setFrame(NSRect(x: 500, y: 600, width: newSize.width, height: newSize.height), display: false)
        let frameBefore = window.frame
        window.setCapsuleSize(newSize)
        #expect(bar(window).frame == sentinel)
        #expect(icon(window).frame == sentinel)
        #expect(window.frame == frameBefore)
    }

    @Test("기본 크기로 돌아오면 처음과 같다")
    func backToDefault() {
        let window = OSDWindow()
        window.setCapsuleSize(newSize)
        window.setCapsuleSize(OSDGeometry.defaultCapsuleSize)
        expectLaidOut(window, size: OSDGeometry.defaultCapsuleSize)
    }

    @Test("apply가 설정의 크기를 창에 옮긴다. 크기가 그대로면 건드리지 않는다")
    func applyPassesSize() {
        let window = OSDWindow()
        window.apply(OSDAppearance(capsuleWidth: 360, capsuleHeight: 80), look: glassLook)
        expectLaidOut(window, size: CGSize(width: 360, height: 80))
        window.apply(OSDAppearance(capsuleWidth: 250, capsuleHeight: 45), look: glassLook)
        expectLaidOut(window, size: CGSize(width: 250, height: 45))
        window.apply(OSDAppearance(), look: glassLook)
        expectLaidOut(window, size: OSDGeometry.defaultCapsuleSize)
    }

    @Test("테두리는 새 크기로 다시 그린다(그라데이션 틀과 선 경로)")
    func rimFollowsSize() throws {
        let window = OSDWindow()
        let gradientLook = OSDResolvedLook(showsGlass: true, rim: .gradient(width: 0.5, top: 0.45, bottom: 0.08, angle: 0), animates: true)
        window.apply(OSDAppearance(), look: gradientLook)
        window.setCapsuleSize(newSize)
        let gradient = try #require(rim(window).layer?.sublayers?.first as? CAGradientLayer)
        #expect(gradient.frame.size == newSize)
        let mask = try #require(gradient.mask as? CAShapeLayer)
        let path = try #require(mask.path)
        // 선 두께 0.5의 절반(0.25)만큼 안쪽 둥근 사각형
        #expect(abs(path.boundingBox.width - (newSize.width - 0.5)) < 1e-6)
        #expect(abs(path.boundingBox.height - (newSize.height - 0.5)) < 1e-6)
    }

    @Test("apply 없이 크기만 바꿔도 마지막 테두리가 새 크기로 그려진다")
    func rimRedrawnBySetCapsuleSize() throws {
        let window = OSDWindow()
        window.apply(OSDAppearance(), look: OSDResolvedLook(showsGlass: true, rim: .solid(width: 1, alpha: 0.9), animates: true))
        window.setCapsuleSize(CGSize(width: 260, height: 50))
        let gradient = try #require(rim(window).layer?.sublayers?.first as? CAGradientLayer)
        #expect(gradient.frame.size == CGSize(width: 260, height: 50))
        #expect(!gradient.isHidden)
    }

    @Test("크기를 바꿔도 유리·창 alpha와 구조는 그대로다")
    func structureUntouched() {
        let window = OSDWindow()
        window.alphaValue = 1
        window.setCapsuleSize(newSize)
        #expect(window.contentView === window.glassView)
        #expect(window.glassView.contentView === window.content)
        #expect(window.content.subviews.map { String(describing: type(of: $0)) } == ["NSImageView", "OSDBarView", "OSDRimView"])
        #expect(window.glassView.alphaValue == 1 && window.alphaValue == 1)
        #expect(!window.content.wantsLayer)
    }
}
