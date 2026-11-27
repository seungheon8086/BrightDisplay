import AppKit

/// `record [초] [stripes]` (#78): 진짜 OSD와 앱 OSD가 나타나고 사라질 때 무엇이 언제 어떻게 바뀌는지 시간순 숫자로 남긴다.
/// 해석(곡선 맞추기 등)은 하지 않는다. 키를 바꾸거나 삼키지 않고(듣기 전용 탭), 밝기·슬라이더도 건드리지 않는다.
extension Lab {
    func recordAnimation(seconds: Double, stripes: Bool) async {
        guard let reference else {
            Console.error("기준 틀이 없다. 먼저 capture")
            return
        }
        guard WindowCapture.hasPermission else {
            Console.error("화면 기록 권한이 없다. record는 화면을 직접 찍어야 해서 권한이 없으면 할 수 없다(창 목록만으로는 애니메이션을 못 본다)")
            return
        }
        let mode = ScreenTools.modeDescription()
        panel.dismiss()  // 우리 OSD가 영역에 남아 있으면 기준 배경에 섞인다.

        recordCount += 1
        let folder = log.folder.appendingPathComponent(String(format: "record-%03d", recordCount), isDirectory: true)
        let session = RecordSession(windowFrame: reference.frame, seconds: seconds, stripes: stripes)
        activeRecording = session
        defer { activeRecording = nil }

        do {
            try await session.start()
        } catch {
            record(EventLog.Row(event: "error", frame: reference.frame, detail: "record 시작 실패: \(error)"))
            Console.error("record 시작 실패: \(error)")
            return
        }
        let seconds = session.seconds
        record(EventLog.Row(
            event: "record-start", frame: session.region, mode: mode.mode, accessibility: mode.accessibility,
            detail: "seconds=\(seconds) stripes=\(stripes) region=\(EventLog.text(of: session.region)) "
                + "capsule=\(EventLog.text(of: session.capsule)) permission=\(WindowCapture.hasPermission) "
                + "keyTap=\(session.keyPlacement?.rawValue ?? "none") wallpaper=\(mode.wallpaper)"
                + (session.stripeNote.map { " stripeWindow=\($0)" } ?? "") + " folder=\(folder.path)"
        ))
        if session.keyPlacement == nil {
            Console.line("키 시각 없음(입력 모니터링 권한). 터미널에 입력 모니터링 권한을 주면 키 시각이 남는다. 나머지는 그대로 잰다.")
        }
        if let note = session.stripeNote, note != "정한 자리" { Console.error("주의: 줄무늬 창이 \(note)") }

        do {
            try await session.waitForBaseline()
        } catch {
            _ = await session.finish()
            record(EventLog.Row(event: "error", frame: session.region, detail: "record 기준 배경 실패: \(error)"))
            Console.error("record 중단: \(error)")
            return
        }
        try? await Task.sleep(for: .milliseconds(500))
        session.markReady()
        Console.line("지금 밝기 키를 누르라 (\(Self.trimmed(seconds))초)")
        try? await Task.sleep(for: .seconds(seconds))

        let raw = await session.finish()
        let result = RecordOutput.build(raw)
        do {
            try RecordOutput.write(result, to: folder)
        } catch {
            record(EventLog.Row(event: "error", frame: session.region, detail: "record 파일 쓰기 실패: \(error)"))
            Console.error("record 파일을 쓰지 못했다: \(error)")
            return
        }
        let fps = result.burstFPS.map { String(format: "%.0f", $0) } ?? "연속 구간 없음"
        record(EventLog.Row(
            event: "record-done", frame: session.region,
            detail: "folder=\(folder.path) frames=\(result.rows.count) png=\(result.images.count) 연속 구간 fps≈\(fps)"
        ))
        Console.line("")
        for line in result.summaryLines { Console.line(line) }
        Console.line("기록: \(folder.path)")
    }

    static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }
}
