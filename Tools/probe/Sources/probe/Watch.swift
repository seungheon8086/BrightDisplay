import Foundation
import Synchronization

/// Ctrl-C(SIGINT)·SIGTERM을 받으면 true. 신호 처리기 안에서도 안전하게 쓸 수 있는 원자 값이다.
private let stopRequested = Atomic<Bool>(false)

/// `probe watch`: 표준 출력에 CSV를 쓴다. 0.05초마다 한 줄, cbd.는 1초마다. (#8)
@MainActor
enum Watch {
    static let rowInterval: Duration = .milliseconds(50)
    static let slowInterval: Duration = .seconds(1)

    /// fast는 줄마다, slow는 1초마다 읽는다. 열 순서는 fast, slow 순이다.
    static func run(fast: [any Source], slow: any Source) {
        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber) { _ in stopRequested.store(true, ordering: .relaxed) }
        }

        let clock = ContinuousClock()
        let formatter = TimestampFormatter()
        let start = clock.now
        var nextSlowRead = start
        var rowNumber = 0
        var layout: CSVLayout?
        var reported = ReportedProblems()

        while !stopRequested.load(ordering: .relaxed) {
            let time = formatter.string(from: Date())
            let now = clock.now
            var readings = fast.map { (source: $0, reading: $0.read(.live)) }
            if now >= nextSlowRead {
                readings.append((slow, slow.read(.live)))
                nextSlowRead += slowInterval
                if nextSlowRead <= now { nextSlowRead = now + slowInterval }
            }

            // 열은 첫 줄에서 정한다. 그 뒤에 새로 생긴 열(배열이 길어진 경우 등)은 쓰지 않는다.
            let current: CSVLayout
            if let layout {
                current = layout
            } else {
                current = CSVLayout(columns: readings.flatMap(\.reading.columns))
                layout = current
                Output.line(current.header)
            }
            let values = readings.reduce(into: [:]) { $0.merge($1.reading.values) { _, new in new } }
            Output.line(current.line(time: time, values: values))

            // 이유는 소스와 이유의 조합마다 처음 한 번만 쓴다. 멈추는 중에 생긴 실패(도구가 같은 신호를 받음)는 쓰지 않는다.
            for (source, reading) in readings where !reading.problems.isEmpty {
                guard !stopRequested.load(ordering: .relaxed) else { break }
                let newProblems = reported.record(reading.problems, from: source.prefix)
                guard !newProblems.isEmpty else { continue }
                Output.errorLine("probe: \(source.prefix) \(newProblems.joined(separator: "; "))")
            }

            // 다음 줄 시각은 시작 시각 기준 격자로 잡는다. 밀렸으면 지난 칸은 건너뛴다.
            rowNumber += 1
            let afterRow = clock.now
            if start + rowInterval * rowNumber < afterRow {
                rowNumber = Int(((afterRow - start) / rowInterval).rounded(.up))
            }
            let remaining = (start + rowInterval * rowNumber) - clock.now
            if remaining > .zero {
                Thread.sleep(forTimeInterval: remaining.timeInterval)
            }
        }
    }
}

extension Duration {
    /// 초 단위 TimeInterval. Thread.sleep, DispatchTime처럼 초를 받는 API에 넘길 때 쓴다.
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
