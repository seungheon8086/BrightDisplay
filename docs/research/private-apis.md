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
| 쓰는 곳 | Tools/probe `ds.` (#8) |
| 확인한 macOS | 27.2.1 (26B131) |

찾은 방법
- 공개 글: [Apple Developer Forums 666383](https://developer.apple.com/forums/thread/666383). 2021년 2월 사용자 글에 `extern int DisplayServicesGetBrightness(int display, float *brightness);` 선언이 있다. 같은 글타래에서 Apple DTS는 "지원하지 않는 방법"이라고 답했다(2022년 1월).
- export 목록: `dyld_info -exports /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`에 `_DisplayServicesGetBrightness`가 있다.
- 호출 확인: 내장 디스플레이의 `CGDirectDisplayID`로 부르면 0을 돌려주고, 값이 `corebrightnessdiag`의 `Display.DisplayServicesBrightness`와 같다.

## 읽는 키

모두 읽기만 한다. 값은 변환하지 않고 기록한다. 키는 위 확인 환경에서 Apple 도구(`corebrightnessdiag status-info`, `ioreg -l`)의 출력으로 확인했다.

### corebrightnessdiag (`cbd.`)

- 도구: `/usr/libexec/corebrightnessdiag`. 인자는 `status-info` 하나만 쓴다. 출력은 XML plist다.
- 내장 디스플레이 항목: 최상위 `CBDisplayInfo` 배열에서 `builtIn`이 true인 원소의 `UUID`를 찾고, `CBDisplays.<UUID>` 아래를 읽는다. 열 이름에는 UUID를 넣지 않는다.
- 출력을 파이프로 받으면 `</plist>` 뒤에 군더더기가 붙을 때가 있다(2026-11-18). Swift `PropertyListSerialization`은 받아 주지만 Python `plistlib`은 거부하므로, 다른 도구로 읽을 때는 `</plist>`까지만 잘라 읽는다.

바뀌는 값 (watch, snapshot)
- `Display.`: `DisplayServicesBrightness`, `DisplayServicesLinearBrightness`, `DisplayNitsKey`, `NitsPhysical`, `BrightnessLimit`
- `Display.AppliedCompensations.`: `HarmonyComp`, `HarmonyEnabled`, `BLRComp`, `BLREnabled`
- `Display.EDRState.`: `SDR`, `Headroom`, `RequestedHeadroom`, `AvailableHeadroom`, `MaxHeadroom`, `PanelMax`, `BrightnessCap`
- `AutoBrightness.`: `AggregatedLux`, `CBAutoBrightnessEnabled`
- `ColorModule.ColorModule.`: `ColorAdaptationEnabled`, `ColorAdaptationActive`, `ColorAdaptationStrength`, `ColorRamp.ColorRampWhitePointTarget` (원소 2개짜리 배열)

고정값 (snapshot에만)
- `BrightnessControlCapabilities.`: `MaxNits`, `MinNits`, `NitsToUserBrightnessTable` (원소 17개짜리 배열)
- `Display.Slider` 아래 전부 (`L_Min`, `L_Mid`, `L_Max`, `M1`, `M2`, `B1`, `B2`, `S_Min`, `S_Mid`, `S_Max`, `Type`)

### IORegistry (`ioreg.`)

공개 API(IOKit)로 읽지만 키에는 문서가 없다. 내장 디스플레이 항목만 읽고, 외장용 항목(`dispext0`, `dispext1` 아래 `AppleCLCD2`)은 읽지 않는다.

| 항목 | 찾는 방법 | 바뀌는 값 (watch, snapshot) | 고정값 (snapshot에만) |
|---|---|---|---|
| `AppleCLCD2` (내장 프레임버퍼) | 이름이 `disp0`인 서비스의 자식 중 `AppleCLCD2` | `IOMFBBrightnessLevel`, `BLNitsCap`, `limit_max_physical_brightness`, `Brightness_Scale`, `brightnessCorrection`, `brightnessCorrectionB`, `IOMFBBrightnessCompensationEnable`, `AmbientBrightness`, `IOMFBIndicatorNitsCap`, `IOMFBIndicatorBrightnessNits` | |
| `AppleARMBacklight` | 클래스 `AppleARMBacklight`인 서비스 | `IODisplayParameters` 아래 전부 (`BrightnessMilliNits`, `BrightnessMicroAmps`, `brightness`, `rawBrightness`의 `min`·`max`·`value` 등) | `backlight-calibration-parameters` 아래 전부 |
| `backlight` | `AppleARMBacklight`의 부모 (IOService 평면) | | `user-accessible-max-nits`, `nits2mAmps`로 시작하는 키, `mA2Nits`로 시작하는 키 |

실시간 값이 아닌 키
- `AppleARMBacklight`의 `IODisplayParameters` 아래 값(`BrightnessMilliNits`, `BrightnessMicroAmps`, `brightness`, `rawBrightness`)과 `AppleCLCD2`의 `AmbientBrightness`는 위 확인 환경에서 밝기를 16칸 바꾸는 3분 동안 한 번도 바뀌지 않았다(2026-11-18). 기록은 계속하지만 밝기 값으로 쓰지 않는다. 자세한 관찰은 `macos-brightness-observations.md`.

읽지 않는 키
- `nits-to-pwm-percentage-part1`, `nits-to-pwm-percentage-part2`: 위 확인 환경에서 내장 디스플레이 항목에는 없고 키보드 백라이트 항목(`kbd-backlight`)에만 있다. 디스플레이 밝기와 관계가 없어 읽지 않는다 (#8).
