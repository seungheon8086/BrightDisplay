/// 시작 인자를 해석하지 못했을 때의 오류 글
package struct UsageError: Error, Equatable, CustomStringConvertible {
    package let description: String

    package init(description: String) {
        self.description = description
    }
}

/// 시험 도구의 종료 코드 (Claude가 정함, PR에 적는다). overlay-lab과 direct-lab이 같은 표를 쓴다.
package enum LabExitCode {
    /// `quit` 명령, 표준 입력 EOF, patterns 완료, 도움말
    package static let normal: Int32 = 0
    /// 실행 실패: 기록 파일, 단축키 등록, 내장 화면 없음, 기록 쓰기 실패, 시작 조건 실패
    package static let failure: Int32 = 1
    /// 자동 종료(마지막 명령 뒤 120초)
    package static let timeout: Int32 = 2
    /// 긴급 키 ⌃⌥⌘B
    package static let hotkey: Int32 = 3
    /// 시작 인자 오류 (sysexits.h EX_USAGE)
    package static let usage: Int32 = 64

    /// 신호로 끝날 때는 셸 관례대로 128 + 신호 번호(SIGINT 130, SIGTERM 143)
    package static func signal(_ number: Int32) -> Int32 { 128 + number }
}
