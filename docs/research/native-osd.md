# macOS 기본 OSD로 부스트 정도 보이기 (#63)

## 목적

부스트 중에는 macOS 슬라이더가 100%라 기본 밝기 OSD가 늘 꽉 찬 막대만 보인다. 부스트 정도를 알려면 메뉴를 열어야 한다. 비공개 `OSD.framework`의 `OSDManager`로 **기본 OSD를 "전체 칸 중 n칸"으로 띄울 수 있는지** 조사한다(C2). 앱이 OSD를 따로 그리지 않는다. 색은 바꿀 수 없다.

폐기한 방법: 앱이 유리 질감으로 OSD를 흉내 냄 → macOS 27 Liquid Glass와 맞지 않아 사용자가 폐기(2026-11-26).

## 알려진 것과 출처

- 확인함(Apple 프레임워크에서 직접): macOS 27.2.1에 `/System/Library/PrivateFrameworks/OSD.framework/OSD`가 있고 `OSDManager` 클래스가 export된다(`dyld_info -exports`, 2026-11-26 Issue #63).
- 확인함(실행 중 런타임, `probe osd methods`, 2026-11-26, MacBookPro18,1, macOS 27.2.1 (26B131)): 이름에 `OSD`가 든 클래스는 `OSDConnectionInfo`, `OSDManager` 둘. `OSDManager`에는 클래스 메서드 `+sharedManager`(`@16@0:8`)가 있고, 인스턴스 메서드 중에 `showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:`가 있다. 인코딩은 `v48@0:8q16I24I28I32I36I40B44`로, 인자 일곱 개의 형식(`q I I I I I B`)이 아래 가설과 같다.
- 가설(확인 전): 이 선택자의 뜻. 인자 이름으로 읽으면 이미지 번호(`q`), 디스플레이 ID(`I`), 우선순위(`I`), 사라질 때까지 밀리초(`I`), 찬 칸 수(`I`), 전체 칸 수(`I`), 잠금(`B`)이다. 이 모양은 "외장 모니터 밝기 앱들이 이 방법을 쓴다"는 공개 토론에서 들은 것으로, **인용할 URL을 찾지 못했다**(2026-11-26 웹 검색에서도 못 찾음). 출처가 확인되면 여기에 URL을 적는다.
- 가설: 이미지 번호의 기본값 1(밝기 아이콘), priority 기본 500(0x1f4). 마찬가지로 출처 미확인이다. 시험 결과로 고친다.
- 메서드 이름만 본 것(쓰지 않음): `showImage:onDisplayID:priority:msecUntilFade:`(칸 없음), `…withText:`, `showFullScreenImage:…`, `fadeClassicImageOnDisplay:`, `remoteObjectProxyForGraphicType:`. 이름과 인코딩만 알고 하는 일은 모른다.

## 클린룸 범위

- 본 것: export 목록, 실행 중 Objective-C 런타임이 알려 주는 클래스·메서드 이름과 타입 인코딩. 디스어셈블하지 않았다.
- 보지 않은 것: 다른 앱(BetterDisplay, MonitorControl, Lunar 등)의 실행 파일과 소스. 코드를 가져오지 않았다.
- 저장소에 올리지 않은 것: Apple 바이너리·덤프, 메서드 목록 원문. 원문은 `~/bright-data/probe/osd-<시각>/methods.txt`(저장소 밖)에 있다. 이 문서에는 쓰는 선택자와 인코딩만 적는다.

## 시험 순서 (사용자, 약 3분)

`probe osd show`는 화면에 OSD를 띄우므로 사용자가 직접 실행한다.

1. `cd Tools/probe && swift run probe osd methods` → 출력 확인(위 "알려진 것"과 같은지)
2. `swift run probe osd show --filled 8 --total 16` → 기본 OSD가 뜨는지, 어디에(메뉴바 제어 센터 아래?), 몇 칸이 찼는지, 아이콘, 사라지는 시간
3. `--filled 16 --total 16`, `--filled 5 --total 32`, `--filled 24 --total 32` → 칸 수가 막대에 반영되는지(새 OSD가 칸이 아니라 연속 막대라면 비율로 보이는지)
4. 밝기 키를 눌러 진짜 OSD와 모양이 같은지 비교
5. (선택) `--image` 다른 값 한두 개

보낼 것: 출력, 기록 폴더(`~/bright-data/probe/osd-<시각>/`의 `show.csv`), 본 것, 스크린숏

`show`는 선택자가 있고 인코딩이 가설과 같을 때만 부르고, 아니면 부르지 않고 실제 인코딩을 보인 뒤 코드 1로 끝난다. 인자 범위: `--total` 1–64, `--filled` 0–total(밖이면 코드 64). 밝기·슬라이더·레지스트리는 건드리지 않는다.

## 결과 (1단계: `probe osd show`, 2026-11-26)

| 시험 | 본 것 |
|---|---|
| `--filled 8 --total 16` (17:30:50) | 화면에 OSD 없음. 호출은 성공 |
| `--filled 16 --total 16` (17:32:36) | 화면에 OSD 없음 |
| `--filled 5 --total 32` (17:32:48) | 화면에 OSD 없음 |
| `--filled 24 --total 32` (17:33:00) | 화면에 OSD 없음 |
| 밝기 키로 진짜 OSD와 비교 | 비교할 앱 OSD가 없어서 못 함 |

- 기록: `~/bright-data/probe/osd-20261126-173048/`, `-173234`, `-173246`, `-173258`의 `show.csv`(저장소 밖). 네 번 모두 `called=yes`(호출함, 인코딩이 가설과 같았다).
- 사용자 관찰: 호출은 `com.apple.OSDUIHelper`에 XPC 연결을 열었다. 그러나 `launchctl print`상 그 도우미는 로그인 뒤 한 번도 실행되지 않았다(`runs = 0`). 진짜 밝기 키를 눌러도 마찬가지다.
- 판단(추론): macOS 27의 새 밝기 OSD는 `OSDUIHelper`가 아니라 다른 곳(제어 센터로 추정)이 그린다. `OSDManager`는 옛 경로의 입구로 남아 있고, 호출은 받아도 화면에 그려 주는 쪽이 없다. 확인하지 못했다.
- 다른 앱의 공개 자료(코드가 아니라 문서·이슈 글):
  - BetterDisplay는 macOS 27에서 시스템 OSD를 쓸 수 없다고 적고 자체 OSD를 그린다: https://betterdisplay.pro/guide/faq/general/osd-style/ , https://betterdisplay.pro/guide/interface-reference/settings/keyboard/osd/
  - MonitorControl 메인테이너는 이 프레임워크가 Tahoe에서 "only partially works"라고 했고, v4.4.0은 자체 OSD로 되살렸다(추정): https://github.com/MonitorControl/MonitorControl/issues/1778 , https://github.com/MonitorControl/MonitorControl/issues/1782 , https://github.com/MonitorControl/MonitorControl/discussions/1873
  - BrightIntosh에는 OSD가 없다: https://github.com/niklasr22/BrightIntosh

## 표시 방식 선택지

**`OSDManager`는 쓰지 않는다. 앱이 같은 모양으로 그린다(결정, 2026-11-26).** `probe osd` 명령은 조사 기록으로 남긴다.

## 2절. 앱 OSD 재현 (#63 2단계)

### 목적(결정)

macOS 밝기 OSD와 **똑같이 생긴** 앱 OSD를 띄운다. 사용자가 다른 OSD라고 알아채지 못할 만큼 같게 만든다. 막대가 100%에서 꽉 찬 뒤 부스트 칸마다 위에 고른 색을 덧입힌다(FR-4 처음 생각). 100% 아래도 앱 OSD로 보인다(밝기 키는 늘 삼킨다, 앞서 결정). 지난 시험은 크기·위치를 재지 않고 단순한 막대·흰 아이콘에 유리 배경만 바꿔 봐서 "효과가 다 별로"였다.

### 방법: 캡처 기준 + 픽셀 차이

도구 `Tools/osd-lab`(독립 Swift 패키지, `swift run osd-lab`).

1. `capture`: 사용자가 밝기 키를 한 번 누르면 창 목록에서 새로 나타난 OSD 창의 틀·레이어·보인 시간을 재고, 그 창의 그림을 ScreenCaptureKit으로 캡처한다(나타난 직후, 완전히 보인 뒤). 제어 센터 메뉴바 항목 창의 틀과 밝음·어두움, 투명도 줄이기, 대비 증가, 메뉴바 자동 숨김, 배경 화면 경로도 기록한다.
2. `show`/`level`/`color`/`set`: 앱 OSD를 같은 틀에 띄우고 모양 값을 바꾼다.
3. `compare`: 앱 OSD 창도 같은 방법으로 캡처해 기준 그림과 비교한다. 숫자는 평균 차이, 큰 차이 비율, 큰 차이 영역·칸, 틀 위치·크기 차이다. 차이 그림 `diff-*.png`는 같으면 회색, 클수록 파랑 → 노랑 → 빨강이다.
4. `save`/`load`: 맞춘 모양 값을 JSON(`~/bright-data/osd-lab/presets/`)으로 저장해 다음 단계로 넘긴다.

"다른 OSD라고 알아채지 못할 만큼"을 보는 방법 셋: (1) 나란히·겹쳐 보기(`real-*.png`와 `ours-*.png`), (2) 차이 숫자(compare), (3) 사용자의 눈(밝기 키를 누르고 `show`를 번갈아 보기).

### 클린룸 범위

- 1차에서 쓴 것: 공개 API만(AppKit, CoreGraphics, ScreenCaptureKit). 아이콘은 SF Symbols(`NSImage(systemSymbolName:)`).
- 2차(아래 "2차")에서 더한 것: 비공개 API 셋(AppKit 비공개 메서드 덮어쓰기 `_hasActiveAppearance` 외 3개, `_cornerMask`, `CGSSetWindowBackgroundBlurRadius`). `Tools/osd-lab` 안에서만 허용했고(CLAUDE.md), `PrivateWindowTricks.swift` 한 파일에 모았다. 기록은 `private-apis.md`.
- 하지 않은 것: 다른 프로세스에 코드 넣기, Apple 이미지 자원 추출, 다른 앱(BetterDisplay, MonitorControl 등)의 코드·실행 파일 보기.
- Apple UI 캡처(`real-*.png`)와 기록은 저장소 밖 `~/bright-data/osd-lab/<시각>/`에만 둔다. 저장소에 올리지 않는다.
- 밝기·슬라이더·키 탭은 건드리지 않는다. EDR 내용을 그리지 않는다(D 엔진의 HDR 감지를 흔들지 않게).

### 시험 순서 (사용자, 약 15분)

1. 시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 기록에서 터미널을 허용한다(캡처용). 허용한 뒤 터미널을 다시 시작한다.
2. `cd Tools/osd-lab && swift run osd-lab`
3. `capture` → 밝기 키 한 번 → 틀·보인 시간을 확인하고 `real-*.png`를 본다. 막대가 어디까지 찼는지 보고 `level`을 그 위치(0–1)에 맞춘다.
4. `compare` → 차이 숫자와 `diff-*.png`. 차이가 큰 곳부터 `set`으로 고치고 다시 `compare`(몇 번).
5. 밝음·어두움 모드 각각에서 3–4. 맞춘 값을 `save light`, `save dark`.
6. 투명도 줄이기를 켠 채로 3–4 한 번.
7. `level 1.5`, `color #34C759`로 덧입힘을 보고 `note`.
8. `quit`. 기록 폴더 경로와 본 것을 보낸다(그림은 저장소에 올리지 않는다).

### 2차: Liquid Glass 느낌 살리기 (#63)

**배경**: 1차 시험(2026-11-26 18:18–18:28)에서 모양·위치는 맞췄다(진짜 OSD: 소유자 `MenuBarAgent`, 레이어 101, 창 틀 367×154, 보이는 캡슐 305×65, 모서리 100, offsetY −35, 보인 시간 1.55초). 그러나 `glass`·`tint`를 바꿔도 Liquid Glass 느낌이 없었다. 캡처로 본 차이: ① 밝음 모드에서도 진짜는 어두운 캡슐에 흰 아이콘, ② 진짜 막대는 16칸으로 끊겼고 아이콘이 더 크고 굵다, ③ 창 하나만 찍어 유리 뒤 배경이 안 담겼다, ④ 가장 유력한 원인은 **Liquid Glass가 활성이 아닌 창을 뿌옇고 납작하게 그린다**는 것(OSD 패널은 일부러 활성화되지 않는다).

**방법**: 사용자 본인의 MonitorTool(커밋 5677ab7: `SidePanel.swift`, `WindowBlur.swift`, `PanelController.swift`)이 같은 문제를 푼 방법을 따른다(사용자 코드라 클린룸 문제 없음). `capture`로 잰 진짜 OSD는 기본값에 반영했다(캡슐 305×65, corner 100, offsetY −35, 칸 주기 약 13.35pt에 칸 사이 약 1pt, 막대 두께 약 4.5pt, 아이콘 지름 약 0.4 × 캡슐 높이).

| `set` 이름 | 기본 | 하는 일 |
|---|---|---|
| `activeLook` | on | 패널 클래스에서 `_hasActiveAppearance` 등 4개를 덮어써 늘 활성 모습. off면 원래 구현의 답 |
| `cornerMask` | on | `_cornerMask`로 지금 크기·모서리의 캡슐 모양 그림을 창 서버에 알림 |
| `blur` | 0 | 창 뒤 흐림 반지름 0–40 (`CGSSetWindowBackgroundBlurRadius`). 함수가 없으면 거부 |
| `appearance` | dark | 패널과 내용의 `NSAppearance`: system, dark, light |
| `bar` | segmented | 16칸 막대 또는 연속 막대. 칸 사이 간격은 `barGap`(기본 1pt). 덧입힘 색은 칸 단위 |
| `effectInteractive` | off | `NSGlassEffectView.effectIsInteractive`(macOS 27) |

`capture`·`compare`는 창 하나(`real-NNN-*.png`, `ours-NNN.png`)에 더해 **창 틀 둘레 20pt의 화면 영역**도 ScreenCaptureKit 디스플레이 필터로 찍는다(`real-NNN-region.png`, `ours-NNN-region.png`, `diff-NNN-region.png`). 유리 뒤 배경이 담긴다. 조건: 앱 OSD는 진짜 캡처 **직후 같은 배경 화면, 같은 모드, 같은 영역**에서 찍어야 한다(compare가 배경 화면·모드가 달라졌는지 확인해 경고하고, 조건을 `events.csv`에 남긴다). `compare side --hold 5`는 캡처 뒤 앱 OSD를 5초 더 띄워 두고(`side`는 진짜 자리 왼쪽으로 옮겨 나란히), 그동안 밝기 키를 눌러 진짜 OSD와 눈으로 비교하게 한다.

**시험 순서 (사용자, 약 5–7분)**: 배경 화면은 시험 중 바꾸지 않는다.

1. 배경 화면을 그대로 두고, 밝음 모드에서 `cd Tools/osd-lab && swift run osd-lab`
2. `capture` → 밝기 키 한 번 (틀·영역 그림)
3. `compare side --hold 5` → 5초 동안 밝기 키를 눌러 진짜와 나란히 본다
4. 하나씩 끄고 켜며 차이를 `note`: `set activeLook off` → `compare side --hold 5` → `set activeLook on`, 같은 방식으로 `cornerMask`, `appearance system`, `bar continuous`, `effectInteractive on`, `blur 10`, `blur 20`
5. `glass clear`와 `regular`, `tint #00000040`, `tint #FFFFFF20`도 한 번씩
6. 가장 비슷한 조합을 `save glass-best` → 어두움 모드에서 3–4를 짧게
7. `level 1.5`, `color #34C759` → 16칸 위 덧입힘을 보고 `note`
8. `quit`. 기록 폴더 경로와 본 것을 보낸다

### 2차 결과 (사용자 시험, 2026-11-26)

값의 출처는 `Claude outputs/issue-63-c2-decisions.md`(저장소 밖 작업 기록)와 사용자 시험이다. 눈으로 본 결과를 적었고, 숫자(compare 평균 차이 등)는 이 문서에 옮기지 않았다(기록 폴더 `~/bright-data/osd-lab/`, 저장소 밖).

| 항목 | 본 것 |
|---|---|
| `activeLook` on/off 차이 | 효과 없음. 단, 이 시험 때 osd-lab은 활성 앱이었을 수 있다(이미 활성 모습으로 그려졌을 것). 활성이 아닌 메뉴바 앱에서는 다를 수 있다(확인 안 함, #73) |
| `cornerMask` on/off 차이 | 최적 조합에서는 끔 |
| `appearance` system/dark/light | 진짜 OSD는 밝음 모드에서도 어두운 캡슐에 흰 아이콘이다. 기본은 dark. 진짜 OSD의 반사 테두리는 `appearance`를 바꿔도 살아나지 않아 **직접 그린다**(그라데이션 선) |
| `bar` segmented/continuous | 진짜처럼 16칸(segmented). 칸 사이 1pt, 두께 4.5pt. osd-lab은 막대 오른쪽 여백이 18pt라 진짜보다 약 11pt 길었고, 2차 캡처에서 잰 값은 30.5pt다 |
| `effectInteractive` on | 기록 없음 |
| `blur` 10, 20 | 최적 조합에서는 끔 |
| `glass`·`tint` 조합 | 최적: `clear` + 검정 알파 0.25(`#00000040`). 그림자는 가장자리에 검은 외곽선이 생겨 끔 |
| 가장 비슷한 조합(`glass-best`)과 영역 compare 숫자 | 기록 없음. 캡슐 높이는 65 → **60**으로 줄여 맞췄다 |
| 어두움 모드 | 기록 없음 |
| 덧입힘(`level 1.5`, `color`) | 잘 작동한다 |
| `private-apis.md`의 "확인한 macOS" 채움 | 하지 않음. 본 구현이 비공개 API를 쓰지 않는다 |

### 결과 (사용자 시험, 2026-11-26)

| 항목 | 본 것 |
|---|---|
| 진짜 OSD 틀(위치·크기)·레이어 | 소유자 `MenuBarAgent`, 레이어 101, 창 틀 367×154(y 33, 화면 오른쪽에서 7pt), 보이는 캡슐 305×60(모서리 = 높이의 절반) |
| 보인 시간 | 1.55초(나타남 0.1 + 머묾 1.15 + 사라짐 0.3은 우리가 나눈 값) |
| 제어 센터 항목 창과의 거리(OSD가 그 아래에 붙는지) | 진짜 OSD는 **제어 센터 메뉴바 아이콘을 따라간다**. 시계 폭을 바꾸면 창 x가 1354 → 1346 → 1381로 움직이고 y 33·크기 367×154는 그대로다(`~/bright-data/osd-lab/20261126-222020`, `-222346`). 아이콘과 시계는 ⌘로 옮길 수 없다. 가운데가 아이콘 가운데와 같은지는 가설이고, 본 구현이 항목 틀을 로그로 남겨 확인한다 |
| 밝음 모드: 마지막 compare 숫자, 눈으로 본 차이 | 기록 없음 |
| 어두움 모드: 마지막 compare 숫자, 눈으로 본 차이 | 기록 없음 |
| 투명도 줄이기: 마지막 compare 숫자 | 기록 없음. 본 구현은 투명도 줄이기에서 유리를 빼고 불투명 캡슐을 그린다 |
| 덧입힘(`level 1.5`, `color`) | 잘 작동한다 |
| 진짜 OSD의 칸 | Option+Shift에서 1/4칸씩 찬다(사용자 확인). 본 구현의 막대도 1/4칸 단위다 |
| 맞춘 값 위치 | `save light`/`save dark` 파일 대신 본 구현의 기본값으로 옮겼다: `OSDGeometry`(크기·여백·위치), `OSDAppearance`(재질) |

## 3절. 본 구현 (C2)

본 구현의 OSD 코드(`Packages/AppIntegration/Sources/AppIntegration/OSD/`)는 공개 API만 쓴다. `NSPanel` + `NSGlassEffectView` + `CAGradientLayer`로 그리고, 제어 센터 항목의 위치는 손쉬운 사용 API(ApplicationServices)로 읽는다. #73부터 `_hasActiveAppearance` 등(`_hasActiveAppearanceIgnoringKeyFocus`, `_hasKeyAppearance`, `_hasMainAppearance`), `_cornerMask`, `CGSSetWindowBackgroundBlurRadius`는 SystemBridge의 `LiquidGlassPanel`(`Packages/SystemBridge/Sources/SystemBridge/LiquidGlassPanel.swift`)에 있다.

메뉴바 시스템 항목은 macOS 27에서 `com.apple.MenuBarAgent`가 갖는다(`AXExtrasMenuBar` → `AXGroup` → `AXMenuBarItem`의 `AXIdentifier`). `com.apple.controlcenter` 앱은 값이 없다(AXError -25212). 틀은 그룹에 있고 id는 자식에 있으며, 제어 센터 그룹 틀은 x 1525, y 0, w 26, h 33(가운데 x 1538)이다. 진짜 OSD 창 기록의 가운데 1537.5와 0.5pt 차이다(2026-11-27, macOS 27.2.1).

항목 가운데에 놓되 캡슐이 화면 가장자리에서 11pt 안쪽에 머문다(시계를 좁힌 기록 real-002: 창 x 1381, 2026-11-26).

### 위치: 화면 가운데에 뜨는 때 (#86)

진짜 OSD는 지금 공간의 메뉴 막대가 자동 숨김 모드이면 화면 위 가운데에, 아니면 제어 센터 항목 아래에 뜬다. 막대를 마우스로 내려 보이게 해도 자동 숨김 모드면 가운데다. 앱은 같은 규칙으로 보이기 시작할 때 한 번 정한다(진짜도 떠 있는 동안 자리를 안 바꾼다).

```
전체 화면 = 맨 앞 앱(NSWorkspace.frontmostApplication)의 AXFocusedWindow의 AXFullScreen == true
가운데 = 전체 화면 ? !AppleMenuBarVisibleInFullscreen : _HIHideMenuBar
```

키가 없으면 false로 본다. 읽을 수 없는 전체 화면(손쉬운 사용 권한 없음 등)은 전체 화면이 아닌 것으로 본다.

| 설정(시스템 설정 > 메뉴 막대) | `_HIHideMenuBar` | `AppleMenuBarVisibleInFullscreen` | 데스크탑 | 전체 화면 |
|---|---|---|---|---|
| 전체 화면에서만(기본) | 0 | 0 또는 없음 | 항목 아래(측정 S1) | 가운데(측정 S2, fs-3, S7) |
| 항상 | 1 | 0 또는 없음 | 가운데(측정 S4) | 가운데(추론) |
| 안 함 | 0 | 1 | 항목 아래(추론) | 항목 아래(측정 S5) |
| 데스크탑에서만 | 1 | 1 | 가운데(측정 S6) | 항목 아래(추론) |

- 자리: 가로는 화면 가운데, 세로는 항목 아래일 때와 같다(창 y 33, 화면 위에서 캡슐 가운데 75pt). 진짜 창 x 680 + 367/2 = 863.5로 화면 가운데 864와 0.5pt 안이다.
- 근거 (2026-11-28, 화면 1728×1117pt 하나):
  - fs-1(창 틀 5번): 항목 아래 1354,33(367×154, 가운데 1537.5). 전체 화면, 전체 화면에서 막대를 내린 채, 자동 가리기 "항상"은 모두 680,33이다.
  - fs-2(`state` 5초 × 7, S1–S7): `_HIHideMenuBar`·`AppleMenuBarVisibleInFullscreen`·`AXFullScreen` 값과 OSD 자리를 맞췄다. 위 규칙은 S1–S7 모두 맞는다. 단 S3(전체 화면에서 막대를 내린 채)를 "오른쪽"으로 본 것은 잘못 본 것이었다.
  - fs-3(`state` 30초 × 2): 전체 화면에서 막대를 내린 채도, 올린 채도 OSD는 가운데다. 진짜는 "지금 막대가 보이는가"가 아니라 "이 공간의 막대가 자동 숨김 모드인가"를 본다.
- 쓰지 않은 신호: 레이어 25 MenuBarAgent 창(화면 폭 × 33)은 막대를 정확히 따라간다(fs-3: 전체 화면 3번, "항상" 6번, 0.25초 안). 하지만 막대를 내리면 사라져서, 막대를 내린 채 누를 때 진짜와 반대로 고른다. 그래서 쓰지 않았다.
- 공개 API만 쓴다(손쉬운 사용, `NSWorkspace`, `UserDefaults`). 두 설정 키는 문서에 없는 키라 읽기만 하고, 키가 없거나 macOS가 바꾸면 지금처럼 제어 센터 항목 아래로 돌아간다(P3 대상 아님).
- 확인 못 한 것: 화면이 둘일 때, "항상"에서 막대를 내린 채 누를 때(규칙상 가운데).

### 나타남·사라짐 애니메이션 (#78)

진짜 OSD를 잰 값(아래 4절 결과)에 맞춘다. 결정(2026-11-27): 투명도에 크기·위치까지(A5), 키 → 나타남 지연까지(A6), 사라지는 중 다시 누르면 지금 값에서 나타남을 다시(A7). 동작 줄이기(`followsReduceMotion`, 기본 끔)는 진짜가 따르지 않으므로 지금 규칙 그대로다.

그리는 방식은 공개 API만 쓴다.

- **투명도**: 창 `alphaValue`. 유리 뷰의 알파는 바꾸지 않는다(#73: 바꾸면 유리 효과가 약해진다). 진짜 OSD도 흐림이 투명도를 그대로 따라가므로 창 알파로 충분하다.
- **크기**: 창의 바닥 뷰(유리 또는 불투명 캡슐) layer의 변환. 캡슐 가운데 기준 축소만 한다(1 이하라 창 밖으로 안 나간다). 유리가 창의 바닥 뷰여야 굴절이 그려지므로 감싸는 뷰를 더하지 않는다.
- **위치**: 창 틀의 y를 기준 틀에서 위로 옮긴다(최대 3.75pt). layer를 위로 옮기면 창이 캡슐 크기라 위가 잘린다. 기준 틀은 `place(frame:)`이 정하고, 애니메이션이 끝나면 정확히 그 틀로 돌아온다.
- **구동**: `OSDAnimator`가 세 값을 화면 새로 고침마다 정한다. `NSView.displayLink(target:selector:)`(macOS 14+)를 창의 바닥 뷰에 걸고 애니메이션 중에만 돌린다. 값을 정할 때 `CATransaction`으로 암묵 애니메이션을 끈다. 시계는 주입받아 테스트가 가짜 시계로 `tick`을 부른다.
- 곡선(순수 계산)은 `OSDAnimationCurve`, 흐름(단계·타이머)은 `OSDPhaseMachine`이다. 단계는 `hidden → waiting → appearing → visible → disappearing → hidden`이다.
- 창 뒤 흐림(`blur` 설정, 기본 0)은 창 단위라 크기 변화를 따라가지 않는다. 0보다 크면 가장자리에 흐린 띠가 잠깐 보일 수 있다. 이번에는 고치지 않고 화면에서 확인할 항목으로 둔다.

목표 값(시각은 애니메이션 시작을 0으로 한 ms. 앱의 `show()`는 키 눌림 뒤 약 25ms에 불린다(`anim-results-2.md`)):

| | 값 |
|---|---|
| 나타남 지연 | `show()` 뒤 80ms에 나타남 시작(키 기준 약 105ms. 진짜의 첫 보이는 프레임 키+160ms에 맞음) |
| 나타남 투명도 | `o(t) = 1 − (1 + t/83)·e^(−t/83)`(임계 감쇠 스프링, 1/ω = 83ms). 550ms에 1로 맞춘다(그때 식의 값 0.990) |
| 나타남 크기 | `s(t) = 0.92 + 0.08·(1 − (1 − u)³)`, `u = min(t/410, 1)` |
| 나타남 위치 | 위로 3.25pt에서 시작해 `y(t) = 3.25·(1 − u)²`, `u = min(t/360, 1)` |
| 머묾 | 마지막 `show()`에서 1135ms 뒤 사라짐 시작(키 기준 약 1160ms) |
| 사라짐 투명도 | `o(t) = (1 + t/48)·e^(−t/48)`(1/ω = 48ms). 400ms에 0 |
| 사라짐 크기 | 40ms 뒤부터 `s = 1 − 0.095·(1 − (1 − u)³)`, `u = clamp((t − 40)/450, 0, 1)` |
| 사라짐 위치 | 25ms 뒤부터 위로 `3.75·(1 − (1 − u)²)`pt, `u = clamp((t − 25)/310, 0, 1)` |
| 창 내림 | 사라짐 시작 뒤 450ms에 `orderOut` |
| 다시 나타남 | 사라지는 중 `show()`: 지금 값 `(o, s, lift)`에서 시작. 투명도는 나타남 곡선에서 같은 투명도가 되는 시각 `t0`부터 이어 가고, 크기·위치는 지금 값에서 1·0으로 나타남 곡선의 남은 구간(`t0` 이후)의 정규화된 모양으로 간다. 시작 순간에 값이 튀지 않는다 |
| 동작 줄이기(따를 때) | 지연·머묾은 같고 나타남은 곧바로 다 보인다. 사라짐은 모습을 바꾸지 않다가 사라짐 시작 뒤 80ms(애니메이션 투명도가 0.5를 지나는 때)에 `orderOut` |

막대 칸 애니메이션은 못 쟀으므로 지금처럼 바로 바뀐다.

재측정(2026-11-28): 곡선 폭·크기·위치·다시 나타남은 진짜와 맞음. 시각만 나타남 −47ms, 사라짐 −28ms였어서 지연·머묾을 고침.

### 측정하다 발견한 것

- 앱 OSD 위치가 진짜보다 76pt 오른쪽이었다. 진짜 캡슐 가운데 x는 1452.5(창 1269 + 183.5), 앱은 1529(창 1379,42 300×66)였다(2026-11-27, main 23e2850). #69에서 맞췄을 때는 진짜 창 x가 1354였다. 이번에 고치지 않는다.
  - 2026-11-28 재측정에서는 0.5pt 안으로 맞음(fs-1 순서 1: 진짜 가운데 1537.5, 항목 가운데 1538).

## 4절. 애니메이션 기록 (#78)

### 목적

진짜 macOS 밝기 OSD와 앱 OSD가 나타나고 사라질 때 **무엇이 언제 어떻게 바뀌는지** 숫자로 남긴다. 곡선 맞추기 같은 해석은 도구가 하지 않는다. 도구는 믿을 수 있는 시간순 숫자와 간단한 요약만 낸다. 질문지의 결정(A1–A4 모두 "가", 2026-11-27)대로 `osd-lab`의 `record` 명령으로 만든다.

### 쓰는 법

`Tools/osd-lab`에서 `swift run osd-lab` (사용자가 직접 실행한다: 창을 띄우고 화면을 찍는다).

1. 먼저 `capture`(진짜 OSD 틀을 기억하려고. `record`의 영역을 이 틀로 정한다). 앱 OSD를 잴 때도 진짜 틀을 그대로 쓴다.
2. `record [초] [stripes]`: 기본 5초, 1–15초. `record`, `record 4`, `record stripes`, `record 4 stripes`, `record stripes 4`가 모두 된다.
3. "지금 밝기 키를 누르라 (N초)"가 나온 **다음에** 밝기 키를 누른다. 그 전에 누른 키는 `keys.csv`에 남지만 요약이 "준비 중 눌림"으로 알린다.
4. N초 뒤 모두 멈추고 `~/bright-data/osd-lab/<시각>/record-NNN/`에 파일을 쓰고 요약을 터미널에 낸다.

`stripes`는 영역 뒤(일반 창 위, OSD 레이어 101 아래)에 순수 검정·흰색 세로 줄무늬(주기 16pt: 검정 8, 흰색 8) 창을 깔고 잰다. 캡슐 안 줄무늬 대비가 흐림 정도다. 배경 화면 위에서는 "투명도가 올라감"과 "흐림이 세짐"이 숫자로 잘 구별되지 않아서 넣었다. 옵션이 없으면 배경 화면 그대로다.

권한: **화면 기록**(없으면 `record`를 거부한다. 창 목록만으로는 애니메이션을 못 본다), **입력 모니터링**(키 시각용. 터미널 앱에 준다. 없으면 키 시각만 빠지고 나머지는 그대로 잰다).

앱을 끄고 진짜 OSD부터 재고, 앱을 켜서 앱 OSD를 같은 방법으로 잰다. 측정 순서는 #78 Issue에 있다.

### 파일

모두 `~/bright-data/osd-lab/<시각>/record-NNN/` 아래(저장소 밖)에 쓴다. 시각은 모두 `mach_absolute_time`을 ns로 바꾼 **한 시계**에서, 기록 시작을 0으로 한 ms(소수 첫째 자리)다.

| 파일 | 내용 | 칸 |
|---|---|---|
| `windows.csv` | 창 목록(8ms 간격)에서 **바뀔 때만** 쓴 줄. `seen`(처음 봄), `change`(틀·알파·레이어·onscreen 중 하나라도 바뀜), `gone`(없어짐, 값은 마지막으로 본 것) | `t_ms,event,id,owner,pid,layer,x,y,w,h,alpha,onscreen` |
| `keys.csv` | 밝기 키 눌림·뗌 | `t_ms,key,state,repeat` |
| `frames.csv` | 화면 스트림의 완성 프레임마다 한 줄. 프레임 0이 기준 배경 | `t_ms,frame,changed,bx,by,bw,bh,cx,cy,glass,content,stripe,glassN,contentN,stripeN,png` |
| `frames/NNNN.png` | **앞 프레임과 달라진 프레임**만(최대 600장, 1배). `frames.csv`의 `png` 칸에 파일 이름 | |
| `baseline.png` | 기준 배경(첫 완성 프레임) | |
| `summary.txt` | 터미널에 낸 요약과 같다 | |

`events.csv`(실행 전체 기록)에는 `record-start`(초, stripes, 영역, 캡슐 틀, 권한, 키 탭 위치, 모드·손쉬운 사용·배경 화면)와 `record-done`(폴더, 프레임 수, 그림 수, 연속 구간 fps)가 남는다.

### 숫자 뜻 (`frames.csv`)

모든 계산은 기준 배경과의 차이 **Δ = 채널(R,G,B)별 |값 − 기준|의 최댓값**(0–255)으로 한다.

| 칸 | 뜻 |
|---|---|
| `changed` | Δ > 8인 화소 수 |
| `bx,by,bw,bh`, `cx,cy` | Δ > 8인 화소의 테두리 상자와 그 가운데(pt, 영역 기준). 없으면 빈칸 |
| `glass` | **유리 띠**의 Δ 평균. 유리 띠 = 캡슐 틀 위에서 8–16pt, 가로 25–85%(아이콘·막대가 없는 곳) |
| `content` | **막대 띠**의 Δ 평균. 막대 띠 = 캡슐 세로 가운데 ±3pt, 가로 40–85% |
| `stripe` | (`stripes`일 때만) 유리 띠 밝기(0.2126 R + 0.7152 G + 0.0722 B)의 95백분위 − 5백분위가 기준 배경의 같은 값의 몇 배인가. 1이면 줄무늬가 그대로, 0에 가까우면 흐림이 세다 |
| `glassN`, `contentN` | 기록이 끝난 뒤 정규화한 값. **머문 구간**의 중앙값이 1 |
| `stripeN` | 기준 배경 1 → 머문 구간 0 |

머문 구간 = 값이 다음 완성 프레임까지(마지막 프레임은 기록 끝까지) 유지된다고 보고, 연속 프레임의 변화가 2%(큰 쪽 기준) 이내로 이어진 구간 가운데 **유지 시간이 가장 긴** 것. 화면이 안 바뀌는 동안은 줄이 없으므로 프레임 수가 아니라 시간으로 잰다. 1프레임 구간도 된다. 값은 유지 시간으로 가중한 중앙값이다. 0이 아닌 쪽만 센다: glass·content는 중앙값이 0에서 0.5 넘게, stripe는 1에서 0.02 넘게 떨어진 구간이다. 유지 시간이 같으면 앞의 구간이고, 숫자마다 따로 찾는다. 이런 구간이 없으면 그 숫자의 N 칸은 빈칸이다. 쓴 구간(시작·끝 시각, 값, 유지 시간)은 요약 `[전체]`에 낸다.

캡슐 틀(마스크용) = 기억한 창 틀 가운데에서 **위로 35pt**, **305×65**(1차 값, 위 2절 "2차" 첫 문단). 영역 = 기억한 창 틀 둘레 24pt를 정수 pt로 바깥쪽 맞춤해 화면 안으로 자른 것. 모두 `RecordGeometry`의 상수다.

### 요약 (`summary.txt`)

나타남 구간마다(창 목록에서 보이기 시작한 때 ~ 보이지 않게 된 때. 기록 시작 때 이미 떠 있던 창은 세지 않는다): 키 눌림 시각, 창 목록에서 처음 본 시각, 처음 달라진 프레임 시각, `glassN`이 0.1·0.5·0.9를 처음 넘은 시각(같은 때의 `contentN`), 0.9·0.5·0.1 밑으로 마지막으로 내려간 시각, 마지막으로 달라진 프레임, 창 목록에서 내려간 시각, 처음 달라진 프레임의 상자와 머문 구간 상자의 차이(크기·위치가 바뀌는지), 창 알파 최솟값과 1이 아닌 표본 수(창 투명도로 하는지 창 안에서 하는지), 구간 안의 다른 키 눌림. 전체로는 프레임 간격·창 목록 표본 간격(중앙값·최대), 완성 프레임 수, 키 탭 위치.

앱 OSD는 같은 창을 다시 쓰므로 새 창이 아니라 `isOnscreen`·알파 변화로 나타남을 본다.

### 시계

- ScreenCaptureKit 프레임의 `displayTime`은 SDK 헤더(`SCStream.h`)에 "mach absolute time"이라고 적혀 있다. `mach_absolute_time`을 ns로 바꿔 같은 시계에 올린다.
- CGEvent의 시각은 헤더(`CGEventTypes.h`)에 "roughly, nanoseconds since startup"이라고만 적혀 있어서 같은 시계라고 **확정하지 못했다.** 그래서 키 시각은 이벤트 탭 콜백에서 읽은 `mach_absolute_time` 값을 쓴다(탭은 메인 스레드가 아닌 전용 스레드에서 돈다). 콜백까지 걸린 지연만큼 키 시각이 늦을 수 있다. 요약의 "CGEvent 시각 − 콜백 시각 중앙값"이 0에 가까우면 두 시계가 같다는 실측 증거다(결과는 아래에 적는다).
- 창 목록 표본 시각은 `CGWindowListCopyWindowInfo` 호출 시작과 끝의 가운데다.

### 한계

- **1배 해상도**로 찍는다(화소 = pt). 크기 변화는 ±0.5pt로 충분하다고 보았다. 2배 디스플레이 화소를 줄여 담으므로 1pt 미만 변화는 구별하지 못한다.
- **120fps는 목표**다(`minimumFrameInterval` 1/120초). 실제 간격은 요약에 나온다. ScreenCaptureKit은 화면이 안 바뀌면 `.idle` 프레임을 보내고 이 도구는 그 프레임에 줄을 쓰지 않는다. 그래서 `frames.csv`에는 머무는 동안(화면이 안 바뀌는 동안)의 줄이 없고, 프레임 간격 최대는 머문 시간만큼 크게 나온다. 요약의 "100ms 이하 간격만" 숫자가 애니메이션 중의 간격이다. `.idle`은 횟수만 센다.
- 마스크는 **진짜 캡슐 기준**(305×65)이다. 앱 캡슐은 305×60이라 앱 OSD에서는 유리 띠·막대 띠가 세로로 약간 어긋난다(막대 띠는 ±3pt, 유리 띠는 8–16pt라 대체로 안쪽에 들지만 숫자를 읽을 때 염두에 둘 것).
- 그림은 달라진 프레임만 600장까지 담고, 넘으면 그만 담고 요약이 알린다. 숫자(CSV)는 계속 쓴다.
- 프레임당 계산은 디버그 빌드(`swift run` 기본)에서 15ms쯤 걸려 120fps를 못 따라가서, `Package.swift`가 OSDLabKit 타깃만 디버그에서도 `-O`로 빌드한다(0.14ms).
- 줄무늬 창이 없는 `record`에서 흐림(`stripe`)은 재지 않는다.
- 창 목록 표본 간격은 8ms가 목표지만, 한 번 읽는 데 그보다 오래 걸리면 그만큼 건너뛴다. 실제 간격(중앙값·최대)은 요약에 나온다.

### 화면 상태 기록 `state [초]`

진짜 OSD는 전체 화면이거나 메뉴 막대 자동 가리기가 "항상"이면 화면 위 가운데(창 틀 x = 화면 가운데 − 183.5, y 33)에 뜨고, 막대를 내려 보이게 해도 가운데다. 앱은 손쉬운 사용으로 제어 센터 항목 틀을 읽는데 전체 화면이어도 틀이 같다. 그래서 앱이 공개 API로 이 상태를 알 수 있는 신호를 찾으려고, 후보 값을 한꺼번에 기록하는 명령이다. `swift run osd-lab`에서 `state`(기본 10초) 또는 `state 5`(2–60초)를 입력하고, 도는 동안 전체 화면 앱으로 가거나 메뉴 막대 설정을 바꾸는 것은 사용자가 직접 한다(`capture`는 필요 없다). 0.25초마다 읽어 **바뀐 값만** 콘솔에 한 줄, `events.csv`에 `state` 행(`detail` 칸에 `이름=값 | 이름=값`)으로 남기고, 시작할 때는 모두 한 번 남긴다(앞뒤에 `state-start`·`state-done` 행). 읽는 값은 화면별 `frame`·`visibleFrame`·내장 여부·`NSScreen.main` 여부(`screen.N.*`), 설정 `_HIHideMenuBar`·`AppleMenuBarVisibleInFullscreen`(읽기만, 없으면 `unknown`, `default.*`), 맨 앞 앱의 번들 ID·pid와 `AXFocusedWindow`·`AXMainWindow`의 `AXFullScreen`·틀(`front.*`), 화면에 있는 창 중 레이어 0에서 화면과 같은 크기(±1pt)인 창·레이어 20 Dock 창·레이어 24·25 창(`window.*`), 제어 센터 항목 틀(`controlcenter`, 앱과 같은 방식으로 MenuBarAgent의 `AXExtrasMenuBar`를 읽는다), Space 전환 알림을 받은 시각(`space.change`, 받으면 그 순간 한 번 더 읽는다)이다. 읽지 못한 값은 이유(권한 없음, AXError 번호)가 값 자리에 남는다. 손쉬운 사용 값은 터미널에 손쉬운 사용 권한이 필요하고, 호출마다 응답을 0.1초만 기다린다. 어느 값이 쓸 만한 신호인지는 도구가 가리지 않는다. 비공개 API는 쓰지 않고 설정은 덮어쓰지 않는다.

### 클린룸 범위

공개 API만 쓴다: CoreGraphics 창 목록, ScreenCaptureKit(`SCStream`), CGEventTap(듣기 전용 `.listenOnly`, 키를 바꾸거나 삼키지 않는다), 손쉬운 사용(읽기만, `state`), AppKit. 비공개 API(`PrivateWindowTricks.swift`)는 쓰지 않는다. 밝기·슬라이더도 건드리지 않는다. 기록은 저장소 밖 `~/bright-data/osd-lab/<시각>/`에만 쓴다(Apple UI 캡처 포함).

### 결과

2026-11-27 23:26–23:33 KST. 기록 폴더(저장소 밖): `real-20261127-232629`(진짜 OSD, record 001–014), `real-20261127-233133`(폴더 이름은 real-이지만 **앱 OSD**, record 001–007). 숫자는 `summary.txt`·CSV와, 달라진 프레임에 "기준 배경 + 투명도 × 크기를 바꾼 머문 모습"을 맞춘 값(분석 스크립트, 저장소 밖)이다. 시각 0 = 밝기 키 눌림(듣기 전용 탭). CGEvent 시각은 mach 시계와 약 −36,300초 차이가 나서 다른 시계이고, 키 시각은 콜백 시각을 쓴 것이 맞았다.

#### 진짜 OSD (MenuBarAgent, 창 1269,33 367×154, 레이어 101)

| 항목 | 값 | 근거 |
|---|---|---|
| 키 → 창 목록에 나타남 | 150–190ms(대개 155–170) | record 001–014 |
| 키 → 처음 보이는 프레임 | 약 160ms. 첫 프레임부터 투명도 약 0.16 | 001–005 |
| 창 알파 | 늘 1.000(바뀐 표본 0) → 창 투명도가 아니라 창 안 레이어로 애니메이션 | 모든 record |
| 나타남: 투명도 | 0.16 → 0.5(+95ms) → 0.9(+270ms) → 1.0(+450ms). 임계 감쇠 스프링(1/ω ≈ 83ms)이 가장 잘 맞고(오차 0.007), `CAMediaTimingFunction` 기본 곡선(0.25,0.1,0.25,1) 545ms도 거의 같다(0.010). 둘 다 첫 보이는 프레임보다 약 55–75ms 앞에서 시작한 꼴 | 001 맞춤 |
| 나타남: 크기 | 0.945 → 1.0, 약 220–300ms(ease-out) | 001·013 맞춤, 막대 오른쪽 끝 351 → 361pt로 교차 확인 |
| 나타남: 위치 | 2.2pt 위에서 시작해 제자리로(약 200ms) | 001 맞춤 |
| 흐림 | 줄무늬 대비가 투명도를 그대로 따라간다(`stripeN` ≈ 1 − `glassN`). 흐림을 따로 애니메이션하지 않는다 | 004·005 |
| 머묾 | 마지막 키(자동 반복 포함)에서 약 1.20초 뒤 사라지기 시작(0.9 밑: 1184–1216ms, 평균 1199ms) | 001–005, 010, 011, 013, 014 |
| 사라짐: 투명도 | 1 → 0.5(+80ms) → 0.25(+125ms) → 0.1(+185ms) → 0(+400ms). 임계 감쇠 스프링 꼴 `(1+ωt)e^(−ωt)`(1/ω ≈ 48ms, 오차 0.011), 기본 곡선 315ms도 비슷(0.018) | 001 맞춤 |
| 사라짐: 크기·위치 | 1.0 → 0.95(+140ms) → 0.90(+400ms), 위로 약 4pt(투명도 0.1 밑은 덜 믿을 만함) | 001·013 맞춤 |
| 키 → 창이 목록에서 내려감 | 약 1.74초(그림은 1.65초쯤 이미 비어 있음) | 001–005 |
| 보이는 중 다시 누름 | 그대로 머물고 사라질 시각만 다시 센다. 튕김·다시 나타남 없음 | 011(자동 반복 40건), 012 |
| 사라지는 꼬리에서 다시 누름 | 대개 같은 창이 지금 값에서 나타남 애니메이션을 다시 한다(008: 50ms 뒤 시작). 가끔 새 창이 곧바로 다 보인 채 뜨거나(009) 무시된다(007). 일정하지 않다 | 007–010 |
| 동작 줄이기 | 켜도 나타남·사라짐(투명도·크기·위치) 그대로 | 013·014 |
| 막대 칸 애니메이션 | 못 쟀다(006·007·011은 이미 최대 밝기라 막대가 그대로였다) | |

#### 앱 OSD (main 23e2850, 기본 설정. 이 절의 구현 전 값)

앱은 창 알파로 페이드하므로 `windows.csv`의 알파가 곧 애니메이션이다.

| 항목 | 앱 | 진짜와 차이 |
|---|---|---|
| 키 → 나타나기 시작 | 65–125ms(대개 70–80) | 약 80ms 빠르다 |
| 나타남 | 창 알파 0 → 0.86(+30ms) → 1.0(+80ms). 크기·위치 변화 없음 | 진짜는 투명도 450ms + 크기 0.945→1 + 위치 2pt |
| 머묾(키 → 0.9 밑) | 1328–1364ms | 약 145ms 길다 |
| 사라짐 | 창 알파 300ms, 기본 곡선. 크기 변화 없음 | 진짜는 앞이 빠르고 꼬리가 긴 400ms + 0.9배로 줄며 위로 4pt |
| 키 → 창 내림 | 약 1.60초 | 진짜 1.74초 |
| 보이는 중 다시 누름(005) | 그대로 머묾, 시간 다시 셈 | 같다 |

앱 캡슐이 300×66이었다(기본 305×60). 설정을 바꾼 것이다.

#### 측정 도구에서 발견한 것

- `record`: 스트림을 켜면 메뉴바 오른쪽(영역 x 311–415, y 0–15)에 화면 기록 표시가 나타나 기준 배경 뒤에 끼어든다. `changed`와 상자에 늘 953화소가 더해졌다(유리·막대 띠 숫자는 영향 없음). 다음에 고칠 때 기준 배경을 "지금 누르라" 직전 프레임으로 잡거나 메뉴바 줄을 빼면 된다.

구현 후 앱 OSD를 같은 방법으로 다시 재서 위 진짜 기록과 비교한다(`record 4` ×2, `record 6` ×2).
