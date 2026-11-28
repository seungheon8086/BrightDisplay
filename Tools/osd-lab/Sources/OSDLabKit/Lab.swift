import AppKit

/// osd-lab 실행 중 상태와 명령 처리. 화면에 창을 띄우고 화면을 캡처하므로 사용자가 직접 실행한다. (#63 2단계)
///
/// 안전: 마지막 명령 뒤 300초 자동 종료, `quit`, 표준 입력 EOF, SIGINT·SIGTERM. 밝기·슬라이더·키 탭은 건드리지 않는다.
@MainActor
public final class Lab {
    static let autoExitSeconds: TimeInterval = 300
    /// 진짜 OSD가 나타난 뒤 "완전히 보인" 그림을 한 번 더 찍기까지 기다리는 시간(초). Claude가 정함.
    static let settleSeconds: TimeInterval = 0.35
    /// 창 목록을 읽는 간격. 보인 시간의 오차가 이 정도다.
    static let pollInterval: Duration = .milliseconds(20)
    /// 진짜 OSD가 나타난 뒤 사라지기를 기다리는 최대 시간(초)
    static let disappearWaitSeconds: TimeInterval = 30

    /// 진짜 OSD를 캡처한 결과(기준).
    struct Reference {
        /// 창 목록 좌표(왼쪽 위 원점)
        var frame: CGRect
        var layer: Int
        var visibleSeconds: Double?
        /// 완전히 보인 뒤의 그림. 권한이 없었거나 캡처가 실패하면 nil
        var settledImage: PixelImage?
        /// 창 틀 둘레(여백 20pt)의 화면 영역(창 목록 좌표)과 그 그림(배경 포함). 캡처가 실패하면 nil
        var region: CGRect?
        var regionImage: PixelImage?
        /// 캡처 때의 배경 화면 경로와 모드(밝음·어두움 등). compare가 같은 배경 위 비교인지 확인한다.
        var wallpaper: String
        var mode: String
        var capturedAt: ContinuousClock.Instant
    }

    /// `compare side`가 앱 OSD를 진짜 OSD 옆으로 옮길 때 두 OSD 사이에 두는 간격(pt). Claude가 정함.
    static let sideGap = 20.0

    let log: EventLog
    let panel = OSDPanel()
    private var style = OSDStyle()
    /// 사용자가 `set`·`load`로 건드린 필드. capture가 측정값을 채울 때 건드린 값은 덮어쓰지 않는다.
    private var touched: Set<StyleField> = []
    private var level = 0.5
    var reference: Reference?
    private var busy = false
    private var realCount = 0, oursCount = 0
    /// 이번 실행의 `record` 횟수(`record-NNN` 폴더 번호)와 지금 도는 `record`(quit 때 멈추려고 잡아 둔다)
    var recordCount = 0
    var activeRecording: RecordSession?
    private var autoExitTimer: Timer?
    private var signalSources: [any DispatchSourceSignal] = []

    init(log: EventLog) {
        self.log = log
    }

    /// 전체 흐름. 돌아오지 않는다.
    public static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let log: EventLog
        do {
            log = try EventLog(folder: EventLog.defaultFolder(now: Date()))
        } catch {
            Console.error("osd-lab: \(error)")
            exit(ExitCode.failure)
        }
        let lab = Lab(log: log)
        lab.installSignals()
        lab.start()
        app.run()
        exit(ExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    // MARK: - 시작과 종료

    private func installSignals() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [self] in
                MainActor.assumeIsolated {
                    stop(event: "signal", detail: number == SIGINT ? "SIGINT" : "SIGTERM", code: ExitCode.signal(number))
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func start() {
        let pid = ProcessInfo.processInfo.processIdentifier
        record(EventLog.Row(event: "start", detail: "pid=\(pid) out=\(log.folder.path)"))
        Console.line("""
            osd-lab 시작 (pid \(pid))
            기록: \(log.folder.path)
            화면 기록 권한: \(WindowCapture.hasPermission ? "있음" : "없음 (capture가 요청하고 틀만 잰다)")
            명령: capture [초] | record [초] [stripes] | state [초] | show | compare [side] [--hold <초>] | level <0–2> | color <#RRGGBB> | set <이름> <값> | save <이름> | load <이름> | status | note <글> | help | quit
            비공개 API(PrivateWindowTricks.swift, 시험 도구 안에서만):
            \(TrickPanel.availabilityLines().map { "  " + $0 }.joined(separator: "\n"))
            안전: 마지막 명령 뒤 \(Int(Self.autoExitSeconds))초에 자동 종료, quit, EOF, Ctrl+C
            """)
        restartAutoExitTimer()
        startReadingStandardInput()
    }

    private func startReadingStandardInput() {
        let thread = Thread { [self] in
            while let line = readLine(strippingNewline: true) {
                DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(line: line) } }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.stop(event: "quit", detail: "표준 입력 닫힘(EOF)", code: ExitCode.normal) }
            }
        }
        thread.start()
    }

    private func restartAutoExitTimer() {
        autoExitTimer?.invalidate()
        autoExitTimer = Timer.scheduledTimer(withTimeInterval: Self.autoExitSeconds, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                stop(event: "timeout", detail: "마지막 명령 뒤 \(Int(Self.autoExitSeconds))초", code: ExitCode.timeout)
            }
        }
    }

    private func stop(event: String, detail: String, code: Int32) -> Never {
        panel.dismiss()
        if let recording = activeRecording {
            // record 도중: 스트림·키 탭·창 목록 타이머를 멈추고 줄무늬 창을 닫은 뒤 끝낸다. 쓰다 만 파일은 만들지 않는다.
            recording.abort()
            activeRecording = nil
            record(EventLog.Row(event: "record-aborted", detail: "\(detail) → 스트림·탭·줄무늬 창 정리, 파일은 쓰지 않음"))
        }
        let message = "\(detail) → 종료(코드 \(code))"
        record(EventLog.Row(event: event, detail: message))
        if code == ExitCode.normal { Console.line(message) } else { Console.error("osd-lab: \(message)") }
        exit(code)
    }

    // MARK: - 명령

    func handle(line: String) {
        let command: LabCommand
        switch LabCommand.parse(line) {
        case .failure(let error):
            Console.error("명령 오류: \(error)")
            record(EventLog.Row(event: "error", detail: "명령 해석 실패: \(error) [입력: \(line)]"))
            return
        case .success(let parsed):
            command = parsed
        }
        restartAutoExitTimer()

        if busy {
            if command == .quit { stop(event: "quit", detail: "quit 명령(작업 중)", code: ExitCode.normal) }
            Console.error("작업 중이다. 끝난 뒤에 입력하라 (quit만 바로 받는다)")
            return
        }

        switch command {
        case .capture(let seconds):
            run { await self.capture(seconds: seconds) }
        case .show:
            show()
        case .record(let seconds, let stripes):
            run { await self.recordAnimation(seconds: seconds, stripes: stripes) }
        case .state(let seconds):
            run { await self.watchState(seconds: seconds) }
        case .compare:
            run { await self.compare(side: false, hold: 0) }
        case .compareWith(let side, let hold):
            run { await self.compare(side: side, hold: hold) }
        case .level(let value):
            level = value
            panel.update(level: value)
            record(EventLog.Row(event: "level", style: style.summary, detail: "level=\(value)"))
            Console.line("level \(value)  (채움 \(fillText(value)))")
        case .color(let color):
            style.boostColor = color
            touched.insert(.boostColor)
            refreshVisiblePanel()
            record(EventLog.Row(event: "color", style: style.summary, detail: "\(color)"))
            Console.line("덧입힘 색 \(color)")
        case .set(let field, let value):
            do throws(OSDStyle.SetError) {
                var candidate = style
                try candidate.set(field, to: value)
                // 흐림 함수를 못 찾았으면 0보다 큰 값은 받지 않는다(받아 두고 안 되는 척하지 않는다).
                if field == .blur, candidate.blur > 0, !WindowBlur.isAvailable {
                    Console.error("거부: blur \(value): \(WindowBlur.BlurError.unavailable). 이 Mac에서는 흐림을 쓸 수 없다")
                    record(EventLog.Row(event: "error", detail: "blur 거부: \(WindowBlur.BlurError.unavailable)"))
                    return
                }
                style = candidate
            } catch {
                Console.error("거부: \(error)")
                return
            }
            touched.insert(field)
            refreshVisiblePanel()
            record(EventLog.Row(event: "set", style: style.summary, detail: "\(field.rawValue)=\(value)"))
            Console.line("\(field.rawValue) = \(style.text(of: field))")
        case .save(let name):
            switch Preset.save(style, name: name) {
            case .success(let url):
                record(EventLog.Row(event: "save", style: style.summary, detail: url.path))
                Console.line("저장: \(url.path)")
            case .failure(let error):
                Console.error("거부: \(error)")
            }
        case .load(let name):
            switch Preset.load(name: name) {
            case .success(let loaded):
                style = loaded
                touched = Set(StyleField.allCases)
                refreshVisiblePanel()
                record(EventLog.Row(event: "load", style: style.summary, detail: name))
                Console.line("불러옴: \(name)")
            case .failure(let error):
                Console.error("거부: \(error)")
            }
        case .status:
            Console.line(statusText())
            record(EventLog.Row(event: "status", style: style.summary))
        case .note(let text):
            record(EventLog.Row(event: "note", detail: text))
            Console.line("기록: \(text)")
        case .help:
            Console.line(Self.helpText)
        case .quit:
            stop(event: "quit", detail: "quit 명령", code: ExitCode.normal)
        case .extend:
            record(EventLog.Row(event: "extend"))
        }
    }

    /// 비동기 작업 하나를 돌린다. 끝날 때까지 다른 명령은 막는다.
    private func run(_ work: @escaping @MainActor () async -> Void) {
        busy = true
        Task { @MainActor in
            await work()
            busy = false
            restartAutoExitTimer()
        }
    }

    // MARK: - show

    /// 지금 모양으로 보이는 창의 틀(창 목록 좌표). 기준이 없으면 추정 위치를 쓴다.
    /// - Parameter extraOffsetX: `compare side`가 앱 OSD를 옆으로 옮길 때 더하는 값(pt, 오른쪽이 +). 모양 값 offsetX는 바꾸지 않는다.
    private func targetFrame(extraOffsetX: Double = 0) -> (frame: CGRect, estimated: Bool) {
        let size = CGSize(width: style.width, height: style.height)
        let offsetX = style.offsetX + extraOffsetX
        if let reference {
            return (Geometry.placedFrame(reference: reference.frame, size: size, offsetX: offsetX, offsetY: style.offsetY), false)
        }
        let screen = ScreenTools.builtInScreenFrameInWindowList() ?? CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let estimate = Geometry.estimatedFrame(screen: screen, size: size)
        return (Geometry.placedFrame(reference: estimate, size: size, offsetX: offsetX, offsetY: style.offsetY), true)
    }

    private func present(using style: OSDStyle, extraOffsetX: Double = 0) -> (frame: CGRect, estimated: Bool) {
        let target = targetFrame(extraOffsetX: extraOffsetX)
        panel.apply(style: style, level: level)
        panel.present(frame: Geometry.appKitFrame(fromWindowListFrame: target.frame, primaryScreenHeight: ScreenTools.primaryScreenHeight()))
        for problem in panel.trickProblems {
            Console.error("비공개 기능 실패(해당 기능만 꺼짐): \(problem)")
            record(EventLog.Row(event: "error", detail: "비공개 기능: \(problem)"))
        }
        return target
    }

    private func show() {
        let target = present(using: style)
        let place = target.estimated ? "추정 위치(기준 없음: 먼저 capture)" : "기억한 틀 기준"
        record(EventLog.Row(event: "show", frame: target.frame, layer: Int(style.layer), style: style.summary,
                            detail: "level=\(level) \(place)"))
        Console.line("보임: \(EventLog.text(of: target.frame)) (\(place)), level \(level), 채움 \(fillText(level))")
    }

    /// 창이 이미 보이는 중에 모양이 바뀌면 바로 다시 그린다.
    private func refreshVisiblePanel() {
        if panel.isVisible { _ = present(using: style) }
    }

    // MARK: - capture

    private func capture(seconds: Double) async {
        let permission = WindowCapture.requestPermission()
        let mode = ScreenTools.modeDescription()
        record(EventLog.Row(event: "capture-start", mode: mode.mode, accessibility: mode.accessibility,
                            detail: "seconds=\(seconds) permission=\(permission) wallpaper=\(mode.wallpaper)"))
        if !permission {
            Console.line("화면 기록 권한이 없다. 요청했다. 허용한 뒤 터미널을 다시 시작해야 반영될 수 있다. 이번에는 틀만 잰다.")
        }
        panel.dismiss()  // 우리 창이 새 창으로 잡히지 않게. (우리 프로세스 창은 어차피 뺀다.)

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let before = ScreenTools.windowList()
        Console.line("지금 밝기 키를 한 번 누르라 (\(Int(seconds))초 안에)…")

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(seconds)
        var found: (entry: WindowEntry, time: ContinuousClock.Instant, all: [WindowEntry])?
        while clock.now < deadline {
            let after = ScreenTools.windowList()
            let candidates = WindowPicking.newCandidates(before: before, after: after, ownPID: ownPID)
            if let first = candidates.first {
                found = (first, clock.now, candidates)
                break
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        guard let found else {
            record(EventLog.Row(event: "capture-none", detail: "새 OSD 창 후보 없음"))
            Console.error("새 OSD 창을 찾지 못했다 (후보: 새로 생긴, 레이어 1 이상, 80–800 × 30–500pt, 우리 창 아님)")
            return
        }

        let snapshot = ScreenTools.windowList()
        let controlCenter = WindowPicking.controlCenterItems(in: snapshot)
        let candidateText = found.all.map { "id=\($0.id) owner=\($0.ownerName) layer=\($0.layer) frame=\(EventLog.text(of: $0.frame))" }
        record(EventLog.Row(event: "capture-found", frame: found.entry.frame, layer: found.entry.layer,
                            detail: "소유자=\(found.entry.ownerName) 후보 \(found.all.count)개: " + candidateText.joined(separator: " | ")))
        Console.line("찾음: \(EventLog.text(of: found.entry.frame)) (x y w h, pt), 레이어 \(found.entry.layer), 소유자 \(found.entry.ownerName)")
        if found.all.count > 1 { Console.line("  후보 \(found.all.count)개 중 레이어가 가장 높은 것을 골랐다. 나머지는 events.csv에 있다.") }
        for item in controlCenter {
            record(EventLog.Row(event: "control-center-item", frame: item.frame, layer: item.layer,
                                detail: "OSD 위쪽 가장자리와의 세로 거리 \(String(format: "%.2f", found.entry.frame.minY - item.frame.maxY))pt"))
            Console.line("  제어 센터 메뉴바 항목 창: \(EventLog.text(of: item.frame)), OSD 위쪽과 세로 거리 \(String(format: "%.2f", found.entry.frame.minY - item.frame.maxY))pt")
        }
        if controlCenter.isEmpty { Console.line("  제어 센터 메뉴바 항목 창을 못 찾았다(이름을 읽지 않고 소유자 이름으로만 고른다)") }

        realCount += 1
        let tag = String(format: "%03d", realCount)
        // 1) 나타난 직후
        if permission { await saveReal(windowID: found.entry.id, frame: found.entry.frame, name: "real-\(tag)-first.png", event: "real-first") }

        // 2) 완전히 보인 뒤
        try? await Task.sleep(for: .seconds(Self.settleSeconds))
        var settledEntry = found.entry
        var settledImage: PixelImage?
        let settledList = ScreenTools.windowList()
        if let current = settledList.first(where: { $0.id == found.entry.id }) { settledEntry = current }
        if permission, WindowPicking.isStillVisible(id: found.entry.id, in: settledList) {
            settledImage = await saveReal(windowID: settledEntry.id, frame: settledEntry.frame, name: "real-\(tag)-settled.png", event: "real-settled")
        }
        // 2-b) 같은 순간의 화면 영역(창 틀 + 여백, 배경 포함). 창이 아직 보일 때 바로 찍는다.
        var regionShot: (region: CGRect, image: PixelImage)?
        if permission, WindowPicking.isStillVisible(id: found.entry.id, in: ScreenTools.windowList()) {
            regionShot = await saveRealRegion(around: settledEntry.frame, tag: tag)
        }

        // 3) 사라지기를 기다려 보인 시간을 잰다(처음 본 때부터 마지막으로 본 때까지).
        var lastSeen = clock.now
        let waitEnd = clock.now + .seconds(Self.disappearWaitSeconds)
        while clock.now < waitEnd {
            if WindowPicking.isStillVisible(id: found.entry.id, in: ScreenTools.windowList()) {
                lastSeen = clock.now
            } else {
                break
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        let visible = (lastSeen - found.time).timeInterval
        let stillThere = clock.now >= waitEnd

        reference = Reference(frame: settledEntry.frame, layer: settledEntry.layer, visibleSeconds: stillThere ? nil : visible,
                              settledImage: settledImage, region: regionShot?.region, regionImage: regionShot?.image,
                              wallpaper: mode.wallpaper, mode: mode.mode, capturedAt: clock.now)
        record(EventLog.Row(event: "capture-done", frame: settledEntry.frame, layer: settledEntry.layer, mode: mode.mode,
                            accessibility: mode.accessibility, style: style.summary,
                            detail: stillThere ? "\(Int(Self.disappearWaitSeconds))초가 지나도 사라지지 않음"
                                : String(format: "보인 시간 %.2f초(±%.2f)", visible, 0.04)))
        Console.line(stillThere ? "\(Int(Self.disappearWaitSeconds))초가 지나도 사라지지 않았다. 보인 시간은 기록하지 않는다."
                     : String(format: "보인 시간 %.2f초 (처음 본 때부터 마지막으로 본 때까지, 오차 ±0.04초)", visible))
        adoptMeasurements(frame: settledEntry.frame, layer: settledEntry.layer, visible: stillThere ? nil : visible)
        Console.line("모드: \(mode.mode); 손쉬운 사용: \(mode.accessibility)")
        Console.line(settledImage == nil ? "기준 그림 없음: compare는 쓸 수 없다." : "기준 그림 저장됨. 이제 level을 진짜 OSD의 막대 위치에 맞추고 compare.")
        if regionShot != nil { Console.line("영역 그림(배경 포함)도 저장됨. 배경 화면을 바꾸지 말고 compare하라.") }
    }

    /// 사용자가 건드리지 않은 값만 측정값으로 채운다.
    private func adoptMeasurements(frame: CGRect, layer: Int, visible: Double?) {
        var adopted: [String] = []
        func adopt(_ field: StyleField, _ value: Double) {
            guard !touched.contains(field), let range = field.range, range.contains(value) else { return }
            try? style.set(field, to: "\(value)")
            adopted.append("\(field.rawValue)=\(style.text(of: field))")
        }
        // 너비·높이는 채우지 않는다: 잰 값은 그림자를 포함한 창 틀(367×154)이고, 눈에 보이는 캡슐(305×65)은 사용자가 맞춘 기본값이다.
        // capture가 바꾸는 것은 위치 기준(기억한 틀), 레이어, 보인 시간뿐이다.
        adopt(.layer, Double(layer))
        if let visible { adopt(.visible, visible.rounded(toPlaces: 2)) }
        if !adopted.isEmpty {
            Console.line("측정값을 모양에 채웠다(건드리지 않은 값만): " + adopted.joined(separator: ", "))
            record(EventLog.Row(event: "adopt", style: style.summary, detail: adopted.joined(separator: " ")))
        }
    }

    /// 진짜 OSD 창 틀 둘레의 화면 영역을 찍어 `real-NNN-region.png`로 저장한다. 실패하면 이유를 보이고 nil.
    private func saveRealRegion(around frame: CGRect, tag: String) async -> (region: CGRect, image: PixelImage)? {
        do {
            let shot = try await WindowCapture.captureRegion(around: frame)
            let url = log.folder.appendingPathComponent("real-\(tag)-region.png")
            try ImageConversion.writePNG(shot.image, to: url)
            record(EventLog.Row(event: "real-region", frame: shot.region,
                                detail: "\(url.path) \(shot.image.width)×\(shot.image.height)px 창 틀 + 여백 \(Int(RegionFrame.margin))pt"))
            Console.line("영역 그림: \(url.path) (\(shot.image.width)×\(shot.image.height)px, 영역 \(EventLog.text(of: shot.region)))")
            guard let pixels = ImageConversion.pixelImage(from: shot.image) else { return nil }
            return (shot.region, pixels)
        } catch {
            record(EventLog.Row(event: "error", frame: frame, detail: "real-\(tag)-region.png: \(error)"))
            Console.error("영역 캡처 실패: \(error)")
            return nil
        }
    }

    @discardableResult
    private func saveReal(windowID: UInt32, frame: CGRect, name: String, event: String) async -> PixelImage? {
        do {
            let image = try await WindowCapture.capture(windowID: windowID, frame: frame)
            let url = log.folder.appendingPathComponent(name)
            try ImageConversion.writePNG(image, to: url)
            record(EventLog.Row(event: event, frame: frame, detail: "\(url.path) \(image.width)×\(image.height)px"))
            Console.line("그림: \(url.path) (\(image.width)×\(image.height)px)")
            return ImageConversion.pixelImage(from: image)
        } catch {
            record(EventLog.Row(event: "error", frame: frame, detail: "\(name): \(error)"))
            Console.error("캡처 실패(\(name)): \(error)")
            return nil
        }
    }

    // MARK: - compare

    /// - Parameters:
    ///   - side: 참이면 `hold` 동안 앱 OSD를 진짜 OSD 자리 옆(왼쪽)으로 옮겨 띄워 나란히 본다. 캡처와 차이 계산은 같은 자리에서 한다.
    ///   - hold: 캡처 뒤에 앱 OSD를 더 띄워 두는 시간(초). 0이면 그대로 사라진다. 그동안 밝기 키를 눌러 진짜 OSD와 눈으로 비교한다.
    private func compare(side: Bool, hold: Double) async {
        guard let reference, let realImage = reference.settledImage else {
            Console.error("기준 그림이 없다. 먼저 capture (화면 기록 권한 필요)")
            return
        }
        guard WindowCapture.hasPermission else {
            Console.error("화면 기록 권한이 없다")
            return
        }
        // 같은 배경 위 비교인지 확인한다. 배경 화면이나 모드가 바뀌었으면 영역 그림의 차이 숫자를 믿기 어렵다.
        let nowMode = ScreenTools.modeDescription()
        let sameWallpaper = nowMode.wallpaper == reference.wallpaper
        let sameMode = nowMode.mode == reference.mode
        let age = (ContinuousClock.now - reference.capturedAt).timeInterval
        let condition = String(format: "진짜 영역 캡처 %.0f초 뒤, 배경 화면 %@, 모드 %@", age, sameWallpaper ? "같음" : "다름", sameMode ? "같음" : "다름")
        if !sameWallpaper || !sameMode {
            Console.error("주의: capture 때와 \(sameWallpaper ? "" : "배경 화면이 ")\(sameMode ? "" : "모드(밝음·어두움 등)가 ")달라졌다. 영역 그림의 차이는 믿기 어렵다.")
        }

        // 캡처하는 동안 사라지지 않게 보이는 시간을 늘린 복사본으로 띄운다. 모양 값은 그대로다.
        var shown = style
        shown.visible = max(style.visible, style.fadeIn / 1000 + 1.5)
        let target = present(using: shown)
        try? await Task.sleep(for: .seconds(style.fadeIn / 1000 + 0.25))

        let windowID = UInt32(panel.windowNumber)
        let actualFrame = Geometry.windowListFrame(fromAppKitFrame: panel.frame, primaryScreenHeight: ScreenTools.primaryScreenHeight())
        let image: CGImage
        do {
            image = try await WindowCapture.capture(windowID: windowID, frame: actualFrame)
        } catch {
            record(EventLog.Row(event: "error", frame: actualFrame, detail: "ours 캡처: \(error)"))
            Console.error("앱 OSD 캡처 실패: \(error)")
            return
        }
        guard let oursImage = ImageConversion.pixelImage(from: image) else {
            Console.error("앱 OSD 그림을 변환하지 못했다")
            return
        }

        oursCount += 1
        let tag = String(format: "%03d", oursCount)
        let oursURL = log.folder.appendingPathComponent("ours-\(tag).png")
        let diff = PixelDiff.compute(realImage, oursImage)
        let diffURL = log.folder.appendingPathComponent("diff-\(tag).png")
        do {
            try ImageConversion.writePNG(image, to: oursURL)
            if let diffImage = ImageConversion.cgImage(from: diff.image) { try ImageConversion.writePNG(diffImage, to: diffURL) }
        } catch {
            Console.error("그림 파일을 쓰지 못했다: \(error)")
        }

        let dx = actualFrame.minX - reference.frame.minX, dy = actualFrame.minY - reference.frame.minY
        let dw = actualFrame.width - reference.frame.width, dh = actualFrame.height - reference.frame.height
        let frameText = String(format: "틀 차이(앱 − 진짜): 위치 (%+.2f, %+.2f)pt, 크기 (%+.2f, %+.2f)pt", dx, dy, dw, dh)
        record(EventLog.Row(event: "compare", frame: actualFrame, layer: Int(style.layer), style: style.summary, diff: diff.summary,
                            detail: "level=\(level) \(frameText) real=\(realImage.width)×\(realImage.height) ours=\(oursImage.width)×\(oursImage.height) "
                                + "\(oursURL.path) \(diffURL.path)\(target.estimated ? " (추정 위치)" : "")"))
        Console.line("""
            비교 (level \(level)): 진짜 \(realImage.width)×\(realImage.height)px, 앱 \(oursImage.width)×\(oursImage.height)px
              \(diff.summary)
              \(frameText)
              그림: \(oursURL.path)
              차이: \(diffURL.path) (회색 = 같음, 파랑 → 노랑 → 빨강 = 차이 커짐)
            """)
        if realImage.width != oursImage.width || realImage.height != oursImage.height {
            Console.line("  크기가 달라 가운데를 맞춰 비교했다. 먼저 set width/height를 맞추면 숫자가 더 믿을 만하다.")
        }
        Console.line("  주의: level이 진짜 OSD가 보인 막대 위치와 같아야 막대 차이가 줄어든다.")

        await compareRegion(reference: reference, tag: tag, condition: condition)

        if hold > 0 { await holdOurs(seconds: hold, side: side) }
    }

    /// 진짜 OSD 때와 같은 화면 영역(배경 포함)을 앱 OSD가 떠 있는 채로 찍어 비교한다. 유리 뒤 배경이 담긴다.
    private func compareRegion(reference: Reference, tag: String, condition: String) async {
        guard let region = reference.region, let realRegion = reference.regionImage else {
            Console.line("  영역 비교: 진짜 영역 그림이 없어 건너뛴다(capture 때 영역 캡처가 실패했거나 권한이 없었다)")
            return
        }
        let shot: CGImage
        do {
            shot = try await WindowCapture.captureRegion(region)
        } catch {
            record(EventLog.Row(event: "error", frame: region, detail: "ours 영역 캡처: \(error)"))
            Console.error("앱 OSD 영역 캡처 실패: \(error)")
            return
        }
        guard let oursRegion = ImageConversion.pixelImage(from: shot) else {
            Console.error("영역 그림을 변환하지 못했다")
            return
        }
        let diff = PixelDiff.compute(realRegion, oursRegion)
        let oursURL = log.folder.appendingPathComponent("ours-\(tag)-region.png")
        let diffURL = log.folder.appendingPathComponent("diff-\(tag)-region.png")
        do {
            try ImageConversion.writePNG(shot, to: oursURL)
            if let diffImage = ImageConversion.cgImage(from: diff.image) { try ImageConversion.writePNG(diffImage, to: diffURL) }
        } catch {
            Console.error("영역 그림 파일을 쓰지 못했다: \(error)")
        }
        record(EventLog.Row(event: "compare-region", frame: region, style: style.summary, diff: diff.summary,
                            detail: "level=\(level) 조건: \(condition) real=\(realRegion.width)×\(realRegion.height) "
                                + "ours=\(oursRegion.width)×\(oursRegion.height) \(oursURL.path) \(diffURL.path)"))
        Console.line("""
            영역 비교 (배경 포함, 같은 영역 \(EventLog.text(of: region))): \(diff.summary)
              조건: \(condition)
              그림: \(oursURL.path)
              차이: \(diffURL.path)
            """)
    }

    /// 앱 OSD를 `seconds`초 동안 띄워 둔다. 그동안 사용자가 밝기 키를 눌러 진짜 OSD와 눈으로 번갈아·나란히 본다.
    /// `side`가 아니면 두 OSD가 같은 자리에 겹친다.
    private func holdOurs(seconds: Double, side: Bool) async {
        var held = style
        held.visible = seconds + style.fadeIn / 1000 + style.fadeOut / 1000
        let shift = side ? -(style.width + Self.sideGap) : 0
        _ = present(using: held, extraOffsetX: shift)
        record(EventLog.Row(event: "hold", frame: Geometry.windowListFrame(fromAppKitFrame: panel.frame, primaryScreenHeight: ScreenTools.primaryScreenHeight()),
                            style: style.summary, detail: "seconds=\(seconds) side=\(side) 왼쪽으로 \(Int(-shift))pt"))
        if side {
            Console.line("앱 OSD를 진짜 자리의 왼쪽으로 \(Int(-shift))pt 옮겨 \(seconds)초 띄운다. 지금 밝기 키를 눌러 나란히 보라.")
        } else {
            Console.line("앱 OSD를 같은 자리에 \(seconds)초 띄운다(side가 없어 진짜 OSD와 겹친다). 밝기 키를 눌러 번갈아 보라.")
        }
        try? await Task.sleep(for: .seconds(seconds + style.fadeIn / 1000))
    }

    // MARK: - 기록

    /// 한 줄을 바로 쓴다. 쓰기가 실패하면 종료한다(기록 없는 측정을 막는다).
    func record(_ row: EventLog.Row) {
        do {
            try log.write(row)
        } catch {
            panel.dismiss()
            Console.error("osd-lab: 기록 실패(\(error.localizedDescription)) → 종료(코드 \(ExitCode.failure))")
            exit(ExitCode.failure)
        }
    }

    // MARK: - 글

    private func fillText(_ level: Double) -> String {
        let fill = BarFill(level: level)
        return String(format: "기본 %.4f, 덧입힘 %.4f", fill.base, fill.boost)
    }

    private func statusText() -> String {
        let mode = ScreenTools.modeDescription()
        var lines = [
            "기록: \(log.folder.path)",
            "화면 기록 권한: \(WindowCapture.hasPermission ? "있음" : "없음")",
            "level \(level) (\(fillText(level)))",
            "기준(진짜 OSD): " + (reference.map {
                "\(EventLog.text(of: $0.frame)), 레이어 \($0.layer), 보인 시간 \($0.visibleSeconds.map { String(format: "%.2f초", $0) } ?? "모름"), 그림 \($0.settledImage == nil ? "없음" : "있음")"
            } ?? "없음(capture 전)"),
            "영역 그림(배경 포함): " + (reference?.region.map { "\(EventLog.text(of: $0)), 그림 \(reference?.regionImage == nil ? "없음" : "있음")" } ?? "없음"),
            "모드: \(mode.mode)",
            "손쉬운 사용: \(mode.accessibility)",
            "비공개 API(PrivateWindowTricks.swift):",
        ] + TrickPanel.availabilityLines().map { "  " + $0 } + ["모양 값:"]
        lines += StyleField.allCases.map { "  \($0.rawValue) = \(style.text(of: $0))\(touched.contains($0) ? "" : "  (기본값)")" }
        return lines.joined(separator: "\n")
    }

    static var helpText: String {
        let fields = StyleField.allCases.map { "  \($0.rawValue.padding(toLength: 13, withPad: " ", startingAt: 0)) \($0.help)" }.joined(separator: "\n")
        return """
            capture [초]       기본 6초 동안 밝기 키를 한 번 눌러 진짜 OSD의 틀·레이어·보인 시간을 재고 그림을 캡처
            record [초] [stripes]
                               OSD가 나타나고 사라지는 동안을 시간순으로 잰다(기본 5초, 1–15초). 먼저 capture가 필요하다.
                               "지금 밝기 키를 누르라"가 나온 뒤에 누른다. stripes: 영역 뒤에 흑백 줄무늬 창을 깔아 흐림을 잰다.
                               기록: <기록 폴더>/record-NNN/ (windows.csv, keys.csv, frames.csv, summary.txt, frames/*.png)
            state [초]         화면 상태 후보 신호(화면 틀, 메뉴바 설정, 맨 앞 앱의 전체 화면, 창 목록, 제어 센터 항목 틀, Space 전환)를
                               0.25초마다 읽어 바뀐 값만 남긴다(기본 10초, 2–60초). 처음에 모두 한 번 남긴다. 공개 API만, 읽기만.
                               전체 화면 앱으로 가거나 메뉴 막대 설정을 바꾸는 것은 사용자가 직접 한다. capture는 필요 없다.
            show               앱 OSD를 띄운다(기억한 틀, 없으면 추정 위치)
            compare [side] [--hold <초>]
                               앱 OSD를 같은 틀로 띄워 창 그림과 영역 그림(배경 포함)을 캡처하고 기준 그림과 픽셀 차이를 계산.
                               --hold: 캡처 뒤 앱 OSD를 그 시간(0.5–60초) 더 띄워 둔다. 그동안 밝기 키를 눌러 진짜와 눈으로 비교.
                               side: hold 동안 앱 OSD를 진짜 자리 왼쪽으로 \(Int(sideGap))pt 간격을 두고 옮겨 나란히 본다
            level <0–2>        막대 위치. 0–1 기본 막대, 1 초과는 꽉 찬 막대 위에 (level−1)만큼 덧입힘 색
            color <#RRGGBB>    덧입힘 색
            set <이름> <값>    모양 값 하나. 이름:
            \(fields)
            save <이름>        지금 모양을 ~/bright-data/osd-lab/presets/<이름>.json에 저장
            load <이름>        프리셋 불러오기
            status | note <글> | help | quit
            """
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}

extension Duration {
    /// 초 단위 TimeInterval
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
