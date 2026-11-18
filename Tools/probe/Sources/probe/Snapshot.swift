import Foundation

/// `probe snapshot`: 지금 값을 사람이 읽는 표로 보여 준다. (#8)
@MainActor
enum Snapshot {
    static func run(sources: [any Source]) {
        let time = TimestampFormatter().string(from: Date())
        // 바뀌는 값을 먼저 모두 읽어 같은 순간에 가깝게 한다.
        let live = sources.map { $0.read(.live) }
        let constants = sources.map { $0.read(.constants) }

        Output.line("probe snapshot  \(time)")
        Output.line("기종   \(SystemInfo.model ?? "알 수 없음")")
        Output.line("macOS  \(SystemInfo.osVersion)")

        for (index, source) in sources.enumerated() {
            let readings = [live[index], constants[index]]
            Output.line("")
            Output.line("[\(source.prefix)] \(source.title) — \(status(of: readings))")

            let width = readings.flatMap(\.columns).map(\.count).max() ?? 0
            for (reading, heading) in zip(readings, [nil, "고정값 (snapshot에만)"]) where !reading.columns.isEmpty {
                if let heading { Output.line("  \(heading)") }
                for column in reading.columns {
                    let value = reading.values[column]?.text ?? "(없음)"
                    Output.line("  \(column.padding(toLength: width, withPad: " ", startingAt: 0))  \(value)")
                }
            }
        }
    }

    private static func status(of readings: [SourceReading]) -> String {
        // live와 constants가 같은 이유(항목 없음 등)를 함께 낼 수 있어 한 번만 보여 준다.
        var seen: Set<String> = []
        let problems = readings.flatMap(\.problems).filter { seen.insert($0).inserted }.joined(separator: "; ")
        if readings.allSatisfy({ $0.values.isEmpty }) {
            return "사용 불가 (\(problems.isEmpty ? "읽은 값 없음" : problems))"
        }
        return problems.isEmpty ? "사용 가능" : "사용 가능, 일부 실패 (\(problems))"
    }
}
