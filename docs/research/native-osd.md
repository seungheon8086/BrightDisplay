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

본 구현은 공개 API만 쓴다(`Packages/AppIntegration/Sources/AppIntegration/OSD/`). `NSPanel` + `NSGlassEffectView` + `CAGradientLayer`로 그리고, 제어 센터 항목의 위치는 손쉬운 사용 API(ApplicationServices)로 읽는다. osd-lab의 비공개 기능(`_hasActiveAppearance`, `_cornerMask`, `CGSSetWindowBackgroundBlurRadius`)은 옮기지 않았다.

메뉴바 시스템 항목은 macOS 27에서 `com.apple.MenuBarAgent`가 갖는다(`AXExtrasMenuBar` → `AXGroup` → `AXMenuBarItem`의 `AXIdentifier`). `com.apple.controlcenter` 앱은 값이 없다(AXError -25212). 틀은 그룹에 있고 id는 자식에 있으며, 제어 센터 그룹 틀은 x 1525, y 0, w 26, h 33(가운데 x 1538)이다. 진짜 OSD 창 기록의 가운데 1537.5와 0.5pt 차이다(2026-11-27, macOS 27.2.1).

항목 가운데에 놓되 캡슐이 화면 가장자리에서 11pt 안쪽에 머문다(시계를 좁힌 기록 real-002: 창 x 1381, 2026-11-26).
