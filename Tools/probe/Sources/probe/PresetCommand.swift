import AppKit
import CoreGraphics
import Foundation

/// `probe preset list [--keys]` / `probe preset set <PresetUniqueID>` (#102)
///
/// - `list`: 내장 디스플레이의 프리셋 칸을 읽어 보여 준다. 읽기만 한다.
/// - `set`: 프리셋을 한 번 바꾸고, 다시 읽어 바뀌었는지 확인한다. **화면이 바뀌므로 사용자가 직접 실행한다.**
///   setter는 한 번만 부르고, 되돌리기도 자동으로 하지 않는다(출력에 나온 명령을 사용자가 실행).
///
/// 비공개 함수 호출은 `CoreDisplayPresets`에만 있다. 이 파일은 그 타입만 쓴다.
/// 종료 코드: 0 성공·이미 그 프리셋, 1 심볼 없음·확인 실패·거부 등, 64 인자 오류(`Probe.main`).
@MainActor
enum PresetCommand {
    /// setter를 부른 뒤 다시 읽는 간격과 기다리는 한도(refmode 설계 문서의 규칙을 따름).
    static let pollInterval: Duration = .milliseconds(50)
    static let pollLimit: Duration = .seconds(3)
    /// 확인 뒤 값을 다시 읽는 시점(확인 시각 기준).
    static let followUpSeconds: [Double] = [0.5, 2]

    static func run(_ arguments: [String]) -> Int32 {
        switch PresetArguments.parse(arguments) {
        case .success(.list(let showKeys)): return list(showKeys: showKeys)
        case .success(.set(let uniqueID)): return set(uniqueID: uniqueID)
        case .failure(let error):
            Output.errorLine("probe: preset: \(error.message)")
            Output.errorLine(PresetArguments.usage)
            return 64
        }
    }

    // MARK: list

    private static func list(showKeys: Bool) -> Int32 {
        let loaded = CoreDisplayPresets.load()
        Output.line("# probe preset list — \(SystemInfo.model ?? "모델 모름"), macOS \(SystemInfo.osVersion)")
        Output.line("# 프레임워크: \(CoreDisplayPresets.frameworkPath)")
        Output.line("")
        Output.line("## 함수")
        printSymbols(loaded)
        if let failure = loaded.failure {
            Output.errorLine("probe: preset list: \(failure.reason)")
            return 1
        }
        guard loaded.canRead else {
            let names = loaded.missingReadSymbols.map(\.rawValue).joined(separator: ", ")
            Output.errorLine("probe: preset list: 읽기 함수가 없어 읽지 않음 — \(names)")
            return 1
        }
        guard let display = builtInDisplayID() else {
            Output.errorLine("probe: preset list: 내장 디스플레이를 찾을 수 없음")
            return 1
        }
        guard let reader = CoreDisplayPresets.Reader(loaded, display: display) else {
            Output.errorLine("probe: preset list: 읽기 준비에 실패해 읽지 않음 (함수는 찾았는데 읽기 객체를 만들 수 없음)")
            return 1
        }

        let slots: [CoreDisplayPresets.SlotRead]
        switch reader.readSlots() {
        case .success(let read): slots = read
        case .failure(let failure):
            Output.errorLine("probe: preset list: \(failure.reason)")
            return 1
        }
        let active = reader.activeIndex
        let factory = reader.factoryDefaultIndex

        Output.line("")
        Output.line("## 내장 디스플레이 (display \(display))")
        Output.line("칸 수          \(slots.count)")
        Output.line("지금 번호      \(active.map(String.init) ?? "없음")")
        Output.line("공장 기본 번호 \(factory.map(String.init) ?? "없음")")
        Output.line("")
        Output.line("## 칸 (* 지금, F 공장 기본)")

        var invalidCount = 0
        for read in slots {
            switch read.slot {
            case .invalid:
                invalidCount += 1
                continue  // 빈 칸은 개수만 센다. 키도 보여 주지 않는다.
            case .valid(let info):
                Output.line(slotLine(info, active: active, factory: factory))
            case .unreadable(let index, let reason):
                Output.line("  [\(index)] 읽지 못함: \(reason)\(marks(index, active: active, factory: factory))")
            }
            // 형 검사에서 걸린 칸도 어떤 키가 있는지 봐야 하므로 사전이 있으면 보여 준다.
            if showKeys, let dictionary = read.dictionary {
                for key in PresetKeyDump.lines(of: dictionary) {
                    Output.line("      \(key.key)  (\(key.typeName))  \(key.valueText)")
                }
            }
        }
        Output.line("유효하지 않은 칸 \(invalidCount)개")
        return 0
    }

    private static func printSymbols(_ loaded: CoreDisplayPresets.Loaded) {
        for symbol in CoreDisplayPresets.Symbol.allCases {
            Output.line("  \(symbol.rawValue)  \(loaded.found[symbol] == true ? "찾음" : "없음")")
        }
    }

    private static func slotLine(_ info: PresetInfo, active: Int?, factory: Int?) -> String {
        "  [\(info.index)] valid=true  id=\(info.uniqueID)  name=\(info.name)\(marks(info.index, active: active, factory: factory))"
    }

    private static func marks(_ index: Int, active: Int?, factory: Int?) -> String {
        (index == active ? "  *" : "") + (index == factory ? "  F" : "")
    }

    // MARK: set

    private static func set(uniqueID: String) -> Int32 {
        let loaded = CoreDisplayPresets.load()
        if let failure = loaded.failure {
            Output.errorLine("probe: preset set: 바꾸지 않음 — \(failure.reason)")
            return 1
        }
        guard loaded.canSet else {
            let missing = CoreDisplayPresets.Symbol.allCases.filter { loaded.found[$0] != true }.map(\.rawValue)
            Output.errorLine("probe: preset set: 바꾸지 않음 — 함수 없음: \(missing.joined(separator: ", "))")
            return 1
        }
        guard let target = RampTarget.find(command: "preset set") else { return 1 }
        guard let reader = CoreDisplayPresets.Reader(loaded, display: target.display),
              let setter = CoreDisplayPresets.Setter(loaded, display: target.display) else {
            Output.errorLine("probe: preset set: 바꾸지 않음 — 읽기·바꾸기 준비에 실패함 (함수는 찾았는데 객체를 만들 수 없음)")
            return 1
        }

        // 1. 목록에서 ID가 정확히 하나에 맞는지
        let slots: [PresetSlot]
        switch reader.readSlots() {
        case .success(let read): slots = read.map(\.slot)
        case .failure(let failure):
            Output.errorLine("probe: preset set: 바꾸지 않음 — \(failure.reason)")
            return 1
        }
        let chosen: PresetInfo
        switch PresetSelection.select(uniqueID: uniqueID, in: slots) {
        case .found(let info): chosen = info
        case .notFound:
            Output.errorLine(notFoundMessage(uniqueID: uniqueID))
            return 1
        case .ambiguous(let matches):
            let numbers = matches.map { String($0.index) }.joined(separator: ", ")
            Output.errorLine("probe: preset set: 바꾸지 않음 — 이 ID가 여러 칸에 맞음 (칸 \(numbers)): \(uniqueID)")
            return 1
        }

        // 2. 바꾸기 전 값과 되돌리는 명령. 되돌릴 수 없으면 바꾸지 않는다.
        guard let activeIndex = reader.activeIndex,
              case .valid(let current)? = slots.first(where: { $0.index == activeIndex }) else {
            Output.errorLine("probe: preset set: 바꾸지 않음 — 지금 프리셋을 알 수 없어 되돌리는 명령을 만들 수 없음")
            return 1
        }
        guard PresetSelection.select(uniqueID: current.uniqueID, in: slots) == .found(current) else {
            Output.errorLine("probe: preset set: 바꾸지 않음 — 지금 프리셋의 ID(\(current.uniqueID))가 하나로 정해지지 않아 되돌리는 명령을 만들 수 없음")
            return 1
        }
        let restore = restoreCommand(for: current.uniqueID)
        Output.line("# probe preset set — \(SystemInfo.model ?? "모델 모름"), macOS \(SystemInfo.osVersion)")
        Output.line("지금 프리셋   [\(current.index)] \(current.uniqueID)  \(current.name)")
        Output.line("바꿀 프리셋   [\(chosen.index)] \(chosen.uniqueID)  \(chosen.name)")
        Output.line("되돌리는 명령 \(restore)")

        // 3. 이미 그 프리셋이면 setter를 부르지 않는다.
        if current.index == chosen.index {
            Output.line("이미 그 프리셋")
            return 0
        }

        // 4. 이벤트 루프를 돌려 NSScreen 값이 갱신되게 한 뒤, 바꾸기 전 값
        let sampler = PresetSampler(target: target)
        PresetWait.run(seconds: 0.3)
        Output.line("")
        Output.line(sampler.line(label: "바꾸기 전"))

        // 5. setter 한 번 → 50ms 간격으로 최대 3초 다시 읽기
        let startNs = MachClock.nowNanoseconds()
        let returned = setter.apply(index: chosen.index)
        let outcome = confirm(reader: reader, chosen: chosen, setterReturned: returned, startNs: startNs)
        Output.line("")
        Output.line("setter 반환값 \(returned)")
        Output.line("결과 \(outcome.text)")

        // 6. 확인 직후와 0.5초, 2초 뒤 값
        Output.line(sampler.line(label: outcome.isConfirmed ? "확인 직후" : "확인 못 함, 지금", sinceNs: startNs))
        if outcome.isConfirmed {
            var waited = 0.0
            for follow in followUpSeconds {
                PresetWait.run(seconds: follow - waited)
                waited = follow
                Output.line(sampler.line(label: "확인 \(follow)초 뒤", sinceNs: startNs))
            }
        }
        Output.line("")
        Output.line("되돌리는 명령 \(restore)")
        return outcome.isConfirmed ? 0 : 1
    }

    /// 다시 읽어 맞는지 본다. 번호가 맞으면 사전을 다시 읽어 ID까지 비교한다. setter는 다시 부르지 않는다.
    private static func confirm(reader: CoreDisplayPresets.Reader, chosen: PresetInfo, setterReturned: Bool, startNs: UInt64) -> PresetOutcome {
        let limitNs = UInt64(pollLimit.components.seconds) * 1_000_000_000
        while true {
            let elapsedNs = MachClock.nowNanoseconds() &- startNs
            if reader.activeIndex == chosen.index {
                let slot = PresetSlot.parse(index: chosen.index, dictionary: reader.rawSlot(chosen.index))
                if case .valid(let info) = slot, info.uniqueID == chosen.uniqueID {
                    return .confirmed(milliseconds: Double(elapsedNs) / 1_000_000, setterReturned: setterReturned)
                }
            }
            if elapsedNs >= limitNs {
                return setterReturned ? .unconfirmed : .rejected
            }
            PresetWait.run(seconds: 0.05)
        }
    }

    /// ID에 맞는 프리셋이 없을 때의 메시지. ID는 대소문자까지 정확히 같아야 하므로 형식을 알려 준다.
    nonisolated static func notFoundMessage(uniqueID: String) -> String {
        "probe: preset set: 바꾸지 않음 — 이 ID의 프리셋이 없음: \(uniqueID)\n"
            + "  ID는 `swift run probe preset list`에 나온 글자를 그대로 넣어야 한다 (데이터 ID는 소문자 16진수 32글자, 대소문자를 바꿔 맞추지 않음)"
    }

    /// 되돌리는 명령 한 줄. ID에 셸이 해석하는 글자가 있으면 작은따옴표로 감싼다.
    nonisolated static func restoreCommand(for uniqueID: String) -> String {
        "swift run probe preset set \(shellQuoted(uniqueID))"
    }

    nonisolated static func shellQuoted(_ text: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:/+=@%")
        if !text.isEmpty, text.unicodeScalars.allSatisfy({ safe.contains($0) }) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// setter를 부른 뒤 확인 결과.
enum PresetOutcome: Equatable {
    /// 번호와 ID가 모두 맞음. `setterReturned`가 false였으면 setter는 거부 표시를 했는데도 바뀐 것이다.
    case confirmed(milliseconds: Double, setterReturned: Bool)
    /// setter는 true를 돌려줬지만 3초 안에 맞는 값을 못 읽음.
    case unconfirmed
    /// setter가 false를 돌려줬고 3초 안에 바뀌지도 않음.
    case rejected

    var isConfirmed: Bool {
        if case .confirmed = self { return true }
        return false
    }

    var text: String {
        switch self {
        case .confirmed(let milliseconds, let setterReturned):
            let base = "성공 — setter 호출부터 확인까지 \(String(format: "%.1f", milliseconds))ms"
            return setterReturned ? base : base + " (setter는 false를 돌려줬는데 값은 바뀜)"
        case .unconfirmed:
            return "확인 실패 — setter는 true를 돌려줬지만 3초 안에 맞는 번호·ID를 읽지 못함"
        case .rejected:
            return "거부 — setter가 false를 돌려줬고 3초 안에 바뀌지 않음"
        }
    }
}

/// 바꾸기 전후에 읽는 값 네 가지: 레벨, `BLNitsCap`, NSScreen headroom, 슬라이더. 기존 probe 읽기 코드를 쓴다.
@MainActor
private struct PresetSampler {
    let target: RampTarget

    func line(label: String, sinceNs: UInt64? = nil) -> String {
        let level = readRampLevel(from: target.entry)
        let slider = readRampSlider(function: target.sliderFunction, display: target.display)
        let screen = ScreenSource().read(.live)

        func nits(_ raw: Int64?) -> String {
            raw.map { String(format: "%.1f", RampLevelReading.nits(fromRaw: $0)) } ?? "읽지 못함"
        }
        func screenValue(_ name: String) -> String {
            screen.values["screen." + name]?.text ?? "읽지 못함"
        }
        let when = sinceNs.map { String(format: " (+%.0fms)", Double(MachClock.nowNanoseconds() &- $0) / 1_000_000) } ?? ""
        var text = "[\(label)\(when)] "
        text += "level=\(level.levelRaw.map(String.init) ?? "읽지 못함") (\(nits(level.levelRaw))nit)  "
        text += "BLNitsCap=\(level.capRaw.map(String.init) ?? "읽지 못함") (\(nits(level.capRaw))nit)  "
        text += "headroom 지금/잠재/기준="
        text += "\(screenValue("maximumExtendedDynamicRangeColorComponentValue"))/"
        text += "\(screenValue("maximumPotentialExtendedDynamicRangeColorComponentValue"))/"
        text += "\(screenValue("maximumReferenceExtendedDynamicRangeColorComponentValue"))  "
        text += "슬라이더=\(slider.value.map { String($0) } ?? "읽지 못함")"
        let problems = [level.error, slider.error].compactMap { $0 } + screen.problems
        if !problems.isEmpty { text += "  (읽기 문제: \(problems.joined(separator: "; ")))" }
        return text
    }
}

/// 이벤트 루프를 돌리며 기다린다. NSScreen 값은 이벤트 루프가 돌아야 갱신되므로 `sleep`을 쓰지 않는다.
/// 처리할 입력원이 없어도 `run(mode:before:)`가 바로 돌아오지 않도록 타이머를 하나 걸어 둔다(`Ramp.run`과 같은 방법).
@MainActor
private enum PresetWait {
    static func run(seconds: Double) {
        guard seconds > 0 else { return }
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in }
        defer { keepAlive.invalidate() }
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: deadline)
        }
    }
}
