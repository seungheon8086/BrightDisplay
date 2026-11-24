# D 엔진 쓰기 실험 `direct-lab` (0단계 0-6 R4)

구현: `Packages/BoostEngines` (#34). 근거: `brightness-chain.md` §7.3–7.4, `d-engine-public.md` §3.3–3.4. 쓰는 이름은 `private-apis.md`에 있다.

- 내장 프레임버퍼 `AppleCLCD2`의 `IOMFBBrightnessLevel`(레벨)과 `BLNitsCap`(상한)만 쓴다. 두 값은 16.16 고정소수(nit × 65536 정수)다.
- 쓰기는 공개 IOKit 함수 `IORegistryEntrySetCFProperty`다. 반환값이 성공이어도 DCP가 받았다는 뜻은 아니므로 늘 다시 읽는다.
- 온도 보정 키는 쓰지 않는다(P2). 감마 테이블·ColorSync는 건드리지 않는다(P4).
- 되돌리는 방법은 슬라이더(DisplayServices)를 살짝 움직였다가 제자리로 돌려 macOS가 값을 다시 보내게 하는 것이다. 기록한 원래 값을 직접 다시 쓰지 않는다.

## 1. 안전 수칙
- `direct-lab`은 밝기를 바꾼다. 사용자가 화면을 보며 직접 실행한다. Claude Code는 빌드와 테스트만 한다.
- 안전 장치(마지막 restore 뒤 한 번이라도 썼으면(덮어쓰기로 물러난 뒤 포함) 끝나는 모든 경로가 restore를 한 번 하고 끝낸다. `detach`만 예외다. 한 번도 안 썼거나 restore를 마친 뒤 안 썼으면 restore하지 않는다. 쓰기 호출까지 간 쓰기는 거부(`kern_return_t`)로 끝나도 쓴 것으로 친다)
  1. 새 값은 15초 안에 Enter(또는 `ok`)로 확인한다. 확인하지 않으면 자동으로 restore한다(종료하지 않고 계속 실행).
  2. 자동 종료: 마지막 명령(빈 줄 포함) 뒤 120초. 고정값이다.
  3. 긴급 키 ⌃⌥⌘B
  4. Ctrl+C(SIGINT), SIGTERM
  5. 표준 입력 EOF(Ctrl+D), `quit`, 기록 쓰기 실패
- restore 도중 종료 신호가 오면 기다리지 않고 슬라이더를 원래 위치로 쓰고 끝낸다. restore가 실패해도 던지지 않고 "밝기 키를 한 번 눌러 주세요"를 보여 준다.
- `kill -9`와 크래시는 restore할 수 없다. 아래 순서로 복구한다.
- BetterDisplay 문서의 경고(직접 밝기 제어 때 화면이 꺼질 수 있다)를 그대로 유지한다. 처음에는 아래 순서를 종이에 적어 둔다.

### 화면이 안 보일 때 (이 순서)
1. ⌃⌥⌘B
2. 터미널을 보지 않고 `restore`를 치고 Enter
3. Ctrl+C
4. 15초 기다림(확인하지 않은 값은 자동으로 되돌린다)
5. 밝기 키 위·아래 한 번씩
6. 로그아웃(⌥⇧⌘Q)
7. 전원 버튼을 길게 눌러 끈다

## 2. 실행

```sh
cd Packages/BoostEngines
swift run direct-lab --stage 1
swift run direct-lab --stage 3 --out ~/bright-data/direct-lab/my-run
```

| 인자 | 값 | 기본값 | 뜻 |
|---|---|---|---|
| `--stage` | `1` \| `2` \| `3` | (필수) | ① 레벨만 낮추기 / ② 레벨만 올리기 / ③ 상한을 먼저 쓰고 그다음 레벨. 실행 중 바꿀 수 없다. 통과 판단은 사용자가 하고 다음 단계는 다시 실행한다 |
| `--out` | 폴더 | `~/bright-data/direct-lab/<YYYYMMDD-HHMMSS>/` | `events.csv`를 쓸 폴더. 이미 있으면 덮어쓰지 않고 종료 |

모르는 인자, 틀린 값, 같은 인자 두 번, `--stage` 없음은 거부한다(코드 64).

### 시작 조건
하나라도 안 되면 **쓰기 전에** 종료한다(코드 1). 순서: 내장 디스플레이 → `AppleCLCD2`와 두 키 읽기 → `events.csv` 만들기 → DisplayServices 심볼 세 개와 `DisplayServicesCanChangeBrightness`가 참 → `DisplayBrightnessCap` 읽기(`corebrightnessdiag`, 다른 큐) → ⌃⌥⌘B·신호 등록 → 슬라이더에 같은 값을 다시 쓰고 Get으로 확인(다르거나 0이 아닌 값이면 종료). 슬라이더 쓰기 선언이 가설이라서 이 확인이 맨 마지막이다. 시작하면 원래 레벨·상한·슬라이더·`DisplayBrightnessCap`을 기록하고 터미널에 보여 준다.

### 단계 규칙과 값 범위
- 레벨·상한 모두 400 ≤ 값 ≤ 1000(nit). 경계 포함. 한 번 쓰는 값은 원래 값의 ±25% 안(경계 포함). 원래 값은 macOS가 새로 보낸 값으로 갱신된다. NaN·∞ 거부. 범위 밖이면 거부하고 아무것도 쓰지 않는다.
- ①: `level`만, 원래 레벨보다 작아야 한다. ②: `level`만. ③: `cap`과 `level`. `cap`은 `DisplayBrightnessCap`(명령 때 다시 읽음) 이하, `level`은 지금 상한(`BLNitsCap`을 다시 읽음) 이하.
- 쓰기 전 0.5초 동안 두 값이 그대로여야 쓴다(아니면 `unstable_skip`). 쓴 뒤 macOS가 덮어쓰면 `overwritten`을 기록하고 "안 씀" 상태로 물러난다. 다시 쓰지 않는다. 종료 때 restore는 그대로 한다(kext·DCP가 고친 값도 덮어쓰기로 보이기 때문이다).

### 명령
명령 이름은 대소문자를 가리지 않는다.

| 명령 | 하는 일 | 사건 |
|---|---|---|
| `level <nit>` | 검사 → 안정 확인 → 쓰기 → 다시 읽기. 15초 확인 시작 | `write`, `readback` 또는 `reject` |
| `cap <nit>` | ③에서만. `DisplayBrightnessCap`을 다시 읽어 검사 | 같음 |
| 빈 줄 / `ok` | 15초 안이면 확인, 아니면 연장. 120초 타이머 연장 | `confirm` 또는 `extend` |
| `restore` | 슬라이더 s → s−δ → 0.5초 → s → 0.5초 → 다시 읽기, 원래 값과 비교(1nit 이내면 일치). 다르면 "밝기 키를 한 번 눌러 주세요". s < δ이면 위로 갔다 온다. δ = 1/64 | `restore`, `restore_check` |
| `detach` | ①에서 쓴 레벨이 원래보다 낮을 때만. 되돌리지 않고 종료(코드 0). 복구 경로 확인용 | `detach` |
| `status`, `note <글>` | 상태 보기, 글 기록 | `status`, `note` |
| `quit` | restore(마지막 restore 뒤 썼으면) 후 종료 | `quit` |

restore 도중 또 `restore`가 오면 하나로 합친다. 해석할 수 없는 줄은 무시하고 `error`로 기록한다.

### 종료 코드

| 코드 | 경우 |
|---|---|
| 0 | `quit`, EOF, `detach`, 도움말 |
| 1 | 시작 조건 실패, 기록 파일·긴급 키 문제, 기록 쓰기 실패 |
| 2 | 자동 종료(120초) |
| 3 | 긴급 키 ⌃⌥⌘B |
| 64 | 시작 인자 오류 |
| 130, 143 | SIGINT, SIGTERM |

종료 순서: restore(마지막 restore 뒤 썼으면, `detach` 제외) → 이유 사건 한 줄 → 종료 코드.

## 3. 기록 `events.csv`
형식 규칙(time, LF, 바로 저장, 숫자 표기)은 `b-engine-prototype.md` §1.3과 같다. BrightMeter `captures.csv`, probe `watch.csv`와 `time`으로 잇는다.

| 열 | 내용 |
|---|---|
| `time` | ISO 8601, 밀리초, 지역 시간대 |
| `event` | `start`, `write`, `reject`, `readback`, `confirm`, `unconfirmed_revert`, `overwritten`, `unstable_skip`, `restore`, `restore_check`, `detach`, `sample`(1초마다), `status`, `note`, `extend`, `timeout`, `hotkey`, `signal`, `quit`, `error` |
| `stage` | 1–3 |
| `key` | 명령이 요청한 키(`level`·`cap`). 없으면 빈 칸 |
| `requested_nits` | 요청한 값 |
| `level_nits`, `cap_nits` | 그 줄을 쓰는 순간 다시 읽은 값. 읽지 못하면 빈 칸 |
| `original_level_nits`, `original_cap_nits` | 원래 값(덮어쓰기 감지 때 갱신) |
| `display_brightness_cap` | 마지막으로 읽은 `DisplayBrightnessCap` |
| `slider` | 그 순간 슬라이더 위치(0–1) |
| `state` | `idle`(안 씀), `written`(쓰고 미확인), `confirmed` |
| `detail` | 자유 글. `write`는 `status=<kern_return_t>`, `readback`은 요청과 1nit 넘게 다르면 `mismatch ...`, `restore_check`는 `match`/`mismatch`와 값 |

## 4. 시험 순서 (머지 전 화면 확인)
준비: 자동 밝기·True Tone·Night Shift 끔, 슬라이더 16/16, 전원 연결. 다른 터미널에서 `probe watch`. direct-lab 터미널은 화면 오른쪽 절반. BrightMeter 포화 확인과 반복 오차 기준을 미리 찍어 둔다.

| 단계 | 하는 것 | 통과 조건(사용자 판단) |
|---|---|---|
| ① | `level 580` → 다시 읽기 확인 → 눈으로 어두워졌는지 → Enter → `restore` | 다시 읽기 580, `restore_check` 일치 |
| ①-복구 | `level 580` → `detach` → 밝기 키 한 번 → 풀리는지. 같은 방식으로 로그아웃, 재부팅을 각각 한 번 | 세 경로 각각 풀림 여부 기록 |
| ② | `level 620` → 다시 읽기, 상한 600에 막히는지 관찰 → `restore` | 기록만(막혀도 실패 아님) |
| ③ | `cap 720` → `level 720` → 원래 ↔ 720을 번갈아 3회 × 3장 → `restore` | 사진 비율이 반복 오차보다 크게 1.2 쪽으로 가는가 |

안전 장치(⌃⌥⌘B, Ctrl+C, 15초, 120초)도 각각 한 번 확인한다. 각 단계 사이에 `events.csv`, `watch.csv`, BrightMeter 기록을 Claude에 넘겨 함께 본다. 기록 위치: 사건 기록 `docs/measurements/d-lab-<날짜>/`, probe 관찰은 저장소 밖.
