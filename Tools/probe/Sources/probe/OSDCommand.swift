import CoreGraphics
import Foundation
import ObjectiveC

/// `probe osd methods` / `probe osd show ...` (#63)
///
/// - `methods`: OSDManager의 메서드와 이름에 OSD가 든 클래스를 기록한다. 화면을 바꾸지 않는다.
/// - `show`: 인코딩이 가설과 같을 때만 기본 OSD를 한 번 띄운다. 화면에 OSD가 뜨므로 사용자가 직접 실행한다.
///
/// 기록은 저장소 밖 `~/bright-data/probe/osd-<YYYYMMDD-HHMMSS>/`에 쓴다.
@MainActor
enum OSDCommand {
    /// 가설: 공개 토론에 알려졌다고 들은 모양이다. 출처는 찾지 못했다. 확인 전이다.
    /// `-(void)showImage:(long long)onDisplayID:(unsigned)priority:(unsigned)msecUntilFade:(unsigned)filledChiclets:(unsigned)totalChiclets:(unsigned)locked:(BOOL)`
    static let showSelector = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
    static let showHypothesis = "v@:qIIIIIB"
    static let sharedSelector = "sharedManager"
    /// `+(OSDManager *)sharedManager`
    static let sharedHypothesis = "@@:"

    static func run(_ arguments: [String]) -> Int32 {
        switch arguments.first {
        case "methods" where arguments.count == 1:
            return methods()
        case "show":
            switch OSDShowArguments.parse(Array(arguments.dropFirst())) {
            case .success(let parsed): return show(parsed)
            case .failure(let error):
                Output.errorLine("probe: osd show: \(error.message)")
                return 64
            }
        default:
            Output.errorLine("사용법: probe osd methods | probe osd show --filled N --total M [--image K] [--fade-ms MS] [--priority P]")
            return 64
        }
    }

    // MARK: methods

    private static func methods() -> Int32 {
        let cls: AnyClass
        switch OSDRuntime.loadManagerClass() {
        case .success(let loaded): cls = loaded
        case .failure(let failure):
            Output.errorLine("probe: osd methods: \(failure.reason)")
            return 1
        }

        var lines: [String] = []
        lines.append("# probe osd methods — \(SystemInfo.osdSystemLine)")
        lines.append("# 프레임워크: \(OSDRuntime.frameworkPath)")
        lines.append("")
        lines.append("## 이름에 OSD가 든 클래스")
        lines += OSDRuntime.classNamesContainingOSD().map { "  \($0)" }
        lines.append("")
        lines.append("## \(OSDRuntime.className) 클래스 메서드 (+)")
        // 메타클래스: object_getClass(클래스)가 클래스 메서드를 가진다.
        lines += OSDRuntime.methods(of: object_getClass(cls)!).map { "  + \($0.selector)  \($0.encoding)" }
        lines.append("")
        lines.append("## \(OSDRuntime.className) 인스턴스 메서드 (-)")
        lines += OSDRuntime.methods(of: cls).map { "  - \($0.selector)  \($0.encoding)" }

        for line in lines { Output.line(line) }
        guard let folder = makeRecordFolder() else { return 0 }
        write(lines.joined(separator: "\n") + "\n", to: folder.appendingPathComponent("methods.txt"))
        Output.errorLine("기록: \(folder.path)")
        return 0
    }

    // MARK: show

    private static func show(_ args: OSDShowArguments) -> Int32 {
        let folder = makeRecordFolder()
        let log = ShowLog(folder: folder, args: args)

        let cls: AnyClass
        switch OSDRuntime.loadManagerClass() {
        case .success(let loaded): cls = loaded
        case .failure(let failure): return refuse(failure.reason, log)
        }
        guard let display = builtInDisplayID() else { return refuse("내장 디스플레이를 찾을 수 없음", log) }

        // 1. 공유 인스턴스를 얻는 클래스 메서드
        guard let sharedMethod = class_getClassMethod(cls, NSSelectorFromString(sharedSelector)) else {
            return refuse("클래스 메서드 없음: +\(sharedSelector)", log)
        }
        let sharedEncoding = method_getTypeEncoding(sharedMethod).map { String(cString: $0) } ?? ""
        if case .mismatch(let reason) = OSDEncoding.compare(actual: sharedEncoding, hypothesis: sharedHypothesis) {
            return refuse("+\(sharedSelector) 인코딩이 가설과 다름: \(reason). 실제 인코딩: \(sharedEncoding)", log)
        }

        // 2. 보이는 인스턴스 메서드
        guard let showMethod = class_getInstanceMethod(cls, NSSelectorFromString(showSelector)) else {
            return refuse("인스턴스 메서드 없음: -\(showSelector)", log)
        }
        let showEncoding = method_getTypeEncoding(showMethod).map { String(cString: $0) } ?? ""
        if case .mismatch(let reason) = OSDEncoding.compare(actual: showEncoding, hypothesis: showHypothesis) {
            return refuse("-\(showSelector) 인코딩이 가설과 다름: \(reason). 실제 인코딩: \(showEncoding)", log)
        }

        // 인코딩을 확인했으므로 IMP를 가설 모양의 C 함수로 바꿔 부른다.
        typealias SharedFunction = @convention(c) (AnyClass, Selector) -> AnyObject?
        typealias ShowFunction = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let sharedFunction = unsafeBitCast(method_getImplementation(sharedMethod), to: SharedFunction.self)
        guard let manager = sharedFunction(cls, NSSelectorFromString(sharedSelector)) else {
            return refuse("+\(sharedSelector)가 nil을 돌려줌", log)
        }
        let showFunction = unsafeBitCast(method_getImplementation(showMethod), to: ShowFunction.self)
        showFunction(
            manager, NSSelectorFromString(showSelector),
            Int64(args.image), display, UInt32(args.priority), UInt32(args.fadeMilliseconds),
            UInt32(args.filled), UInt32(args.total), false
        )
        // 요청이 다른 프로세스로 넘어갈 시간을 준다. 바로 끝나면 OSD가 안 뜰 수도 있다(추론).
        RunLoop.current.run(until: Date(timeIntervalSinceNow: Double(args.fadeMilliseconds) / 1000 + 0.5))

        log.record(called: true, reason: "호출함 (display \(display))")
        Output.line("probe: osd show 호출함 — \(args.filled)/\(args.total) 칸, image \(args.image), \(args.fadeMilliseconds)ms, priority \(args.priority), display \(display)")
        if let folder { Output.errorLine("기록: \(folder.path)") }
        return 0
    }

    private static func refuse(_ reason: String, _ log: ShowLog) -> Int32 {
        log.record(called: false, reason: reason)
        Output.errorLine("probe: osd show: 부르지 않음 — \(reason)")
        return 1
    }

    // MARK: 기록

    /// `~/bright-data/probe/osd-<YYYYMMDD-HHMMSS>/`를 만든다. 못 만들면 nil(표준 출력에는 그대로 나온다).
    private static func makeRecordFolder() -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("bright-data/probe/osd-\(formatter.string(from: Date()))", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            Output.errorLine("probe: 기록 폴더를 만들 수 없음 (\(error.localizedDescription))")
            return nil
        }
    }

    private static func write(_ text: String, to url: URL) {
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            Output.errorLine("probe: 기록을 쓸 수 없음 (\(error.localizedDescription))")
        }
    }

    /// show.csv 한 줄: 시각, 인자, 호출했는지, 이유.
    @MainActor
    private struct ShowLog {
        let folder: URL?
        let args: OSDShowArguments

        func record(called: Bool, reason: String) {
            guard let folder else { return }
            let time = TimestampFormatter().string(from: Date())
            let argText = "filled=\(args.filled) total=\(args.total) image=\(args.image) fade-ms=\(args.fadeMilliseconds) priority=\(args.priority)"
            let text = csvLine(["time", "args", "called", "reason"]) + "\n"
                + csvLine([time, argText, called ? "yes" : "no", reason]) + "\n"
            OSDCommand.write(text, to: folder.appendingPathComponent("show.csv"))
        }
    }
}

extension SystemInfo {
    /// 기록 머리에 쓰는 한 줄.
    static var osdSystemLine: String {
        "\(model ?? "모델 모름"), macOS \(osVersion)"
    }
}
