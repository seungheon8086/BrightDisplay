# 밝기 변화 시간순 기록 (`probe ramp`)

- 작성: 2026-11-28 · Issue [#88](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/88) (1단계: 재기)
- 확인 환경: 도구는 macOS 27.2.1 (26B131), MacBook Pro 16" 2021 (M1 Pro)에서 쓰도록 만들었다. **결과는 아직 없다.** 아래 §6 표는 비어 있다.
- 쓰는 API: 비공개 `DisplayServicesGetBrightness`(`docs/research/private-apis.md`에 기록, 슬라이더 읽기), 공개 IOKit(IORegistry 읽기), 공개 CoreGraphics 이벤트 탭(듣기 전용), `/usr/bin/log stream`

## 1. 목적

밝기 키로 올리고 내릴 때 밝기가 칸마다 뚝뚝 끊겨 보인다. macOS와 앱이 밝기를 바꿀 때 백라이트 지시(`IOMFBBrightnessLevel`)가 **언제, 몇 번에 나눠, 어떤 모양으로** 바뀌는지를 같은 방법으로 재서 비교하려는 것이다. 이 도구는 믿을 수 있는 시간순 숫자와 간단한 숫자 요약만 낸다. 곡선 맞추기 같은 해석은 하지 않는다(해석은 기록한 CSV로 따로 한다).

이 문서가 다루는 것은 도구다. 비교와 결정은 Issue의 2단계다.

## 2. 쓰는 법

```
cd Tools/probe
swift run probe ramp [초]      # 기본 30초, 5–120 사이 정수
```

- 읽기만 한다. 레지스트리나 슬라이더에 쓰지 않고, 키를 삼키거나 바꾸지 않는다. 그래도 키 탭과 `log stream`을 쓰므로 사용자가 직접 실행한다.
- 시작하면 "지금부터 N초 기록. 밝기 키를 누르세요."가 나온다. N초가 지나거나 Ctrl-C(SIGINT), SIGTERM이면 멈추고, 그때까지의 기록을 저장하고 요약을 낸다.
- 기록은 `~/bright-data/probe-ramp/<yyyyMMdd-HHmmss>/`에만 쓴다. 저장소에는 쓰지 않는다.
- 종료 코드: 0 정상, 1 내장 디스플레이나 `disp0`의 `AppleCLCD2` 항목이 없음(아무것도 쓰기 전에 끝남) 또는 기록 폴더를 못 만듦, 64 인자 오류.

### 권한
- **입력 모니터링**: `swift run`으로 띄운 도구는 실행한 터미널 앱(Terminal, iTerm 등)에 권한이 붙는다. 없으면 키 시각은 건너뛰고(`keys.csv` 없음) 나머지는 기록한다. 터미널에 "키 시각 없음(입력 모니터링 권한)"이 나오고 `run.txt`에도 적힌다.
- `log stream`은 이 사용자 계정으로 띄운다. 못 띄우거나 곧 끝나면 기록은 계속하고 `run.txt`와 요약에 알린다.

## 3. 기록 파일

모든 `t_ms`는 `mach_absolute_time`을 나노초로 바꾼 **한 시계**에서, 기록 시작을 0으로 한 ms(소수 첫째 자리)다. 시작 전에 생긴 사건은 음수가 될 수 있다. `wall`은 같은 순간의 벽시계 `yyyy-MM-dd HH:mm:ss.SSSSSS`(로컬 시간대)로, `log.ndjson`의 `timestamp`(예: `2026-11-28 20:12:39.000783+0900`)와 맞춰 보려는 것이다. 시작할 때 (mach, 벽시계) 짝을 한 번 잡고 그 차이로 계산하므로, 도중에 시계가 조정돼도 `t_ms`와 `wall` 사이는 어긋나지 않는다.

| 파일 | 내용 |
|---|---|
| `run.txt` | 시작 정보: macOS 버전, 기종, 명령 인자, 기록 시간, 키 탭 위치, 로그 시작 성공 여부, 시작 때의 레벨·cap·슬라이더. 끝날 때 알릴 일(로그가 중간에 끝남)이 있으면 마지막 줄에 덧붙는다 |
| `levels.csv` | 레벨·cap이 **바뀐 때만** 한 줄(첫 값 포함) |
| `slider.csv` | 슬라이더가 바뀐 때만 한 줄(첫 값 포함) |
| `keys.csv` | 밝기 키 사건. 키 탭이 없으면 파일이 없다 |
| `log.ndjson` | `log stream`의 표준 출력 그대로 |
| `log-stderr.txt` | `log stream`의 표준 오류 |
| `summary.txt` | 터미널에 나온 요약과 같은 글 |

### `levels.csv`
`t_ms,wall,level_raw,level_nits,cap_raw,cap_nits,error`
- `level_raw`·`cap_raw`: `IOMFBBrightnessLevel`, `BLNitsCap`의 값. 16.16 고정소수점 정수 그대로다.
- `level_nits`·`cap_nits`: raw ÷ 65536.
- `error`: 읽지 못한 키 이름. 같은 오류가 이어지면 한 줄만 있고, 값을 다시 읽으면 새 줄이 생긴다. cap만 바뀐 줄도 있다(요약은 레벨이 같은 줄을 변화로 세지 않는다).

### `slider.csv`
`t_ms,wall,slider,error`
- `slider`: `DisplayServicesGetBrightness`의 값(0–1).

### `keys.csv`
`t_ms,wall,key,state,repeat,fine`
- `key`: `up`(밝기 올림), `down`(밝기 내림). 다른 키는 버린다.
- `state`: `down`(눌림), `up`(뗌). `repeat`: 눌림이 자동 반복이면 `true`.
- `fine`: 함께 눌린 수식키. Option·Shift만 남기고 `opt`, `shift`, `opt+shift` 중 하나이며 없으면 빈 칸이다. 세밀 조절(1/64씩)은 Option+Shift로 알려져 있다(`macos-brightness-observations.md` §2).
- 탭이 시간 초과 등으로 꺼져서 다시 켠 일은 `key` 칸에 `tap-reenabled`로 남는다.
- 시각은 이벤트 탭 콜백이 읽은 `mach_absolute_time`이다. CGEvent가 가진 시각은 같은 시계라고 확정할 수 없어서 쓰지 않는다.

## 4. 어떻게 읽는가

| 값 | 간격 | 읽는 곳 | 이유 |
|---|---|---|---|
| 레벨·cap | 4ms | 전용 스레드(`DispatchSourceTimer`, leeway 0, `.strict`) | macOS가 8ms(120Hz)마다 바꿔도 놓치지 않으려고 그 절반으로 읽는다. 메인 스레드의 다른 일에 간격이 흔들리지 않게 따로 돌린다 |
| 슬라이더 | 20ms | 메인 스레드 | 슬라이더는 바로 뛰는 값이라 표시용으로 충분하다. DisplayServices를 다른 스레드에서 불러도 되는지 몰라서 메인에서만 부른다 |
| 키 | 사건마다 | 전용 스레드의 이벤트 탭 | `.listenOnly`, HID 위치를 먼저 쓰고 안 되면 세션 위치. 위치는 `run.txt`에 적힌다 |
| 통합 로그 | 계속 | `log stream` 프로세스 | 아래 predicate |

레지스트리 항목(`disp0`의 `AppleCLCD2`)은 시작할 때 한 번만 찾는다. 읽을 때마다 찾으면 4ms 간격에서는 비싸다.

로그 predicate:

```
(process == "WindowServer" AND eventMessage CONTAINS "swap brightness") OR
(process == "corebrightnessd" AND (eventMessage CONTAINS "smoothing brightness" OR eventMessage CONTAINS "brightness update"))
```

로그는 macOS가 "보내려던" 밝기 값을 보여 준다. 레지스트리 값과 같은지 맞춰 보는 데 쓴다. 파싱은 하지 않고 줄 수만 요약에 낸다.

## 5. 요약이 내는 숫자

해석 없이 숫자만 낸다. 곡선 맞추기는 하지 않는다. 기준은 `RampTuning.swift`에 모여 있다.

**변화 구간**: 레벨이 150ms(`rampQuietBefore`) 넘게 그대로였다가 바뀐 때부터, 다시 100ms(`rampQuietAfter`) 넘게 그대로일 때까지. 구간마다:
- 시작·끝 `t_ms`, 걸린 시간. 시작 시각은 첫 변화가 읽힌 때이고, 시작 레벨은 그 변화 직전 값이다.
- 시작·끝 레벨(nit), 바뀐 횟수(첫 변화 포함)
- 변화 사이 간격의 중앙값·최대. 변화가 한 번뿐이면 비어 있다.
- **멈춤**: 구간 안에서 50ms 넘게 안 바뀐 곳의 수와 가장 긴 멈춤
- 전체 변화량의 10·25·50·75·90%에 처음 닿은 시각(구간 시작 기준 ms). 오르내림이 섞인 구간은 "방향 바뀜"으로 표시하고 도달 시각은 비운다.
- 직전 키: 구간 시작 전 500ms 안의 마지막 키 눌림(반복 포함)과 그 지연. 구간 안의 키 눌림 수.
- 슬라이더: 슬라이더는 바로 뛰고 레벨이 뒤따르므로, 구간 시작 500ms 전부터 구간 끝까지 읽힌 값 중 마지막 값, 창이 시작될 때의 값, 읽힌 횟수.

**구간에 들지 않은 변화**: 앞 변화와의 간격이 100ms를 넘고 150ms 이하이거나, 기록 시작 150ms 안에 생긴 변화는 어느 구간에도 들지 않아서 따로 센다.

**키마다**: 눌림(반복 포함) 뒤 처음 레벨이 바뀔 때까지의 지연. 500ms 안에 안 바뀌면 "변화 없음".

**전체**: 레벨 읽기 표본 수, 읽기 간격(중앙값·99백분위·최대·8ms를 넘은 표본 수), 한 번 읽는 데 걸린 시간(중앙값·최대), 키 개수(올림·내림마다 눌림·반복·뗌), 로그 줄 수, 기록 폴더. 간격 통계는 **결과를 믿어도 되는지** 판단하는 용이다. 8ms를 넘은 표본이 많으면 8ms마다 바뀌는 변화를 놓쳤을 수 있다.

## 6. 결과

비교할 경우: (가) 앱 끔, macOS 그대로 / (나) 앱 켬, 0–100% / (다) 앱 켬, 부스트(100–200%) / (라) 100% 경계. 경계는 한 번 누름과 누르고 있기를 따로 잰다.

| 경우 | 기록 폴더 | 구간 수 | 걸린 시간 | 바뀐 횟수 | 멈춤 | 키 지연 | 메모 |
|---|---|---|---|---|---|---|---|
| 가 앱 끔 | | | | | | | |
| 나 앱 0–100% | | | | | | | |
| 다 앱 부스트 | | | | | | | |
| 라 100% 경계, 한 번 | | | | | | | |
| 라 100% 경계, 누르고 있기 | | | | | | | |

## 7. 한계

- **레지스트리 값은 지시다.** `IOMFBBrightnessLevel`은 백라이트에 내린 지시이지 패널이 실제로 낸 빛이 아니다. 패널 빛과 다를 수 있다(패널·OS의 자체 보호 포함).
- **D 엔진의 쓰기는 로그에 안 나온다.** 엔진은 WindowServer를 거치지 않는다. 레지스트리 값에는 나타나므로 레벨 기록으로 본다.
- **B 엔진은 레벨을 바꾸지 않는다.** EDR 오버레이는 레지스트리의 레벨을 건드리지 않아서 이 도구로는 볼 수 없다.
- **간격은 목표값이다.** 4ms·20ms는 타이머에 건 값이고 실제 간격은 시스템이 정한다. 실제 간격은 요약에 나온다. 읽는 데 걸린 시간도 있으므로 표본 시각은 읽기를 시작한 때다.
- 키 사건을 세션 위치에서 앱이 삼켜도 HID 위치는 그 앞이라 보일 것으로 추정한다(osd-lab `record`와 같은 추론). 실제로 보였는지는 요약의 키 개수로 드러난다.
- 변화 구간의 기준(150·100·50·500ms)은 도구가 정한 값이다. 해석이 아니라 나누는 규칙이므로, 다른 기준으로 보고 싶으면 CSV로 다시 계산한다.

## 8. 출처

- 8ms 간격 변화, 약 300ms에 걸쳐 느려지는 램프, 통합 로그 메시지: `docs/research/macos-brightness-observations.md` §2·§7·§8
- 키 사건 풀이(`NX_SYSDEFINED`, `data1` 비트)와 `MachClock`을 쓰는 이유: `docs/research/brightness-keys.md` §2. osd-lab에서 쓰는 방식과 같은 풀이를 probe 안에 따로 두었다(구조 규칙상 공유하지 않는다).
