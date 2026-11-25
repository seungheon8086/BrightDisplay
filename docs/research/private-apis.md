# 비공개 API와 읽는 키

앱과 도구가 쓰는 비공개 심볼, 그리고 문서 없는 키를 적는다. 규칙은 CLAUDE.md의 "비공개 API"와 "클린룸"을 따른다.

- 비공개 심볼은 SystemBridge, BoostEngines, Tools/probe 안에서만 쓴다 (P3).
- 원본 출력, Apple 바이너리·덤프, 공장 보정값의 실제 숫자는 저장소에 올리지 않는다. 이 문서에는 이름과 확인한 버전만 적는다.

확인 환경: macOS 27.2.1 (26B131), MacBookPro18,1 (M1 Pro 16"), 2026-11-18

## 비공개 심볼

### DisplayServicesGetBrightness

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` |
| 선언 | `int DisplayServicesGetBrightness(CGDirectDisplayID display, float *brightness)`. 반환값 0이 성공이고, `brightness`에 슬라이더 위치(0–1)가 들어온다 |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL) 다음 `dlsym`. 링크하지 않는다 |
| 쓰는 곳 | Tools/probe `ds.` (#8), SystemBridge `DisplayServicesSlider` → `PeriodicSnapshotSource`(슬라이더 위치), `DirectEngine`(apply 시작 조건, reset 흔들기) (R5 #41) |
| 확인한 macOS | 27.2.1 (26B131) |

찾은 방법
- 공개 글: [Apple Developer Forums 666383](https://developer.apple.com/forums/thread/666383). 2021년 2월 사용자 글에 `extern int DisplayServicesGetBrightness(int display, float *brightness);` 선언이 있다. 같은 글타래에서 Apple DTS는 "지원하지 않는 방법"이라고 답했다(2022년 1월).
- export 목록: `dyld_info -exports /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`에 `_DisplayServicesGetBrightness`가 있다.
- 호출 확인: 내장 디스플레이의 `CGDirectDisplayID`로 부르면 0을 돌려주고, 값이 `corebrightnessdiag`의 `Display.DisplayServicesBrightness`와 같다.

### DisplayServicesSetBrightness

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` |
| 선언 | `int DisplayServicesSetBrightness(CGDirectDisplayID display, float brightness)`. 반환값 0이 성공이고, `brightness`는 슬라이더 위치(0–1)다. **가설**: `DisplayServicesGetBrightness`와 짝으로 본 선언이라 확인되지 않았다 |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL) 다음 `dlsym`. 링크하지 않는다 |
| 쓰는 곳 | SystemBridge `DisplayServicesSlider` → `direct-lab`의 `restore`(슬라이더를 살짝 움직였다가 제자리로) (#34), `DirectEngine.reset()`의 같은 흔들기 (R5 #41) |
| 확인한 macOS | 27.2.1 (26B131). 심볼이 export 목록에 있음만 확인했다. 호출 결과는 direct-lab 시작 때의 "같은 값 다시 쓰기 → Get으로 확인"이 통과해야 믿는다 |

찾은 방법
- export 목록: 2026-11-24 Mac에서 `dyld_info -exports /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`. 밝기 관련 export 16개 가운데 `_DisplayServicesSetBrightness`가 있다.
- 공개 자료: `nriley/brightness` README(https://github.com/nriley/brightness). Apple Silicon에서는 문서 없는 방법이 필요하다는 설명과 이슈 링크가 있다.
- `…Smooth`, `…WithType`, `…SetLinearBrightness`와 알림 등록 함수(`…RegisterForBrightnessChangeNotifications`)는 쓰지 않는다. 알림 등록은 R5 리셋 정책(4.3) 후보로 기록만 한다.

### DisplayServicesCanChangeBrightness

| 항목 | 내용 |
|---|---|
| 프레임워크 | 위와 같다 |
| 선언 | `bool DisplayServicesCanChangeBrightness(CGDirectDisplayID display)`. 참이면 슬라이더를 바꿀 수 있다. **가설**: 반환 형식은 확인되지 않았다 |
| 불러오는 방법 | `dlopen` 다음 `dlsym`. 링크하지 않는다 |
| 쓰는 곳 | SystemBridge `DisplayServicesSlider` → `direct-lab` 시작 조건 (#34), `DirectEngine.probe()` (R5 #41) |
| 확인한 macOS | 27.2.1 (26B131). export 목록에 있음만 확인했다 |

찾은 방법: `DisplayServicesSetBrightness`와 같은 2026-11-24 `dyld_info -exports`에서 `_DisplayServicesCanChangeBrightness`를 찾았다.

### IORegistry 속성 쓰기: `IOMFBBrightnessLevel`, `BLNitsCap`

비공개 심볼이 아니라 **공개 IOKit 함수로 문서 없는 키를 쓴다**. 쓰는 곳은 SystemBridge `RegistryFramebuffer`(#34, R5에서 BoostEngines에서 옮김)이고, `direct-lab`(#34)과 `DirectEngine`(R5 #41)이 부른다. `PeriodicSnapshotSource`는 읽기만 한다.

| 항목 | 내용 |
|---|---|
| 함수 | `IORegistryEntrySetCFProperty`(공개, IOKit). 헤더 설명: 속성을 레지스트리 항목의 객체에 넘기고 객체가 해석하며, 반환값은 객체가 돌려준 `kern_return_t`다. 항목에 속성 쓰기가 일반적으로 지원되지는 않는다고 적혀 있다 |
| 대상 | `disp0` 아래 `AppleCLCD2`(내장 프레임버퍼) |
| 키 | `IOMFBBrightnessLevel`(현재 레벨), `BLNitsCap`(레벨 상한). 이 둘만 쓴다. 쓸 수 있는 키는 코드에서 닫힌 열거형(`FramebufferKey`)이고, 키 이름을 바깥에서 받지 않는다 |
| 값 | 16.16 고정소수: nit × 65536을 정수로 쓴다. 쓸 때 CFNumber 형식은 읽은 값의 `CFNumberGetType`과 같게 맞춘다 |
| 확인한 macOS | 27.2.1 (26B131). 키 이름과 읽기는 R3(#30) 관찰이다. **쓰기를 DCP가 받는지, 받은 값이 실제 빛으로 가는지는 R4(#34)에서 처음 본다** |

- 근거: `brightness-chain.md` §7.3–7.4. 이름표는 위 "0-6 R2에서 확인한 이름"의 `IOMFB::getRuntimePropertyName` 항목이다.
- 반환값이 성공이어도 DCP가 받았다는 뜻은 아니다. 늘 다시 읽는다.
- 같은 이름표에 있는 온도 보정 키(`IOMFBTemperatureCompensationEnable`, `DisableTempComp` 등)는 **쓰지 않는다**(P2). 코드에도 이름을 넣지 않는다.

## 읽는 키

모두 읽기만 한다. 값은 변환하지 않고 기록한다. 키는 위 확인 환경에서 Apple 도구(`corebrightnessdiag status-info`, `ioreg -l`)의 출력으로 확인했다.

### corebrightnessdiag (`cbd.`)

- 도구: `/usr/libexec/corebrightnessdiag`. 인자는 `status-info` 하나만 쓴다. 출력은 XML plist다.
- 내장 디스플레이 항목: 최상위 `CBDisplayInfo` 배열에서 `builtIn`이 true인 원소의 `UUID`를 찾고, `CBDisplays.<UUID>` 아래를 읽는다. 열 이름에는 UUID를 넣지 않는다.
- 앱(SystemBridge `CoreBrightnessStatus`, R5 #41)이 읽는 키는 넷뿐이다: `Display.DisplayBrightnessCap`, `Display.EDRState.Headroom`, `Display.EDRState.RequestedHeadroom`, `AutoBrightness.CBAutoBrightnessEnabled`. 확인한 macOS 27.2.1 (26B131).
- 출력을 파이프로 받으면 `</plist>` 뒤에 군더더기가 붙을 때가 있다(2026-11-18). Swift `PropertyListSerialization`은 받아 주지만 Python `plistlib`은 거부하므로, 다른 도구로 읽을 때는 `</plist>`까지만 잘라 읽는다.

바뀌는 값 (watch, snapshot)
- `Display.`: `DisplayServicesBrightness`, `DisplayServicesLinearBrightness`, `DisplayNitsKey`, `NitsPhysical`, `BrightnessLimit`, `DisplayBrightnessCap` (열·전력 상한, nit. R3 #30)
- `Display.AppliedCompensations.`: `HarmonyComp`, `HarmonyEnabled`, `BLRComp`, `BLREnabled`
- `Display.EDRState.`: `SDR`, `Headroom`, `RequestedHeadroom`, `AvailableHeadroom`, `MaxHeadroom`, `PanelMax`, `BrightnessCap`
- `AutoBrightness.`: `AggregatedLux`, `CBAutoBrightnessEnabled`
- `ColorModule.ColorModule.`: `ColorAdaptationEnabled`, `ColorAdaptationActive`, `ColorAdaptationStrength`, `ColorRamp.ColorRampWhitePointTarget` (원소 2개짜리 배열)

고정값 (snapshot에만)
- `BrightnessControlCapabilities.`: `MaxNits`, `MinNits`, `NitsToUserBrightnessTable` (원소 17개짜리 배열), `ThermalMitigation`, `ThermalMitigationMinCap` (열 제한 방식과 하한. R3 #30)
- `Display.Slider` 아래 전부 (`L_Min`, `L_Mid`, `L_Max`, `M1`, `M2`, `B1`, `B2`, `S_Min`, `S_Mid`, `S_Max`, `Type`)

### IORegistry (`ioreg.`)

공개 API(IOKit)로 읽지만 키에는 문서가 없다. 내장 디스플레이 항목만 읽고, 외장용 항목(`dispext0`, `dispext1` 아래 `AppleCLCD2`)은 읽지 않는다.

| 항목 | 찾는 방법 | 바뀌는 값 (watch, snapshot) | 고정값 (snapshot에만) |
|---|---|---|---|
| `AppleCLCD2` (내장 프레임버퍼) | 이름이 `disp0`인 서비스의 자식 중 `AppleCLCD2` | `IOMFBBrightnessLevel`, `BLNitsCap`, `limit_max_physical_brightness`, `Brightness_Scale`, `brightnessCorrection`, `brightnessCorrectionB`, `IOMFBBrightnessCompensationEnable`, `AmbientBrightness`, `IOMFBIndicatorNitsCap`, `IOMFBIndicatorBrightnessNits`, `IOMFBBrightnessLevelIDAC`, `IOMFBBrightnessLevelMA`, `BLMPLimitCfg`, `IOMFBDigitalDimmingLevel`, `BLMVLEDManual`, `IOMFBTemperatureCompensationEnable`, `DisableTempComp`, `PDCGlobalTemp`, `set0DTempSensorValue` | |
| `AppleARMBacklight` | 클래스 `AppleARMBacklight`인 서비스 | `IODisplayParameters` 아래 전부 (`BrightnessMilliNits`, `BrightnessMicroAmps`, `brightness`, `rawBrightness`의 `min`·`max`·`value` 등) | `backlight-calibration-parameters` 아래 전부 |
| `backlight` | `AppleARMBacklight`의 부모 (IOService 평면) | | `user-accessible-max-nits`, `nits2mAmps`로 시작하는 키, `mA2Nits`로 시작하는 키 |

R3(#30)에서 더한 프레임버퍼 키 9개는 읽기만 한다. 특히 온도 보정 키 4개(`IOMFBTemperatureCompensationEnable`, `DisableTempComp`, `PDCGlobalTemp`, `set0DTempSensorValue`)는 R4에서도 쓰지 않는다(P2: 패널·OS 보호를 바꾸지 않음).

실시간 값이 아닌 키
- `AppleARMBacklight`의 `IODisplayParameters` 아래 값(`BrightnessMilliNits`, `BrightnessMicroAmps`, `brightness`, `rawBrightness`)과 `AppleCLCD2`의 `AmbientBrightness`는 위 확인 환경에서 밝기를 16칸 바꾸는 3분 동안 한 번도 바뀌지 않았다(2026-11-18). 기록은 계속하지만 밝기 값으로 쓰지 않는다. 자세한 관찰은 `macos-brightness-observations.md`.

읽지 않는 키
- `nits-to-pwm-percentage-part1`, `nits-to-pwm-percentage-part2`: 위 확인 환경에서 내장 디스플레이 항목에는 없고 키보드 백라이트 항목(`kbd-backlight`)에만 있다. 디스플레이 밝기와 관계가 없어 읽지 않는다 (#8).

## 0-4 분석에서 확인한 이름 (아직 쓰지 않음)

0-4(#13)에서 macOS 밝기 경로를 이해하려고 확인한 이름이다. 앱과 도구는 아직 쓰지 않는다. 쓰게 되면 위 "비공개 심볼" 형식으로 옮겨 적는다.

- 확인 환경: macOS 27.2.1 (26B131), 2026-11-19
- 찾은 방법
  - export 목록: `dyld_info -exports`
  - ObjC 클래스·메서드: `ipsw class-dump`
  - 문자열과 디스어셈블리: `ipsw dyld str`·`disass`. 대상은 공유 캐시와 kernelcache 안의 Apple 이미지다.
- 원본 출력과 디스어셈블리는 저장소에 올리지 않는다.
- 각 이름이 밝기 경로에서 하는 역할은 `brightness-chain.md`에 있다.

| 이미지(판) | 이름 | 뜻(확인한 범위) |
|---|---|---|
| CoreBrightness (2300.41.8) | `BrightnessSystemClient`, `DisplayServicesClient`의 `copyPropertyForKey:` | 밝기 상태 키 조회. corebrightnessd 로그에 `DisplayNitsKey`, `DisplayBrightnessCap`, `EDRState`, `NitsPhysical` 같은 키가 나온다 |
| CoreBrightness | `CBDisplayModuleSKL`(`displayBrightnessUpdate`, `getBrightnessLimit`, `updateBrightnessState`), `CBAppliedCompensations`(`harmonyComp`, `blrComp`, `compensationFor:andMax:`), `CBEDR`, `CBBrightnessProxySKL`, `CBBrightnessBoost` | SDR nit, 보정, EDR, 상한 계산. WindowServer로 보내는 쪽 |
| QuartzCore (1223.10.17.2) | `CA::WindowServer::IOMFBDisplay::swap_brightness()`, `…update_color_matrix(double)`, `…set_maximum_brightness(float)` | 프레임마다 밝기·상한, 색 행렬과 밝기 보정을 DCP로 보낸다 |
| IOMobileFramebuffer (700.50.117) | `IOMobileFramebufferSwapSetBrightness`, `…SwapSetBrightnessLimit`, `…SwapSetDisplayEdr`, `…SwapSetDisplayEdrHeadroom`, `…SetBrightnessCorrection`, `…SetMatrix`, `…GetBrightnessControlInfo`, `…GetBrightnessControlCapabilities` | DCP로 가는 밝기 관련 호출 |
| SkyLight (957.8.8) | `SLSDisplayGetCurrentHeadroom`, `SLSDisplayGetPotentialHeadroom`, `SLSDisplayGetReferenceHeadroom`, `SLSDisplayIsThermallyLimited`, `SLSBrightnessControlClient` | headroom과 열 제한 조회, CoreBrightness와 WindowServer 사이 연결 |
| DisplayServices (433) | `DisplayServicesGetBrightnessIncrement`, `DisplayServicesSetBrightnessWithType`, `DisplayServicesGetLinearBrightness` 등 export 55개 | 슬라이더 위치 관련 |
| BrightnessControl (2300.41.8) | `BCBrtControlSetNits`, `BCBrtControlGetMaxNits`, `BCBrtControlGetMinNits` | IOMobileFramebuffer가 불러 쓴다. 역할은 확인 안 함 |
| `com.apple.driver.AppleMobileDispT600X-DCP` (140.0) | 속성 `Brightness_Scale`(DCP가 보고하는 백라이트 배율), `BLNitsCap`, `IOMFBBrightnessLevel` | M1 Pro용 디스플레이 kext. 밝기 계산은 DCP 펌웨어에 있다 |

## 0-6 R2에서 확인한 이름 (아직 쓰지 않음)

0-6 R2(#27)에서 D 경로를 찾으려고 확인한 이름이다. 앱과 도구는 아직 쓰지 않는다. 쓰게 되면 위 "비공개 심볼" 형식으로 옮겨 적는다. 각 이름이 하는 일은 `brightness-chain.md` §7에 있다.

- 확인 환경: macOS 27.2.1 (26B131), 2026-11-24
- 찾은 방법
  - 사용자 공간: 0-4의 이름 붙은 디스어셈블리(`ipsw dyld disass`)를 다시 읽었다. SkyLight 함수 하나는 이번에 Mac에서 `ipsw dyld disass --symbol`
  - kext: kernelcache에서 꺼낸 kext를 `ipsw macho disass`, 클래스와 가상 함수 표는 `ipsw kernel cpp`
- 원본 출력과 디스어셈블리는 저장소에 올리지 않는다.

| 이미지(판) | 이름 | 뜻(확인한 범위) |
|---|---|---|
| CoreBrightness (2300.41.8) | `-[CBDisplayModuleSKL handleCPMSBudgetChange:]`, `getSDRNitsCapped`, `getBrightnessLimit` | CPMS 전력·열 예산에서 nit 상한을 정하고 SDR nit와 밝기 상한에 건다 |
| CoreBrightness | 속성 키 `DisplayBrightnessCap`, `ThermalMitigationLimitingBrightness`(`copyPropertyForKey:`) | nit 상한, 상한이 밝기를 누르고 있는지 |
| CoreBrightness | `CBThermalBrightnessCap`(`getCurrentCap`, `setJetMode:`), `-[CBDisplayModuleSKL hasThermalMitigation]` | 열 상한 관련. 깊이 보지 않음 |
| CoreBrightness | `CoreBrightness_Internal.CBBrightnessBoost`(Swift) | 주변광 기반 SDR 부스트로 보임. 깊이 보지 않음 |
| SkyLight (957.8.8) | `SLSDisplayIsThermallyLimited` | WindowServer에 열 제한 여부를 묻는다(참·거짓) |
| `com.apple.driver.AppleMobileDispT600X-DCP` (140.0) | `AppleCLCD2`, `UnifiedPipeline2::setProperties`, `UnifiedPipeline2::applyProperty` | 내장 프레임버퍼 속성 설정을 런타임 속성 이름으로 받아 DCP에 넘긴다 |
| `com.apple.iokit.IOMobileGraphicsFamily` (343.0.0) | `IOMFB::getRuntimePropertyName`, `getRuntimePropertyType`, `getRuntimePropertyString` | 런타임 속성 이름표(`IOMFBBrightnessLevel`, `BLNitsCap`, `brightnessCorrection` 등) |
| `com.apple.iokit.IOMobileGraphicsFamily` | `IOMobileFramebufferUserClient::s_set_brightness_correction`, `s_splc_set_brightness` | 둘째 입력이 3일 때만 엔타이틀먼트 `com.apple.private.dfr.brightness-access`를 본다 |
| `com.apple.iokit.IOMobileGraphicsFamily-DCP` (343.0.0) | `IOMobileFramebufferAP::newUserClient`, `setProperties` | 사용자 클라이언트를 권한 검사 없이 만든다. 이 클래스의 `setProperties`는 밝기 키를 다루지 않는다 |
