import Foundation

/// 표준 출력·오류에 한 줄씩 바로 쓴다.
enum Console {
    static func line(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    static func error(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
    }
}

/// 종료 코드. Packages의 시험 도구와 같은 표지만, 서로 의존하지 않으려고 따로 둔다.
enum ExitCode {
    /// `quit`, 표준 입력 EOF, 도움말
    static let normal: Int32 = 0
    /// 실행 실패: 기록 폴더·파일을 못 만듦, 기록 쓰기 실패
    static let failure: Int32 = 1
    /// 자동 종료(마지막 명령 뒤 300초)
    static let timeout: Int32 = 2
    /// 시작 인자 오류 (sysexits.h EX_USAGE)
    static let usage: Int32 = 64

    /// 신호로 끝날 때는 셸 관례대로 128 + 신호 번호(SIGINT 130, SIGTERM 143)
    static func signal(_ number: Int32) -> Int32 { 128 + number }
}
