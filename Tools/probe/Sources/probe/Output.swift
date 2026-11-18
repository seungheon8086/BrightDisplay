import Foundation

/// 표준 출력·오류에 한 줄씩 바로 쓴다. 버퍼에 쌓지 않으므로 중간에 끝나도 쓴 줄은 남는다. (#8)
enum Output {
    static func line(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    static func errorLine(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
    }
}
