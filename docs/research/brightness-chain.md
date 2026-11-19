# macOS 밝기 연결 고리 (0단계 0-4)

확인 환경: macOS 27.2.1 (26B131), MacBookPro18,1 (M1 Pro 16"), 프리셋 Apple XDR Display (P3-1600 nits), 자동 밝기 끔, 2026-11-18–19 (#13)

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
| 6 | 상한 | `BrightnessLimit` = `BLNitsCap` = max(500, min(보정 × SDR nit × 적용 headroom, 1600)) | CoreBrightness `getBrightnessLimit` → WindowServer → DCP | 확인됨, 코드 확인 |
| 7 | 백라이트 지시 | `IOMFBBrightnessLevel` = SDR nit × 적용 headroom | QuartzCore `IOMFBDisplay::swap_brightness()` → `IOMobileFramebufferSwapSetBrightness` | 확인됨, 코드 확인 |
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
  - 고온 제한(`ThermalMitigationMinCap` 300, Apple의 "limited brightness")은 관찰하지 않았다.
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
| SkyLight `SLSDisplayGetCurrentHeadroom`, `…GetPotentialHeadroom`, `…GetReferenceHeadroom`, `SLSDisplayIsThermallyLimited` | headroom, 열 제한 여부 | 비공개 | export 이름만 확인했다 |
| NSScreen EDR 값 세 개 | headroom | 공개 | probe에서는 모든 구간(HDR 포함) 1.2로 읽혀서 쓸 수 없었다(원인 모름) |
| 통합 로그 | SDR nit, headroom, 상한, 보정, 스왑 값 | 공개(`log`) | 숫자가 공개로 찍힌다. 앱이 계속 읽기에는 무겁다 |

## 5. 남은 질문
- 실제 백라이트가 `IOMFBBrightnessLevel` × `Brightness_Scale` × `brightnessCorrection`인가? (0-3 카메라)
- `brightnessCorrection`이 1.0이 아닐 때가 있는가? 곱해지는 다른 배율(최대 밝기 배율로 보임)의 뜻은?
- 실제 SDR 흰색 휘도가 headroom과 무관하게 유지되는가? (0-3)
- 정확한 ε와 칸 맞추기 위치(밝기 키를 처리하는 프로세스)
- NSScreen EDR 값이 1.2로 읽힌 이유
- 0-4 관찰의 저전력 구간에서 밝기가 0.75 → 0.5 → 0.64로 바뀐 원인(주체가 로그에서 `<private>`)
- DCP 펌웨어 안의 변환과 열 제한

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
