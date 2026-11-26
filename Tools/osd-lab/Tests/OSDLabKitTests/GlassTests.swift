import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OSDLabKit

@Suite("2차: 새 set 이름")
struct GlassSetTests {
    @Test("기본값: 1차에서 맞춘 값과 2차 기본값")
    func defaults() {
        let style = OSDStyle()
        #expect(style.width == 305)
        #expect(style.height == 65)
        #expect(style.corner == 100)
        #expect(style.offsetX == 0)
        #expect(style.offsetY == -35)
        #expect(style.activeLook)
        #expect(style.cornerMask)
        #expect(style.blur == 0)
        #expect(style.appearance == .dark)
        #expect(style.bar == .segmented)
        #expect(!style.effectInteractive)
        #expect(style.problems().isEmpty)
    }

    @Test("blur: 0–40 정수로 받고 범위 밖·NaN·글자는 거부")
    func blur() throws {
        for text in ["0", "10", "40"] {
            #expect(LabCommand.parse("set blur \(text)") == .success(.set(.blur, value: text)))
        }
        for line in ["set blur -1", "set blur 40.5", "set blur 41", "set blur nan", "set blur inf", "set blur x", "set blur"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
        var style = OSDStyle()
        try style.set(.blur, to: "12.4")
        #expect(style.blur == 12)  // 흐림 반지름은 정수라서 반올림해 둔다
        #expect(style.text(of: .blur) == "12")
    }

    @Test("appearance: system, dark, light만 (대소문자 무시)")
    func appearance() throws {
        var style = OSDStyle()
        for (text, expected) in [("system", PanelAppearance.system), ("DARK", .dark), ("Light", .light)] {
            try style.set(.appearance, to: text)
            #expect(style.appearance == expected)
        }
        for line in ["set appearance auto", "set appearance darkAqua", "set appearance 1", "set appearance"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("bar: segmented, continuous만, barGap 0–10")
    func bar() throws {
        var style = OSDStyle()
        try style.set(.bar, to: "continuous")
        #expect(style.bar == .continuous)
        try style.set(.bar, to: "SEGMENTED")
        #expect(style.bar == .segmented)
        try style.set(.barGap, to: "2.5")
        #expect(style.barGap == 2.5)
        for line in ["set bar dotted", "set bar", "set barGap -0.1", "set barGap 10.1", "set barGap nan", "set barGap inf", "set barGap x"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("activeLook, cornerMask, effectInteractive: on·off만")
    func switches() throws {
        var style = OSDStyle()
        try style.set(.activeLook, to: "off")
        try style.set(.cornerMask, to: "OFF")
        try style.set(.effectInteractive, to: "on")
        #expect(!style.activeLook)
        #expect(!style.cornerMask)
        #expect(style.effectInteractive)
        #expect(style.text(of: .activeLook) == "off")
        for name in ["activeLook", "cornerMask", "effectInteractive"] {
            for value in ["yes", "1", "true", ""] {
                guard case .failure = LabCommand.parse("set \(name) \(value)") else { Issue.record("받아 버림: \(name) \(value)"); continue }
            }
        }
    }

    @Test("새 이름이 모두 StyleField에 있고 text(of:)가 값을 돌려준다")
    func names() {
        let names = Set(StyleField.allCases.map(\.rawValue))
        for required in ["activeLook", "cornerMask", "blur", "appearance", "bar", "barGap", "effectInteractive"] {
            #expect(names.contains(required), "\(required) 없음")
        }
        let style = OSDStyle()
        for field in StyleField.allCases { #expect(!style.text(of: field).isEmpty, "\(field.rawValue) 값이 비어 있음") }
    }

    @Test("새 값까지 포함해 프리셋 왕복, 범위 밖 blur는 거부")
    func presetRoundTrip() throws {
        var style = OSDStyle()
        try style.set(.activeLook, to: "off")
        try style.set(.cornerMask, to: "off")
        try style.set(.blur, to: "20")
        try style.set(.appearance, to: "system")
        try style.set(.bar, to: "continuous")
        try style.set(.barGap, to: "2")
        try style.set(.effectInteractive, to: "on")
        #expect(Preset.style(from: try Preset.data(for: style)) == .success(style))

        var json = try #require(try JSONSerialization.jsonObject(with: Preset.data(for: OSDStyle())) as? [String: Any])
        json["blur"] = 41
        guard case .failure(.invalidValues) = Preset.style(from: try JSONSerialization.data(withJSONObject: json)) else { Issue.record("받아 버림"); return }
        json["blur"] = 0
        json["appearance"] = "sepia"
        guard case .failure(.unreadable) = Preset.style(from: try JSONSerialization.data(withJSONObject: json)) else { Issue.record("받아 버림"); return }
    }

    @Test("compare 옵션: side, --hold 0.5–60")
    func compareOptions() {
        #expect(LabCommand.parse("compare") == .success(.compare))
        #expect(LabCommand.parse("compare side") == .success(.compareWith(side: true, hold: 0)))
        #expect(LabCommand.parse("compare --hold 5") == .success(.compareWith(side: false, hold: 5)))
        #expect(LabCommand.parse("compare side --hold 5") == .success(.compareWith(side: true, hold: 5)))
        #expect(LabCommand.parse("compare --hold 0.5 SIDE") == .success(.compareWith(side: true, hold: 0.5)))
        #expect(LabCommand.parse("compare --hold 60") == .success(.compareWith(side: false, hold: 60)))
        for line in ["compare --hold", "compare --hold 0.4", "compare --hold 61", "compare --hold nan", "compare --hold inf", "compare --hold x",
                     "compare hold 5", "compare x", "compare side extra"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }
}

@Suite("16칸 채움 계산")
struct SegmentedFillTests {
    @Test(
        "level → (기본색 칸, 덧입힘 칸)",
        arguments: [
            (0.0, 0, 0), (0.5, 8, 0), (1.0, 16, 0), (1.0625, 16, 1), (1.5, 16, 8), (2.0, 16, 16),
            (0.0625, 1, 0), (0.4375, 7, 0), (1.9375, 16, 15),
        ]
    )
    func values(level: Double, base: Int, boost: Int) {
        let fill = SegmentedFill(level: level)
        #expect(fill.base == base)
        #expect(fill.boost == boost)
    }

    @Test("범위 밖은 0–2로 자르고 NaN은 빈 막대")
    func outOfRange() {
        #expect(SegmentedFill(level: -1) == SegmentedFill(level: 0))
        #expect(SegmentedFill(level: -.infinity) == SegmentedFill(level: 0))
        #expect(SegmentedFill(level: 2.5) == SegmentedFill(level: 2))
        #expect(SegmentedFill(level: .infinity) == SegmentedFill(level: 2))
        #expect(SegmentedFill(level: .nan) == SegmentedFill(level: 0))
        #expect(SegmentedFill(level: 2).base == 16)
        #expect(SegmentedFill(level: 2).boost == 16)
    }

    @Test("칸 사이 값은 가장 가까운 칸으로, 칸 수는 늘 0–16")
    func rounding() {
        #expect(SegmentedFill(level: 0.3).base == 5)  // 4.8칸
        #expect(SegmentedFill(level: 0.51).base == 8)  // 8.16칸
        for step in 0...400 {
            let fill = SegmentedFill(level: Double(step) / 200)
            #expect((0...16).contains(fill.base) && (0...16).contains(fill.boost))
            if fill.boost > 0 { #expect(fill.base == 16) }
        }
    }
}

@Suite("16칸 막대 위치")
struct SegmentLayoutTests {
    @Test("칸 16개, 너비·간격이 같고 막대 끝에서 끝까지 채운다")
    func layout() throws {
        let cells = SegmentLayout.cells(barWidth: 213.5, gap: 1)
        #expect(cells.count == 16)
        let first = try #require(cells.first), last = try #require(cells.last)
        #expect(first.x == 0)
        #expect(abs(last.x + last.width - 213.5) < 1e-9)
        for (left, right) in zip(cells, cells.dropFirst()) {
            #expect(abs(left.width - right.width) < 1e-9)
            #expect(abs(right.x - (left.x + left.width) - 1) < 1e-9)
        }
    }

    @Test("간격 0이면 칸이 붙는다")
    func noGap() {
        let cells = SegmentLayout.cells(barWidth: 160, gap: 0)
        #expect(cells.count == 16)
        #expect(cells[1].x == 10 && cells[0].width == 10)
    }

    @Test("간격이 너무 크거나 값이 틀리면 빈 배열")
    func degenerate() {
        #expect(SegmentLayout.cells(barWidth: 15, gap: 1).isEmpty)  // 칸 너비 0
        #expect(SegmentLayout.cells(barWidth: 10, gap: 1).isEmpty)
        #expect(SegmentLayout.cells(barWidth: 0, gap: 0).isEmpty)
        #expect(SegmentLayout.cells(barWidth: -5, gap: 0).isEmpty)
        #expect(SegmentLayout.cells(barWidth: .nan, gap: 1).isEmpty)
        #expect(SegmentLayout.cells(barWidth: 100, gap: .nan).isEmpty)
        #expect(SegmentLayout.cells(barWidth: 100, gap: -1).isEmpty)
        #expect(SegmentLayout.cells(barWidth: 100, gap: 1, count: 0).isEmpty)
    }
}

@Suite("캡슐 모양 그림 규격")
struct CapsuleMaskSpecTests {
    @Test("305×65, corner 100은 반지름 32.5의 캡슐: 크기는 창과 같고 capInsets는 반지름")
    func capsule() throws {
        let spec = try #require(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 100))
        #expect(spec.size == CGSize(width: 305, height: 65))
        #expect(spec.radius == 32.5)
        #expect(spec.capInset == 32.5)
        // 위·아래 capInsets 합이 창 높이를 넘지 않는다(넘으면 그림이 통째로 늘어난다)
        #expect(spec.capInset * 2 <= 65)
        #expect(spec.capInset * 2 <= 305)
    }

    @Test("작은 모서리는 그대로, 0 아래는 0, 세로로 긴 창은 너비의 반쪽에서 자른다")
    func clamping() throws {
        #expect(try #require(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 20)).radius == 20)
        #expect(try #require(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 0)).radius == 0)
        #expect(try #require(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: -5)).radius == 0)
        #expect(try #require(CapsuleMaskSpec.spec(size: CGSize(width: 40, height: 200), corner: 100)).radius == 20)
    }

    @Test("크기가 0·음수·무한대, 모서리가 NaN이면 nil")
    func invalid() {
        #expect(CapsuleMaskSpec.spec(size: CGSize(width: 0, height: 65), corner: 10) == nil)
        #expect(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: -1), corner: 10) == nil)
        #expect(CapsuleMaskSpec.spec(size: CGSize(width: CGFloat.infinity, height: 65), corner: 10) == nil)
        #expect(CapsuleMaskSpec.spec(size: CGSize(width: CGFloat.nan, height: 65), corner: 10) == nil)
        #expect(CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: .nan) == nil)
    }

    @Test("모양이 바뀌면 규격도 달라진다(그림을 다시 만들 근거)")
    func changesWithShape() {
        let a = CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 100)
        #expect(a == CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 100))
        #expect(a != CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 20))
        #expect(a != CapsuleMaskSpec.spec(size: CGSize(width: 300, height: 65), corner: 100))
        // 반지름이 이미 반쪽으로 잘린 값이면 corner 100과 200은 같은 그림이다
        #expect(a == CapsuleMaskSpec.spec(size: CGSize(width: 305, height: 65), corner: 200))
    }

    @Test("비트맵 화소 크기는 올림")
    func pixels() {
        let size = CapsuleMaskSpec.pixelSize(of: CGSize(width: 305, height: 65), scale: 2)
        #expect(size.width == 610 && size.height == 130)
        let odd = CapsuleMaskSpec.pixelSize(of: CGSize(width: 100.2, height: 32.5), scale: 2)
        #expect(odd.width == 201 && odd.height == 65)
    }
}

@Suite("영역 캡처 틀")
struct RegionFrameTests {
    let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    @Test("창 틀 둘레 여백 20pt")
    func margin() throws {
        let window = CGRect(x: 1354, y: 33, width: 367, height: 154)
        let region = try #require(RegionFrame.region(around: window, within: display))
        // 오른쪽은 1721 + 20 = 1741이 화면 밖(1728)이라 잘린다
        #expect(region == CGRect(x: 1334, y: 13, width: 1728 - 1334, height: 194))
        let inner = CGRect(x: 500, y: 300, width: 367, height: 154)
        #expect(RegionFrame.region(around: inner, within: display) == CGRect(x: 480, y: 280, width: 407, height: 194))
    }

    @Test("화면 밖으로 나가면 자른다 (위·왼쪽·아래)")
    func clipped() {
        let top = CGRect(x: 600, y: 5, width: 300, height: 60)
        #expect(RegionFrame.region(around: top, within: display) == CGRect(x: 580, y: 0, width: 340, height: 85))
        let left = CGRect(x: 0, y: 500, width: 300, height: 60)
        #expect(RegionFrame.region(around: left, within: display) == CGRect(x: 0, y: 480, width: 320, height: 100))
        let bottom = CGRect(x: 600, y: 1100, width: 300, height: 60)
        #expect(RegionFrame.region(around: bottom, within: display) == CGRect(x: 580, y: 1080, width: 340, height: 37))
    }

    @Test("화면과 겹치지 않거나 값이 틀리면 nil, 여백이 0이면 창 틀 그대로")
    func degenerate() {
        #expect(RegionFrame.region(around: CGRect(x: 5000, y: 5000, width: 100, height: 50), within: display) == nil)
        // 여백을 더해도 닿지 않는 창(1760 − 20 = 1740 > 1728)은 nil, 여백이 닿으면(1740 − 20 = 1720) 8pt만 남는다
        #expect(RegionFrame.region(around: CGRect(x: 1760, y: 100, width: 100, height: 50), within: display) == nil)
        #expect(RegionFrame.region(around: CGRect(x: 1740, y: 100, width: 100, height: 50), within: display) == CGRect(x: 1720, y: 80, width: 8, height: 90))
        #expect(RegionFrame.region(around: CGRect(x: 100, y: 100, width: 100, height: 50), margin: -1, within: display) == nil)
        #expect(RegionFrame.region(around: CGRect(x: 100, y: 100, width: 100, height: 50), margin: .nan, within: display) == nil)
        #expect(RegionFrame.region(around: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), within: display) == nil)
        #expect(RegionFrame.region(around: CGRect(x: 100, y: 100, width: 100, height: 50), within: .zero) == nil)
        let window = CGRect(x: 100, y: 100, width: 100, height: 50)
        #expect(RegionFrame.region(around: window, margin: 0, within: display) == window)
    }

    @Test("화면 왼쪽 위 기준 좌표로 바꾼다 (오른쪽·아래에 있는 보조 화면)")
    func relative() {
        let second = CGRect(x: 1728, y: -200, width: 1920, height: 1080)
        let region = CGRect(x: 2000, y: 50, width: 400, height: 190)
        #expect(RegionFrame.relative(region, to: second) == CGRect(x: 272, y: 250, width: 400, height: 190))
        #expect(RegionFrame.relative(region, to: .zero) == region)
    }

    @Test("창과 가장 많이 겹치는 화면 고르기")
    func bestDisplay() {
        let second = CGRect(x: 1728, y: 0, width: 1920, height: 1080)
        let displays = [display, second]
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 100, y: 100, width: 300, height: 60), displays: displays) == 0)
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 2000, y: 100, width: 300, height: 60), displays: displays) == 1)
        // 두 화면에 걸치면 더 많이 겹치는 쪽
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 1700, y: 100, width: 300, height: 60), displays: displays) == 1)
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 1500, y: 100, width: 300, height: 60), displays: displays) == 0)
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 9000, y: 9000, width: 10, height: 10), displays: displays) == nil)
        #expect(RegionFrame.bestDisplayIndex(for: CGRect(x: 100, y: 100, width: 10, height: 10), displays: []) == nil)
    }
}

/// 창을 화면에 올리지 않고(`defer: true`, orderFront 없음) 덮어쓴 비공개 메서드의 켜고 끄기만 확인한다.
@Suite("늘 활성 모습 덮어쓰기 (창을 띄우지 않고)")
@MainActor
struct TrickPanelTests {
    func makePanel() -> TrickPanel {
        _ = NSApplication.shared
        return TrickPanel(contentRect: NSRect(x: 0, y: 0, width: 305, height: 65), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
    }

    @Test("켜면 네 메서드 모두 true, 끄면 원래 구현(활성화되지 않은 창이라 false)을 돌려준다")
    func activeLook() {
        let panel = makePanel()
        panel.configureTricks(activeLook: true, cornerMask: false, corner: 100)
        #expect(panel._hasActiveAppearance())
        #expect(panel._hasActiveAppearanceIgnoringKeyFocus())
        #expect(panel._hasKeyAppearance())
        #expect(panel._hasMainAppearance())
        panel.configureTricks(activeLook: false, cornerMask: false, corner: 100)
        // 원래 구현은 화면에 없는 창에 true를 주지 않는다. 적어도 켠 상태와는 달라야 한다.
        let original = [panel._hasActiveAppearance(), panel._hasKeyAppearance(), panel._hasMainAppearance()]
        #expect(original.contains(false), "끈 뒤에도 늘 true: 원래 구현을 못 불렀다")
    }

    @Test("캡슐 모양 그림은 켜면 창 크기, 끄면 원래 구현(없음)")
    func cornerMask() throws {
        let panel = makePanel()
        panel.configureTricks(activeLook: true, cornerMask: true, corner: 100)
        let image = try #require(panel._cornerMask())
        #expect(image.size == CGSize(width: 305, height: 65))
        #expect(image.capInsets.top == 32.5 && image.capInsets.left == 32.5)
        #expect(image.resizingMode == .stretch)
        panel.configureTricks(activeLook: true, cornerMask: false, corner: 100)
        #expect(panel._cornerMask() == nil || panel._cornerMask()?.size != image.size)
    }

    @Test("창 크기·모서리가 바뀌면 그림을 다시 만든다")
    func cornerMaskRebuilds() throws {
        let panel = makePanel()
        panel.configureTricks(activeLook: true, cornerMask: true, corner: 100)
        let first = try #require(panel._cornerMask())
        panel.setFrame(NSRect(x: 0, y: 0, width: 200, height: 50), display: false)
        panel.configureTricks(activeLook: true, cornerMask: true, corner: 100)
        let second = try #require(panel._cornerMask())
        #expect(second.size == CGSize(width: 200, height: 50))
        #expect(second.capInsets.top == 25)
        #expect(first !== second)
        panel.configureTricks(activeLook: true, cornerMask: true, corner: 100)
        #expect(panel._cornerMask() === second)  // 같은 모양이면 다시 만들지 않는다
    }

    @Test("창이 화면에 없으면 흐림은 이유를 돌려주고 죽지 않는다 (0이면 아무것도 안 함)")
    func blurWithoutWindow() {
        let panel = makePanel()
        #expect(panel.applyBlur(radius: 0) == nil)
        if WindowBlur.isAvailable {
            #expect(panel.applyBlur(radius: 10) != nil)  // 창 번호가 없음
        }
    }
}
