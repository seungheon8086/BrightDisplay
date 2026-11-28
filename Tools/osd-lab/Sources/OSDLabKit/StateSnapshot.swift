import CoreGraphics
import Foundation

/// `state`가 한 번 읽은 값 하나. 이름은 `screen.0.frame`처럼 점으로 나눈 글이고, 값은 사람이 읽을 글이다.
/// 읽지 못한 값은 값 자리에 이유를 적는다("읽기 실패: …"). 값이 없는 것과 읽지 못한 것을 구별해야 해서 비워 두지 않는다.
struct StateField: Equatable, Sendable {
    let name: String
    let value: String
}

/// 한 번 읽은 전체. 이름 순서는 읽은 순서를 유지한다(콘솔 줄이 늘 같은 순서로 나오게).
struct StateSnapshot: Equatable, Sendable {
    var fields: [StateField] = []

    mutating func add(_ name: String, _ value: String) {
        fields.append(StateField(name: name, value: value))
    }
}

enum StateDiff {
    /// 값이 사라진 이름(화면이 빠졌을 때 등)에 쓰는 값
    static let gone = "(없음)"

    /// 이전과 달라진 값만. `previous`가 없으면(시작할 때) 모두.
    /// 이전에 있던 이름이 지금 없으면 값을 `gone`으로 해서 알린다. 순서는 지금 것 먼저, 사라진 것은 뒤에 이전 순서대로.
    static func changes(from previous: StateSnapshot?, to current: StateSnapshot) -> [StateField] {
        guard let previous else { return current.fields }
        let before = Dictionary(previous.fields.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
        var result = current.fields.filter { before[$0.name] != $0.value }
        let now = Set(current.fields.map(\.name))
        result += previous.fields.filter { !now.contains($0.name) }.map { StateField(name: $0.name, value: gone) }
        return result
    }

    /// 콘솔·CSV `detail` 칸에 쓰는 한 줄: `이름=값 | 이름=값`
    static func line(_ fields: [StateField]) -> String {
        fields.map { "\($0.name)=\($0.value)" }.joined(separator: " | ")
    }
}

/// 창 목록에서 `state`가 보는 창들을 고르는 순수 함수. 창 이름은 읽지 않는다.
enum StateWindowPicking {
    /// 화면 틀과 같은 크기(±1pt)로 보는 오차
    static let sizeTolerance: CGFloat = 1

    /// 레이어 0이고 어떤 화면과 같은 크기인 창. 전체 화면 앱이나 꽉 채운 창을 가려내려는 신호다.
    /// 크기만 비교한다(창 목록은 왼쪽 위 원점, NSScreen은 왼쪽 아래 원점이라 위치는 변환 없이 못 맞춘다).
    static func screenSizedWindows(in windows: [WindowEntry], screenSizes: [CGSize]) -> [WindowEntry] {
        windows.filter { entry in
            entry.layer == 0 && screenSizes.contains {
                abs($0.width - entry.frame.width) <= sizeTolerance && abs($0.height - entry.frame.height) <= sizeTolerance
            }
        }
    }

    /// 지정한 레이어의 창들. Dock(20), 메뉴바 쪽(24·25)을 본다.
    static func windows(onLayer layer: Int, in windows: [WindowEntry]) -> [WindowEntry] {
        windows.filter { $0.layer == layer }
    }

    /// "소유자 x y w h" 목록을 한 칸에 쓴다. 없으면 "없음". 순서가 흔들리지 않게 소유자·틀로 정렬한다
    /// (창 목록 순서는 앞뒤 순서가 바뀔 수 있어 같은 상태가 바뀐 것으로 잡히는 것을 막는다).
    static func describe(_ windows: [WindowEntry]) -> String {
        guard !windows.isEmpty else { return "없음" }
        return windows
            .map { "\($0.ownerName) \(EventLog.text(of: $0.frame))" }
            .sorted()
            .joined(separator: "; ")
    }
}
