import Testing
@testable import probe

@Suite("ramp-suite 인자 풀이")
struct RampSuiteArgumentsTests {
    @Test("인자가 없으면 앱 경로 없음")
    func none() {
        #expect(RampSuiteArguments.parse([]) == .success(RampSuiteArguments(appPath: nil)))
    }

    @Test("--app 경로")
    func appPath() {
        #expect(RampSuiteArguments.parse(["--app", "/Applications/A.app"]) == .success(RampSuiteArguments(appPath: "/Applications/A.app")))
        #expect(RampSuiteArguments.parse(["--app", "~/Library/A.app"]) == .success(RampSuiteArguments(appPath: "~/Library/A.app")))
    }

    @Test("값이 없거나 이상하면 거부한다", arguments: [
        ["--app"], ["--app", ""], ["--app", "--other"], ["/Applications/A.app"], ["--app", "a", "b"], ["--app", "a", "--app", "b"], ["30"], ["--apps", "a"],
    ])
    func rejects(arguments: [String]) {
        guard case .failure = RampSuiteArguments.parse(arguments) else {
            Issue.record("\(arguments)가 받아들여짐")
            return
        }
    }
}
