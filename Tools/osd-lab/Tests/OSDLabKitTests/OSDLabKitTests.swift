import CoreGraphics
import Foundation
import Testing
@testable import OSDLabKit

@Suite("명령 해석")
struct LabCommandTests {
    @Test("빈 줄은 연장, 인자 없는 명령")
    func simple() {
        #expect(LabCommand.parse("") == .success(.extend))
        #expect(LabCommand.parse("   ") == .success(.extend))
        #expect(LabCommand.parse("show") == .success(.show))
        #expect(LabCommand.parse("COMPARE") == .success(.compare))
        #expect(LabCommand.parse("status") == .success(.status))
        #expect(LabCommand.parse("quit") == .success(.quit))
        #expect(LabCommand.parse("help") == .success(.help))
    }

    @Test("인자 없는 명령에 인자를 주면 거부")
    func rejectsExtraArguments() {
        for line in ["show now", "quit 1", "compare x", "status x", "help me"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("capture: 기본 6초, 범위 1–30, NaN·무한대·글자 거부")
    func capture() {
        #expect(LabCommand.parse("capture") == .success(.capture(seconds: 6)))
        #expect(LabCommand.parse("capture 1") == .success(.capture(seconds: 1)))
        #expect(LabCommand.parse("capture 30") == .success(.capture(seconds: 30)))
        for line in ["capture 0.9", "capture 31", "capture nan", "capture inf", "capture -3", "capture x", "capture 1 2"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("level: 0–2만, NaN·무한대·범위 밖 거부", arguments: ["0", "0.5", "1", "1.0625", "1.5", "2"])
    func levelAccepted(text: String) {
        #expect(LabCommand.parse("level \(text)") == .success(.level(Double(text)!)))
    }

    @Test("level 거부")
    func levelRejected() {
        for line in ["level -0.01", "level 2.01", "level nan", "level inf", "level -inf", "level x", "level", "level 1 2"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("color: #RRGGBB만")
    func color() {
        #expect(LabCommand.parse("color #34C759") == .success(.color(.rgba(Double(0x34) / 255, Double(0xC7) / 255, Double(0x59) / 255, 1))))
        for line in ["color auto", "color none", "color 34C759", "color #34C75", "color #GGGGGG", "color", "color #fff"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("set: 이름과 값 검사 (범위 밖·NaN·모르는 이름)")
    func set() {
        #expect(LabCommand.parse("set width 300") == .success(.set(.width, value: "300")))
        #expect(LabCommand.parse("set GLASS clear") == .success(.set(.glass, value: "clear")))
        #expect(LabCommand.parse("set symbol moon.fill") == .success(.set(.symbol, value: "moon.fill")))
        for line in [
            "set width 39", "set width 801", "set width nan", "set width inf", "set width x", "set bogus 1", "set width", "set",
            "set glass frosted", "set shadow maybe", "set tint auto", "set symbolColor none", "set boostColor auto",
            "set symbolWeight bolder", "set layer -1", "set visible 0.1", "set fadeIn 2001", "set offsetX 501",
        ] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("set 이름 목록은 요구한 것을 모두 포함")
    func requiredFieldNames() {
        let names = Set(StyleField.allCases.map(\.rawValue))
        // 너비·높이·모서리, 유리 종류·색조, 그림자, 안쪽 여백, 아이콘 기호·크기·굵기·색, 막대 두께·모서리·트랙·채움, 간격, 레이어
        for required in ["width", "height", "corner", "glass", "tint", "shadow", "padding", "symbol", "symbolSize", "symbolWeight",
                         "symbolColor", "barThickness", "barCorner", "trackColor", "fillColor", "gap", "layer", "fadeIn", "fadeOut"] {
            #expect(names.contains(required), "\(required) 없음")
        }
    }

    @Test("save·load 이름 규칙")
    func presetNames() {
        #expect(LabCommand.parse("save light") == .success(.save("light")))
        #expect(LabCommand.parse("load dark-2_x") == .success(.load("dark-2_x")))
        for line in ["save", "save ../x", "save a/b", "save 한글", "save " + String(repeating: "a", count: 33)] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }

    @Test("note는 나머지 줄 전체")
    func note() {
        #expect(LabCommand.parse("note 위쪽이 1pt 낮다") == .success(.note("위쪽이 1pt 낮다")))
        guard case .failure = LabCommand.parse("note") else { Issue.record("받아 버림"); return }
    }

    @Test("모르는 명령은 거부")
    func unknown() {
        guard case .failure = LabCommand.parse("bogus") else { Issue.record("받아 버림"); return }
    }
}

@Suite("막대 채움 계산")
struct BarFillTests {
    @Test(
        "0, 0.5, 1, 1.0625, 1.5, 2",
        arguments: [
            (0.0, 0.0, 0.0), (0.5, 0.5, 0.0), (1.0, 1.0, 0.0), (1.0625, 1.0, 0.0625), (1.5, 1.0, 0.5), (2.0, 1.0, 1.0),
        ]
    )
    func values(level: Double, base: Double, boost: Double) {
        let fill = BarFill(level: level)
        #expect(fill.base == base)
        #expect(fill.boost == boost)
    }

    @Test("범위 밖은 0–2로 자르고 NaN은 빈 막대")
    func outOfRange() {
        #expect(BarFill(level: -1) == BarFill(level: 0))
        #expect(BarFill(level: -.infinity) == BarFill(level: 0))
        #expect(BarFill(level: 3) == BarFill(level: 2))
        #expect(BarFill(level: .infinity) == BarFill(level: 2))
        #expect(BarFill(level: .nan) == BarFill(level: 0))
    }
}

@Suite("새 창 고르기")
struct WindowPickingTests {
    func entry(_ id: UInt32, owner: String = "X", pid: Int32 = 100, layer: Int = 25, frame: CGRect = CGRect(x: 100, y: 50, width: 200, height: 60),
               alpha: Double = 1, onscreen: Bool = true) -> WindowEntry {
        WindowEntry(id: id, ownerName: owner, ownerPID: pid, layer: layer, frame: frame, alpha: alpha, isOnscreen: onscreen)
    }

    @Test("전에 없던 창만, 레이어 높은 것부터")
    func newOnes() {
        let before = [entry(1), entry(2)]
        let after = [entry(1), entry(2), entry(3, layer: 25), entry(4, layer: 2000), entry(5, layer: 25)]
        let picked = WindowPicking.newCandidates(before: before, after: after, ownPID: 999)
        #expect(picked.map(\.id) == [4, 3, 5])
    }

    @Test("우리 프로세스, 안 보이는 창, 투명한 창, 레이어 0, 너무 크거나 작은 창은 뺀다")
    func filters() {
        let after = [
            entry(10, pid: 999), entry(11, onscreen: false), entry(12, alpha: 0), entry(13, layer: 0),
            entry(14, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117)),  // 전체 화면 창
            entry(15, frame: CGRect(x: 0, y: 0, width: 30, height: 20)),  // 메뉴바 조각
            entry(16),
        ]
        #expect(WindowPicking.newCandidates(before: [], after: after, ownPID: 999).map(\.id) == [16])
    }

    @Test("새 창이 없으면 비어 있다")
    func none() {
        let list = [entry(1), entry(2)]
        #expect(WindowPicking.newCandidates(before: list, after: list, ownPID: 999).isEmpty)
    }

    @Test("제어 센터 메뉴바 항목: 소유자 이름·높이·맨 위, 왼쪽부터")
    func controlCenter() {
        let bar = CGRect(x: 0, y: 0, width: 40, height: 24)
        let windows = [
            entry(1, owner: "Control Center", frame: CGRect(x: 1500, y: 0, width: 32, height: 24)),
            entry(2, owner: "Control Center", frame: CGRect(x: 1400, y: 0, width: 32, height: 24)),
            entry(3, owner: "ControlCenter", frame: CGRect(x: 1450, y: 0, width: 32, height: 24)),
            entry(4, owner: "Finder", frame: bar),
            entry(5, owner: "Control Center", frame: CGRect(x: 1300, y: 300, width: 300, height: 400)),  // 메뉴바가 아님
            entry(6, owner: "Control Center", frame: CGRect(x: 1200, y: 0, width: 32, height: 24), onscreen: false),
        ]
        #expect(WindowPicking.controlCenterItems(in: windows).map(\.id) == [2, 3, 1])
    }

    @Test("사라짐 판정")
    func stillVisible() {
        let list = [entry(1), entry(2, onscreen: false), entry(3, alpha: 0)]
        #expect(WindowPicking.isStillVisible(id: 1, in: list))
        #expect(!WindowPicking.isStillVisible(id: 2, in: list))
        #expect(!WindowPicking.isStillVisible(id: 3, in: list))
        #expect(!WindowPicking.isStillVisible(id: 9, in: list))
    }
}

@Suite("좌표")
struct GeometryTests {
    @Test("창 목록 좌표 ↔ AppKit 좌표는 왕복하면 같다")
    func roundTrip() {
        let frame = CGRect(x: 1400, y: 40, width: 260, height: 52)
        let appKit = Geometry.appKitFrame(fromWindowListFrame: frame, primaryScreenHeight: 1117)
        #expect(appKit == CGRect(x: 1400, y: 1117 - 92, width: 260, height: 52))
        #expect(Geometry.windowListFrame(fromAppKitFrame: appKit, primaryScreenHeight: 1117) == frame)
    }

    @Test("기준 틀의 중심에서 오프셋(오른쪽·아래)만큼 옮겨 둔다")
    func placed() {
        let reference = CGRect(x: 100, y: 50, width: 200, height: 60)  // 중심 (200, 80)
        let frame = Geometry.placedFrame(reference: reference, size: CGSize(width: 100, height: 40), offsetX: 3, offsetY: -2)
        #expect(frame == CGRect(x: 153, y: 58, width: 100, height: 40))
    }

    @Test("추정 위치는 화면 오른쪽 위")
    func estimated() {
        let frame = Geometry.estimatedFrame(screen: CGRect(x: 0, y: 0, width: 1728, height: 1117), size: CGSize(width: 260, height: 52))
        #expect(frame.maxX == CGFloat(1716))  // 화면 오른쪽 끝에서 12pt
        #expect(frame.minY == CGFloat(50))  // 메뉴바 38pt + 12pt
    }
}

@Suite("픽셀 차이")
struct PixelDiffTests {
    func solid(_ w: Int, _ h: Int, _ v: UInt8, alpha: UInt8 = 255) -> PixelImage {
        PixelImage(width: w, height: h, fill: (v, v, v, alpha))!
    }

    @Test("같은 그림은 차이 0, 큰 차이 없음, 어두운 회색")
    func identical() {
        let diff = PixelDiff.compute(solid(4, 4, 100), solid(4, 4, 100))
        #expect(diff.meanDifference == 0)
        #expect(diff.largeRatio == 0)
        #expect(diff.largeBounds == nil)
        #expect(diff.worstCells().isEmpty)
        #expect(diff.image.rgba.prefix(4) == [32, 32, 32, 255])
    }

    @Test("완전히 다른 그림(검정 vs 흰색)은 평균 1, 큰 차이 100%")
    func opposite() {
        let diff = PixelDiff.compute(solid(6, 6, 0), solid(6, 6, 255))
        #expect(diff.meanDifference == 1)
        #expect(diff.largeRatio == 1)
        #expect(diff.largeBounds == .init(x: 0, y: 0, width: 6, height: 6))
    }

    @Test("한 화소만 다르면 평균·비율·영역·칸이 그 화소를 가리킨다")
    func singlePixel() {
        let a = solid(6, 6, 0)
        var bytes = a.rgba
        let index = (1 * 6 + 5) * 4  // x=5, y=1 (오른쪽 위 칸)
        bytes[index] = 255
        let b = PixelImage(width: 6, height: 6, rgba: bytes)!
        let diff = PixelDiff.compute(a, b)
        #expect(abs(diff.meanDifference - 1.0 / 36) < 1e-12)
        #expect(abs(diff.largeRatio - 1.0 / 36) < 1e-12)
        #expect(diff.largeBounds == .init(x: 5, y: 1, width: 1, height: 1))
        let worst = diff.worstCells()
        #expect(worst.count == 1)
        #expect(worst[0].name == "위 오른쪽")
        #expect(abs(worst[0].mean - 1.0 / 4) < 1e-12)  // 6×6을 3×3 칸으로 나누면 칸마다 4화소
    }

    @Test("작은 차이(기준 이하)는 평균에는 들어가지만 큰 차이로 세지 않는다")
    func smallDifference() {
        let diff = PixelDiff.compute(solid(2, 2, 100), solid(2, 2, 110))  // 10/255 ≈ 0.039
        #expect(abs(diff.meanDifference - 10.0 / 255) < 1e-12)
        #expect(diff.largeRatio == 0)
        #expect(diff.largeBounds == nil)
    }

    @Test("알파 차이도 센다")
    func alpha() {
        let diff = PixelDiff.compute(solid(2, 2, 0, alpha: 255), solid(2, 2, 0, alpha: 0))
        #expect(diff.meanDifference == 1)
    }

    @Test("크기가 다르면 가운데를 맞추고, 겹치지 않는 부분은 투명과 비교한다")
    func differentSizes() {
        let small = solid(2, 2, 255)  // 불투명 흰색
        let large = PixelImage(width: 4, height: 4, fill: (0, 0, 0, 0))!  // 투명
        let diff = PixelDiff.compute(small, large)
        #expect(diff.canvasWidth == 4 && diff.canvasHeight == 4)
        // 가운데 2×2만 차이 1, 나머지 12화소는 같다
        #expect(abs(diff.meanDifference - 4.0 / 16) < 1e-12)
        #expect(diff.largeBounds == .init(x: 1, y: 1, width: 2, height: 2))
    }

    @Test("그림 만들기는 길이가 틀리면 거부")
    func invalidImage() {
        #expect(PixelImage(width: 2, height: 2, rgba: [0, 0, 0]) == nil)
        #expect(PixelImage(width: 0, height: 2, rgba: []) == nil)
    }

    @Test("차이 그림은 캔버스 크기이고, 클수록 빨갛다")
    func heat() {
        let diff = PixelDiff.compute(solid(3, 2, 0), solid(3, 2, 255))
        #expect(diff.image.width == 3 && diff.image.height == 2)
        #expect(diff.image.rgba.prefix(4) == [255, 0, 0, 255])
        #expect(PixelDiff.heat(0) == (32, 32, 32))
    }
}

@Suite("프리셋 JSON")
struct PresetTests {
    func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("osd-lab-test-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("모양 값 전부 왕복하면 같다 (기본값, 바꾼 값)")
    func roundTrip() throws {
        var style = OSDStyle()
        #expect(Preset.style(from: try Preset.data(for: style)) == .success(style))
        try style.set(.width, to: "301.5")
        try style.set(.glass, to: "clear")
        try style.set(.tint, to: "#112233")
        try style.set(.shadow, to: "off")
        try style.set(.symbol, to: "moon.fill")
        try style.set(.symbolWeight, to: "bold")
        try style.set(.symbolColor, to: "#FFFFFF80")
        try style.set(.trackColor, to: "#00000040")
        try style.set(.boostColor, to: "#34C759")
        try style.set(.layer, to: "2002")
        try style.set(.visible, to: "1.8")
        #expect(Preset.style(from: try Preset.data(for: style)) == .success(style))
    }

    @Test("파일로 저장하고 불러온다")
    func saveAndLoad() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var style = OSDStyle()
        try style.set(.corner, to: "20")
        guard case .success(let url) = Preset.save(style, name: "light", in: folder) else { Issue.record("저장 실패"); return }
        #expect(url.lastPathComponent == "light.json")
        #expect(Preset.load(name: "light", in: folder) == .success(style))
    }

    @Test("없는 프리셋, 틀린 이름은 거부")
    func failures() {
        let folder = temporaryFolder()
        guard case .failure(.notFound) = Preset.load(name: "nope", in: folder) else { Issue.record("받아 버림"); return }
        guard case .failure(.invalidName) = Preset.load(name: "../x", in: folder) else { Issue.record("받아 버림"); return }
        guard case .failure(.invalidName) = Preset.save(OSDStyle(), name: "a b", in: folder) else { Issue.record("받아 버림"); return }
    }

    @Test("범위 밖 값이나 깨진 JSON은 거부")
    func invalidContent() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: Preset.data(for: OSDStyle())) as? [String: Any])
        json["width"] = 99999
        let tooWide = try JSONSerialization.data(withJSONObject: json)
        guard case .failure(.invalidValues) = Preset.style(from: tooWide) else { Issue.record("받아 버림"); return }

        json["width"] = 260
        json["tint"] = "auto"
        guard case .failure(.invalidValues) = Preset.style(from: try JSONSerialization.data(withJSONObject: json)) else { Issue.record("받아 버림"); return }

        json["tint"] = "bogus"
        guard case .failure(.unreadable) = Preset.style(from: try JSONSerialization.data(withJSONObject: json)) else { Issue.record("받아 버림"); return }

        guard case .failure(.unreadable) = Preset.style(from: Data("not json".utf8)) else { Issue.record("받아 버림"); return }
    }
}

@Suite("색 글")
struct ColorSpecTests {
    @Test("파싱과 되돌리기")
    func parse() {
        #expect(ColorSpec.parse("auto", allowNone: false) == .automatic)
        #expect(ColorSpec.parse("none", allowNone: true) == ColorSpec.none)
        #expect(ColorSpec.parse("none", allowNone: false) == nil)
        #expect(ColorSpec.parse("#ff9f0a", allowNone: false)?.description == "#FF9F0A")
        #expect(ColorSpec.parse("#FF9F0A80", allowNone: false)?.description == "#FF9F0A80")
        #expect(ColorSpec.parse("FF9F0A", allowNone: false) == nil)
        #expect(ColorSpec.parse("#FF9F0", allowNone: false) == nil)
    }
}
