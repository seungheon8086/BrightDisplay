import Foundation

/// 표준 출력·오류에 한 줄씩 바로 쓴다.
package enum Console {
    package static func line(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    package static func error(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
    }
}
