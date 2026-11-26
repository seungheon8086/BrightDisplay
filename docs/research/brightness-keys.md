# 밝기 키 입력 조사 (R6 B)

- 작성: 2026-11-25 (조사, §5 시험 결과) · Issue #53
- 확인 환경: macOS 27.2.1 (26B131), SDK 27.2, MacBook Pro 16" 2021 (M1 Pro) 내장 키보드
- 쓰는 API: 모두 공개 API다(CoreGraphics 이벤트 탭, AppKit `NSEvent`, ApplicationServices 손쉬운 사용 확인). 비공개 심볼은 쓰지 않는다.

이 문서는 "확인한 것"(헤더나 문서에 적혀 있음)과 "가설"(공개 토론과 다른 프로젝트 코드에서 널리 쓰이지만 Apple 문서는 없음, 또는 아직 이 기기에서 보지 않음)을 나눠 적는다.

## 1. 가로채는 방법: 이벤트 탭

### 확인한 것 (SDK 27.2 `CoreGraphics/CGEvent.h`, `CGEventTypes.h`)
- `CGEventTapCreate(위치, 삽입 지점, 옵션, 사건 마스크, 콜백, userInfo)`로 탭을 만들고, 돌려받은 `CFMachPort`를 실행 루프에 넣는다. 콜백은 그 실행 루프에서 돈다.
- 위치
  - `kCGHIDEventTap`: root 프로세스만 쓸 수 있다. 다른 사용자는 NULL을 받는다.
  - `kCGSessionEventTap`, `kCGAnnotatedSessionEventTap`: 일반 앱이 쓸 수 있다.
- 옵션
  - `kCGEventTapOptionDefault`(능동 필터): 사건을 그대로 넘기거나, 바꾸거나, 버릴 수 있다. 콜백이 NULL을 돌려주면 버린다(삼킴).
  - `kCGEventTapOptionListenOnly`(수동 듣기): 보기만 한다.
- 키 누름·뗌 사건은 손쉬운 사용 접근이 허용된 프로세스만 받는다. 허용이 없으면 마스크에서 그 비트가 지워지고, 마스크가 비면 NULL을 돌려준다.
- 권한 확인 함수(macOS 10.15+): `CGPreflightListenEventAccess`(듣기 권한이 있나), `CGRequestListenEventAccess`(없으면 요청, 대화상자가 뜰 수 있음), `CGPreflightPostEventAccess`·`CGRequestPostEventAccess`(사건 만들기 권한).
- 탭이 꺼지면 콜백에 특별한 사건 종류가 온다: `kCGEventTapDisabledByTimeout`(0xFFFFFFFE), `kCGEventTapDisabledByUserInput`(0xFFFFFFFF). 다시 켜려면 `CGEventTapEnable(tap, true)`를 부른다.
- 키보드 사건에는 자동 반복 칸 `kCGKeyboardEventAutorepeat`가 있다(일반 키 사건용).

### 가설 (공개 토론)
- 권한 대응: 듣기 전용 탭은 "입력 모니터링"(TCC ListenEvent), 능동 탭은 "손쉬운 사용"을 요구한다. 손쉬운 사용이 있으면 듣기도 된다. Apple 문서로 정리된 표는 찾지 못했고, 개발자 포럼의 보고도 서로 엇갈린다([forums 122492](https://developer.apple.com/forums/thread/122492), Apple 직원 답 없음).
- `swift run`으로 띄운 명령줄 도구는 권한이 실행한 터미널 앱(Terminal, iTerm 등)에 붙는다. 그래서 시험 때는 터미널 앱에 권한을 준다.
- 시간 초과로 꺼지는 기준(콜백이 얼마나 오래 걸리면 꺼지는지)은 헤더에 없다.
- `DisabledByUserInput`이 언제 오는지는 헤더에 설명이 없다. 보안 입력(암호 칸) 중에 오는지는 시험으로 본다.
- 능동 탭이 살아 있는 동안 손쉬운 사용 권한을 빼면 시스템 전체 입력이 멈췄다는 보고가 있다. 그 전에 꺼짐 사건도 오지 않았다고 한다([forums 844416](https://developer.apple.com/forums/thread/844416), FB24619068, Apple DTS가 버그로 보고 sysdiagnose를 요청함). 그래서 삼키는 모드는 권한 변화를 따로 살펴야 한다.

## 2. 밝기 키 사건 형식

### 확인한 것 (SDK 27.2 헤더)
- `IOKit/hidsystem/IOLLEvent.h`: 시스템 정의 사건 `NX_SYSDEFINED` = 14. 그 하위 종류(subtype) `NX_SUBTYPE_AUX_CONTROL_BUTTONS` = 8. 같은 사건 종류에 전원 키(1), 보조 마우스 버튼(7), 꺼내기 키(10) 등 다른 하위 종류도 온다. 사건 데이터는 `compound.misc` 칸들에 들어 있다.
- `IOKit/hidsystem/ev_keymap.h`: `NX_KEYTYPE_BRIGHTNESS_UP` = 2, `NX_KEYTYPE_BRIGHTNESS_DOWN` = 3. 키보드 조명은 21·22·23, 소리는 0·1, 재생은 16이다.
- `AppKit/NSEvent.h`: `NSEventTypeSystemDefined` = 14, `subtype`, `data1`, `data2` 속성이 있다. `NSEvent(cgEvent:)`로 탭이 받은 `CGEvent`를 바꿔 이 값을 읽는다.

### 가설 (공개 코드·토론. Apple 문서 없음)
- `data1` 배치
  - 위 16비트: 키 종류(`NX_KEYTYPE_*`)
  - 아래 16비트: 키 플래그. 그 위 8비트가 0xA면 누름, 0xB면 뗌. 맨 아래 비트 1이 반복
- Chromium의 미디어 키 코드가 같은 배치를 쓰고, "공식 문서는 없지만 널리 알려짐"이라고 적어 두었다. 2007년 cocoa-dev 메일링 리스트 글과 Rogue Amoeba 블로그를 출처로 든다([Chromium media_keys_listener_mac.mm](https://chromium.googlesource.com/chromium/src/+/7a68de4fbd222d4306eeb6209c3286a2b5c0821f/ui/base/accelerators/media_keys_listener_mac.mm), BSD 라이선스. 배치만 참고하고 코드는 옮기지 않음). Chromium은 세션 위치 능동 탭으로 NX_SYSDEFINED만 받고, 처리한 사건은 NULL을 돌려 삼킨다. 시간 초과 꺼짐만 다시 켠다.
- 2007년 cocoa-dev 글: 이 사건은 앱이 앞에 있든 없든 온다([cocoa-dev 2007-08](https://lists.apple.com/archives/cocoa-dev/2007/Aug/msg00499.html)).
- Apple Silicon 내장 키보드의 밝기 키가 시스템 정의 사건으로 오는지, 일반 키 사건(키 코드 144·145로 알려진 값)으로도 오는지는 공개 자료로 확정하지 못했다. → §5.2: 시스템 정의 사건으로만 왔다.
- 시스템 정의 사건이 손쉬운 사용 제한(키 누름·뗌만 막힘)에 걸리는지 헤더로는 알 수 없다. 권한 없이 듣기 탭을 만들어 보고 확인한다.
- 세션 탭에서 밝기 키 사건을 삼키면 macOS 밝기가 실제로 안 바뀌는지 모른다. macOS가 탭보다 앞에서 밝기를 처리하면 삼켜도 밝기가 움직인다. **B 작업의 가장 큰 위험**이었다. → §5.4에서 확인: 삼키면 밝기와 OSD가 움직이지 않았다.

## 3. 세밀 조절과 다른 수식키
- 관찰(`macos-brightness-observations.md` §2): 일반 키는 1/16, Option+Shift는 1/64씩 움직인다.
- 가설: 수식키는 사건의 플래그(`CGEventFlags`, `maskAlternate`·`maskShift`)로 알 수 있다. Option만 누르고 밝기 키를 누르면 macOS는 디스플레이 설정을 연다고 알려져 있다. 시험으로 본다.
- "F1, F2 등을 표준 기능 키로 사용"이 켜져 있으면 F1·F2만 누를 때는 일반 키 사건(F1·F2)이 오고, fn과 함께 누를 때 밝기 키 사건이 온다고 예상한다. 시험으로 본다.

## 4. 시험 도구로 확인할 것
- 도구: `Packages/BoostEngines`에서 `swift run key-lab [--swallow none|up|down|all]`. 기록은 `~/bright-data/key-lab/<YYYYMMDD-HHMMSS>/events.csv`
- 이번에는 사용자 시험을 최소로 한다(2026-11-25 결정). 1, 2, 3(Option+Shift만), 6을 본다. 나머지는 실사용 중에 필요하면 본다.

1. 밝기 키 한 번 누르고 떼기: 어떤 사건 종류로 몇 개 오는가. `data1` 값
2. 누르고 있기: 반복 사건이 오는가, 반복 비트가 켜지는가, 간격은 얼마인가
3. Option+Shift, Option만, Shift만, fn과 함께: 플래그와 macOS 동작
4. "표준 기능 키로 사용" 켬·끔
5. 권한 없음, 입력 모니터링만, 손쉬운 사용만: 탭이 만들어지는가, 밝기 키가 오는가
6. 삼키기: macOS 밝기가 안 바뀌는가, OSD가 안 뜨는가, 뗌 사건도 삼켜야 하는가
7. 탭 꺼짐: 콜백을 일부러 늦췄을 때 시간 초과 꺼짐이 오는가, 다시 켜지는가
8. 키 사건부터 콜백까지 걸린 시간(NFR-6 100ms 목표)

## 5. 결과 (2026-11-25, macOS 27.2.1, M1 Pro 16" 내장 키보드)
기록: `~/bright-data/key-lab/20261125-215638`(권한 없음), `…-215659`(시험 1, 넘김), `…-215749`(시험 2, `--swallow up`). 저장소에는 올리지 않았다.

### 5.1 권한
- 터미널 앱에 손쉬운 사용 권한이 없을 때: `start()`가 `permission_denied`를 돌려주고 도구가 종료 코드 1로 끝났다. 죽지 않았다.
- 권한을 준 뒤에는 바로 `running`이 되었다.

### 5.2 사건 형식 (§2 가설 확인)
- 밝기 키는 시스템 정의 사건(하위 종류 8)으로만 왔다. 키 코드 144·145 일반 키 사건은 한 번도 오지 않았다(진단 옵션을 켠 채로 시험).
- `data1` 배치가 가설과 같았다.

| 키 | 누름 | 반복 | 뗌 |
|---|---|---|---|
| 밝기 위(2) | `0x20a00` | `0x20a01` | `0x20b00` |
| 밝기 아래(3) | `0x30a00` | | `0x30b00` |

- 수식키: Option+Shift+위에서 `opt+shift`가 왔다. 수식키 없이 누를 때 fn 비트는 오지 않았다.
- 누름에서 뗌까지 약 70–500ms(사람이 누른 시간).

### 5.3 반복 (누르고 있기)
- 첫 반복은 누름 약 500ms 뒤, 그다음은 약 33ms 간격(약 30Hz)으로 왔다. 약 2.6초 동안 반복 67개.
- macOS는 반복마다 슬라이더를 1/16씩 올려 0.6875에서 1.0까지 5번 만에 닿았다. 그 뒤 반복은 1.0에 머물렀다.
- `slider` 열은 사건을 받은 순간 읽은 값이라 macOS가 그 키를 처리하기 **전** 값이다. 다음 줄에서 바뀐 값이 보인다.
- 한 칸 램프(0.25–0.3초, 관찰 문서 §10.2)보다 반복 간격이 훨씬 짧다. 앱(C)에서 부스트 구간 반복을 어떻게 셀지 정할 때 이 값을 쓴다.

### 5.4 삼킴 (FR-2 위험 확인)
- `--swallow up`에서 위 누름·뗌을 삼키자 슬라이더가 0.5 그대로였다(뗌 시각에 읽은 값). 넘긴 아래는 0.5 → 0.4375로 바뀌었다. 두 번째 위도 0.4375 그대로였다.
- 사용자 관찰: 위를 눌렀을 때 밝기와 OSD가 바뀌지 않았다(`note up-blocked` 2번).
- 결론: **세션 위치 능동 탭에서 밝기 키를 삼키면 macOS 밝기와 OSD가 움직이지 않는다.** FR-2 방식(100%에서 키를 삼키고 부스트)을 쓸 수 있다.

### 5.5 반응성 (NFR-6)
- 처리 함수까지 걸린 시간(`handler_us`)은 19–441µs였다. 100ms 목표에 비해 아주 작다. `slow_handler`(50ms 초과)는 없었다.
- 탭 꺼짐(`tap_disabled`)은 두 시험 모두 없었다.

### 5.6 이번에 보지 않은 것
- "표준 기능 키로 사용" 켬, Option만·Shift만, 키보드 조명 키, 탭 꺼짐 되살리기의 실제 동작, 실행 중 권한 빼기. 사용자 시험을 최소로 하기로 해서 넘겼다(실사용 중에 필요하면 본다). 꺼짐과 권한 회수 처리는 가짜 시험으로만 확인했다.

## 6. C1 실사용에서 찾은 것 (2026-11-26, Issue #60)
### 6.1 뗌을 삼켜 macOS 밝기 OSD가 남음
- 증상: 메뉴바 앱(R6 C1)으로 위 키를 **누른 채** 100%를 넘으면 macOS 밝기 막대(OSD)가 화면 위쪽 가운데에 계속 남았다. 키를 떼며 누르면 OSD가 사라졌다(사용자 시험).
- 원인: 처음 구현은 누름마다 그 결정을 덮어쓰고(반복도 누름이다) 뗌은 마지막 결정을 따랐다. 누른 채 100%를 넘으면 첫 누름은 macOS로 넘어가 OSD가 뜨고, 반복은 삼키고, **뗌도 삼켰다.** macOS는 누름만 받고 뗌을 받지 못해 OSD를 닫지 않았다.
- 고친 규칙: 한 번 누름(누름 → 반복들 → 뗌) 안에서 **넘긴 누름이 하나라도 있으면 뗌을 넘기고, 모두 삼켰을 때만 뗌을 삼킨다.** macOS가 받은 누름에는 늘 뗌이 간다. 반복은 전과 같이 하나씩 정하므로 누른 채 100%를 넘어 부스트로 가는 동작(FR-2)은 그대로다. 짝 없는 뗌(탭이 켜지기 전에 누른 키)은 넘긴다.
- 반대 방향도 같은 규칙이다. 부스트에서 아래 키를 누른 채 100% 아래로 가면 첫 누름은 삼키고 반복은 넘기는데, macOS가 반복을 받았으므로 뗌도 보낸다.
- §5 결과 표는 고치지 않았다. §5.4(삼키면 OSD가 안 뜸)는 누름과 뗌을 모두 삼킨 경우의 관찰이고 그대로 맞다.

## 출처
- Apple SDK 27.2 헤더: `CoreGraphics/CGEvent.h`, `CoreGraphics/CGEventTypes.h`, `IOKit/hidsystem/IOLLEvent.h`, `IOKit/hidsystem/ev_keymap.h`, `AppKit/NSEvent.h`
- Chromium `ui/base/accelerators/media_keys_listener_mac.mm` (2018, BSD): https://chromium.googlesource.com/chromium/src/+/7a68de4fbd222d4306eeb6209c3286a2b5c0821f/ui/base/accelerators/media_keys_listener_mac.mm
- cocoa-dev 2007-08 "Dealing with the new Apple keyboard's media keys": https://lists.apple.com/archives/cocoa-dev/2007/Aug/msg00499.html
- Apple Developer Forums 122492 (입력 모니터링 권한): https://developer.apple.com/forums/thread/122492
- Apple Developer Forums 844416 (권한 회수 때 입력 멈춤): https://developer.apple.com/forums/thread/844416
