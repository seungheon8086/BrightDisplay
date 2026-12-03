# 비공개 API와 읽는 키

앱과 도구가 쓰는 비공개 심볼, 그리고 문서 없는 키를 적는다. 규칙은 CLAUDE.md의 "비공개 API"와 "클린룸"을 따른다.

- 비공개 심볼은 SystemBridge, BoostEngines, Tools/probe, Tools/osd-lab 안에서만 쓴다 (P3). `Tools/osd-lab`은 시험 도구이고 앱과 떨어져 있다. 본 구현은 SystemBridge에 둔다.
- AppKit 비공개 메서드를 덮어쓰는 것도 비공개 API 사용으로 보고 같은 기록 규칙을 따른다.
- 설정 > 진단(`PrivateAPIDiagnostics`)이 이 문서의 비공개 심볼·메서드와 앱이 읽는 키를 확인한다. 이름을 더하면 진단 항목도 더한다.
- 메뉴 경고("macOS가 바뀌어 부스트에 필요한 기능이 없습니다")는 부스트 항목의 이름이 없거나 다를 때(또는 DisplayServices 프레임워크가 없을 때)만 뜬다. 확인을 못 한 경우(실패)는 탭에만 보인다. 판정은 `DiagnosticsReport.suggestsOSChange`.
- 원본 출력, Apple 바이너리·덤프, 공장 보정값의 실제 숫자는 저장소에 올리지 않는다. 이 문서에는 이름과 확인한 버전만 적는다.

확인 환경: macOS 27.2.1 (26B131), MacBookPro18,1 (M1 Pro 16"), 2026-11-18

## 비공개 심볼

### DisplayServicesGetBrightness

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` |
| 선언 | `int DisplayServicesGetBrightness(CGDirectDisplayID display, float *brightness)`. 반환값 0이 성공이고, `brightness`에 슬라이더 위치(0–1)가 들어온다 |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL) 다음 `dlsym`. 링크하지 않는다 |
| 쓰는 곳 | Tools/probe `ds.` (#8), Tools/probe `ramp`(슬라이더를 20ms마다 읽음, 메인 스레드에서만. #88), SystemBridge `DisplayServicesSlider` → `PeriodicSnapshotSource`(슬라이더 위치), `DirectEngine`(apply 시작 조건, reset 흔들기) (R5 #41); SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5). |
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
| 쓰는 곳 | SystemBridge `DisplayServicesSlider.set` → `direct-lab`의 `restore`(슬라이더를 살짝 움직였다가 제자리로) (#34), `DirectEngine.reset()`의 같은 흔들기 (R5 #41). AppIntegration `BrightnessActionRunner`는 `setSmoothly`가 `…Smooth`를 못 쓸 때 물러나는 길로만 부른다 (#91). Tools/probe `ramp-smooth`(`Smooth`와 비교하는 기준과 시작 값 되돌림, 사용자가 실행. #88); SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5). |
| 확인한 macOS | 27.2.1 (26B131). 심볼이 export 목록에 있음만 확인했다. 호출 결과는 direct-lab 시작 때의 "같은 값 다시 쓰기 → Get으로 확인"이 통과해야 믿는다 |

찾은 방법
- export 목록: 2026-11-24 Mac에서 `dyld_info -exports /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`. 밝기 관련 export 16개 가운데 `_DisplayServicesSetBrightness`가 있다.
- 공개 자료: `nriley/brightness` README(https://github.com/nriley/brightness). Apple Silicon에서는 문서 없는 방법이 필요하다는 설명과 이슈 링크가 있다.
- `…WithType`, `…SetLinearBrightness`와 알림 등록 함수(`…RegisterForBrightnessChangeNotifications`)는 쓰지 않는다. 알림 등록은 R5 리셋 정책(4.3) 후보로 기록만 한다.
- `…Smooth`는 아래 항목. 앱의 0–100% 쓰기가 쓴다(#91). Tools/probe `ramp-smooth`로 시험했다(#88).

### DisplayServicesSetBrightnessSmooth

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` |
| 선언 | `int DisplayServicesSetBrightnessSmooth(CGDirectDisplayID display, float delta)`. 반환값 0이 성공이고(실패하면 1000), **인자 float는 앞 목표 값에 더하는 변화량**이다(실측, macOS 27.2.1). 목표 값이 아니다. 인자는 이 둘뿐이다(시간·속도·플래그 인자 없음: 디스어셈블) |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL) 다음 `dlsym`. 링크하지 않는다. **선택 심볼**이다: 없어도 `DisplayServicesSlider.init`은 성공하고, `setSmoothly`가 `set`으로 물러난다 |
| 쓰는 곳 | SystemBridge `DisplayServicesSlider.setSmoothly` → AppIntegration `BrightnessActionRunner`(키 단계, 메뉴 슬라이더, 앱 시작 밝기의 0–100% 쓰기) (#91). Tools/probe `ramp-smooth`(시험, 사용자가 실행. #88); SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5). |
| 확인한 macOS | 27.2.1 (26B131), MacBookPro18,1, 2026-11-29. 1차(기록 `20261129-050314-smooth`)와 2차(기록 `20261129-051644-smooth`) 시험으로 확인했다. 앱 안에서 부른 결과는 사용자가 `probe ramp-suite --app`으로 확인한다 |

동작 (실측, 2차 시험 `20261129-051644-smooth`)
- 호출은 비동기다. 돌아오기까지 중앙값 약 0.15ms(최대 2.2ms), 24번 모두 반환값 0이었다.
- 램프는 corebrightnessd가 만든다. macOS 밝기 키와 같다: 8ms 간격, 약 256–264ms, ease-out. 변화 크기(±1/16, ±4/16, ±8/16)와 상관없이 시간이 같다.
- **기준은 앞 목표 값이다.** 누르고 있기처럼 짧은 간격으로 이어 불러도 매번 앞 호출의 목표에서 이어 가고, 램프 중간의 화면 값에서 다시 계산하지 않는다. 7번 연속 +1/16이면 정확히 7칸 간다.
- `DisplayServicesGetBrightness`는 `…Smooth`를 부른 즉시 새 목표를 돌려준다. 그래서 `목표 − Get()`을 변화량으로 넘기는 방식이 된다. 단, 백라이트 램프는 호출에서 약 280ms 뒤에 끝난다.
- 내림(음수 변화량)도 된다.
- **결과가 0 아래가 되는 변화량을 넘기면 램프 없이 한 번에 뛴다**(밝기 명령값 4.80 → 0.00). 1 위로 넘기면 1.0까지 부드럽게 가서 멈춘다. 그래서 앱은 목표를 0–1로 잘라서 변화량을 만든다.
- 100%를 넘는 부스트에는 쓸 수 없다(1.0에서 잘린다). 부스트 램프는 이 항목의 일이 아니다.

찾은 방법
- export 목록: `dyld_info -exports /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`에 `_DisplayServicesSetBrightnessSmooth`가 있다. 같은 목록의 밝기 관련 export 16개는 `CanChangeBrightness`, `CreateBrightnessTable`, `GetBrightness`, `GetBrightnessButtonsEnabled`, `GetBrightnessIncrement`, `GetLinearBrightness`, `GetLinearBrightnessUsableRange`, `HasBrightnessButtons`, `NeedsBrightnessSmoothing`, `RegisterForBrightnessChangeNotifications`, `SetBrightness`, `SetBrightnessButtonsEnabled`, `SetBrightnessSmooth`, `SetBrightnessWithType`, `SetLinearBrightness`, `UnregisterForBrightnessChangeNotifications`(앞에 `_DisplayServices`)이다.
- 디스어셈블: `ipsw dyld disass`(`--symbol _DisplayServicesSetBrightnessSmooth --symbol-image DisplayServices`)로 dyld 공유 캐시 안의 이미지를 읽었다(원본 출력은 저장소에 올리지 않았다). `…Smooth`와 `…SetBrightness`를 나란히 읽은 결과:
  - 인자: 둘 다 `w0`(디스플레이 ID)와 `s0`(밝기 float)만 읽는다. `s1`·`w1`·`x1` 등 다른 인자 레지스터는 읽지 않는다.
  - 몸통: 두 함수가 **명령 하나하나 같고 속성 키 문자열만 다르다**. `s0`를 `NSNumber`(float)로 감싸고, `getDSClientQueued`(`com.apple.DisplayServicesClient` 큐에서 `dispatch_sync`로 공유 클라이언트 `sDSClient`를 얻음)로 클라이언트를 얻어, ObjC 메시지 `setProperty:withKey:andDisplay:`를 보낸다. 키는 `…SetBrightness`가 `"DisplayServicesBrightness"`, `…Smooth`가 `"DisplayServicesSetBrightnessSmooth"`다.
  - 반환값: 메시지가 참(BOOL)이면 0, 아니면 1000(`0x3e8`)을 돌려준다. `int` 상태로 보인다. `NSNumber` 만들기에 실패해도 1000이다.
  - 기다림: 이 두 함수 안에서는 기다리지 않고 메시지를 보낸 결과를 바로 돌려준다. `sDSClient` 쪽(CoreBrightness)이 응답을 기다리는지는 읽지 않았다. **1차 시험에서 `Smooth`는 비동기였다**: 호출이 약 0.15ms(중앙값 148µs) 만에 돌아오고, 변화(약 256ms)는 그 뒤에 일어났다.
  - 램프를 누가 만드는지: 이 함수는 값을 속성으로 넘길 뿐이고, 램프(`smoothing brightness transition`)는 받는 쪽(corebrightnessd)이 만든다. 1차 시험에서 호출 직후 corebrightnessd가 로그를 남겼고 변화는 8ms 간격, 약 256ms, ease-out이었다.

**float가 변화량이라는 근거** (1차 시험, 기록 `20261129-050314-smooth`, 시작 슬라이더 0.5에서 `Smooth(0.5625)`, 2초 뒤 `Smooth(0.5)`):

```
smoothing brightness transition 0.500000 -> 1.062500    (0.5 + 0.5625)
smoothing brightness transition 1.000000 -> 1.500000    (1.0 + 0.5)
```

두 번째 줄의 왼쪽 1.0은 앞 호출로 슬라이더 `Get`이 1.0으로 잘려 읽힌 값과 같다. 오른쪽 수는 호출에 넘긴 값을 그 왼쪽 수에 더한 것이다. 목표 값이었다면 두 줄은 각각 `… -> 0.5625`, `… -> 0.5`였을 것이다.
- 같이 본 `_DisplayServicesNeedsBrightnessSmoothing(display)`: 같은 클라이언트에 키 `"DisplayServicesNeedsBrightnessSmoothing"`의 값을 묻는 메시지를 보내고(셀렉터는 확인하지 않았다), 답이 `NSNumber`이면 그 값을, 아니면 0을 돌려주는 읽기 함수로 보인다. 쓰지 않는다. 이 디스플레이가 부드러운 전환을 쓰는지 알려 줄 수 있는 후보라 기록만 한다.
- `_DisplayServicesSetBrightnessWithType(display, float, type)`는 `Type`·`Value`가 든 딕셔너리를 `"DisplayServicesBrightness"` 키로 보낸다. 시간 인자가 아니고 쓰지 않는다.
- 선언을 뒷받침하는 공개 자료는 찾지 못했다(`…Smooth`를 다룬 글을 못 봤다). 위는 Apple 프레임워크를 읽고 실측한 것만으로 정했다.

### DisplayServicesCanChangeBrightness

| 항목 | 내용 |
|---|---|
| 프레임워크 | 위와 같다 |
| 선언 | `bool DisplayServicesCanChangeBrightness(CGDirectDisplayID display)`. 참이면 슬라이더를 바꿀 수 있다. **가설**: 반환 형식은 확인되지 않았다 |
| 불러오는 방법 | `dlopen` 다음 `dlsym`. 링크하지 않는다 |
| 쓰는 곳 | SystemBridge `DisplayServicesSlider` → `direct-lab` 시작 조건 (#34), `DirectEngine.probe()` (R5 #41); SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5). |
| 확인한 macOS | 27.2.1 (26B131). export 목록에 있음만 확인했다 |

찾은 방법: `DisplayServicesSetBrightness`와 같은 2026-11-24 `dyld_info -exports`에서 `_DisplayServicesCanChangeBrightness`를 찾았다.

### OSDManager (OSD.framework)

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/PrivateFrameworks/OSD.framework/OSD` |
| 상태 | **쓰지 않음.** macOS 27.2.1에서 `showImage:…filledChiclets:…`를 불러도 화면에 OSD가 뜨지 않았다(2026-11-26, 네 번). `com.apple.OSDUIHelper`는 `launchctl print`상 `runs = 0`이었다. 앱 OSD는 앱이 직접 그린다(`native-osd.md`) |
| 선언 | Objective-C 클래스 `OSDManager`. `+(id)sharedManager`(인코딩 `@16@0:8`)로 공유 인스턴스를 얻고, `-(void)showImage:(long long)onDisplayID:(unsigned)priority:(unsigned)msecUntilFade:(unsigned)filledChiclets:(unsigned)totalChiclets:(unsigned)locked:(BOOL)`(인코딩 `v48@0:8q16I24I28I32I36I40B44`)로 기본 OSD를 띄운다. 인자 형식은 런타임에서 확인했다. 인자의 뜻(이미지 번호, 디스플레이 ID, 칸 수 등)은 이름으로 읽은 것이고 확인하지 못했다 |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL)로 프레임워크를 불러오고 `NSClassFromString("OSDManager")`. 메서드는 런타임으로 찾아 타입 인코딩이 위와 같을 때만 IMP를 `@convention(c)` 함수로 바꿔 부른다. 링크하지 않는다 |
| 쓰는 곳 | Tools/probe `osd methods`(읽기), `osd show`(OSD를 띄움, 사용자가 실행) (#63). 조사 기록으로 남기고, 앱과 SystemBridge는 쓰지 않는다 |
| 확인한 macOS | 27.2.1 (26B131), MacBookPro18,1, 2026-11-26. 클래스와 메서드 존재·인코딩은 확인했다. 호출은 성공했지만 화면에 OSD가 뜨지 않았다 |

찾은 방법
- export 목록: `dyld_info -exports /System/Library/PrivateFrameworks/OSD.framework/OSD`에 `OSDManager` 클래스가 있다(Issue #63, 2026-11-26).
- 런타임: `probe osd methods`가 `class_copyMethodList`와 `method_getTypeEncoding`으로 메서드 이름·인코딩을 읽었다. 디스어셈블하지 않았다.
- 선택자 모양: "외장 모니터 밝기 앱들이 쓴다"는 공개 토론에서 들은 것이다. 인용할 URL은 찾지 못했다(`native-osd.md`).
- 같은 클래스의 다른 메서드(`showImage:…msecUntilFade:`, `…withText:`, `showFullScreenImage:…`, `fadeClassicImageOnDisplay:`, `remoteObjectProxyForGraphicType:`)는 쓰지 않는다. 메서드 목록 원문은 저장소 밖(`~/bright-data/probe/`)에 있다.

### CoreDisplay 디스플레이 프리셋 함수 다섯 개

macOS의 "프리셋"(레퍼런스 모드)을 코드로 읽고 바꾸는 함수들이다(#102). 조사는 Tools/probe(`CoreDisplayPresets.swift`)에서 했고, 앱이 쓰기로 정해서(#104) SystemBridge로 옮겼다(`DisplayPresets.swift`의 `CoreDisplayPresetAccess` 한 파일에서만 부른다). 설정 > 진단(`PrivateAPIDiagnostics`)에는 앱이 쓰는 네 이름(읽기 셋과 setter)이 "프리셋 전환" 영향으로 들어 있다. 이 영향이 없으면 부스트는 되지만 프리셋 자동 전환과 XDR 토글이 안 된다. 진단은 `GetPresetCount`와 `GetActivePresetIndex`만 내장 디스플레이로 부르고(읽기), `CopyPreset`과 `SetActivePresetIndex`는 이름만 찾는다. `SetActivePresetIndex`는 진단이 부르지 않는다. `GetFactoryDefaultPresetIndex`는 probe에서만 쓰고 앱과 진단은 쓰지 않는다.

공통 항목은 다섯 함수에 모두 같다.

| 항목 | 내용 |
|---|---|
| 프레임워크 | `/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay` (공개 프레임워크 안의 비공개 함수) |
| 불러오는 방법 | `dlopen`(RTLD_LAZY \| RTLD_LOCAL) 다음 `dlsym`. 링크하지 않는다. 프레임워크나 심볼이 없으면 죽지 않고 이유를 출력하고 끝낸다 |
| 쓰는 곳 | Tools/probe `preset list`(읽기), `preset set`(프리셋을 바꿈, 사용자가 직접 실행) (#102). SystemBridge `CoreDisplayPresetAccess`(#104)와 설정 > 진단은 읽기 셋과 setter 넷만 쓴다. BoostEngines `DirectEngine`이 `CoreDisplayPresetAccess`를 거쳐 쓴다(`DirectSystem.makePresetAccess`): 켤 때 XDR → SDR 프리셋 전환, 끌 때 되돌리기, 부스트 중 감시, 메뉴 토글(`setXDR`). 설정 `switchesPresetWhileBoosting`이 false(기본)면 엔진은 스스로 프리셋을 바꾸지 않는다(`setXDR` 호출과 저장소에 남은 ID의 복원은 예외). direct-engine-lab `--switch-preset`도 같은 경로를 쓴다. `GetFactoryDefaultPresetIndex`는 probe에서만 쓴다 |
| 확인한 macOS | 27.2.1 (26B131), MacBookPro18,1, 2026-12-01 |
| 찾은 방법(공통) | 선언은 refmode 설계 문서([spec.md](https://github.com/totocaster/refmode/blob/main/Docs/spec.md))에 적힌 **추정**이다. 그 문서의 이름과 선언만 썼고 refmode·XDRSwitcher의 코드는 열지 않았다. 이 Mac에서 `dyld_info -exports /System/Library/Frameworks/CoreDisplay.framework/CoreDisplay`로 다섯 이름이 모두 export돼 있음을 확인했다 |

#### CoreDisplay_Display_GetPresetCount

- 추정 선언: `uint32_t CoreDisplay_Display_GetPresetCount(CGDirectDisplayID display)`. 프리셋 칸 수(빈 칸 포함).
- 호출 확인: 내장 디스플레이로 부르면 **51**을 돌려줬고, 그중 `PresetValid`가 true인 칸은 11개였다.

#### CoreDisplay_Display_GetActivePresetIndex

- 추정 선언: `int32_t CoreDisplay_Display_GetActivePresetIndex(CGDirectDisplayID display)`. 지금 프리셋 번호. 음수는 "없음"으로 본다.
- 호출 확인: 호출됨. **1**을 돌려줬고, 그 칸의 이름은 `Apple Display (P3-500 nits)`였다. 시스템 설정 화면의 표시와 맞는지는 대조하지 않았다.

#### CoreDisplay_Display_CopyPreset

- 추정 선언: `CFDictionaryRef CoreDisplay_Display_CopyPreset(CGDirectDisplayID display, uint32_t index)`. Copy이므로 돌려받은 사전은 우리가 놓는다(+1).
- 호출 확인: 51칸 모두 사전을 받았다. **`PresetUniqueID`는 문자열이 아니라 16바이트 `CFData`다**(설계 문서의 "문자열" 가정과 다름). probe는 이것을 소문자 16진수 32글자로 바꿔 ID로 쓴다. 이름(`PresetName`)은 문자열, `PresetValid`는 `CFBoolean`이다. 키 전체(밝기 상한 `PresetMaxSDRLuminance`·`PresetMaxHDRLuminance`, `PresetHostMaxSliderBrightness`, `PresetHostMaxPotentialEDRHeadroom` 등)는 `probe preset list --keys`로 본다.
- 앱이 사전에서 읽는 키(2026-12-03 MacBookPro18,1, macOS 27.2.1 (26B131)에서 `probe preset list --keys`로 이름과 형을 확인, 유효 프리셋 11개 모두 해당. 다른 기종은 확인하지 않았다):
  - 칸을 정하는 키(없거나 형이 다르면 그 칸을 읽지 못한 것으로 센다): `PresetValid`, `PresetName`, `PresetUniqueID`
  - 밝기 키(모두 `CFNumber`, 없거나 형이 다르면 값만 nil): `PresetMaxSDRLuminance`, `PresetMaxHDRLuminance`. XDR·P3-500 짝을 찾는 데와 N100(XDR 프리셋의 `PresetMaxSDRLuminance`)에 쓴다
  - 색 키(모두 `CFNumber`): `PresetWhitePoint`, `PresetCustomWhitePointX`, `PresetCustomWhitePointY`, `PresetGammaAd`, `PresetColorSpace`, `PresetCalibrationSpace`, `PresetMaxSDRLuminance`, `PresetHostMaxSliderBrightness`가 **필수**이고, `PresetGTFgamma`, `PresetPurePowerGamma`, `PresetDefaultTransferFunction`은 있으면 같이 비교한다. 필수 키가 하나라도 없거나 숫자가 아니면 그 프리셋의 색 키는 비어 있어 짝으로 쓰지 않는다. 값은 소수 6자리로 반올림해 글자로 비교한다
  - 프리셋 ID와 이름은 기종·언어마다 다를 수 있어 짝을 찾는 데 쓰지 않는다
- 참고: 같은 프레임워크에 `kCDDisplayPresetUniqueIDKey`·`kCDDisplayPresetNameKey`·`kCDDisplayPresetValidKey` 같은 키 이름 상수가 export돼 있다. probe는 쓰지 않고 키 글자를 그대로 쓴다.

#### CoreDisplay_Display_SetActivePresetIndex

- 추정 선언: `bool CoreDisplay_Display_SetActivePresetIndex(CGDirectDisplayID display, uint32_t index)`. 프리셋을 바꾼다.
- 호출 확인: 2026-12-01 사용자가 `probe preset set`으로 XDR↔P3-500을 4회 호출했고, 모두 true를 돌려줬으며 다시 읽기(번호와 ID)로 바뀐 것을 확인했다(setter 호출부터 확인까지 157–178ms). 반환값 true는 성공의 증거가 아니라고 보고 다시 읽어 확인하는 규칙은 그대로다. `probe preset set`은 한 번 실행에 setter를 한 번만 부르고, 되돌리기도 자동으로 하지 않는다(사용자가 직접 실행).
- 이름이 비슷한 `CoreDisplay_Display_FactoryResetPreset`, `…ResetPreset`, `…SetPresetData`, `…SetPreset`은 export돼 있지만 부르지 않는다(보정값을 지울 수 있음).

#### CoreDisplay_Display_GetFactoryDefaultPresetIndex

- 추정 선언: `int32_t CoreDisplay_Display_GetFactoryDefaultPresetIndex(CGDirectDisplayID display)`. 공장 기본 프리셋 번호. 음수는 "없음"으로 본다.
- 쓰는 곳: **probe에서만 쓴다. 앱과 진단은 쓰지 않는다.**
- 호출 확인: **0**을 돌려줬다(`Apple XDR Display (P3-1600 nits)`).

### AppKit 비공개 메서드 덮어쓰기: `_hasActiveAppearance` 외 3개

| 항목 | 내용 |
|---|---|
| 무엇 | `NSWindow`(`NSPanel`)의 비공개 메서드 `_hasActiveAppearance`, `_hasActiveAppearanceIgnoringKeyFocus`, `_hasKeyAppearance`, `_hasMainAppearance`. 인자 없이 BOOL을 돌려준다(타입 인코딩 `B16@0:8`). AppKit이 "이 창을 활성 모습으로 그릴지" 물을 때 부른다. Liquid Glass는 창이 활성이 아니면 더 뿌옇고 납작하게 그려진다 |
| 쓰는 방법 | 호출하지 않고 **덮어쓴다**. 패널 하위 클래스에 `@objc nonisolated func _hasActiveAppearance() -> Bool { true }` 같은 메서드를 두면 Objective-C 런타임이 이름(셀렉터)으로 찾아 부모 것 대신 부른다. 네 메서드 모두 늘 true를 돌려준다. 키 입력·포커스의 실제 상태(`isKeyWindow` 등)는 바꾸지 않는다. osd-lab `TrickPanel`은 끄면 `class_getInstanceMethod(NSPanel.self, …)`로 찾은 원래 구현의 답을 돌려주는 스위치가 있었지만, 본 구현에는 스위치가 없다 |
| 쓰는 곳 | SystemBridge `LiquidGlassPanel` → AppIntegration `OSDWindow`(앱 OSD 창)이 잇는다 (#73). Tools/osd-lab `PrivateWindowTricks.swift`의 `TrickPanel`은 시험용(`set activeLook on/off`, #63 2차). 이 네 메서드가 `NSPanel`에 아직 있는지와 타입 인코딩이 `B16@0:8`인지를 런타임에 확인하는 코드는 SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5)가 처음이다. `LiquidGlassPanel`은 덮어쓰기만 하고 있는지 확인하지 않는다. |
| 확인한 macOS | 27.2.1 (26B131), 2026-11-26: 네 메서드가 `NSPanel`에 있고 인코딩이 `B16@0:8`임을 `class_getInstanceMethod`로 확인했다. 화면에서의 효과(유리 느낌이 살아나는지)는 사용자 시험 뒤에 채운다. 본 구현(#73)의 macOS 27.2.1 화면 확인은 사용자가 채운다: (    ) |

찾은 방법
- 사용자 본인의 이전 프로젝트 MonitorTool(커밋 5677ab7) `MonitorTool/Panel/SidePanel.swift`가 같은 네 메서드를 덮어써 "Liquid Glass는 창이 활성이 아니면 뿌연 모습으로 바뀐다"는 문제를 풀었다. 이 저장소는 그 방법을 따랐다.
- 그 코드의 주석에 따르면 Chromium·Electron, iTerm2·Alacritty가 같은 방법을 쓴다고 알려져 있다. 이 저장소는 그 프로젝트들의 코드를 보거나 가져오지 않았다.

### AppKit 비공개 메서드 덮어쓰기: `_cornerMask`

| 항목 | 내용 |
|---|---|
| 무엇 | `NSWindow`의 비공개 메서드 `_cornerMask`. `NSImage?`를 돌려준다(인코딩 `@16@0:8`). 창 서버가 이 모양으로 창 뒤 흐림과 그림자를 만든다. 없으면 창 전체 사각형이 흐려져 둥근 유리 바깥 모서리에 네모가 보인다 |
| 쓰는 방법 | 위와 같이 덮어쓴다. 모서리 반지름(OSD는 높이의 절반)을 받아 미리 만든 늘어나는 비트맵(`NSImage`, 알파로 모양을 나타냄, 부드러운(continuous) 모서리, `capInsets` = 반지름을 올림한 값, `resizingMode = .stretch`)을 돌려준다. 반지름을 정하기 전에는 nil을 돌려준다. 반지름이 바뀌면 그림을 다시 만들고 `invalidateShadow()`(공개)로 창 서버에 알린다. 다른 스레드에서 불릴 수 있어 `nonisolated`로 두고 `Mutex`로 지킨다 |
| 쓰는 곳 | SystemBridge `LiquidGlassPanel.setCornerRadius(_:)` → AppIntegration `OSDWindow`이 잇는다 (#73). Tools/osd-lab `TrickPanel`은 시험용(`set cornerMask on/off`, #63 2차). `_cornerMask`도 `NSPanel`에 아직 있는지와 인코딩 `@16@0:8`을 런타임에 확인하는 곳은 SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5)가 처음이다. |
| 확인한 macOS | 27.2.1 (26B131), 2026-11-26: `NSPanel`에 있고 인코딩이 `@16@0:8`임을 확인했다. 화면 효과는 사용자 시험 뒤에 채운다. 본 구현(#73)의 macOS 27.2.1 화면 확인은 사용자가 채운다: (    ) |

찾은 방법: 위와 같은 MonitorTool 5677ab7 `SidePanel.swift`(그 주석이 Chromium·Electron이 테두리 없는 창에 쓰는 비공개 메서드라고 밝힌다. 그 코드는 보지 않았다).

### CoreGraphics 비공개 함수: `CGSSetWindowBackgroundBlurRadius`, `CGSMainConnectionID`

| 항목 | 내용 |
|---|---|
| 선언 | `int CGSMainConnectionID(void)`(창 서버 연결 번호), `int CGSSetWindowBackgroundBlurRadius(int connection, int windowNumber, int radius)`. 반환값 0이 성공이다. 창 뒤 배경을 radius만큼 흐리게 한다(0이면 끔). **가설**: 인자 형식은 MonitorTool 코드에서 가져왔고 이 저장소에서 따로 검증하지 않았다 |
| 불러오는 방법 | `dlsym(RTLD_DEFAULT, 이름)`(RTLD_DEFAULT = `bitPattern: -2`). 이미 불러온 라이브러리(CoreGraphics 포함)에서 찾는다. 링크하지 않는다. 못 찾거나 실패하거나 창 번호가 없으면(`windowNumber <= 0`) 흐림 없이 그대로 두고 호출한 쪽에 false를 돌려준다. 창이 화면에 올라온 뒤에 걸고, 보일 때마다 다시 건다 |
| 쓰는 곳 | SystemBridge `LiquidGlassPanel.setBackgroundBlur(radius:)` → AppIntegration `OSDWindow`이 잇는다 (#73). Tools/osd-lab `PrivateWindowTricks.swift`의 `WindowBlur`는 시험용(`set blur 0–40`, #63 2차); SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5). |
| 확인한 macOS | 27.2.1 (26B131), 2026-11-26: 두 심볼 모두 `dlsym(RTLD_DEFAULT)`로 찾아진다. 호출 결과와 화면 효과는 사용자 시험 뒤에 채운다. 본 구현(#73)의 호출 결과와 화면 효과는 사용자가 채운다: (    ) |

찾은 방법: 사용자 본인의 MonitorTool 5677ab7 `MonitorTool/Support/WindowBlur.swift`. 그 코드의 주석에 따르면 iTerm2·Alacritty가 '창 뒤 흐림'에 같은 함수를 쓴다고 알려져 있다. 이 저장소는 그 프로젝트들의 코드를 보거나 가져오지 않았다.

### IORegistry 속성 쓰기: `IOMFBBrightnessLevel`, `BLNitsCap`

비공개 심볼이 아니라 **공개 IOKit 함수로 문서 없는 키를 쓴다**. 쓰는 곳은 SystemBridge `RegistryFramebuffer`(#34, R5에서 BoostEngines에서 옮김)이고, `direct-lab`(#34)과 `DirectEngine`(R5 #41)이 부른다. `PeriodicSnapshotSource`는 읽기만 한다. SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5)도 두 키를 읽기만 해서 있는지 확인한다.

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
- 앱(SystemBridge `CoreBrightnessStatus`, R5 #41)이 읽는 키는 다섯뿐이다: `Display.DisplayBrightnessCap`, `Display.EDRState.Headroom`, `Display.EDRState.RequestedHeadroom`, `Display.EDRState.AvailableHeadroom`(#104), `AutoBrightness.CBAutoBrightnessEnabled`. 확인한 macOS 27.2.1 (26B131). SystemBridge `PrivateAPIDiagnostics`(이름 확인, NFR-5)가 이 다섯을 읽어 있는지 확인한다. `AvailableHeadroom`의 진단 영향은 `프리셋 전환`이다. 키 경로는 `StatusInfoKey` 한 곳에 있고 읽기와 진단이 같이 쓴다.
- `AvailableHeadroom`과 D2 새 규칙(#104, `d2-p3500` 측정 2026-12-02): P3-500 프리셋에서는 `Headroom`이 1.2로 남는데 NSScreen은 1.0을 주고 `AvailableHeadroom`이 1.0이다(XDR에서는 7.09). 그래서 엔진의 headroom 교차 확인(D2)은 `min(Headroom, AvailableHeadroom)`을 NSScreen 값과 비교한다(허용 오차 1%, 연속 3번 한도 그대로). SystemBridge가 이 값을 계산해 `DisplaySnapshot.cbdEffectiveHeadroom`으로 준다. `AvailableHeadroom`이 없거나 유한한 양수가 아니면 `Headroom` 그대로(옛 규칙)다. 측정: P3-500은 948/950, XDR은 555/559가 맞았고, `Headroom`만 쓰면 P3-500에서 147/950, `AvailableHeadroom`만 쓰면 XDR에서 168/559만 맞았다. 기록: `docs/measurements/d-preset-20261201/`.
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
