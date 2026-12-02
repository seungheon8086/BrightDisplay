import os
import SystemBridge

/// 프리셋 종류. 엔진이 알고 있는 ID(`xdrPresetID`, `sdrPresetID`)와 견주어 정한다. (#104 E8)
public enum DisplayPresetKind: Sendable, Equatable {
    /// `DirectEngineConfiguration.xdrPresetID` (Apple XDR Display, P3-1600 nits)
    case xdr
    /// `DirectEngineConfiguration.sdrPresetID` (Apple Display, P3-500 nits)
    case sdr
    /// 그 밖의 프리셋(Photography, Adobe RGB 등). 켤 때 부스트하지 않고(`unsupportedPreset`, #104 R1) 전환도 하지 않는다.
    /// 다음 버전에서 프리셋별 기준 밝기를 알게 되면 지원한다.
    case other
}

/// 프리셋 하나로 바꾸고 바뀐 것을 확인한다. (#104 S1, 결정 6)
///
/// 한 번의 시도 = `select(id)` 한 번 → `confirmInterval`(50ms)마다 `activePresetID()`를 다시 읽어 `confirmTimeout`(3초) 안에
/// `id`가 되는지 본다. `select`의 반환값은 성공의 증거가 아니라서 꼭 다시 읽는다(SystemBridge 설명).
/// 시도가 실패하면(3초 지남, `select`가 던지거나 false) 남은 시도 수만큼 바로 다시 한다.
///
/// 반복은 `schedule`(= `DirectSystem.schedule(after:)`)로 한다. 타이머를 따로 두지 않아서 가짜 시계로 시험하고,
/// 앱이 엔진이 맡긴 예약 수를 세어 종료 때 되돌리기를 기다릴 수 있다.
@MainActor
final class PresetSwitcher {
    /// 다시 읽는 간격과 한 시도의 최대 시간. Claude가 정했다: 전환은 157–215ms에 확인됐다(preset-set-results).
    nonisolated static let confirmInterval: Duration = .milliseconds(50)
    nonisolated static let confirmTimeout: Duration = .seconds(3)

    enum Outcome: Equatable {
        case confirmed
        case failed
    }

    /// `start`의 즉시 결과. `.started`일 때만 나중에 `completion`이 불린다.
    enum Start: Equatable {
        /// 이미 그 프리셋이라 `select`를 부르지 않았다. 확인된 것으로 본다. `completion`은 불리지 않는다.
        case alreadyThere
        case started
        /// 시도를 다 쓰도록 `select`가 바로 실패했다. `completion`은 불리지 않는다.
        case failed
    }

    private static let logger = Logger(subsystem: "AlwaysBrightDisplay", category: "DirectEngine")

    private let access: any DisplayPresetAccess
    private let schedule: @MainActor (Duration, @escaping @MainActor () -> Void) -> any ScheduledWork
    private let now: @MainActor () -> ContinuousClock.Instant

    /// 진행 중인 전환의 목표. nil이면 쉬는 중이다.
    private(set) var target: DisplayPresetID?
    var isSwitching: Bool { target != nil }

    private var attemptsLeft = 0
    private var attemptStartedAt: ContinuousClock.Instant?
    private var work: (any ScheduledWork)?
    private var completion: (@MainActor (Outcome) -> Void)?

    init(
        access: any DisplayPresetAccess,
        schedule: @escaping @MainActor (Duration, @escaping @MainActor () -> Void) -> any ScheduledWork,
        now: @escaping @MainActor () -> ContinuousClock.Instant
    ) {
        self.access = access
        self.schedule = schedule
        self.now = now
    }

    /// `id`로 바꾸기 시작한다. 진행 중인 전환이 있으면 그 확인을 버리고 새로 시작한다.
    ///
    /// - Parameters:
    ///   - attempts: 시도 수(1이면 다시 하지 않는다).
    ///   - force: true면 이미 그 프리셋이어도 `select`를 부른다. 앞 전환이 아직 확인되지 않은 채 버려졌다면 하드웨어가 곧 다른 쪽으로
    ///     바뀔 수 있어서, 지금 읽은 값을 믿지 않고 새 `select`로 덮어쓴다. 진행 중이던 전환이 있으면 이 값이 자동으로 true다.
    func start(_ id: DisplayPresetID, attempts: Int, force: Bool, completion: @escaping @MainActor (Outcome) -> Void) -> Start {
        let wasSwitching = isSwitching
        cancel()
        if !force, !wasSwitching, (try? access.activePresetID()) == id { return .alreadyThere }

        target = id
        attemptsLeft = max(1, attempts)
        self.completion = completion
        guard beginAttempt() else {
            cancel()
            return .failed
        }
        return .started
    }

    /// 확인을 멈춘다. `completion`은 불리지 않는다. 이미 낸 `select`는 되돌릴 수 없다.
    func cancel() {
        work?.cancel()
        work = nil
        target = nil
        completion = nil
        attemptStartedAt = nil
        attemptsLeft = 0
    }

    // MARK: - 내부

    /// 시도를 시작한다. 다시 읽기를 예약했으면 true. 남은 시도를 다 써도 `select`가 안 되면 false(상태는 그대로이니 부른 쪽이 정리한다).
    private func beginAttempt() -> Bool {
        while attemptsLeft > 0 {
            attemptsLeft -= 1
            guard let target else { return false }
            do {
                if try access.select(target) {
                    attemptStartedAt = now()
                    schedulePoll()
                    return true
                }
                Self.logger.info("프리셋 전환: select가 false를 돌려줌 (\(target.description))")
            } catch {
                Self.logger.info("프리셋 전환: select가 던짐 (\(String(describing: error)))")
            }
        }
        return false
    }

    private func schedulePoll() {
        work = schedule(Self.confirmInterval) { [weak self] in self?.poll() }
    }

    private func poll() {
        work = nil
        guard let target, let startedAt = attemptStartedAt else { return }
        if (try? access.activePresetID()) == target {
            finish(.confirmed)
            return
        }
        if now() - startedAt < Self.confirmTimeout {
            schedulePoll()
            return
        }
        Self.logger.info("프리셋 전환: \(Self.confirmTimeout.components.seconds)초 안에 확인되지 않음 (남은 시도 \(self.attemptsLeft))")
        if !beginAttempt() { finish(.failed) }
    }

    private func finish(_ outcome: Outcome) {
        let completion = self.completion
        cancel()
        completion?(outcome)
    }
}
