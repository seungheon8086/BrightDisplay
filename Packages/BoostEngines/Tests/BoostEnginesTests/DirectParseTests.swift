import BoostEngines
import Foundation
import LabSupport
import Testing
@testable import direct_lab

/// 테스트 11 (#34): 명령 해석, 시작 인자, CSV 줄, plist 읽기
@Suite("direct-lab 해석과 기록")
struct DirectParseTests {
    @Test("명령마다 해석", arguments: [
        ("level 580", DirectCommand.level(580)),
        ("cap 720", .cap(720)),
        ("LEVEL 580.5", .level(580.5)),
        ("level nan", .level(.nan)),
        ("", .confirm),
        ("   \t", .confirm),
        ("ok", .confirm),
        ("restore", .restore),
        ("detach", .detach),
        ("status", .status),
        ("quit", .quit),
        ("note  눈으로 봄  ", .note("눈으로 봄")),
    ])
    func commands(line: String, expected: DirectCommand) {
        let parsed = DirectCommand.parse(line)
        if case .level(let value) = expected, value.isNaN {
            guard case .success(.level(let got)) = parsed else { Issue.record("해석 실패"); return }
            #expect(got.isNaN)
        } else {
            #expect(parsed == .success(expected))
        }
    }

    @Test("해석할 수 없는 줄", arguments: [
        ("foo", DirectCommand.ParseError.unknownCommand("foo")),
        ("level", .missingNumber(command: "level")),
        ("level abc", .notANumber(command: "level", text: "abc")),
        ("level 1 2", .extraArguments(command: "level")),
        ("restore now", .extraArguments(command: "restore")),
        ("note", .missingText(command: "note")),
    ])
    func badCommands(line: String, expected: DirectCommand.ParseError) {
        #expect(DirectCommand.parse(line) == .failure(expected))
    }

    @Test("시작 인자: --stage는 필수이고 1|2|3만 받는다")
    func options() {
        #expect(DirectInvocation.parse(["--stage", "2"]) == .success(.run(DirectLabOptions(stage: .two, outputFolder: nil))))
        #expect(DirectInvocation.parse(["--stage", "3", "--out", "/tmp/x"])
            == .success(.run(DirectLabOptions(stage: .three, outputFolder: "/tmp/x"))))
        #expect(DirectInvocation.parse(["--help"]) == .success(.help))
        for bad in [[], ["--stage"], ["--stage", "0"], ["--stage", "4"], ["--stage", "a"], ["--out", "x"],
                    ["--stage", "1", "--stage", "2"], ["--stage", "1", "--foo", "x"], ["1"]] {
            guard case .failure = DirectInvocation.parse(bad) else {
                Issue.record("거부해야 한다: \(bad)")
                continue
            }
        }
    }

    @Test("events.csv 한 줄: 열 순서, 빈 칸, 숫자 표기, 따옴표")
    func rowLine() {
        let formatter = TimestampFormatter(timeZone: TimeZone(secondsFromGMT: 9 * 3600)!)
        let row = DirectEventRow(
            time: Date(timeIntervalSince1970: 0), event: .readback, stage: .one, key: .level, requestedNits: 580,
            levelNits: 580, capNits: 600, originalLevelNits: 601, originalCapNits: 600, displayBrightnessCap: 1000,
            slider: 0.5, state: .written, detail: "mismatch, \"x\""
        )
        #expect(row.line(formatter: formatter)
            == "1970-01-01T09:00:00.000+09:00,readback,1,level,580.0,580.0,600.0,601.0,600.0,1000.0,0.5,written,\"mismatch, \"\"x\"\"\"")
        #expect(DirectEventRow.columns.count == 13)

        var empty = row
        empty.event = .sample
        empty.key = nil
        empty.requestedNits = nil
        empty.levelNits = nil
        empty.slider = nil
        empty.detail = ""
        #expect(empty.line(formatter: formatter) == "1970-01-01T09:00:00.000+09:00,sample,1,,,,600.0,601.0,600.0,1000.0,,written,")
    }

    @Test("사건 이름은 Issue 목록 그대로")
    func eventNames() {
        #expect(DirectEvent.allCases.map(\.rawValue) == [
            "start", "write", "reject", "readback", "confirm", "unconfirmed_revert", "overwritten", "unstable_skip",
            "restore", "restore_check", "detach", "sample", "status", "note", "extend", "timeout", "hotkey", "signal",
            "quit", "error",
        ])
    }

    @Test("corebrightnessdiag 출력에서 내장 디스플레이의 DisplayBrightnessCap을 꺼낸다")
    func statusInfo() throws {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
              <key>CBDisplayInfo</key><array>
                <dict><key>UUID</key><string>EXT</string><key>builtIn</key><false/></dict>
                <dict><key>UUID</key><string>BUILTIN</string><key>builtIn</key><true/></dict>
              </array>
              <key>CBDisplays</key><dict>
                <key>EXT</key><dict><key>Display</key><dict><key>DisplayBrightnessCap</key><real>111</real></dict></dict>
                <key>BUILTIN</key><dict><key>Display</key><dict><key>DisplayBrightnessCap</key><real>1000.5</real></dict></dict>
              </dict>
            </dict></plist>
            junk after plist
            """
        #expect(try StatusInfo.displayBrightnessCap(from: Data(plist.utf8)) == 1000.5)
        #expect(throws: DisplayBrightnessCapError.self) { try StatusInfo.displayBrightnessCap(from: Data("not a plist".utf8)) }
    }
}
