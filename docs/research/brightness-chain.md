# macOS 밝기 연결 고리 (0단계 0-4)

확인 환경: macOS 27.2.1 (26B131), MacBookPro18,1 (M1 Pro 16"), 프리셋 Apple XDR Display (P3-1600 nits), 자동 밝기 끔, 2026-11-18–19 (#13) · 0-6 R2 갱신 2026-11-24 (§7, #27)

슬라이더 위치에서 패널까지 macOS 쪽 경로는 다음과 같다.
- CoreBrightness가 SDR nit와 headroom, 상한을 정한다.
- WindowServer(QuartzCore)가 프레임마다 "SDR nit × headroom"을 DCP에 보낸다.
- True Tone 보정 ×1.3은 백라이트 지시에 곱해지지 않는다. EDR 예산과 상한 계산에만 들어간다.
- DCP 펌웨어 안(nit → 전류·PWM)은 보지 않았다.
- 결정(§3): N100은 슬라이더 1.0의 SDR nit(500)이고, 1000nit 상한은 SDR 흰색 nit(슬라이더 nit × 부스트 배율)에 건다. DCP 배율은 넣지 않는다.

- 방법
  - 관찰: `Tools/probe`, `corebrightnessdiag status-info`, `ioreg`, 통합 로그(`log stream`). 모두 읽기만 한다.
  - 공개 자료: 아래 "출처"
  - Apple 프레임워크 분석: ipsw(오픈소스 도구)로 공유 캐시와 kernelcache를 읽어 기호·문자열·디스어셈블리를 보았다. 대상은 CoreBrightness, QuartzCore, IOMobileFramebuffer, DisplayServices, BrightnessControl, M1 Pro용 디스플레이 kext다.
- 원본 출력, 로그, 덤프, 디스어셈블리, 공장 보정값은 저장소에 올리지 않는다. 이 문서에는 이름, 값의 관계, 확인한 방법만 적는다.
- 상태 표기
  - 확인됨: 관찰로 맞음을 보았다.
  - 코드 확인: 함수 본문에서 같은 관계를 읽었다.
  - 가설: 근거는 있지만 확인하지 않았다.
  - 모름: 보지 않았거나 볼 수 없다.

## 1. 단계 지도

| # | 단계 | 값·키 | 계산하는 곳 | 상태 |
|---|---|---|---|---|
| 1 | 슬라이더 위치 | `DisplayServicesBrightness`(0–1) | CoreBrightness | 확인됨 (0-2) |
| 2 | SDR nit | `DisplayNitsKey` = `NitsPhysical`. 로그의 `device`, 코드의 `_nitsSDRScaled` | CoreBrightness, `Slider` 식 | 확인됨, 코드 확인 |
| 3 | True Tone·Night Shift 보정 | `HarmonyComp`(True Tone, 켬 1.3, 끔 1.0), `BLRComp`(Night Shift로 보임) | CoreBrightness `CBAppliedCompensations` | 확인됨, 코드 확인 |
| 4 | EDR 기준 SDR | `EDRState.SDR` = min(SDR nit × 보정, 500) | CoreBrightness `updateBrightnessState` → `CBEDR` | 확인됨, 코드 확인 |
| 5 | headroom | 적용 = min(요청, `AvailableHeadroom`), `AvailableHeadroom` = min(16, 1600 / `EDRState.SDR`) | CoreBrightness `CBEDR` | 확인됨 |
| 6 | 상한 | `BrightnessLimit` = `BLNitsCap` = max(500, min(보정 × SDR nit × 적용 headroom, 1600)). (11-24) 바깥에 min(`DisplayBrightnessCap`, …)이 더 있다(§7.2) | CoreBrightness `getBrightnessLimit` → WindowServer → DCP | 확인됨, 코드 확인 |
| 7 | 백라이트 지시 | `IOMFBBrightnessLevel` = SDR nit × 적용 headroom. (11-24) 값이 바뀔 때만 보낸다(§7.1 ①) | QuartzCore `IOMFBDisplay::swap_brightness()` → `IOMobileFramebufferSwapSetBrightness` | 확인됨, 코드 확인 |
| 8 | SDR 픽셀 배율 | 1 / 적용 headroom (로그 "setting display edr to") | QuartzCore → `IOMobileFramebufferSwapSetDisplayEdr` | 확인됨(로그). 실제 휘도는 0-3 |
| 9 | 색 행렬, 밝기 보정 | True Tone 색 행렬, `brightnessCorrection`(관찰에서 늘 1.0) | QuartzCore `IOMFBDisplay::update_color_matrix` → `IOMobileFramebufferSetMatrix`, `…SetBrightnessCorrection` | 코드 확인. 값의 뜻은 가설 |
| 10 | DCP 백라이트 배율 | `Brightness_Scale`(1.004–1.022, True Tone 켬일 때 조금 큼) | DCP가 보고하고, kext가 속성으로 내보낸다 | 확인됨(값). 뜻은 가설 |
| 11 | 전류·PWM | `backlight-calibration-parameters`, nit↔전류 계수 | DCP 펌웨어 | 모름(분석 안 함) |

### 단계별 메모
- 2: corebrightnessd 로그 `brightness state: … SDR=… device=… applied.comp=…`에서 `SDR` = `device` = `DisplayNitsKey`다(7256/7256줄).
- 3·4: True Tone 보정을 계산하는 메서드 `compensationFor:andMax:`는 min(보정, max(1, 최대 nit ÷ SDR nit))을 돌려준다. 보정은 `harmonyComp`와 `blrComp` 중 큰 값이다(코드 확인).
  - CoreBrightness에서 이 메서드를 부르는 곳은 `getBrightnessLimit`과 `updateBrightnessState` 둘뿐이다.
  - `harmonyComp` 값을 직접 읽는 곳은 진단 출력뿐이다.
- 5: corebrightnessd 로그 `brightness update: SDR | EDR.applied | EDR.nits | … | EDR.available | …`에서 `EDR.applied` = min(`EDR.curr`, `EDR.available`), `EDR.nits` = SDR × `EDR.applied`였다(7256/7256줄).
  - 평소 요청은 1.0이다. 밝기 OSD 뒤에는 1.2가 된다(`SLSBrightnessNotificationRequestEDR`, "EDR transition request - 1.2 headroom over 2 seconds"). HDR 영상을 재생하면 16이다.
- 6: 관찰한 조건 전체(True Tone 켬·끔, 12·16칸, OSD 직후, 배터리, 저전력, HDR)의 안정된 줄 530개에서 맞았다. True Tone을 끈 SDR에서 500이 나오는 것은 하한 500(`getMaxNitsAdjusted`) 때문이다.
- 7: CoreBrightness `-[CBDisplayModuleSKL displayBrightnessUpdate]`가 `CBBrightnessProxySKL`(SkyLight `SLSBrightnessControl`)을 통해 WindowServer로 보내는 값은 다음과 같다(코드 확인).
  - `setSDRBrightness:` ← SDR nit(보정 없음)
  - `setHeadroom:` ← 적용 headroom
  - `setBrightnessLimit:` ← 상한
  - `setPotentialHeadroom:`, `setReferenceHeadroom:`
  - 그다음 `commitBrightness:`
  - 보정을 따로 보내는 메서드는 없다. QuartzCore는 SDR × `edr_headroom()`만 계산해 `SwapSetBrightness`로 보내고, 상한은 `SwapSetBrightnessLimit`으로 보낸다. WindowServer 로그 `swap brightness: X, limit: Y`의 X가 `IOMFBBrightnessLevel`, Y가 `BLNitsCap`이다.
- 8: 로그 값이 1/`EDR.applied`와 맞았다(전환 중에는 1–2% 차이). M1 Pro kext에 `postblend_edrscale_supported`라는 이름이 있다.
- 9: `update_color_matrix`는 True Tone("harmony") 색 행렬을 시간에 따라 보간해 DCP로 보낸다. 그다음 "다른 배율 × harmony scale"을 16.16 값으로 `SetBrightnessCorrection`에 넘긴다.
  - ioreg `brightnessCorrection`은 True Tone 켬·끔 모두 1.0이었다. 이 속성이 늘 갱신되는지는 확인하지 않았다.
- 10: kext의 `update_backlight_factor_prop`이 받은 정수를 속성 `Brightness_Scale`로 내보낸다. 커널 쪽에는 밝기 계산이 없다. T600X용 `boost_brightness_cap`은 빈 함수다.

## 2. 0-4 질문에 대한 답

- ① `IOMFBBrightnessLevel`이 패널로 가는 마지막 지시인가?
  - macOS 쪽 마지막 밝기 지시는 맞다(확인됨, 코드 확인).
  - 그 뒤 DCP가 자기 배율(`Brightness_Scale`)과 `brightnessCorrection`을 곱하고 `BLNitsCap`으로 제한하는 것으로 보인다(가설).
- ② headroom이 1보다 클 때 SDR 픽셀은 1/headroom로 줄어드는가?
  - WindowServer가 그렇게 설정한다(로그 확인).
  - 그래서 SDR 흰색의 실제 휘도가 유지되는지는 0-3에서 잰다.
- ③ `HarmonyComp`는 왜 `EDRState.SDR`에만 곱해지는가?
  - 백라이트 지시에는 곱하지 않는다(코드 확인). EDR 예산(`AvailableHeadroom`)과 상한에만 들어간다.
  - 예상: True Tone 켬일 때 SDR 흰색의 실제 휘도는 흰색점 변화와 DCP 배율만큼만 달라진다(가설).
  - 0-3에서 12/16칸 True Tone 켬·끔 흰 화면을 비교해 확인한다. 이 가설이면 약 −0.1 EV(비슷하거나 약간 어두움), 백라이트에 1.3이 곱해진다면 약 +0.27 EV다.
- ④ `BLNitsCap`·`BrightnessLimit`은 무엇이 정하는가?
  - 위 6번 식이다(확인됨, 코드 확인). 배터리와 저전력 모드는 값을 바꾸지 않았다.
  - 고온 제한(`ThermalMitigationMinCap` 300, Apple의 "limited brightness")은 관찰하지 않았다. (11-24) 열·전력 상한은 `DisplayBrightnessCap`으로 이 식의 바깥에서 걸린다(§7.2, 코드 확인). 실제로 내려가는 것은 관찰하지 않았다.
- ⑤ 칸 사이 키 동작의 ε는 얼마인가?
  - 0.07 ≤ ε < 0.25칸이다(확인됨). 앱은 0.125칸을 쓴다(#14).
  - 정확한 값과, 칸 맞추기를 하는 곳은 모른다. CoreBrightness의 "snapping"은 자동 밝기 기능이라 관계없다.

## 3. N100과 1000nit 상한 (결정)

2026-11-19 사용자가 정했다(#13 완료 기준). ADR은 0-7에서 쓴다.

| 항목 | 결정 | 이유 |
|---|---|---|
| N100 (앱의 100%) | 슬라이더 1.0의 SDR nit. `DisplayNitsKey` 최대값 500(`MaxNits`) | macOS가 SDR 흰색에 쓰는 값이다(2번 단계). True Tone을 켜도 바뀌지 않는다. "100% = macOS 최대 밝기"와 뜻이 같다. |
| 1000nit 상한(P6)을 거는 단계 | SDR 흰색 nit. 슬라이더 nit × 부스트 배율 ≤ 1000 | P6의 "SDR 밝기"와 같은 뜻이고, 앱이 계산하는 단위와 같다. 백라이트 지시(7번 단계)는 headroom이 1보다 크면 SDR 흰색보다 커지고, HDR 콘텐츠가 함께 보이면 macOS가 1600까지 올린다. 그래서 상한 기준으로 쓰지 않는다. |
| DCP `Brightness_Scale` | 상한 계산에 넣지 않는다 | DCP 펌웨어가 스스로 곱하는 배율(관찰 1.004–1.022)이라 앱이 정하는 값이 아니다. 상한은 논리 nit로 확인한다. |

결정에 따른 메모
- True Tone 보정은 상한 계산에 들어가지 않는다.
  - True Tone을 켜면 `EDRState.SDR`은 약 14.35/16칸(`DisplayNitsKey` 384.6)에서 500에 닿는다. 하지만 이 값은 EDR 예산일 뿐 백라이트 지시가 아니다(코드 확인).
  - 물리 확인은 0-3 카메라 시험에서 한다.
- 엔진별 적용
  - B(EDR 오버레이): SDR 흰색 = 슬라이더 nit × 배율 k다. 그래서 k ≤ 1000 ÷ 슬라이더 nit로 확인한다. 슬라이더 nit를 어디서 얻을지(N100 상수, `DisplayNitsKey` 읽기, 측정)는 0-5에서 정한다.
  - D(직접 제어): 어떤 값을 바꾸는지는 0-6에서 정해진다. 그 값을 SDR 흰색 nit로 바꿔 같은 상한을 확인한다.
  - P6 규칙대로 BrightnessCore와 각 엔진이 각자 자기 상수로 확인한다.
- 아직 정하지 않은 것: 측정한 nit는 DCP 배율만큼(관찰 최대 약 2.2%) 논리 nit보다 높게 나올 수 있다. 검증 계획에서 이 차이를 어떻게 셀지는 측정 판정 기준을 정할 때 사용자가 정한다.

## 4. 앱이 값을 읽는 방법 (후보, 아직 앱에서 시험하지 않음)

| 방법 | 읽는 값 | 종류 | 메모 |
|---|---|---|---|
| IOKit IORegistry `AppleCLCD2` | `IOMFBBrightnessLevel`, `BLNitsCap`, `Brightness_Scale`, `brightnessCorrection` | 공개 API, 문서 없는 키 | probe `ioreg.`로 읽고 있다. 16.16 고정소수점 |
| DisplayServices `DisplayServicesGetBrightness` | 슬라이더 위치 | 비공개 | probe `ds.`로 쓰고 있다 |
| CoreBrightness `BrightnessSystemClient`·`DisplayServicesClient`의 `copyPropertyForKey:` | 로그에 나온 키: `DisplayNitsKey`, `DisplayBrightnessCap`, `EDRState`, `NitsPhysical`, `DisplayServicesLinearBrightness` 등 | 비공개 | 클래스와 메서드 이름만 확인했다 |
| SkyLight `SLSDisplayGetCurrentHeadroom`, `…GetPotentialHeadroom`, `…GetReferenceHeadroom`, `SLSDisplayIsThermallyLimited` | headroom, 열 제한 여부 | 비공개 | export 이름만 확인했다. (11-24) `SLSDisplayIsThermallyLimited`는 WindowServer에 묻는 함수(§7.2) |
| corebrightnessdiag `Display.DisplayBrightnessCap` (11-24 추가) | 열·전력 상한 nit | 공개(도구 출력), 문서 없는 키 | probe R3(#30)에서 읽기 시작 |
| NSScreen EDR 값 세 개 | headroom | 공개 | probe에서는 모든 구간(HDR 포함) 1.2로 읽혀서 쓸 수 없었다(원인 모름) |
| 통합 로그 | SDR nit, headroom, 상한, 보정, 스왑 값 | 공개(`log`) | 숫자가 공개로 찍힌다. 앱이 계속 읽기에는 무겁다 |

## 5. 남은 질문
- 실제 백라이트가 `IOMFBBrightnessLevel` × `Brightness_Scale` × `brightnessCorrection`인가? (0-3 카메라)
- `brightnessCorrection`이 1.0이 아닐 때가 있는가? 곱해지는 다른 배율(최대 밝기 배율로 보임)의 뜻은?
- 실제 SDR 흰색 휘도가 headroom과 무관하게 유지되는가? (0-3)
- 정확한 ε와 칸 맞추기 위치(밝기 키를 처리하는 프로세스)
- NSScreen EDR 값이 1.2로 읽힌 이유
- 0-4 관찰의 저전력 구간에서 밝기가 0.75 → 0.5 → 0.64로 바뀐 원인(주체가 로그에서 `<private>`)
- DCP 펌웨어 안의 변환과 열 제한. (11-24) macOS 쪽 열·전력 상한은 §7.2. DCP 쪽 보호는 여전히 모름

## 6. 출처
관찰과 분석
- `docs/research/macos-brightness-observations.md` (0-2, 0-4 관찰)
- 엔진 공개 자료(원문 재대조 2026-11-19): `docs/research/d-engine-public.md`(D, 0-6 준비), `docs/research/b-engine-public.md`(B, 0-5 준비)
- Apple 프레임워크(macOS 27.2.1 공유 캐시): CoreBrightness 2300.41.8, QuartzCore 1223.10.17.2, IOMobileFramebuffer 700.50.117, SkyLight 957.8.8, DisplayServices 433, BrightnessControl 2300.41.8
- 커널 확장(kernelcache): `com.apple.driver.AppleMobileDispT600X-DCP` 140.0, `com.apple.iokit.IOMobileGraphicsFamily-DCP` 343.0.0, `com.apple.driver.AppleDCP` 1
- 도구: ipsw 3.1.749 (https://github.com/blacktop/ipsw, MIT)

공개 자료 (원문 확인, 2026-11-18–19)
- Apple, WWDC21 "Explore HDR rendering with EDR": https://developer.apple.com/videos/play/wwdc2021/10161/
  - headroom의 정의, EDR 1.0 = 밝기 슬라이더가 정하는 기준 흰색, NSScreen EDR 값 세 개
- Apple 지원, Use True Tone on Mac(2026-03-10): https://support.apple.com/HT208909
  - True Tone은 주변광에 맞춰 디스플레이의 색과 intensity를 조정한다.
- Apple 지원, MacBook Pro (16-inch, 2021) 기술 사양: https://support.apple.com/111901
  - XDR 1000nit 지속(전체 화면), 1600nit 피크(HDR 콘텐츠만), SDR 500nit
- Asahi Linux, Progress Report: August 2021: https://asahilinux.org/2021/08/progress-report-august-2021/
  - 디스플레이 드라이버 대부분이 DCP 펌웨어에 있고, macOS 쪽과 RPC로 이어진다.
- Asahi Linux, Progress Report: Linux 7.2(2026-08): https://asahilinux.org/2026/08/progress-report-7-2/
  - IOMFB는 DCP 펌웨어 안(IOMMU 뒤)에 있고, macOS는 정해진 IPC로만 닿는다.
- Alin Panaitiu, "Trying to get past the 500 nits limit of the MacBook Pro (and failing)"(2022-02-04, 14" M1 Max): https://alinpanaitiu.com/blog/over-500nits-failed/
  - WindowServer `commitBrightness` 로그와 CoreBrightness 이름. macOS 27의 로그 모양은 이 글과 다르다.
- Apple Developer Forums 682834(비공식 답, 2021): https://developer.apple.com/forums/thread/682834
  - 백라이트를 두고 LCD를 어둡게 해 headroom을 만든다는 설명

## 7. D 경로 (0-6 R2, #27)

확인: 2026-11-24. 대상은 0-4와 같은 macOS 27.2.1(26B131) 공유 캐시·kernelcache 사본이다. ipsw 3.1.749로 기호, 문자열, 디스어셈블리를 보았다(이해용). 분석 대상은 사용자가 정한 일곱 곳(①–⑦)이다. 원본 출력은 저장소 밖에 두고, 이 절에는 이름, 값의 관계, 확인한 방법만 적는다. 상태 표기는 머리말과 같다.

### 7.1 대상별 답
| # | 대상 | 답 | 상태 |
|---|---|---|---|
| ① | QuartzCore 밝기 경로 | `IOMFBDisplay::swap_brightness()`는 계산한 밝기(SDR nit × 적용 headroom)가 직전에 보낸 값과 같으면 `SwapSetBrightness`를 부르지 않는다. 상한(`SwapSetBrightnessLimit`)도 같다. `update_color_matrix`는 색 행렬을 보낸 뒤 `SetBrightnessCorrection`(배율 × True Tone 배율, 16.16)을 부른다. 같은 값이면 건너뛰는지는 보지 않았다. | 코드 확인 |
| ② | IOMobileFramebuffer | 밝기 보정 설정은 프레임버퍼 사용자 클라이언트의 밝기 보정 메서드로 간다(아래 ⑤). 사용자 공간 함수와 메서드의 대응은 이름으로만 맞췄다. | 코드 확인(kext 쪽), 가설(대응) |
| ③ | CoreBrightness `CBBrightnessBoost` | Swift 클래스다(`CoreBrightness_Internal`). `boostStart`·`boostFull`·`boostFullEnd`·`boostEnd`, `boostScaler`가 있고 주변광 기반 부스트로 보인다. 공개 자료(§7.5의 Greg Benz 글, Apple M4 사양)의 M4 이후 MBP 실외 SDR 1000nit(주변광 밝음 + 자동 밝기 + 슬라이더 최대일 때만)와 맞는다. 깊이 보지 않았다. | 가설 |
| ④ | BrightnessControl | `BCBrtControlSetNits`·`GetNits`·`GetMaxNits`·`SetProperty`는 내부 객체로 넘기는 얇은 C 함수다. 그 뒤는 보지 않았다. | 모름 |
| ⑤ | DCP kext 사용자 클라이언트 | `IOMobileFramebufferAP::newUserClient`에 권한 검사가 없다. 밝기 보정 설정(`s_set_brightness_correction`)과 `s_splc_set_brightness`는 둘째 입력이 3일 때만 엔타이틀먼트 `com.apple.private.dfr.brightness-access`를 본다(이름으로 보아 Touch Bar용). 그 밖에는 바로 프레임버퍼의 설정 함수로 넘긴다. | 코드 확인 |
| ⑥ | DCP kext 속성 쓰기 | 내장 프레임버퍼 `AppleCLCD2`의 속성 설정은 `UnifiedPipeline2::setProperties`가 맡는다. 순서: 런타임 속성 이름표(약 330개)의 이름마다 받은 사전을 찾음 → 값이 있으면 속성 형식에 맞춰 바꿈 → DCP에 applyProperty 요청을 보냄. DCP가 지원하지 않는다고 하면 다음 이름으로 가고, 받으면 끝난다. 이름표에 `IOMFBBrightnessLevel`, `BLNitsCap`, `brightnessCorrection`이 있다. 이 kext 경로에는 권한 검사가 없다. IOKit 일반 층(MAC·샌드박스 정책)과 DCP 펌웨어가 받는지는 보지 않았다. | 코드 확인(kext), 모름(DCP) |
| ⑦ | 열 제한 경로 | 아래 7.2 | 코드 확인 |

- ⑥의 이름표를 읽으려고 같은 드라이버 묶음의 기본 kext `com.apple.iokit.IOMobileGraphicsFamily`(343.0.0)를 kernelcache에서 하나 더 꺼냈다. 새 경로가 아니라 같은 경로의 이름표다.
- 이름표의 이름 중 2026-11-24 ioreg에 있는 것은 141개다. `RTPLCBLNitsCap`, `overrideBacklight` 같은 이름은 표에는 있지만 ioreg에는 없었다.

### 7.2 열·전력 상한 (⑦, 결정 §3의 P2 쪽 보충)
- 단계 6의 식은 바깥에 하나가 더 있다: `BrightnessLimit` = `BLNitsCap` = min(`DisplayBrightnessCap`, max(500, min(보정 × SDR nit × 적용 headroom, 1600))). 0-4 관찰에서는 `DisplayBrightnessCap`이 1600이라 드러나지 않았다(코드 확인).
- `DisplayBrightnessCap`(CoreBrightness 안의 nit 상한)은 `-[CBDisplayModuleSKL handleCPMSBudgetChange:]`가 정한다(코드 확인).
  - CPMS 예산의 전력(UPO, 100ms)과 열(CLTM) 상한을 받는다.
  - 열 제한이 켜진 기종이면 하한을 `ThermalMitigationMinCap`(0-4 때 300)으로 둔다.
  - 램프로 바꾼다.
- 같은 상한이 SDR nit 계산(`getSDRNitsCapped`)에도 들어간다. 열 제한 중에는 슬라이더 nit 자체도 낮아진다(코드 확인).
- 앱이 읽을 수 있는 곳
  - corebrightnessdiag `Display.DisplayBrightnessCap`(probe R3 #30)
  - CoreBrightness 속성 키 `DisplayBrightnessCap`, `ThermalMitigationLimitingBrightness`(상한이 밝기를 누르고 있는지)
  - SkyLight `SLSDisplayIsThermallyLimited`: WindowServer에 열 제한 여부를 묻는 클라이언트 함수(참·거짓). 서버 쪽은 보지 않았다.
- P2에 주는 뜻: D가 `BLNitsCap`을 `DisplayBrightnessCap` 위로 쓰면 macOS 열·전력 보호를 우회한다. 시스템이 상한을 낮춘 뒤 D가 다시 올려 써도 같다. 대응 방법은 R5 전 설계 결정(d-engine-public 4.3 리셋 정책)에서 정한다.

### 7.3 D 경로 후보
| 순위 | 후보 | 바꾸는 값 | SDR 흰색 nit와의 관계(P6) | 열·전력 상한(P2) | 프로세스가 죽은 뒤 | macOS가 덮어쓰는 때 |
|---|---|---|---|---|---|---|
| 1 | 프레임버퍼 속성 `IOMFBBrightnessLevel`(필요하면 `BLNitsCap`) 쓰기 | 단계 7 백라이트 지시, 단계 6 상한 | SDR 화소가 1 ÷ 적용 headroom(단계 8)이므로 SDR 흰색 ≈ 레벨 ÷ 적용 headroom(DCP 배율 제외, 가설) | `BLNitsCap`을 `DisplayBrightnessCap` 위로 쓰면 안 된다 | 남는다(가설) | WindowServer의 밝기·상한 계산값이 바뀔 때(밝기 키, headroom 램프, HDR 전환, 상한 변화) |
| 2 | 밝기 보정 배율 `brightnessCorrection`(사용자 클라이언트) | DCP 백라이트 배율(가설) | ≈ 지시 × 배율(가설) | `BLNitsCap` 아래로 제한되는지 모름 | 남는다(가설) | QuartzCore가 색 행렬을 갱신할 때(True Tone 때 자주일 수 있음) |
| 내림 | CoreBrightness 부스트 | SDR nit | macOS가 관리 | macOS가 관리 | — | — |
| 내림 | BrightnessControl `SetNits` | 슬라이더 nit로 보임(가설) | — | — | — | — |

- 1순위는 공개 IOKit 함수로 문서 없는 키를 쓰는 방식이다. 0-6 R1의 공개 설명(`d-engine-public.md` D7-4)과 같다.
- 비공개 심볼은 필요 없을 수 있다(가설). 0-7 ADR의 `dlopen`/`dlsym` 결정과 P3 경계(속성 쓰기를 어느 패키지에 둘지)에 영향이 있다.

### 7.4 R4(쓰기 실험)에 넘길 사실
- 쓴 값은 macOS가 다시 보낼 때까지 남는다(가설, ①의 "같으면 보내지 않음"에서). 프로세스가 죽어도 남을 수 있으므로 안전 수칙(시작 때 원래 값 기록, `restore`, 확인 타이머, 11-24 결정)이 필요하다.
- 밝기 키를 한 번 누르면 macOS가 새 값을 보내 D의 값이 덮일 가능성이 크다(가설). 첫 쓰기 실험에서 복구 경로로 확인한다.
- `BLNitsCap`은 `DisplayBrightnessCap`을 넘지 않게 쓴다. `DisplayBrightnessCap`이 목표보다 낮거나 `ThermalMitigationLimitingBrightness`가 참이면 D는 물러난다(P2. 방법은 4.3에서 정함).
- 패널 온도 보정 이름(`DisableTempComp`, `IOMFBTemperatureCompensationEnable` 등)도 같은 이름표에 있어 같은 경로로 쓸 수 있어 보인다. 절대 쓰지 않는다(P2).
- DCP가 속성 쓰기를 받는지, 받은 값이 실제 빛으로 가는지는 정적 분석으로 알 수 없다. R4에서 다시 읽기와 카메라로 본다. Linux 사례(`d-engine-public.md` D7-11)처럼 읽기 값과 실제 빛이 다를 수 있다.

### 7.5 출처
- Apple 프레임워크(macOS 27.2.1 공유 캐시): CoreBrightness 2300.41.8, QuartzCore 1223.10.17.2, IOMobileFramebuffer 700.50.117, SkyLight 957.8.8, BrightnessControl 2300.41.8
- 커널 확장(kernelcache): `com.apple.driver.AppleMobileDispT600X-DCP` 140.0, `com.apple.iokit.IOMobileGraphicsFamily-DCP` 343.0.0, `com.apple.iokit.IOMobileGraphicsFamily` 343.0.0
- 도구: ipsw 3.1.749 (https://github.com/blacktop/ipsw, MIT). VM에서 kext·CoreBrightness, Mac에서 SkyLight 함수 하나
- ioreg(2026-11-24, `disp0` 아래 `AppleCLCD2`): 저장소 밖
- 공개 자료
  - `docs/research/d-engine-public.md` §7(R1)
  - Greg Benz, "A photographer's review of the new M4 MacBook Pro"(2024-11-17): https://gregbenzphotography.com/photography-reviews/a-photographers-review-of-the-new-m4-macbook-pro
  - Apple, MacBook Pro (14-inch, M4, 2024) 기술 사양: https://support.apple.com/121552
