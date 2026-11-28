import CoreGraphics
import Foundation
import Testing
@testable import OSDLabKit

@Suite("state 명령 해석")
struct StateCommandTests {
    @Test("기본 10초, 범위 2–60초")
    func accepted() {
        #expect(LabCommand.parse("state") == .success(.state(seconds: 10)))
        #expect(LabCommand.parse("STATE 5") == .success(.state(seconds: 5)))
        #expect(LabCommand.parse("state 2") == .success(.state(seconds: 2)))
        #expect(LabCommand.parse("state 60") == .success(.state(seconds: 60)))
        #expect(LabCommand.parse("state 2.5") == .success(.state(seconds: 2.5)))
    }

    @Test("범위 밖·숫자 아님·NaN·무한대·인자 둘 거부")
    func rejected() {
        for line in ["state 1.9", "state 60.1", "state 0", "state -5", "state x", "state nan", "state inf", "state 5 6", "state 5s"] {
            guard case .failure = LabCommand.parse(line) else { Issue.record("받아 버림: \(line)"); continue }
        }
    }
}

@Suite("바뀐 것만 남기기")
struct StateDiffTests {
    private func snapshot(_ pairs: KeyValuePairs<String, String>) -> StateSnapshot {
        var result = StateSnapshot()
        for (name, value) in pairs { result.add(name, value) }
        return result
    }

    @Test("이전이 없으면(시작) 모두")
    func initial() {
        let current = snapshot(["a": "1", "b": "2"])
        #expect(StateDiff.changes(from: nil, to: current) == current.fields)
    }

    @Test("같은 값이면 행이 없다")
    func unchanged() {
        let current = snapshot(["a": "1", "b": "2"])
        #expect(StateDiff.changes(from: current, to: current).isEmpty)
    }

    @Test("한 값만 바뀌면 그 값만")
    func oneChanged() {
        let before = snapshot(["a": "1", "b": "2", "c": "3"])
        let after = snapshot(["a": "1", "b": "9", "c": "3"])
        #expect(StateDiff.changes(from: before, to: after) == [StateField(name: "b", value: "9")])
    }

    @Test("여러 값이 바뀌면 읽은 순서대로")
    func severalChanged() {
        let before = snapshot(["a": "1", "b": "2", "c": "3"])
        let after = snapshot(["a": "x", "b": "2", "c": "y"])
        #expect(StateDiff.changes(from: before, to: after).map(\.name) == ["a", "c"])
    }

    @Test("새로 생긴 이름은 바뀐 것, 사라진 이름은 (없음)")
    func appearedAndGone() {
        let before = snapshot(["screen.0": "a", "screen.1": "b"])
        let after = snapshot(["screen.0": "a", "window": "w"])
        #expect(StateDiff.changes(from: before, to: after) == [
            StateField(name: "window", value: "w"),
            StateField(name: "screen.1", value: StateDiff.gone),
        ])
    }

    @Test("한 줄 글은 이름=값을 | 로 잇는다")
    func line() {
        let fields = [StateField(name: "a", value: "1"), StateField(name: "b", value: "x y")]
        #expect(StateDiff.line(fields) == "a=1 | b=x y")
        #expect(StateDiff.line([]) == "")
    }
}

@Suite("state 창 고르기")
struct StateWindowPickingTests {
    private let screen = CGSize(width: 1728, height: 1117)

    private func window(_ owner: String, layer: Int, _ frame: CGRect) -> WindowEntry {
        WindowEntry(id: 1, ownerName: owner, ownerPID: 1, layer: layer, frame: frame, alpha: 1, isOnscreen: true)
    }

    @Test("레이어 0에서 화면과 같은 크기(±1pt)인 창만")
    func screenSized() {
        let windows = [
            window("Safari", layer: 0, CGRect(x: 0, y: 0, width: 1728, height: 1117)),
            window("Notes", layer: 0, CGRect(x: 10, y: 20, width: 1727, height: 1118)),
            window("Mail", layer: 0, CGRect(x: 0, y: 0, width: 1726, height: 1117)),
            window("Finder", layer: 0, CGRect(x: 0, y: 0, width: 800, height: 600)),
            window("Dock", layer: 20, CGRect(x: 0, y: 0, width: 1728, height: 1117)),
        ]
        let picked = StateWindowPicking.screenSizedWindows(in: windows, screenSizes: [screen])
        #expect(picked.map(\.ownerName) == ["Safari", "Notes"])
    }

    @Test("화면이 둘이면 어느 쪽 크기든 맞으면 된다")
    func twoScreens() {
        let external = CGSize(width: 2560, height: 1440)
        let windows = [window("Keynote", layer: 0, CGRect(x: 0, y: 0, width: 2560, height: 1440))]
        #expect(StateWindowPicking.screenSizedWindows(in: windows, screenSizes: [screen, external]).count == 1)
        #expect(StateWindowPicking.screenSizedWindows(in: windows, screenSizes: [screen]).isEmpty)
        #expect(StateWindowPicking.screenSizedWindows(in: windows, screenSizes: []).isEmpty)
    }

    @Test("레이어별 창, 설명은 없음 또는 정렬된 목록")
    func layersAndDescribe() {
        let windows = [
            window("Dock", layer: 20, CGRect(x: 0, y: 1000, width: 1728, height: 117)),
            window("Window Server", layer: 25, CGRect(x: 0, y: 0, width: 1728, height: 33)),
            window("Control Center", layer: 24, CGRect(x: 1525, y: 0, width: 26, height: 33)),
        ]
        #expect(StateWindowPicking.windows(onLayer: 24, in: windows).map(\.ownerName) == ["Control Center"])
        #expect(StateWindowPicking.windows(onLayer: 99, in: windows).isEmpty)
        #expect(StateWindowPicking.describe([]) == "없음")
        #expect(StateWindowPicking.describe([windows[0]]) == "Dock 0.00 1000.00 1728.00 117.00")
        // 창 목록 순서가 바뀌어도 같은 글이 나온다(같은 상태가 바뀐 것으로 잡히지 않게).
        #expect(StateWindowPicking.describe(windows) == StateWindowPicking.describe(windows.reversed()))
    }
}
