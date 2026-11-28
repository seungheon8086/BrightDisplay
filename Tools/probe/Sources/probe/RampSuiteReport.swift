import Foundation

/// `suite-<yyyyMMdd-HHmmss>.txt`와 터미널에 내는 묶음 보고. 숫자와 사실만 쓴다. (#88)
struct RampSuiteReport {
    struct Entry: Equatable {
        let number: Int
        let name: String
        /// 기록 폴더. 건너뛰었으면 nil.
        var folder: String?
        /// 자리 맞춘 뒤 슬라이더를 읽어 본 결과.
        var placement: String?
        /// 건너뛴 이유.
        var skipReason: String?
        /// 보낸 키 사건 수와 키 탭이 잡은 키 사건 수. 키 탭이 없으면 잡은 수는 nil.
        var sentCount: Int?
        var caughtCount: Int?
        var failedCount = 0
    }

    var startLines: [String] = []
    var entries: [Entry] = []
    /// 묶음 전체에 대한 알림(Ctrl-C 등).
    var notes: [String] = []
    var endLines: [String] = []
    var elapsedSeconds: Double = 0

    func lines() -> [String] {
        var out = ["# probe ramp-suite 보고", ""]
        out.append("## 시작 상태")
        out += startLines
        out.append("")
        out.append("## 기록 (\(entries.count)개)")
        for entry in entries {
            out.append("기록 \(entry.number) \(entry.name)")
            if let folder = entry.folder { out.append("  폴더: \(folder)") }
            if let placement = entry.placement { out.append("  \(placement)") }
            if let reason = entry.skipReason { out.append("  건너뜀: \(reason)") }
            if let sent = entry.sentCount {
                let caught = entry.caughtCount.map { "키 탭이 잡은 것 \($0)개" } ?? "키 탭 없음"
                out.append("  보낸 키 사건 \(sent)개, \(caught)")
            }
            if entry.failedCount > 0 { out.append("  사건을 만들지 못해 보내지 못한 것 \(entry.failedCount)개") }
        }
        if !notes.isEmpty {
            out.append("")
            out += notes
        }
        out.append("")
        out.append("## 끝 상태")
        out += endLines.isEmpty ? ["확인하지 않음"] : endLines
        out.append("걸린 시간: \(String(format: "%.0f", elapsedSeconds))초")
        return out
    }
}
