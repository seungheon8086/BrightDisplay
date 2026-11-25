# B 엔진(EDR 오버레이) 시제품 (0단계 0-5)

구현: `Packages/BoostEngines` (#22). 근거: `docs/research/b-engine-public.md`(공개 API, 설계 선택지 4.1–4.8, 시험 후보 T1–T9), `docs/research/brightness-chain.md` §3(N100과 상한).

- 시제품은 공개 API만 쓴다(AppKit, QuartzCore, Metal, CoreImage, CoreGraphics, Carbon 단축키). 비공개 API와 `dlopen`은 쓰지 않는다.
- 감마 테이블·ColorSync를 바꾸는 호출은 없다(P4). B는 영구 설정을 바꾸지 않으므로 재시동하면 원래대로 돌아온다.
- §1은 구현 Issue가, §2 이후는 결과 Issue가 채운다.

## 1. 실행 방법과 안전 수칙

### 1.1 안전 수칙
- `overlay-lab`은 화면을 바꾼다. 사용자가 화면을 보며 직접 실행한다. Claude Code는 빌드와 테스트만 한다.
- 안전 장치는 세 겹이다. 모두 오버레이를 끄고(reset) 종료한다.
  1. 자동 종료: 마지막 명령(빈 줄 포함) 뒤 120초. 고정값이고 바꿀 수 없다. 찍는 동안에는 Enter를 눌러 연장한다.
  2. 긴급 키 ⌃⌥⌘B: Carbon `RegisterEventHotKey`로 받는다. 손쉬운 사용 권한이 필요 없다.
  3. 터미널 Ctrl+C(SIGINT)와 SIGTERM
  - 표준 입력이 닫혀도(EOF, Ctrl+D) reset 후 종료한다.
- 화면이 안 보일 때는 이 순서로 한다.
  1. ⌃⌥⌘B를 누른다.
  2. 터미널을 보지 않고 `off`를 치고 Enter를 누른다. 오버레이는 클릭 통과라 키보드 입력은 터미널로 그대로 간다.
  3. Ctrl+C를 누른다.
  4. 120초 기다린다(자동 종료).
  5. 로그아웃한다(⌥⇧⌘Q).
  6. 전원 버튼을 길게 눌러 끈다.
- 흰 화면 현상: 곱하기(`--compositing multiply`) 오버레이는 다른 앱 창과 섞이지 않아 켜는 순간(`k 1.25` 등)부터 **늘** 배율 색의 불투명한 면으로 덮인다(§2). `--area full`이면 화면 전체가 흰 단색이 되어 컴퓨터를 쓸 수 없고(`lab-check-7`에서 120초), 앱은 흰 화면을 알아채지 못한다. 시험 옵션(§1.2)으로는 고쳐지지 않았다.
- 흰 화면이어도 ⌃⌥⌘B와, 화면을 보지 않고 치는 `off`는 먹는다. 오버레이가 클릭 통과라 키보드 입력이 터미널로 가기 때문이다(§2.4에서 확인).
- 규칙: 처음 시험하는 조합은 `--area left`로 하고, 터미널을 화면 오른쪽 절반에 둔다. 그러면 흰 화면이 떠도 터미널이 보인다.
- 시작할 때 ⌃⌥⌘B 등록에 실패하면 오버레이를 띄우기 전에 종료한다. 실행 중 `events.csv`를 쓰지 못하면 reset 후 종료한다.
- 오버레이는 클릭 통과라 터미널에 계속 입력할 수 있다.
- 밝은 흰 화면을 오래 띄우는 시험은 기록만 한다. 앱은 열 제한("limited brightness")에 개입하지 않는다(P1·P2).

### 1.2 실행

```sh
cd Packages/BoostEngines
swift run overlay-lab                       # 기본 변형: metal, match, multiply, full, root, immediate, 0
swift run overlay-lab --path layer --headroom unset --compositing over --area left
swift run overlay-lab --area left --filter-on sublayer   # 흰 화면 원인 시험: 옵션을 하나씩 바꿔 비교
swift run overlay-lab --area left --redraw continuous    # 다시 그리기 재시험(#26): 켜진 동안 화면 갱신마다 다시 그린다
swift run overlay-lab patterns ~/bright-data/patterns   # 시험 패턴 PNG(화면을 바꾸지 않음)
```

시작 인자. 모르는 인자, 틀린 값, 같은 인자를 두 번 준 경우는 거부한다(종료 코드 64).

| 인자 | 값 | 기본값 | 뜻 |
|---|---|---|---|
| `--path` | `metal` \| `layer` | `metal` | EDR 요청 방법. (가) `CAMetalLayer` EDR + `rgba16Float` + extended linear Display P3 / (나) `CALayer.preferredDynamicRange = .high` + headroom 태그 `CGColor` 배경 |
| `--headroom` | `unset` \| `match` | `match` | `contentsHeadroom`을 설정하지 않음(0) / 배율 k로 설정 |
| `--compositing` | `multiply` \| `over` | `multiply` | 곱하기(`compositingFilter` = `CIMultiplyBlendMode`) / 비교용 반투명 덧칠(색 k, 불투명도 0.5) |
| `--area` | `full` \| `left` | `full` | 내장 화면 전체 / 왼쪽 절반 |
| `--filter-on` | `root` \| `sublayer` | `root` | 흰 화면 원인 후보 1 시험. `root`: layer-hosting 뷰의 레이어(그리는 레이어)에 곱하기 필터를 건다. `sublayer`: 뷰의 레이어는 투명한 일반 `CALayer`(필터 없음)로 두고, 그리는 레이어(`CAMetalLayer` 또는 `CALayer`)를 하위 레이어로 넣어 거기에 건다. `--compositing over`에서는 필터가 없으므로 레이어 구성만 바뀐다 |
| `--reveal` | `immediate` \| `deferred` | `immediate` | 흰 화면 원인 후보 2 시험. `immediate`: 바로 띄운다. `deferred`: 창을 새로 만들 때 `alphaValue` 0으로 띄우고, 첫 화면이 화면에 나간 뒤 1로 바꾼다(Metal은 drawable의 presented 처리기, Core Animation은 `CATransaction` 완료 블록). 첫 화면 신호가 끝내 오지 않으면 창은 투명한 채 남는다(시간 제한 없음. 120초 자동 종료, ⌃⌥⌘B, `off`가 정리한다). 이미 떠 있는 창의 값만 바꿀 때는 해당 없다 |
| `--inset` | `0` \| `1` | `0` | 흰 화면 원인 후보 3 시험. `1`이면 창을 덮는 범위(전체·왼쪽 절반)보다 가장자리마다 1pt씩 작게 만든다 |
| `--redraw` | `once` \| `continuous` \| `burst` | `once` | 켜진 동안 같은 내용을 다시 그리는 방법(#26). 화면 갱신 신호는 내장 화면의 `CADisplayLink`다. `once`: 값을 바꿀 때만 그린다(0-5 동작 그대로). `continuous`: 화면 갱신마다 다시 그린다. `burst`: 값을 바꾼 뒤 0.5초는 화면 갱신마다, 그 뒤에는 4Hz로 다시 그린다. 0.5초와 4Hz는 고정이다. 다시 그릴 때는 마지막 내용을 그대로 그린다(metal: 새 drawable에 그리고 present, layer: 새 `CATransaction`에서 배경색을 다시 넣음) |
| `--out` | 폴더 | `~/bright-data/overlay-lab/<YYYYMMDD-HHMMSS>/` | `events.csv`를 쓸 폴더. 이미 `events.csv`가 있으면 덮어쓰지 않고 종료한다 |

- 시작하면 터미널에 pid, 기록 파일 경로, 변형, 명령 목록을 보여 준다.
- 변형은 실행 중에 바꿀 수 없다. 다른 변형은 다시 실행한다.
- 흰 화면 원인 후보(모두 추론)와 옵션: ① 루트 레이어에 건 `compositingFilter`가 가끔 빠진다(`--filter-on`). ② 필터가 걸린 합성 결과가 준비되기 전에 창이 첫 화면으로 뜬다(`--reveal`). ③ 화면 전체를 덮는 창을 macOS가 합성을 건너뛰는 직접 출력으로 보내 필터가 무시된다(`--inset`). 세 옵션의 기본값은 옵션을 넣기 전의 동작 그대로다. 하나씩 켜서 비교한다. 결과: 세 옵션 모두 흰 화면을 고치지 못했다(§2.2).

실행 중 명령. 명령 이름은 대소문자를 가리지 않는다.

| 명령 | 하는 일 | 사건 |
|---|---|---|
| `k <배율>` | `apply(targetNits: 500 × 배율)`, 내용은 배율 k | `apply` |
| `edr <h>` | `apply(targetNits: 500 × h)`, 내용은 화소 1.0 + headroom h만 요청 | `edr` |
| `nits <값>` | `apply(targetNits: 값)`를 그대로 부른다. 거부·reset 경로를 손으로 확인할 때 쓴다 | `apply` |
| `off` | `reset()` | `reset` |
| `status` | 현재 상태와 NSScreen EDR 값을 보여 주고 기록한다 | `status` |
| `note <글>` | 줄에서 `note` 뒤 글을 그대로 `detail`에 기록한다(글 안의 공백·대소문자는 그대로, 앞뒤 공백만 뗀다). 자동 종료 타이머를 연장하고 오버레이 상태는 바꾸지 않는다. 눈으로 본 것을 시각과 함께 남길 때 쓴다. 예: `note white`, `note ok`, `note white-brief` | `note` |
| `quit` | reset 후 종료 | `quit` |
| 빈 줄 | 자동 종료 타이머 연장 | `extend` |

- 받는 범위는 500–1000nit(배율·h 1.0–2.0)이다. 엔진이 검사한다. 1.0(500nit)은 끔이다.
- 범위 밖(`k 3`, `nits nan` 등)이면 엔진이 거부하고 오버레이를 끈다. `error` 사건으로 기록하고 실행은 계속한다.
- 해석할 수 없는 줄(`foo`, `k abc`, 인자 빠짐·남음, 글 없는 `note`)은 무시한다. `error` 사건으로 기록하고, 오버레이 상태와 자동 종료 타이머는 그대로다.

종료 코드

| 코드 | 경우 |
|---|---|
| 0 | `quit`, 표준 입력 EOF, `patterns` 완료 |
| 1 | 실행 실패: 기록 파일을 만들 수 없음·이미 있음, ⌃⌥⌘B 등록 실패, 내장 디스플레이 없음(probe), 기록 쓰기 실패 |
| 2 | 자동 종료(120초) |
| 3 | 긴급 키 ⌃⌥⌘B |
| 64 | 시작 인자 오류 |
| 130, 143 | SIGINT, SIGTERM(128 + 신호 번호) |

### 1.3 기록 `events.csv`
- 한 사건에 한 줄을 쓰고 바로 저장한다. 줄 끝은 LF다. 첫 줄은 헤더다.
- 사용자 Python이 `probe watch`의 `watch.csv`, BrightMeter `captures.csv`와 `time`으로 잇는다.

| 열 | 내용 |
|---|---|
| `time` | ISO 8601, 밀리초, 지역 시간대(`probe watch`와 같음). 예: `2026-11-24T14:30:05.123+09:00` |
| `event` | `start`, `apply`, `edr`, `reset`, `error`, `timeout`, `hotkey`, `signal`, `extend`, `quit`, `status`, `screen_params`, `sample`, `note` |
| `target_nits`, `factor` | `apply`·`edr`·`error`(apply 거부)는 명령이 요청한 값. `sample`·`status`·`screen_params`는 켜져 있을 때 현재 값. 그 밖에는 빈 칸. `factor` = `target_nits` ÷ 500 |
| `edr_path`, `headroom_mode`, `compositing`, `area`, `filter_on`, `reveal`, `inset`, `redraw` | 실행 변형. 늘 채운다. 값은 시작 인자 값 그대로다(`inset`은 `0` 또는 `1`, `redraw`는 `once`·`continuous`·`burst`) |
| `content` | `factor` 또는 `headroom-only`. `target_nits`와 같은 규칙으로 채운다 |
| `screen_edr_current`, `screen_edr_potential`, `screen_edr_reference` | 그 줄을 쓰는 순간의 내장 화면 NSScreen 값(`maximum…`, `maximumPotential…`, `maximumReference…ExtendedDynamicRangeColorComponentValue`). 내장 화면이 없으면 빈 칸 |
| `detail` | 자유 글. `note` 사건에서는 사용자가 친 글이다. 켜져 있는 줄에서 k > `screen_edr_current`이면 `k > NSScreen EDR current`(4.4, 0-5에서는 기록만 함). 종료 줄에는 이유와 종료 코드. `sample` 줄은 맨 앞에 지난 1초 동안 그린 횟수와 건너뛴 횟수를 `draws=N skipped=M`으로 쓰고(처음 그리기 포함, drawable을 얻지 못한 프레임이 건너뛴 것), 뒤에 위 내용이 있으면 `; `로 잇는다. 예: `draws=120 skipped=0; k > NSScreen EDR current`. `start` 줄 `detail`에는 `redraw=<값>`도 있다 |

- 숫자는 Swift 기본 표기다(예: `625.0`, `1.25`). NaN·∞는 `nan`, `inf`, `-inf`로 쓰며 Python `float()`가 읽는다.
- `sample`은 오버레이가 켜진 동안 1초마다, `screen_params`는 `NSApplicationDidChangeScreenParametersNotification`이 올 때마다 쓴다.
- 종료할 때는 먼저 reset하고, 이유 사건(`timeout`, `hotkey`, `signal`, `quit`, `error`) 한 줄을 쓴 뒤 끝낸다.
- 엔진은 같은 NSScreen 값과 4.4 경우를 통합 로그에도 남긴다: `log stream --predicate 'subsystem == "AlwaysBrightDisplay"' --level info`
- 0-5 시험 기록은 `docs/measurements/b-overlay-20261124/`에 있다(§2).

### 1.4 시험 패턴
`swift run overlay-lab patterns <폴더>`는 내장 화면의 현재 화면 모드 화소 크기(예: 3456 × 2234)로 PNG를 만든다. 화면을 바꾸지 않는다. 같은 이름의 파일은 덮어쓴다. 미리보기 앱으로 전체 화면에 띄운다.

| 파일 | 태그 | 내용 |
|---|---|---|
| `white.png`, `black.png` | sRGB | 255 / 0 |
| `red.png`, `green.png`, `blue.png` | sRGB | sRGB 원색 |
| `gray-linear-50.png` | sRGB | 선형 50% 회색(188) |
| `chart.png` | Display P3 | 위 절반: 회색 단계 7칸. 아래 절반: sRGB R·G·B, P3 R·G·B 6칸. 패치가 화면을 빈틈없이 나눈다 |

- 회색 단계의 %는 선형 휘도다: 0·5·10·20·50·80·100% → 8비트 값 0, 63, 89, 124, 188, 231, 255(sRGB 인코딩 뒤 반올림).
- sRGB와 Display P3는 전달 곡선과 흰점이 같아서 회색의 8비트 값은 두 태그에서 같다.
- `chart.png`의 sRGB 원색은 Core Graphics가 Display P3 값으로 바꿔 넣는다(sRGB 빨강 ≈ 234, 51, 35).
- 배율 화면 모드("더 많은 공간" 등)에서는 화면 모드 화소 크기가 패널 화소 수와 다르다. 패치가 단색이라 측정에는 영향이 없다.
- 전체 화면 미리보기에서 노치 둘레는 검은 띠로 가려질 수 있다.

### 1.5 머지 전 화면 확인 (구현 Issue 완료 기준 5)
1. `k 1.25` → 밝아짐, `off` → 원래대로
2. 120초 자동 종료, ⌃⌥⌘B, Ctrl+C가 각각 오버레이를 끄고 종료한다(종료 코드 2, 3, 130).
3. `--area left`로 실행해 `k 1.25`에서 다른 터미널로 `kill -9 <pid>`를 하면 오버레이가 사라진다(P5. b-engine-public B6-7은 추론이었다). pid는 시작할 때 터미널과 `start` 줄의 `detail`에 있다.
   - `kill -9`는 기록 줄을 남기지 않는다. 사라졌는지는 눈으로 본다.

## 2. 시험 결과

시험일 2026-11-24. macOS 27.2.1(26B131), MacBookPro18,1. 기록: `docs/measurements/b-overlay-20261124/`(실행 목록은 그 폴더의 README.md). 시험 조건(True Tone, 자동 밝기, 전원 등)은 맞추지 않았다. 육안 확인과 기록용이다.

### 2.1 결론
- 공개 API `CALayer.compositingFilter`(`CIMultiplyBlendMode`) 곱하기 오버레이는 macOS 27.2.1(26B131), MacBookPro18,1에서 다른 앱 창과 섞이지 않았다.
- 오버레이는 늘 배율 색(k)의 불투명한 면으로 그려졌다. k를 올리면 그 면이 더 밝아졌다.
- 그래서 B(공개 API EDR 곱하기 오버레이)는 이 환경에서 SDR 콘텐츠를 k배로 밝히지 못한다. T2에서 막혀 T1·T3과 BrightMeter 최소 실측은 하지 않았다.
- EDR 요청과 1.0을 넘는 화소 표시는 됐다(2.3).

### 2.2 흰 화면 시험
- 두 경로에서 모두 흰 면이었다.
  - 기본 변형(metal, match, multiply, full, root, immediate, inset 0)
  - 아래 시험 옵션을 하나씩 바꾼 다섯 변형을 화면 전체(`white-f1`–`f5`)와 왼쪽 절반(`white-1`–`5`)에서 각각 돌림
- 시험 옵션: `--filter-on sublayer`, `--reveal deferred`, `--inset 1`, `--path layer`
- 변형마다 한 번씩 했고 모두 같은 결과였다.
- 사용자 확인: 지금까지 어느 실행에서도 오버레이 너머로 내용이 보인 적이 없다.
- 반투명 덧칠(`--compositing over`, 색 k·불투명도 0.5, `white-6-over`)에서는 뒤의 창이 비쳐 보였다(사용자 `note ok`).
  - 창끼리의 투명도 합성은 되고 곱하기 필터만 다른 앱 창에 적용되지 않는다는 뜻이다.
  - 덧칠은 검정이 뜨고 대비가 줄어 NFR-2를 지키지 못한다(b-engine-public B2-11). 대안이 아니다.
- 흰 화면의 원인 후보 셋(필터 위치, 띄우는 순서, 화면 전체 직접 출력)은 모두 해당하지 않았다. 옵션을 바꿔도 결과가 같았기 때문이다.
- 해석 정정: 처음 화면 확인(새벽 `lab-check-2`–`7`)을 "잠깐 하얬다가 곱하기로 돌아왔다"로 읽고 원인 시험을 했다. 사용자 확인으로 처음부터 늘 흰 면이었음이 드러났다.
- 공개 자료: Apple Developer Forums 850208(2026-10, M1 Max 내장 XDR)
  - DTS는 다른 앱의 SDR 콘텐츠 휘도를 바꾸는 공개 API나 공개 API 조합을 알지 못한다고 답했다.
  - EDR 설정(`CAMetalLayer.wantsExtendedDynamicRangeContent` 등)은 앱이 만든 레이어에만 적용된다고 했다.
  - https://developer.apple.com/forums/thread/850208 [열람 2026-11-24]

### 2.3 NSScreen EDR 값 (lab 프로세스, NSApplication 이벤트 루프 있음)
- 꺼진 상태: current 1.0(밝기 키 OSD 뒤에는 1.2), potential 16.0, reference 0.0
  - 0-4 `probe`(이벤트 루프 없는 명령줄)에서는 늘 1.2였다. 이벤트 루프 유무 때문일 수 있다(추론).
- `--headroom match`(`contentsHeadroom` = k)에서 current가 약 2초에 걸쳐 오르다가 k에서 정확히 멈췄다(1.25, 2.0). 16까지 가지 않았다(`lab-check-2`, `white-*`).
- 오버레이를 끈 뒤 current가 약 15초 그대로였다가 약 2초에 걸쳐 1.0으로 내려왔다(`lab-check-2` 03:33:13 끔 → 03:33:28–30 내려옴).
- current가 바뀌는 동안 `screen_params` 알림이 약 8ms마다 왔다(초당 약 120줄).
- 실제 백라이트 지시(`IOMFBBrightnessLevel`)는 이번에 `probe watch`를 같이 돌리지 않아 보지 않았다. "headroom = k"는 NSScreen 값으로만 본 것이다.

### 2.4 안전 장치 확인 (Issue #22 완료 기준 5)

| 확인 | 기록 | 결과 |
|---|---|---|
| 켜기·끄기 | `lab-check-2` | `k 1.25`·`k 2`로 켜지고, `off`·`k 1`로 꺼짐 |
| 120초 자동 종료 | `lab-check-6`, `lab-check-7` | 마지막 명령 120초 뒤 끄고 종료, 코드 2 |
| ⌃⌥⌘B | `lab-check-3`, `white-7-hotkey`(흰 화면 상태) | 끄고 종료, 코드 3 |
| Ctrl+C | `lab-check-2`, `lab-check-5`, `white-*` | 끄고 종료, 코드 130 |
| `kill -9` | `white-8-kill` | 흰 면이 사라졌다(사용자). 기록은 종료 줄 없이 끝난다 |
| 흰 화면 중 조작 | `lab-check-7` | 사용자가 화면이 안 보여 2분간 조작하지 못했고, 자동 종료로 돌아왔다. 키보드 입력은 터미널로 가므로 ⌃⌥⌘B나 보지 않고 치는 `off`로 끌 수 있다 |

### 2.5 0-7에 넘길 것
- B를 어떻게 할지: 비공개 API B(WindowServer 창 필터 등, 조사 필요), 화면 캡처 후 곱해 다시 그리기(ScreenCaptureKit), B 없이 D만
  - 요구사항 §3 "B 대체 엔진, 함께 구현"과 기획서 리스크 표의 "B로 전환"에 걸린다.
- M7(반반 비교, B 전용)은 이 방식으로 할 수 없다.
- `BoostEngine` 프로토콜과 overlay-lab(안전 장치, `events.csv`, 시험 패턴)은 0-6 D 시제품에서 다시 쓸 수 있다.
- PR #23은 2026-11-24에 머지했다(03f581f). 시제품과 시험 도구는 main에 남는다.

## 3. 0-6 다시 그리기 재시험 (#26)

시험일 2026-11-24 15:06–15:18. macOS 27.2.1(26B131), MacBookPro18,1. 코드는 PR #28(8e3cbcc)의 `--redraw`(§1.2). 기록: `docs/measurements/b-redraw-20261124/`(실행 목록은 그 폴더의 README.md). 시험 조건은 §2처럼 맞추지 않았다. 육안 확인과 기록용이다.

### 3.1 결론
- 곱하기 오버레이를 계속 다시 그려도 다른 앱 창과 섞이지 않았다.
  - `continuous`: 초당 약 75번 다시 그림
  - `once`, `burst`: 결과가 같았다
  - 세 실행 모두 켠 직후부터 흰 면이었고 밑의 창은 보이지 않았다(k 1.25, 2.0).
- 0-6 R1의 공개 단서는 이 구성에서 재현되지 않았다.
  - 단서: Overbright PR #4, `d-engine-public.md` D7-9. 계속 다시 그리면 필터가 유지되고, 안 그리면 약 1초 뒤 불투명해진다는 주장
- 0-5 결론(§2.1)은 그대로다. 공개 API 곱하기 오버레이는 macOS 27.2.1, MacBookPro18,1에서 SDR 콘텐츠를 k배로 밝히지 못한다.
- 결과가 다른 이유는 모른다. Overbright는 PR 설명과 README만 읽었으므로 창·레이어 구성의 세부를 알지 못한다(클린룸: 소스 코드는 보지 않았다).

### 3.2 기록에서 본 것
- 다시 그린 횟수(`sample`의 `draws`·`skipped`)
  - `continuous`: 120Hz 신호 중 초당 약 74–79번 그렸고 41–47번 건너뛰었다. 화면에 나가지 않은 drawable이 2개면 건너뛴다(#26 리뷰 수정 f7948b0).
  - 15:07:00–02에 3초 동안 `draws=0 skipped=120`이었다. 그린 drawable의 presented 신호가 오지 않은 구간이다. 메인 스레드는 막히지 않았고, 그 뒤 다시 그리기를 이어 갔다.
  - `burst`: 값을 바꾼 뒤 0.5초 동안 약 40번, 그 뒤 초당 3–4번(4Hz)
  - `once`: 값을 바꿀 때 1번
- NSScreen current는 §2.3과 같이 약 2초에 걸쳐 k까지 올랐다.
  - `redraw-burst-1`은 앞 실행을 끈 지 약 16초 뒤에 켜서 시작 때 1.78이었다(끈 뒤 약 15초 남는 현상).
- 안전 장치: 세 실행 모두 ⌃⌥⌘B로 끄고 종료했다(코드 3). 다시 그리는 동안에도 명령과 긴급 키가 먹었다.

### 3.3 0-7에 넘길 것
- 공개 API B 경로는 다시 그리기로도 열리지 않았다. 남은 B 선택지는 §2.5와 같다(비공개 API B, 화면 캡처 후 다시 그리기, B 없이 D만).
- `--redraw` 옵션을 남길지는 0-7 결정 뒤 1단계에서 정한다(`OverlayConfiguration` 머리말: 쓰지 않는 변형은 1단계에서 지운다).
## 4. T-B2: 오버레이와 실제 백라이트 (0-7 준비)

시험일 2026-11-25. macOS 27.2.1(26B131), MacBookPro18,1. 설계: `docs/research/b-engine-options.md` §8 T-B2(새 코드 없음). `overlay-lab`과 `probe watch`를 같이 돌려 시각으로 맞췄다. 기록: `docs/measurements/b-t-b2-20261125/`(`events.csv` 3개). `probe watch` 기록(`watch-1.csv`, `watch-2.csv`)은 저장소 밖(`~/bright-data/t-b2/`)에 둔다.

- 조건: 자동 밝기·True Tone·Night Shift 끔(HarmonyComp 1.0). 육안 확인과 기록용이고 BrightMeter 측정은 없다.
- `ioreg.IOMFBBrightnessLevel`, `ioreg.BLNitsCap`은 16.16 고정소수점이라 ÷65536으로 nit로 바꿨다.

### 4.1 결론
- `--headroom match`(`contentsHeadroom` = k)에서 실제 백라이트가 500 × k를 따라갔다. 0-5의 흰 면은 헤드룸이 오르지 않아서가 아니다. 막힌 곳은 곱하기 합성(다른 앱 창과 섞이지 않음)이다(U-1의 한 쪽).
- `--headroom unset`에서는 k와 상관없이 시스템 요청 headroom이 16이 되고 백라이트가 패널 상한 1600nit까지 갔다. B를 계속한다면 headroom을 늘 지정해야 P6와 부딪치지 않는다(설계 후보, 0-7 ADR에서 정함).

### 4.2 실행 1: `--area left`, headroom match (`run-1`, `watch-1.csv`)
슬라이더 16/16(DisplayNitsKey 500), AvailableHeadroom 3.2.

| 명령 | 적용 headroom (`cbd.EDRState.Headroom`) | 백라이트 (nit) | `BLNitsCap` | 사용자 눈 |
|---|---|---|---|---|
| 시작 전 | 1.2 (밝기 키 OSD 뒤로 보임) | 598.3 | 600 | |
| `k 1.25` | 1.25 | 624.75 | 625 | |
| `k 1.5` | 1.5 | 750.0 | 750 | 1.25보다 밝음 |
| `k 2` | 2.0 | 997.2 | 1000 | 1.5보다 밝음 |
| `edr 2` | 2.0 | 997.2 | 1000 | k 2보다 어두움 |

- 명령 뒤 약 0.1초에 오르기 시작해 약 2초에 닿았다. §2.3의 NSScreen current 변화와 같다.
- `off` 뒤 약 15초 그대로였다가 내려가기 시작했다. §2.3과 같다. 1.0까지 내려온 것은 watch가 먼저 끝나 보지 못했다.
- `edr 2`는 백라이트가 k 2와 같은데 어두웠다. 화소가 1.0이라 백라이트를 다 쓰지 않는다는 해석과 맞는다(추론).
- `probe watch`의 `screen.` 열은 늘 1.2였다(이벤트 루프 없는 명령줄, §2.3과 같음).
- 기준선: lab 시작 전(14:10:07–27)에 headroom이 1.2 → 1.0 → 1.2로 바뀌었다. 원인은 확인하지 않았다.

### 4.3 실행 2: headroom unset (`run-2`, `run-2b`, `watch-2.csv`)
- `run-2`는 `--area full`로 돌았고 같은 시간 `probe watch`가 없다. lab NSScreen current만 3.2(= AvailableHeadroom)로 올랐다.
- `run-2b`(`--area left`, `watch-2.csv`): 슬라이더 15/16(DisplayNitsKey 426.4), AvailableHeadroom 3.75.
  - `k 1.25` 직후 `RequestedHeadroom` 16.0, `Headroom` 16.0. 백라이트와 `BLNitsCap`이 약 0.9초 만에 1600에 닿았다.
  - `k 2`, `edr 2`에서도 1600. 사용자 눈: k 1.25 → k 2에서 밝아지고 k 2 → edr 2에서 어두워졌다. 백라이트가 고정이라 보이는 밝기는 화소 값이 정한다는 해석과 맞는다(추론).
  - `off` 뒤 watch가 끝난 8초 동안 1600 그대로였다.
  - lab NSScreen current는 3.75였다. 적용 headroom 16과 다르다. BrightnessCap으로 잘린 값을 보여 주는 것으로 보인다(추론).
- 뜻: 보이는 흰 면이 1000nit를 넘었는지는 측정하지 않아 모른다(추정 426 × 2 ≈ 853nit). 그러나 백라이트 1600nit는 P6("1600nit 피크는 지원하지 않는다")와 부딪칠 수 있고 전력·발열도 늘 것이다(추론).

### 4.4 0-7에 넘길 것
- T-B1(비공개 필터 변형)을 하면 백라이트 쪽은 이미 되므로 곱셈이 다른 앱 창에 걸리는지만 보면 된다(추론).
- B를 유지한다면: headroom을 늘 k로 지정하는 것을 엔진 조건으로 둘지, 엔진이 적용 headroom·백라이트를 읽어 상한을 확인할지(사용자 결정).
