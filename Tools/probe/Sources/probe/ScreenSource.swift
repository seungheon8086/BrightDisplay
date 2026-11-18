import AppKit

/// `screen.`: 내장 디스플레이 NSScreen의 EDR 값 (공개 API). (#8)
@MainActor
struct ScreenSource: Source {
    let prefix = "screen."
    let title = "NSScreen (내장 디스플레이)"

    private static let keys: [(name: String, read: (NSScreen) -> CGFloat)] = [
        ("maximumExtendedDynamicRangeColorComponentValue", \.maximumExtendedDynamicRangeColorComponentValue),
        ("maximumPotentialExtendedDynamicRangeColorComponentValue", \.maximumPotentialExtendedDynamicRangeColorComponentValue),
        ("maximumReferenceExtendedDynamicRangeColorComponentValue", \.maximumReferenceExtendedDynamicRangeColorComponentValue),
    ]

    func read(_ scope: ReadScope) -> SourceReading {
        guard scope == .live else { return SourceReading() }
        let paths = Self.keys.map { [$0.name] }

        guard let display = builtInDisplayID() else {
            return .failed(prefix: prefix, paths: paths, reason: "내장 디스플레이를 찾을 수 없음")
        }
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[screenNumber] as? NSNumber)?.uint32Value == display
        }) else {
            return .failed(prefix: prefix, paths: paths, reason: "내장 디스플레이의 NSScreen이 없음")
        }

        var reading = SourceReading()
        for key in Self.keys {
            let column = columnName(prefix: prefix, path: [key.name])
            reading.columns.append(column)
            reading.values[column] = .real(Double(key.read(screen)))
        }
        return reading
    }
}
