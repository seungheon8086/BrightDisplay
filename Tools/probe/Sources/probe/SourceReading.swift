/// 소스 하나를 한 번 읽은 결과. (#8)
struct SourceReading: Equatable, Sendable {
    /// 열 이름 순서. 찾지 못한 키도 열 이름은 들어 있다.
    var columns: [String] = []
    /// 열 이름 → 값. 찾지 못한 키는 들어 있지 않다.
    var values: [String: ProbeValue] = [:]
    /// 읽지 못한 이유. 비어 있으면 모두 읽었다.
    var problems: [String] = []

    /// 소스 전체를 읽지 못했을 때. 열 이름은 남기고 값만 비운다.
    static func failed(prefix: String, paths: [PropertyPath], reason: String) -> SourceReading {
        SourceReading(
            columns: paths.map { columnName(prefix: prefix, path: $0) },
            problems: [reason]
        )
    }

    /// 트리에서 키 경로마다 값을 꺼낸다. 딕셔너리·배열은 원소마다 열 하나가 된다.
    static func collect(prefix: String, paths: [PropertyPath], in root: PropertyNode) -> SourceReading {
        var reading = SourceReading()
        var missing: [String] = []
        for path in paths {
            guard let node = root.node(at: path) else {
                reading.columns.append(columnName(prefix: prefix, path: path))
                missing.append(path.joined(separator: "."))
                continue
            }
            for (subpath, value) in node.flattened() {
                let name = columnName(prefix: prefix, path: path + subpath)
                reading.columns.append(name)
                reading.values[name] = value
            }
        }
        if !missing.isEmpty {
            reading.problems.append("키 없음: " + missing.joined(separator: ", "))
        }
        return reading
    }

    mutating func append(_ other: SourceReading) {
        columns += other.columns
        values.merge(other.values) { _, new in new }
        problems += other.problems
    }
}

/// 열 이름: 접두어 + 원래 키 경로. 예: cbd.Display.EDRState.SDR
func columnName(prefix: String, path: PropertyPath) -> String {
    prefix + path.joined(separator: ".")
}
