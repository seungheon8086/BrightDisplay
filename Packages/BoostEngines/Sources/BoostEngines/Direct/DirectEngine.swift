import os
import SystemBridge

/// D 엔진: 내장 패널의 백라이트 레벨(`IOMFBBrightnessLevel`)과 상한(`BLNitsCap`)을 직접 써서 SDR 흰색을 밝힌다. (R5, #41)
///
/// ## 계산 (Q1)
/// - 쓸 레벨 = targetNits × 지금 headroom(NSScreen). 엔진 자기 상수로 레벨 절대 상한 1200을 함께 확인한다(P6, NFR-3).
/// - cap = min(1200, `DisplayBrightnessCap`). 쓸 레벨이 cap보다 크면 레벨을 cap으로 낮춘다(D3 ①, P2).
///
/// ## 쓰기 (Q2)
/// - 켤 때와 다시 적용할 때 cap을 한 번 쓰고, 레벨은 macOS 키와 비슷한 곡선의 램프(8ms × 32단계)로 움직인다.
///   단계마다 다시 읽고, 다르면 reset하고 끈다.
/// - 램프 중에 `apply`로 목표가 바뀌면 지금 램프를 버리고, 마지막으로 쓴 레벨에서 새 목표로 처음부터 다시 시작한다(#95).
///   macOS `…Smooth`가 호출마다 지금 밝기에서 램프를 다시 시작하는 것과 같다. 누르고 있어도 멈춤 없는 한 구간이 된다.
/// - 쓰기가 필요할 때마다 NSScreen headroom을 CoreBrightness `min(Headroom, AvailableHeadroom)`과 비교한다. 1%를 넘게 다르면 그번 쓰기를 미루고,
///   3번 연속이면 끈다(D2 ①). 불일치는 스냅숏마다 한 번만 센다. 같은 스냅숏으로 여러 번 판단해도(키를 누르고 있어
///   `apply`가 잇따라 불릴 때) 1번이다. 3번은 서로 다른 스냅숏 3번이다(#95).
///   CoreBrightness 값이 없거나 2초보다 오래됐으면 NSScreen 값만 쓴다.
///   설정(`checksHeadroomAgreement`)으로 이 확인을 끌 수 있다(시험용, #102). 앱은 켜 둔 채로만 쓴다.
///
/// ## 지켜보기 (Q4, Q5, D5)
/// - 주기 읽기 스냅숏(SystemBridge)으로 레벨·cap을 보고, 마지막으로 쓴 값과 다르면 macOS가 덮어쓴 것으로 본다.
///   0.5초 동안 더 바뀌지 않으면 다시 적용한다. 1분 안에 3번 다시 적용했는데 또 덮어쓰이면 끈다.
/// - 슬라이더가 맨 위 아래로 내려가면(사용자) 다시 적용하지 않고 끈다.
/// - HDR은 `HDRResponsePolicy`가 정한다(Q7, 기본: 보이면 물러나고 3초 뒤 다시 올림).
/// - 자동 밝기: `followsSystemAutoBrightness`에 따라 끄거나(①) 그대로 둔다(③).
///
/// ## 되돌리기 (Q3, D4, P5)
/// - `reset()`은 원래 값을 직접 쓰지 않고 슬라이더를 살짝 흔들어 macOS가 자기 값을 다시 쓰게 한다(direct-lab `restore`와 같음).
/// - 흔든 뒤 관계식 `BLNitsCap` ≈ max(레벨, N100)을 1% 오차로 확인한다. 틀리면 한 번 더 흔들고, 그래도 틀리면 사건만 알린다.
/// - 흔들기는 0.5초씩 두 단계라 약 1초 걸린다. 그동안 들어온 `apply`는 흔들기가 끝난 뒤 쓴다.
/// - 흔드는 동안 사용자가 슬라이더를 움직였으면(메뉴로 크게 끌어 내림, 아래 키를 누르고 있음) 슬라이더를 되돌리지 않고 끝낸다.
///   되돌리면 사용자가 정한 값이 흔들기 전 위치로 튄다. 슬라이더가 움직였다는 것은 macOS가 이미 자기 값을 다시 썼다는 뜻이라
///   흔들기의 목적도 채워졌으므로 관계식을 확인하지 않고 `resetUnverified`도 내지 않는다(R6 C1 리뷰 A2).
/// - `release()`는 사용자가 부스트를 보통으로 끌 때(키·메뉴로 100% 이하, #97)만 쓴다. 흔들지 않고 레벨을 부스트 내림 곡선으로
///   macOS 100% 값(N100 × 지금 headroom, 레벨 = cap)까지 내린 뒤 cap을 쓰고, 다시 읽어 1nit 안이고 관계식이 맞으면 손을 뗀다.
///   근거: direct-lab release-check(`release-check-20261130-020918`)에서 엔진이 macOS 값을 써 둔 상태는 흔들기 뒤와 같았다.
///   확인이 안 되면(스냅숏·headroom 없음, 다시 읽기 불일치, 슬라이더를 못 읽음) `reset()`으로 흔든다.
///   슬라이더가 맨 위 아래로 움직였으면(바로 다음 키) macOS가 자기 값을 다시 쓰는 중이라 램프를 멈추고 흔들지 않는다(Q16).
///   비상 경로(긴급 해제, 오류, 앱 종료, 크래시 다음 실행, HDR 물러남, 엔진 안 `turnOff`)는 지금처럼 `reset()`이다.
@MainActor
public final class DirectEngine: BoostEngine {
    // MARK: 엔진 자기 상수 (P6, NFR-3). Core의 상수를 쓰지 않는다.

    /// SDR 흰색 상한(nit). `apply`가 받는 최댓값이다.
    public nonisolated static let sdrNitsCap: Double = 1000
    /// 레벨·cap 절대 상한(nit). headroom을 잘못 읽어도 1200 ÷ 1.2 = 1000에서 멈추게 한다(Q1 ②).
    public nonisolated static let levelLimitNits: Double = 1200

    // MARK: 결정한 값 (#41, D1–D8)

    nonisolated static let headroomTolerance: Double = 0.01
    nonisolated static let headroomMismatchLimit = 3
    nonisolated static let maxCoreBrightnessAge: Duration = .seconds(2)
    nonisolated static let overwriteDebounce: Duration = .milliseconds(500)
    nonisolated static let reapplyWindow: Duration = .seconds(60)
    nonisolated static let reapplyLimit = 3
    nonisolated static let relationTolerance: Double = 0.01
    /// 램프 단계 수와 단계 간격. 8ms × 32 = 256ms는 macOS 밝기 키·`DisplayServicesSetBrightnessSmooth`의 실측(8ms 간격, 약 256–264ms)이다.
    /// 근거: `suite-20261129-180419`, `docs/research/brightness-ramp.md` §8. 곡선 표는 `DirectRampCurve`.
    nonisolated static let rampSteps = 32
    nonisolated static let rampStepInterval: Duration = .milliseconds(8)

    // MARK: Claude가 정한 내부 값

    /// 다시 읽은 값이 쓴 값과 이만큼(nit)보다 다르면 다른 것으로 본다(direct-lab과 같다)
    nonisolated static let toleranceNits: Double = 1
    /// 처음 켤 때 probe()에서 읽은 `DisplayBrightnessCap`을 이만큼까지는 쓴다
    nonisolated static let maxCapAge: Duration = .seconds(3)
    /// 흔들기 폭과 단계 시간(direct-lab과 같다)
    nonisolated static let sliderDelta: Float = 1.0 / 64
    /// 흔드는 동안 슬라이더를 읽어 "내가 쓴 값 그대로인가"를 볼 때의 허용 오차. 슬라이더는 Float이고 흔들기 폭(1/64)보다 훨씬 작다.
    nonisolated static let sliderMatchTolerance: Float = 1e-4
    nonisolated static let wiggleStep: Duration = .milliseconds(500)
    /// 슬라이더가 1 − 이 값보다 작으면 맨 위가 아니다
    nonisolated static let sliderTopTolerance: Float = 1.0 / 128
    /// `release()`가 목표(N100 × headroom)를 계산할 때 쓰는 스냅숏이 이보다 오래되면 흔들기로 물러난다(Q14 "오래됐으면").
    /// 부스트 중 스냅숏은 0.25초마다 온다.
    nonisolated static let releaseSnapshotMaxAge: Duration = .seconds(1)

    private static let logger = Logger(subsystem: "AlwaysBrightDisplay", category: "DirectEngine")

    public let kind: EngineKind = .direct
    /// 픽셀 값을 바꾸지 않고, 앱이 EDR 콘텐츠를 그리지 않으므로 HDR 감지가 된다.
    public let capabilities = EngineCapabilities(keepsPixelValues: true, canDetectHDR: true)
    public let configuration: DirectEngineConfiguration
    /// 앱에 알리는 사건 (D7 ①). 통합 로그에도 같은 내용을 남긴다.
    public var onEvent: (@MainActor (DirectEngineEvent) -> Void)?
    /// probe()가 available을 돌려줬을 때의 기종 지원 수준 (D8 ①)
    public private(set) var modelSupport: ModelSupport?

    private let system: any DirectSystem
    private var hardware: (framebuffer: any FramebufferAccess, slider: any SliderAccess)?
    private var probedStatus: (status: CoreBrightnessStatus, at: ContinuousClock.Instant)?

    // 켜져 있는 동안의 상태. reset()이 모두 비운다.
    private var target: Double?
    private var snapshots: (any SnapshotSource)?
    private var latest: DisplaySnapshot?
    /// 마지막으로 쓰고 확인한 값. nil이면 macOS 값 그대로다(꺼짐, 물러남, 다시 적용 직전).
    private var written: (level: Double, cap: Double)?
    private var ramp: Ramp?
    private var hdrPolicy: any HDRResponsePolicy
    private var backedOffForHDR = false
    private var headroomMismatches = 0
    /// 마지막으로 불일치를 센 스냅숏의 `takenAt`. 같은 스냅숏은 두 번 세지 않는다.
    private var lastMismatchSnapshotAt: ContinuousClock.Instant?
    private var overwrite: (seenAt: ContinuousClock.Instant, level: Double?, cap: Double?)?
    private var reapplyTimes: [ContinuousClock.Instant] = []
    private var lastOSCapLimited: Double?
    private var reportedAutoBrightness = false
    /// `release()` 램프의 목표(macOS 100% 값). nil이 아니면 지금 `ramp`는 보통 끄기 램프다.
    /// 이 동안 스냅숏은 멈춰 있고(`target`이 없다), `latest`는 `release()` 때의 스냅숏을 들고 있다(램프 중 `apply`가 쓴다).
    private var releaseGoal: Double?

    // 되돌리기 상태. reset()이 비우지 않는다(흔들기는 끝까지 간다).
    /// 마지막 흔들기 뒤로 쓰기 호출까지 간 적이 있는가
    private var touched = false
    private var wiggle: Wiggle?

    private struct Ramp {
        /// 아직 쓰지 않은 단계
        var levels: [Double]
        /// 레벨을 다 쓴 뒤 쓸 cap(cap을 낮출 때만)
        var capAfter: Double?
        var finalCap: Double
        /// 램프가 도는 동안 실제로 쓰여 있는 cap. 엔진이 쓴 값이고, nil이면 macOS 값이라 모른다.
        /// `written`은 램프 앞 값이라 램프 중에는 이것으로 판단해야 한다(#95).
        var capInPlace: Double?
        /// 마지막으로 쓴 레벨(아직 안 썼으면 시작 레벨)
        var lastLevel: Double
        /// 시작 시각과 쓴 단계 수. 단계 i(1부터)는 시작 + (i−1) × 간격에 쓴다(쓰기 시간이 쌓여 늘어지지 않게).
        let startedAt: ContinuousClock.Instant
        var stepsDone = 0
        var work: (any ScheduledWork)?
    }

    private struct Wiggle {
        /// reset 때 기억한 슬라이더 위치. 되돌릴 곳이다.
        var position: Float
        /// 흔들어 쓴 값. 되돌릴 때 슬라이더가 아직 이 값이어야 사용자가 움직이지 않은 것이다.
        var nudged: Float
        var attempt: Int
        var work: (any ScheduledWork)?
    }

    public convenience init(configuration: DirectEngineConfiguration) {
        self.init(configuration: configuration, system: LiveDirectSystem())
    }

    /// 테스트는 가짜 시스템을 넣는다.
    public init(configuration: DirectEngineConfiguration, system: any DirectSystem) {
        self.configuration = configuration
        self.system = system
        hdrPolicy = configuration.makeHDRPolicy()
    }

    // MARK: - BoostEngine

    /// 읽기만 한다(Q10). 기종 → 설정 → 내장 디스플레이 → `AppleCLCD2` 두 키 → DisplayServices → `DisplayBrightnessCap`.
    public func probe() async -> EngineAvailability {
        guard nativeMaxIsValid else { return .unavailable(.invalidNativeMaxNits) }
        let model = system.modelIdentifier()
        guard let model, let support = ModelSupport.of(model: model) else {
            return .unavailable(.unsupportedModel(model ?? "알 수 없음"))
        }
        guard let display = system.builtInDisplay() else { return .unavailable(.noBuiltInDisplay) }

        let framebuffer: any FramebufferAccess
        do {
            framebuffer = try system.makeFramebuffer()
            for key in FramebufferKey.allCases { _ = try framebuffer.read(key) }
        } catch {
            return .unavailable(.registryKeyMissing(Self.name(of: error)))
        }

        let slider: any SliderAccess
        do {
            slider = try system.makeSlider(display: display)
        } catch {
            return .unavailable(.missingSymbol(Self.name(of: error)))
        }
        guard slider.canChange() else { return .unavailable(.brightnessNotChangeable) }

        let result = await withCheckedContinuation { continuation in
            system.coreBrightness.read { continuation.resume(returning: $0) }
        }
        guard case .success(let status) = result, status.displayBrightnessCap != nil else {
            return .unavailable(.capUnreadable)
        }

        probedStatus = (status, system.now())
        modelSupport = support
        if hardware == nil { hardware = (framebuffer, slider) }
        Self.logger.info("probe: available, model \(model), support \(String(describing: support))")
        return .available
    }

    /// 받는 범위는 N100 ≤ targetNits ≤ 1000이다. N100은 끔(reset과 같은 상태)이다(D1 ②).
    ///
    /// 검사 순서: 범위 → probe → 끔 → 자동 밝기 → 슬라이더. 거부하면 꺼진 상태가 된다.
    /// 실제 쓰기는 필요한 값(`DisplayBrightnessCap` 등)이 모이면 한다. 보통 바로, 늦어도 첫 CoreBrightness 읽기(약 1초) 뒤다.
    public func apply(targetNits: Double) throws(BoostEngineError) {
        let nativeMax = configuration.nativeMaxNits
        guard nativeMaxIsValid, targetNits.isFinite, targetNits >= nativeMax, targetNits <= Self.sdrNitsCap else {
            reset()
            throw .targetOutOfRange(targetNits)
        }
        guard let hardware else {
            reset()
            throw .unavailable(.notProbed)
        }
        guard targetNits > nativeMax else {
            reset()
            return
        }
        if !configuration.followsSystemAutoBrightness, autoBrightnessIsOn == true {
            reset()
            throw .unavailable(.autoBrightnessOn)
        }
        // 흔드는 중이면 슬라이더가 일부러 내려가 있다.
        if wiggle == nil {
            guard let position = try? hardware.slider.get(), position >= 1 - Self.sliderTopTolerance else {
                reset()
                throw .unavailable(.sliderNotAtTop)
            }
        }

        let previousTarget = target
        // 보통 끄기 램프 중에 다시 부스트로 올렸다: 마지막으로 쓴 레벨에서 부스트 램프로 다시 시작한다(Q16).
        let wasReleasing = releaseGoal != nil
        releaseGoal = nil
        target = targetNits
        if snapshots == nil {
            let source = system.makeSnapshotSource(framebuffer: hardware.framebuffer, slider: hardware.slider)
            snapshots = source
            source.start(mode: .boosting) { [weak self] snapshot in self?.handle(snapshot) }
        }
        // 램프 중 새 목표: 다음 스냅숏(250ms)을 기다리지 않고 바로 다시 시작한다. 같은 목표면 지금 램프를 그대로 둔다.
        let changedDuringRamp = ramp != nil && (wasReleasing || previousTarget.map { Self.differs($0, targetNits) } == true)
        reconcile(restartingRamp: changedDuringRamp)
    }

    /// 원래 밝기로 돌아간다. 어떤 상태에서 불러도 안전하고 던지지 않는다(P5).
    public func reset() {
        clearBoostState()
        if touched, wiggle == nil { startWiggle(attempt: 1) }
    }

    /// 켜져 있는 동안의 상태를 모두 비운다. 되돌리기 상태(`touched`, `wiggle`)는 그대로다. `reset()`과 `release()`가 함께 쓴다.
    private func clearBoostState() {
        ramp?.work?.cancel()
        ramp = nil
        target = nil
        snapshots?.stop()
        snapshots = nil
        latest = nil
        written = nil
        backedOffForHDR = false
        headroomMismatches = 0
        lastMismatchSnapshotAt = nil
        overwrite = nil
        reapplyTimes = []
        lastOSCapLimited = nil
        reportedAutoBrightness = false
        hdrPolicy = configuration.makeHDRPolicy()
        releaseGoal = nil
    }

    /// 사용자가 부스트를 보통으로 끌 때(#97, Q12–Q16). macOS 100% 값까지 곡선으로 내려오고, 확인되면 흔들지 않는다.
    /// 확인이 안 되면 `reset()`과 같은 되돌리기를 한다. 어떤 상태에서 불러도 안전하고 던지지 않는다.
    public func release() {
        // 쓴 적이 없거나(흔들 것 없음) 이미 흔드는 중이면(끝까지 가게 둔다) reset()과 같다.
        guard touched, wiggle == nil, let hardware else {
            reset()
            return
        }
        let position: Float
        do {
            position = try hardware.slider.get()
        } catch {
            Self.logger.info("release: 슬라이더를 읽지 못해 흔들기로 되돌림 (\(String(describing: error)))")
            reset()
            return
        }
        guard position >= 1 - Self.sliderTopTolerance else {
            // 슬라이더가 이미 움직였다. macOS가 자기 값을 다시 쓰는 중이므로 손을 뗀다(Q16).
            Self.logger.info("release: 슬라이더가 맨 위 아래(\(position))라 흔들지 않고 손을 뗌")
            letGo()
            return
        }
        guard let snapshot = latest, system.now() - snapshot.takenAt <= Self.releaseSnapshotMaxAge,
              let headroom = snapshot.screenHeadroom, headroom.isFinite, headroom > 0
        else {
            Self.logger.info("release: 최근 스냅숏의 headroom이 없어 흔들기로 되돌림")
            reset()
            return
        }
        let goal = configuration.nativeMaxNits * headroom
        guard goal.isFinite, goal > 0, goal <= Self.levelLimitNits, relationHolds(level: goal, cap: goal) else {
            Self.logger.info("release: 목표 \(goal)nit가 관계식에 맞지 않아 흔들기로 되돌림 (headroom \(headroom))")
            reset()
            return
        }
        // 지금 쓰여 있는 값. 램프 중이면 마지막으로 쓴 레벨에서 시작한다(#95와 같은 규칙).
        let capInPlace = ramp.map { $0.capInPlace } ?? written?.cap
        let startLevel: Double
        if let current = ramp {
            startLevel = current.lastLevel
        } else if let read = try? hardware.framebuffer.read(.level) {
            startLevel = read
        } else {
            Self.logger.info("release: 레벨을 읽지 못해 흔들기로 되돌림")
            reset()
            return
        }

        clearBoostState()  // 지금 램프·스냅숏·목표를 버린다. 되돌리기 상태는 그대로다.
        latest = snapshot  // 램프 중 apply가 오면 이 스냅숏으로 다시 시작한다
        releaseGoal = goal
        Self.logger.info("release: 레벨 \(startLevel) → \(goal)nit, 그다음 cap \(goal)nit (headroom \(headroom))")

        var capAfter: Double?
        if startLevel > goal {
            capAfter = goal  // 레벨을 먼저 내리고 cap은 끝에(레벨 ≤ cap)
        } else if capInPlace.map({ $0 + Self.toleranceNits >= goal }) != true {
            // 레벨이 목표 이하인데 쓰여 있는 cap이 목표보다 낮거나 모른다: cap을 먼저 쓴다(레벨 ≤ cap)
            guard write(.cap, goal) else { return }
        } else {
            capAfter = goal
        }
        ramp = Ramp(
            levels: Self.rampLevels(from: startLevel, to: goal), capAfter: capAfter, finalCap: goal,
            capInPlace: capInPlace, lastLevel: startLevel, startedAt: system.now()
        )
        if ramp?.levels.isEmpty == true { finishRamp() } else { stepRamp() }  // 첫 단계는 바로 쓴다
    }

    /// 보통 끄기를 흔들지 않고 끝낸다. macOS가 자기 값을 쓰는 중이거나 이미 macOS 값이다.
    private func letGo() {
        clearBoostState()
        touched = false
    }

    /// 앱이 비정상 종료한 뒤 다음 실행에서, 이번 실행에서 쓴 적이 없어도 macOS 값을 되살린다. (R6 C1 Q13)
    ///
    /// `reset()`을 부른 뒤, 슬라이더를 흔들어 macOS가 자기 값을 다시 쓰게 한다.
    /// - `probe()`가 하드웨어를 잡기 전이면 아무것도 하지 않는다. 흔들 슬라이더가 없다.
    /// - 이미 흔드는 중이면 또 시작하지 않는다(`reset()`이 막 시작했거나 앞선 호출이 시작한 경우).
    /// - 던지지 않는다. 끝나는 것은 `reset()`처럼 약 1초 뒤이고, 결과는 `resetUnverified` 사건으로만 알린다.
    public func restoreSystemValues() {
        guard hardware != nil else { return }
        reset()
        if wiggle == nil { startWiggle(attempt: 1) }
    }

    // MARK: - 스냅숏 판단

    private func handle(_ snapshot: DisplaySnapshot) {
        latest = snapshot
        guard target != nil, wiggle == nil else { return }
        let now = snapshot.takenAt

        if let position = snapshot.sliderPosition, position < 1 - Self.sliderTopTolerance {
            turnOff(.sliderBelowTop)
            return
        }

        if snapshot.autoBrightness?.value == true {
            if !configuration.followsSystemAutoBrightness {
                turnOff(.autoBrightnessOn)
                return
            }
            if !reportedAutoBrightness {
                reportedAutoBrightness = true
                emit(.autoBrightnessActive)
            }
        }

        if let visible = snapshot.hdrVisible {
            switch hdrPolicy.update(hdrVisible: visible, at: now) {
            case .stay: break
            case .backOff: backOff()
            case .resume:
                backedOffForHDR = false
                emit(.resumedAfterHDR)
            }
        }
        guard !backedOffForHDR, ramp == nil else { return }

        if let written {
            guard checkOverwrite(snapshot, written: written, now: now) else { return }
        }
        reconcile()
    }

    /// 덮어쓰기 감지와 디바운스. 계속 진행해도 되면(덮어쓰기 없음, 또는 다시 적용할 때) true
    private func checkOverwrite(_ snapshot: DisplaySnapshot, written: (level: Double, cap: Double), now: ContinuousClock.Instant) -> Bool {
        let level = snapshot.level, cap = snapshot.nitsCap
        let differs = Self.differs(level, written.level) || Self.differs(cap, written.cap)
        guard let seen = overwrite else {
            guard differs else { return true }
            overwrite = (now, level, cap)
            emit(.overwritten(level: level, cap: cap))
            return false
        }
        guard differs else {
            overwrite = nil  // 쓴 값으로 돌아왔다
            return true
        }
        if Self.differs(level, seen.level ?? .nan) || Self.differs(cap, seen.cap ?? .nan) {
            overwrite = (now, level, cap)  // 아직 움직이는 중
            return false
        }
        guard now - seen.seenAt >= Self.overwriteDebounce else { return false }

        reapplyTimes.removeAll { now - $0 > Self.reapplyWindow }
        guard reapplyTimes.count < Self.reapplyLimit else {
            turnOff(.reapplyLimit)
            return false
        }
        reapplyTimes.append(now)
        overwrite = nil
        self.written = nil  // 처음 켜는 것처럼 cap부터 다시 쓴다(새 DisplayBrightnessCap으로, P2)
        emit(.reapplied(countInWindow: reapplyTimes.count))
        return true
    }

    private func backOff() {
        backedOffForHDR = true
        ramp?.work?.cancel()
        ramp = nil
        overwrite = nil
        written = nil
        emit(.backedOffForHDR)
        if touched, wiggle == nil { startWiggle(attempt: 1) }
    }

    // MARK: - 쓰기

    /// 지금 값으로 쓸 레벨·cap을 계산하고, 쓴 값과 다르면 램프를 시작한다. 쓸 수 없는 조건이면 다음 스냅숏을 기다린다.
    ///
    /// `restartingRamp`는 램프 중에 `apply`가 새 목표를 줬을 때만 true다. 이때는 새 램프를 쓸 수 있다고 확인한 뒤에만
    /// 지금 램프를 버린다. 쓸 수 없는 조건이면 지금 램프가 그대로 끝나고, 새 목표는 그 뒤 스냅숏이 맞춘다.
    private func reconcile(restartingRamp: Bool = false) {
        guard let target, let hardware, let snapshot = latest, wiggle == nil, restartingRamp || ramp == nil, !backedOffForHDR, overwrite == nil else {
            return
        }
        let now = snapshot.takenAt
        guard let headroom = snapshot.screenHeadroom, headroom.isFinite, headroom > 0 else { return }
        guard let brightnessCap = freshBrightnessCap(snapshot, now: now) else { return }

        let cap = min(Self.levelLimitNits, brightnessCap)
        var level = min(target * headroom, Self.levelLimitNits)
        if level > cap {
            level = cap
            if lastOSCapLimited.map({ Self.differs($0, cap) }) ?? true {
                lastOSCapLimited = cap
                emit(.osCapLimited(capNits: cap))
            }
        } else {
            lastOSCapLimited = nil
        }

        // 지금 쓰여 있는 값. 램프 중이면 램프가 마지막으로 쓴 값이다(`written`은 램프 앞 값).
        let inPlace: (level: Double, cap: Double?)? =
            ramp.map { ($0.lastLevel, $0.capInPlace) } ?? written.map { ($0.level, $0.cap) }
        if !restartingRamp, let inPlace, let inPlaceCap = inPlace.cap, !Self.differs(inPlace.level, level), inPlaceCap <= cap + Self.toleranceNits {
            return  // 그대로
        }
        guard headroomAgrees(headroom, snapshot, now: now) else { return }

        guard let startLevel = try? hardware.framebuffer.read(.level) else {
            turnOff(.readbackMismatch(key: FramebufferKey.level.rawValue, wrote: level, read: nil))
            return
        }
        // 여기부터는 쓰기뿐이다(실패하면 turnOff가 램프를 취소한다). 지금 램프가 있으면 먼저 버린다.
        if restartingRamp { ramp?.work?.cancel() }

        var capAfter: Double?
        var capInPlace = inPlace?.cap
        let finalCap: Double
        if let inPlaceCap = capInPlace, inPlaceCap <= cap + Self.toleranceNits, inPlaceCap + Self.toleranceNits >= level {
            finalCap = inPlaceCap  // cap은 그대로, 레벨만. 단 쓰여 있는 cap이 새 레벨보다 낮으면 올려야 한다(레벨 ≤ cap)
        } else if startLevel <= cap {
            guard write(.cap, cap) else { return }  // cap 먼저, 그다음 레벨(R4 가설 1)
            finalCap = cap
            capInPlace = cap
        } else {
            capAfter = cap  // cap을 지금 레벨 아래로 낮출 때: 레벨을 먼저 내린다
            finalCap = cap
        }
        ramp = Ramp(
            levels: Self.rampLevels(from: startLevel, to: level), capAfter: capAfter, finalCap: finalCap,
            capInPlace: capInPlace, lastLevel: startLevel, startedAt: system.now()
        )
        if ramp?.levels.isEmpty == true { finishRamp() } else { stepRamp() }  // 첫 단계는 바로 쓴다
    }

    /// 다음 단계를 예약한다. 단계 i(1부터)는 시작 + (i−1) × 간격에 쓴다. 늦었으면 바로 쓴다.
    private func scheduleNextStep() {
        guard var current = ramp else { return }
        let due = current.startedAt + Self.rampStepInterval * current.stepsDone
        let delay = max(Duration.zero, due - system.now())
        current.work = system.schedule(after: delay) { [weak self] in self?.stepRamp() }
        ramp = current
    }

    private func stepRamp() {
        guard var current = ramp, !current.levels.isEmpty else { return }
        if releaseGoal != nil {
            // 보통 끄기 램프: 매 단계 쓰기 전에 슬라이더를 본다. 맨 위 아래면 사용자가 다음 칸으로 내렸다(Q16).
            guard let position = try? hardware?.slider.get() else {
                Self.logger.info("release: 램프 중 슬라이더를 읽지 못해 흔들기로 되돌림")
                reset()
                return
            }
            guard position >= 1 - Self.sliderTopTolerance else {
                Self.logger.info("release: 램프 중 슬라이더가 맨 위 아래(\(position))로 움직여 \(current.stepsDone)단계에서 멈추고 손을 뗌")
                letGo()
                return
            }
        }
        let level = current.levels.removeFirst()
        guard write(.level, level) else { return }
        current.lastLevel = level
        current.stepsDone += 1
        current.work = nil
        ramp = current
        if current.levels.isEmpty { finishRamp() } else { scheduleNextStep() }
    }

    /// 레벨을 다 썼다. cap을 낮출 때는 이제 cap을 쓰고, 쓴 값을 기억한다.
    private func finishRamp() {
        guard let current = ramp else { return }
        ramp = nil
        if let capAfter = current.capAfter {
            guard write(.cap, capAfter) else { return }
        }
        if let goal = releaseGoal {
            finishRelease(goal: goal)
            return
        }
        written = (current.lastLevel, current.finalCap)
    }

    /// 보통 끄기 램프가 끝났다. 다시 읽어 목표와 1nit 안이고 관계식이 맞으면 손을 뗀다(Q15). 아니면 흔든다.
    private func finishRelease(goal: Double) {
        let level = try? hardware?.framebuffer.read(.level)
        let cap = try? hardware?.framebuffer.read(.cap)
        if let level, let cap, !Self.differs(level, goal), !Self.differs(cap, goal), relationHolds(level: level, cap: cap) {
            Self.logger.info("release: 확인됨 (레벨 \(level), cap \(cap)), 흔들지 않음")
            letGo()
        } else {
            Self.logger.info("release: 확인 불일치 (레벨 \(level.map { "\($0)" } ?? "읽기 실패"), cap \(cap.map { "\($0)" } ?? "읽기 실패"), 목표 \(goal)), 흔들기로 되돌림")
            reset()
        }
    }

    /// 쓰고 다시 읽는다. 실패하거나 다르면 끄고 false
    private func write(_ key: FramebufferKey, _ nits: Double) -> Bool {
        guard let framebuffer = hardware?.framebuffer else { return false }
        // P6: 쓰기 바로 앞에서 엔진 자기 상수로 한 번 더 본다.
        guard nits.isFinite, nits > 0, nits <= Self.levelLimitNits else {
            turnOff(.writeFailed("상한 밖 값 \(nits)nit을 쓰려 함"))
            return false
        }
        touched = true
        do {
            try framebuffer.write(key, nits: nits)
        } catch {
            turnOff(.writeFailed("\(key.rawValue): \(error)"))
            return false
        }
        let read = try? framebuffer.read(key)
        guard let read, !Self.differs(read, nits) else {
            turnOff(.readbackMismatch(key: key.rawValue, wrote: nits, read: read))
            return false
        }
        return true
    }

    /// D2: NSScreen headroom과 CoreBrightness `min(Headroom, AvailableHeadroom)`(`cbdEffectiveHeadroom`)을 견준다. (#104 E6)
    /// P3-500에서는 `Headroom`이 1.2로 남아 있어(NSScreen 1.0) `Headroom`만 보면 켜자마자 어긋난다. 측정: 새 규칙은 P3-500 948/950,
    /// XDR 555/559가 맞고, 옛 규칙은 P3-500에서 147/950만 맞았다. `AvailableHeadroom`이 없으면 값이 `Headroom` 그대로라 옛 규칙과 같다.
    private func headroomAgrees(_ screen: Double, _ snapshot: DisplaySnapshot, now: ContinuousClock.Instant) -> Bool {
        guard configuration.checksHeadroomAgreement else { return true }  // 시험용(#102): NSScreen 값만 쓴다
        guard let cbd = snapshot.cbdEffectiveHeadroom, now - cbd.readAt <= Self.maxCoreBrightnessAge, cbd.value > 0 else {
            return true  // CoreBrightness 값이 없으면 NSScreen 값만 쓴다(절대 상한이 막는다)
        }
        guard abs(screen - cbd.value) / cbd.value > Self.headroomTolerance else {
            headroomMismatches = 0
            lastMismatchSnapshotAt = nil
            return true
        }
        // 같은 스냅숏으로 다시 판단하면 세지 않고 이번 쓰기만 미룬다.
        guard lastMismatchSnapshotAt != snapshot.takenAt else { return false }
        lastMismatchSnapshotAt = snapshot.takenAt
        headroomMismatches += 1
        Self.logger.notice("headroom 불일치 \(self.headroomMismatches, privacy: .public)번째: NSScreen \(screen, privacy: .public), CoreBrightness min(Headroom, Available) \(cbd.value, privacy: .public)")
        if headroomMismatches >= Self.headroomMismatchLimit { turnOff(.headroomMismatch) }
        return false
    }

    private func freshBrightnessCap(_ snapshot: DisplaySnapshot, now: ContinuousClock.Instant) -> Double? {
        if let timed = snapshot.brightnessCap, now - timed.readAt <= Self.maxCapAge { return timed.value }
        if let probed = probedStatus, let cap = probed.status.displayBrightnessCap, now - probed.at <= Self.maxCapAge { return cap }
        return nil
    }

    // MARK: - 되돌리기

    private func startWiggle(attempt: Int) {
        guard let slider = hardware?.slider else { return }
        let position: Float
        let nudged: Float
        do {
            position = try slider.get()
            nudged = position >= Self.sliderDelta ? position - Self.sliderDelta : position + Self.sliderDelta
            try slider.set(nudged)
        } catch {
            touched = false
            emit(.resetUnverified(level: nil, cap: nil))
            return
        }
        var wiggle = Wiggle(position: position, nudged: nudged, attempt: attempt)
        wiggle.work = system.schedule(after: Self.wiggleStep) { [weak self] in self?.returnWiggle() }
        self.wiggle = wiggle
    }

    /// 흔들어 둔 슬라이더를 원래 위치로 되돌린다. 단, 그사이 사용자가 슬라이더를 움직였으면 되돌리지 않고 끝낸다.
    ///
    /// 이유: 되돌리기는 "reset 때의 위치 p"로 쓰는 것이라, 사용자가 그 사이 값을 바꿨다면(메뉴로 180% → 30%를 한 번에 끌기,
    /// 부스트에서 아래 키 누르고 있기) 0.5초 뒤 밝기가 p(거의 100%)로 튄다. 슬라이더가 흔든 값(`nudged`)이 아니면 사용자가
    /// 움직인 것이다. 읽지 못하면 값을 모르니 원래 동작(되돌리기)을 한다.
    private func returnWiggle() {
        guard var wiggle, let slider = hardware?.slider else { return }
        if let current = try? slider.get(), abs(current - wiggle.nudged) > Self.sliderMatchTolerance {
            Self.logger.info("사용자가 슬라이더를 움직여 흔들기를 되돌리지 않고 끝냄 (흔든 값 \(wiggle.nudged), 지금 \(current))")
            finishWiggle(verified: true, level: nil, cap: nil)
            return
        }
        do {
            try slider.set(wiggle.position)
        } catch {
            finishWiggle(verified: false, level: nil, cap: nil)
            return
        }
        wiggle.work = system.schedule(after: Self.wiggleStep) { [weak self] in self?.checkWiggle() }
        self.wiggle = wiggle
    }

    /// 되돌린 뒤 관계식을 확인한다. 되돌린 뒤 사용자가 슬라이더를 움직였으면 관계식을 보지 않고, 두 번째 흔들기도 하지 않고 끝낸다.
    private func checkWiggle() {
        guard let wiggle else { return }
        if let current = try? hardware?.slider.get(), abs(current - wiggle.position) > Self.sliderMatchTolerance {
            Self.logger.info("되돌린 뒤 사용자가 슬라이더를 움직여 흔들기를 확인 없이 끝냄 (되돌린 값 \(wiggle.position), 지금 \(current))")
            finishWiggle(verified: true, level: nil, cap: nil)
            return
        }
        let level = try? hardware?.framebuffer.read(.level)
        let cap = try? hardware?.framebuffer.read(.cap)
        if let level, let cap, relationHolds(level: level, cap: cap) {
            finishWiggle(verified: true, level: level, cap: cap)
        } else if wiggle.attempt == 1 {
            self.wiggle = nil
            startWiggle(attempt: 2)
        } else {
            finishWiggle(verified: false, level: level, cap: cap)
        }
    }

    private func finishWiggle(verified: Bool, level: Double?, cap: Double?) {
        wiggle = nil
        touched = false
        if !verified { emit(.resetUnverified(level: level, cap: cap)) }
        // 흔드는 동안 들어온 apply, 또는 물러난 뒤 HDR이 끝난 경우
        reconcile()
    }

    /// macOS 관계식 `BLNitsCap` ≈ max(레벨, N100). R4 가설 7이라 R5 실측에서 확인한다(Q3).
    private func relationHolds(level: Double, cap: Double) -> Bool {
        let expected = max(level, configuration.nativeMaxNits)
        return abs(cap - expected) <= expected * Self.relationTolerance
    }

    // MARK: - 도우미

    private func turnOff(_ reason: DirectTurnOffReason) {
        emit(.turnedOff(reason))
        reset()
    }

    private func emit(_ event: DirectEngineEvent) {
        Self.logger.info("event: \(String(describing: event))")
        onEvent?(event)
    }

    private var nativeMaxIsValid: Bool {
        let value = configuration.nativeMaxNits
        return value.isFinite && value > 0 && value < Self.sdrNitsCap
    }

    private var autoBrightnessIsOn: Bool? {
        latest?.autoBrightness?.value ?? probedStatus?.status.autoBrightnessEnabled
    }

    private static func differs(_ read: Double?, _ expected: Double) -> Bool {
        guard let read else { return false }
        guard read.isFinite, expected.isFinite else { return read.isFinite != expected.isFinite }
        return abs(read - expected) > toleranceNits
    }

    /// 시작 값에서 목표까지 `rampSteps`단계. 모양은 `DirectRampCurve`(오름·내림 표). 마지막은 정확히 목표이고, 시작 = 목표면 비어 있다.
    nonisolated static func rampLevels(from start: Double, to end: Double) -> [Double] {
        DirectRampCurve.levels(from: start, to: end, steps: rampSteps)
    }

    private static func name(of error: FramebufferError) -> String {
        switch error {
        case .serviceNotFound: "AppleCLCD2"
        case .unreadable(let key), .unsupportedNumberType(let key, _), .notRepresentable(let key, _), .writeRejected(let key, _): key.rawValue
        }
    }

    private static func name(of error: SliderError) -> String {
        switch error {
        case .frameworkUnavailable: "DisplayServices"
        case .symbolMissing(let symbol), .callFailed(let symbol, _): symbol
        case .invalidValue: "DisplayServices"
        }
    }
}
