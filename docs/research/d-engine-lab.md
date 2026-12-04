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

## 5. R4 화면 시험 결과 (2026-11-24 21:00–21:59)
기록: `docs/measurements/d-lab-20261124/`(`events.csv` 13개, 실행 목록). `Brightness_Scale`, 밝기 키 뒤의 값 변화, CoreBrightness 값은 같은 시간의 `probe watch` 기록(저장소 밖)에서 읽었다. 빛은 사용자가 눈으로 본 것만 있다. 카메라 측정(③)은 아직 없다(§5.5).

### 5.1 하지 않은 것
- G(재부팅 뒤 복구)와 F의 로그아웃은 하지 않고 보류했다(사용자 결정). 안전 장치는 충분히 확인됐고, 앞으로 남는 값은 원래보다 밝은 쪽이라 남아도 덜 위험하다는 이유다. E·F에서 "슬라이더가 처음 바뀌면 풀린다"는 답이 나왔다.
- ③의 사진 측정(원래 ↔ 720, 3회 × 3장)은 아직 하지 않았다.

### 5.2 결과

| 확인 | 실행 | 결과 |
|---|---|---|
| 레벨 쓰기를 받는가 | A, B, C, D2, E, F | 받는다. 모든 쓰기 `status=0`, 다시 읽기 = 요청 |
| 낮추기의 빛 | A | 580(−3.5%)은 못 느낌, 480(−20%)은 어두워짐 |
| restore(슬라이더 흔들기) | A, B, C, D2, H, I, I2 | 매번 약 1초 안에 macOS 값으로. 흔드는 중간 레벨 576.6 = 슬라이더 0.984375의 nit 480.5 × 1.2(`macos-brightness-observations.md` §1 식) |
| 15초 미확인 자동 되돌림 | B, I | 15.0초에 restore, match |
| 120초 자동 종료 | B | 코드 2 |
| Ctrl+C | D → D2 | D(PR #37 빌드)는 무시됨. #38 뒤 D2에서 restore match, 코드 130 |
| ⌃⌥⌘B | C2, C3, C3b | C2·C3는 쓰기가 모두 거부돼 키만 확인(코드 3). **C3b에서 쓴 상태(400, 확인함) → ⌃⌥⌘B → restore → 코드 3** |
| `detach` 뒤 남는가 | E, F | 480이 E는 `detach` 뒤 23초(쓰기 뒤 56초), F는 `detach` 뒤 14초(쓰기 뒤 36초) 동안 그대로. 덮어쓰기 없음 |
| `detach` 뒤 풀리는 방법 | E, F | 밝기 키. 슬라이더가 처음 바뀌는 순간 macOS가 **480이 아니라 자기 값 600에서** 움직인다(첫 레벨 E 583.2, F 593.0). 사용자: "2번 누르니 풀린 것 같다" |
| ② 상한 위로 레벨 | H | cap 600인 채 620·700 모두 받음(다시 읽기 620, 700). `Brightness_Scale` 65946 → 65959 → 66011. **눈으로 변화 없음** |
| ③ 상한만 올리기 | I | cap 720 받음(다시 읽기 720). `Brightness_Scale` 그대로, 눈으로 변화 없음. cap 1000·800은 ±25% 규칙으로 거부 |
| ③ 상한 + 레벨 | I2 | cap 720 → level 720 모두 받음. `Brightness_Scale` 66024. **눈으로 "유의미하게 밝아짐"**. 29초 동안 덮이지 않음 |
| `restore_check` | A, C3b, I2 | mismatch 세 번: 598.69 → 600, 435.03 → 436.46, 597.81 → 600(§5.3의 4) |
| 그 밖의 값 | 전체 | headroom 1.2, `DisplayBrightnessCap` 1600 그대로. `AppleARMBacklight` `BrightnessMilliNits`는 쓰기·restore 동안 그대로(실시간 값이 아님, 0-2와 같음) |

- F의 `detach` 뒤 21:51:37–39에 슬라이더가 1.0인 채 레벨·상한이 600 → 500으로 2초 동안 내려가고, 21:51:57–59에 다시 600으로 올라왔다(`probe watch`). 원인은 모른다. 사용자 조작이었는지 확인하지 않았다.

### 5.3 알게 된 것 (가설)
아래는 모두 눈으로 본 것과 IORegistry·CoreBrightness 값에서 끌어낸 가설이다. 빛의 양은 ③ 측정으로 확인해야 한다.

1. **실제 밝기 천장은 `BLNitsCap`이다(가설, 강함).** cap 600 + level 700은 `Brightness_Scale`이 66011로 올라도 눈으로 변화가 없었고, cap 720 + level 720(66024)은 밝아졌다.
2. **`Brightness_Scale`은 요청받은 레벨을 따르는 값이고 실제 출력이 아니다(가설).** 근거는 1과 같다. "DCP가 값을 받았다"는 간접 증거로는 쓰되, 출력 지표로는 쓰지 않는다.
3. **CoreBrightness는 쓴 값을 모른다.** I2의 720 동안 `DisplayNitsKey` 500, `BrightnessLimit` 600, EDR headroom 1.2가 그대로였다. 부스트 상태는 IORegistry에서 읽어야 한다. HDR 영상에서 macOS가 SDR을 여전히 500nit로 알고 headroom을 계산할 수 있다(가설, `d-engine-public.md` 4.2와 연결).
4. **`restore_check` mismatch는 "원래 값"을 macOS가 값을 움직이는 도중에 잡아서 생긴다.** 세 번 모두 restore 뒤 값이 macOS의 정상 값이었다. R5에서는 원래 값을 잡을 때 안정될 때까지 기다리거나 비교에 허용 오차를 둔다(설계 결정).
5. **쓴 값은 다음 슬라이더 변화까지 남고, 첫 변화에서 macOS 자기 값으로 돌아간다.** E·F 두 번 같았다. restore(한 칸 내렸다 올리기)가 되는 원리와 같다. `d-engine-public.md` 4.3(리셋 정책)과 P5의 근거다. 슬라이더 맨 위에서 "위" 키는 변화를 만들지 않는 것으로 보인다(확인 필요).
6. **restore는 상한도 macOS 값으로 되돌린다.** I에서 cap 720 뒤 restore마다 cap이 600으로 돌아갔다. 부스트를 다시 걸 때마다 상한과 레벨을 둘 다 다시 써야 한다.
7. macOS가 직접 움직일 때 `BLNitsCap` ≈ max(레벨, 500)이다(가설, E·F·I2의 밝기 키 구간). `direct-lab`이 레벨만 쓸 때는 상한이 그대로다.
8. ±25% 규칙 때문에 원래 600에서 상한은 750까지만 쓸 수 있다. 1000nit(200%)까지 가려면 R5에서 단계적으로 쓰거나 규칙을 바꿔야 한다(설계 결정).

### 5.4 운영 교훈
- 종료 코드는 실행 줄 끝에 `; echo "종료 코드 $?"`를 붙여 본다. 따로 치면 다른 명령이 끼어 틀린 값이 나온다(C3).
- 단계 ③은 `cap` 다음에 **`level`도 써야** 밝아진다(I). 각 쓰기마다 15초 안에 Enter.
- 시작 화면에서 슬라이더가 1.0인지 먼저 본다. D·C2·C3가 1.0이 아닌 곳에서 시작해 쓰기가 거부됐다.
- 시험 수가 많으면 피로가 쌓인다. 확인된 안전 경로는 다시 하지 않고, 남은 시험은 목적(밝게 하기)에 맞춰 줄인다.

### 5.5 ③ BrightMeter 측정 (예정)
슬라이더 16/16에서 원래 ↔ (cap 720 + level 720)을 3회 × 3장 찍어, 사진 비율이 반복 오차보다 크게 1.2 쪽으로 가는지 본다. 기준 사진은 11-24 19:35에 찍었다. 분석은 사용자가 하고, 결과가 오면 이 절에 더한다.

## 6. `direct-engine-lab` (R5 실측, #46)
구현: `Packages/BoostEngines/Sources/direct-engine-lab`. R5의 `DirectEngine`(PR #45)을 실제 화면에서 켜고 끄는 도구다. 엔진의 public API(`probe`, `apply`, `reset`, `onEvent`, `modelSupport`)만 쓰고, 레벨·cap·슬라이더 쓰기는 모두 엔진이 한다. 도구는 읽기만 한다. 엔진 동작(계산, 램프, 덮어쓰기·HDR·자동 밝기 대응, 흔들기)은 `DirectEngine.swift` 맨 위 주석에 있다.

### 6.1 안전 수칙
- 밝기를 바꾼다. 사용자가 화면을 보며 직접 실행한다. Claude Code는 빌드와 테스트만 한다.
- 안전 장치(모두 reset 후 종료):
  1. 자동 종료: 마지막 명령(빈 줄 포함) 뒤 120초. 고정값이다.
  2. 긴급 키 ⌃⌥⌘B
  3. Ctrl+C(SIGINT), SIGTERM
  4. 표준 입력 EOF(Ctrl+D), `quit`, 기록 쓰기 실패
- 모든 종료 경로: `reset()` → 흔들기가 끝날 때까지 런 루프를 돌리며 기다림(보통 약 1초, 관계식이 틀려 두 번 흔들면 약 2초, 최대 3초) → 이유 사건 한 줄 → 종료 코드. 쓴 적이 없으면 흔들지 않으므로 바로 끝난다.
- 기다리는 동안 Ctrl+C·SIGTERM·⌃⌥⌘B가 한 번 더 오면 기다리지 않고 바로 끝낸다. 이때 슬라이더가 1/64 내려간 채 남을 수 있다(원래보다 어두운 쪽). 밝기 키를 한 번 누르면 풀린다.
- `kill -9`와 크래시는 되돌릴 수 없다. 아래 순서로 복구한다.

#### 화면이 안 보일 때 (이 순서)
1. ⌃⌥⌘B
2. 터미널을 보지 않고 `off`를 치고 Enter (또는 `quit`)
3. Ctrl+C
4. 120초 기다림(자동 종료)
5. 밝기 키 위·아래 한 번씩(슬라이더가 처음 바뀌면 macOS 자기 값으로 돌아간다, §5.3의 5)
6. 로그아웃(⌥⇧⌘Q)
7. 전원 버튼을 길게 눌러 끈다

### 6.2 실행

```sh
cd Packages/BoostEngines
swift run direct-engine-lab --native-max 500
swift run direct-engine-lab --native-max 500 --out ~/bright-data/direct-engine-lab/M1; echo "종료 코드 $?"
swift run direct-engine-lab --native-max 500 --hdr-policy stay   # #102 시험: HDR이 보여도 물러나지 않음
swift run direct-engine-lab --native-max 500 --hdr-policy stay --skip-headroom-check   # #102 SDR 프리셋 시험: headroom 일치 확인도 끔
swift run direct-engine-lab --native-max 500 --switch-preset   # #104: 켤 때 XDR → P3-500, 끌 때 되돌림(원래 프리셋 ID는 메모리에만 적음)
```

| 인자 | 값 | 기본값 | 뜻 |
|---|---|---|---|
| `--native-max` | nit | (필수) | `DirectEngineConfiguration.nativeMaxNits`(N100). 범위 검사(0 < N100 < 1000)는 엔진 `probe()`가 한다 |
| `--follow-auto-brightness` | 없음(플래그) | 끔 | `followsSystemAutoBrightness = true` |
| `--skip-headroom-check` | 없음(플래그) | 주지 않음(= 일치 확인함) | `checksHeadroomAgreement = false`. **#102 SDR 프리셋 시험용이고 앱은 쓰지 않는다.** 켜면 NSScreen·CoreBrightness headroom 일치 확인(D2) 없이 NSScreen 값만 쓴다(불일치를 세지 않고 `headroomMismatch`로 끄지 않는다). NSScreen 값이 틀려도 막을 장치가 레벨 절대 상한 1200뿐이다. `--hdr-policy`·`--follow-auto-brightness`와 따로 쓴다 |
| `--hdr-policy` | `back-off` 또는 `stay`(소문자 그대로) | `back-off` | HDR 대응. `back-off`는 앱과 같다(HDR이 보이면 물러나고 3초 안 보이면 다시 올림). `stay`는 HDR이 보여도 물러나지 않는다. **`stay`는 #102 시험용이고 앱 동작과 다르다.** **XDR 프리셋(와 프리셋을 모를 때)의 정책(`makeHDRPolicy`)만 바꾼다.** SDR·그 밖의 프리셋의 정책(`makeSDRPresetHDRPolicy`)은 늘 기본(`StayWhileHDR`)이다(#104). `--follow-auto-brightness`와 따로 쓴다. 고른 값은 `start` 줄 `detail` 끝에 `hdr_policy=…`로 남는다 |
| `--switch-preset` | 없음(플래그) | 주지 않음 | `switchesPresetWhileBoosting = true`, 저장소는 `InMemoryPresetRestoreStore`(#104). 부스트를 켤 때 XDR 프리셋을 SDR 프리셋(P3-500)으로 바꾸고 끌 때 되돌린다. **저장소가 메모리뿐이라 lab이 죽으면 되돌리지 않는다.** 시작할 때 이 경고와 되돌리는 명령(`swift run probe preset set <XDR ID>`)을 터미널에 보여 준다. XDR ID는 lab이 시작할 때 보여 주고 `probe preset list`로도 볼 수 있다. `start` 줄 `detail`에 `switch_preset=0\|1 preset=xdr\|sdr\|other`가 남는다 |
| `--pretend-model` | 기종 식별자(예: `Mac17,6`) | 주지 않음(이 Mac의 식별자) | 엔진이 읽는 기종 식별자만 덮어쓴다. 프리셋 짝과 나머지 probe는 이 Mac 그대로다. 앱은 쓰지 않는다 |
| `--out` | 폴더 | `~/bright-data/direct-engine-lab/<YYYYMMDD-HHMMSS>/` | `events.csv`를 쓸 폴더. 이미 있으면 덮어쓰지 않고 종료 |

모르는 인자, 틀린 값(`--hdr-policy`는 `back-off`·`stay` 밖의 값이나 대문자 포함, `--skip-headroom-check`·`--switch-preset`에 값을 붙인 것), 값 빠짐, 같은 인자 두 번, `--native-max` 없음은 거부한다(코드 64).

시작: `events.csv` 만들기 → ⌃⌥⌘B·신호 등록 → `probe()`(읽기만, `DisplayBrightnessCap` 읽기에 약 1초). available이 아니면 이유(케이스 이름과 한국어 문장)를 보여 주고 `error` 한 줄을 쓴 뒤 아무것도 쓰지 않고 종료한다(코드 1). available이면 기종 지원 수준(`supported`/`experimental`)을 보여 주고 명령을 받는다.

### 6.3 명령
명령 이름은 대소문자를 가리지 않는다. 해석할 수 없는 줄은 무시하고 `error`로 기록한다(자동 종료 시계는 그대로).

| 명령 | 하는 일 | 사건 |
|---|---|---|
| `nits <n>` | `apply(targetNits: n)`. N100 ≤ n ≤ 1000만 받고, N100은 끔이다. 거부되면 오류 케이스 이름(예: `targetOutOfRange(1200.0)`, `unavailable.sliderNotAtTop`)과 한국어 문장을 보여 준다 | `command` 또는 `reject` |
| `off` | `reset()`. 쓴 적이 있으면 약 1초 흔든다. 저장소에 원래 프리셋이 있으면 되돌리기가 먼저라 몇 초 더 걸린다 | `command` |
| `release` | `release()`. 앱의 보통 끄기와 같다(#97): 램프로 macOS 100% 값까지 내려오고, 확인되면 흔들지 않는다. 저장소에 원래 프리셋이 있으면 램프가 끝난 뒤에 되돌린다(#104). `off`는 비상 경로 `reset()`이라 둘을 따로 잴 수 있다 | `command` |
| `status` | 엔진 상태(켜짐·목표, HDR로 물러남, 되돌리기·흔드는 중)와 마지막 스냅숏 값을 한 줄로. 값 뒤에 ` \| 프리셋 XDR 프리셋`(전환 중이면 `(전환 대기 중)`)이 있고, 끝에 ` \| HDR 정책 back-off`/`stay`(`--skip-headroom-check`를 줬으면 그 앞에 ` \| headroom 확인 끔`) | `command` |
| `xdr on`, `xdr off` | `setXDR(enabled:)`. 메뉴의 XDR 토글과 같다(#104). 프리셋을 모르거나 그 밖의 프리셋이면 아무것도 하지 않고 알린다. 결과는 엔진 사건(`presetSwitched`, `presetSwitchUnconfirmed`)으로 나온다 | `command` |
| `preset` | `presetKind()`(`xdr`·`sdr`·`other`·모름)를 보여 준다 | `command` |
| `note <글>` | 기록에 메모 | `note` |
| `extend`, 빈 줄 | 자동 종료 시계를 처음부터 | `command` |
| `quit` | reset 후 종료 | `quit` |

종료를 기다리는 동안에는 명령을 받지 않는다. 종료(`quit`, Ctrl-C, 긴급 해제)는 `reset()`을 부르므로, 저장소에 원래 프리셋이 있으면 프리셋 되돌리기와 흔들기가 끝날 때까지 기다렸다가 끝낸다(최대 12초: 3초 × 2 + 안정 대기 2.5초 + 흔들기 약 1초). 기다리는 동안 무엇을 기다리는지 한 줄 보여 준다.

### 6.4 종료 코드
direct-lab(§2)과 같은 표다: 0 `quit`·EOF·도움말, 1 시작 실패(기록 파일, 긴급 키, probe 사용 불가)·기록 쓰기 실패, 2 자동 종료, 3 ⌃⌥⌘B, 64 시작 인자 오류, 130·143 SIGINT·SIGTERM. 기다리는 중 두 번째 신호·긴급 키로 끝나면 두 번째 것의 코드다.

### 6.5 기록 `events.csv`
형식 규칙(time, LF, 바로 저장, 숫자 표기, 빈 칸)은 §3 direct-lab과 같다. 참·거짓은 `1`/`0`이다.

| 열 | 내용 |
|---|---|
| `time` | ISO 8601, 밀리초, 지역 시간대 |
| `event` | `start`, `command`, `reject`, `sample`(1초마다), `note`, 엔진 사건(`DirectEngineEvent` 케이스 이름 그대로: `backedOffForHDR`, `resumedAfterHDR`, `osCapLimited`, `overwritten`, `reapplied`, `autoBrightnessActive`, `turnedOff`, `resetUnverified`, `presetSwitched`, `presetSwitchUnconfirmed`), 종료 사건(`quit`, `timeout`, `hotkey`, `signal`, `error`) |
| `target_nits` | 명령이 요청한 값(`command`·`reject`), 또는 켜져 있을 때의 목표 |
| `level_nits`, `cap_nits` | `IOMFBBrightnessLevel`, `BLNitsCap` |
| `screen_headroom` | NSScreen `maximumExtendedDynamicRangeColorComponentValue` |
| `cbd_headroom`, `cbd_requested_headroom` | CoreBrightness `EDRState.Headroom`, `RequestedHeadroom` |
| `display_brightness_cap` | CoreBrightness `DisplayBrightnessCap` |
| `slider` | 슬라이더 위치(0–1) |
| `hdr_visible` | 스냅숏의 HDR 판단(`HeadroomThresholdDetector`) |
| `auto_brightness` | macOS 자동 밝기 |
| `detail` | 자유 글. `start`는 `pid=… probe=… support=… native_max=… follow_auto_brightness=… switch_preset=0\|1 preset=xdr\|sdr\|other out=… headroom_check=1\|0 hdr_policy=back-off\|stay`(`hdr_policy`는 항상 끝, `headroom_check=0`이 `--skip-headroom-check`). 엔진 사건은 연관값(예: `capNits=1200.0`, `sliderBelowTop`, `level=600.0 cap=600.0`, `to=sdr`, `target=xdr`, 끈 이유 `presetSwitchFailed`·`presetChangedOutside`), `sample`은 `source=engine`/`source=direct`, 종료 사건은 이유와 되돌리기·흔들기 기다림 결과 |
| `cbd_effective_headroom` | (#104, 맨 뒤 열) `min(Headroom, AvailableHeadroom)`. D2가 NSScreen 값과 비교하는 값(위 "D2 새 규칙"). 꺼져 있을 때는 빈 칸 |
| `preset` | (#104, 맨 뒤 열) 줄을 쓰는 순간의 프리셋 종류 `xdr`·`sdr`·`other`. 읽지 못하면 빈 칸 |

- 엔진이 켜져 있으면(스냅숏 소스가 돌면) 엔진이 받는 스냅숏을 그대로 쓴다. 도구용 `DirectSystem`(`RecordingDirectSystem`)이 엔진의 스냅숏 소스를 감싸 같은 스냅숏을 도구에 먼저, 그다음 엔진에 넘긴다. 주기 읽기를 하나 더 돌리지 않는다. 0.25초 스냅숏 중 1초에 하나를 `sample`로 쓰고, 다른 사건 줄에는 마지막 스냅숏 값을 쓴다. CoreBrightness 값은 1초마다 읽은 값이라 최대 약 1초 늦다.
- 꺼져 있으면 도구가 1초마다 레벨·cap·슬라이더·NSScreen headroom만 직접 읽는다(CoreBrightness는 읽지 않는다). 나머지 열은 빈 칸이다. 흔드는 동안의 값도 이렇게 남는다.

### 6.6 측정 순서 (사용자, 머지 뒤)
- 준비: 자동 밝기·True Tone·Night Shift 끔, 전원 연결, 슬라이더 16/16, `white.png`(overlay-lab 패턴) 전체 화면, 다른 터미널에서 `probe watch`, BrightMeter는 기준 사진과 같은 설정
- `swift run direct-engine-lab --native-max 500 --out ~/bright-data/direct-engine-lab/M1`
- `off`(100%) ↔ `nits 1000`(200%)를 3회 번갈아, 각 상태 BrightMeter 3장
- (선택) 관찰: 밝기 키 한 번(덮어쓰기·다시 적용 또는 `sliderBelowTop`), HDR 영상 재생(물러남·다시 올림), `resetUnverified`가 없는지
- 완료 기준(#46): 200%/100% 흰색 비율 2.0 ± 반복 오차, R/G·B/G가 반복 오차 안. 결과는 `docs/measurements/`와 이 절에 적는다
- N100 500은 R4의 `DisplayNitsKey` 관찰값을 잠정으로 쓴다

## 7. R5 화면 확인 결과 (2026-11-25 20:32–20:38)
기록: `docs/measurements/d-engine-20261125/`. 순서는 §6.6의 앞 단계(화면 확인, 안전 경로)다.

### 7.1 하지 않은 것
- BrightMeter 측정(§6.6, #46 완료 기준 3). 셔터음을 낼 수 없는 환경이라 M1은 시작 직후 멈췄다. **2026-11-25 사용자 결정으로 R5에서는 측정을 생략한다.** 그래서 200%에서 SDR 흰색이 실제로 1000nit(100%의 2배)인지, 부스트가 색(R/G·B/G)을 바꾸지 않는지는 빛으로 확인하지 않았다. 레벨 = 목표 × headroom은 macOS 관계식(R4 가설)과 레지스트리 값으로만 맞다는 것을 봤다. 측정할 수 있는 여건이 되면 §6.6 순서를 그대로 쓴다.
- 밝기 키, HDR 영상 관찰(§6.6 선택)

### 7.2 결과
| 확인 | 결과 |
|---|---|
| probe | available, `supported`(MacBookPro18,1). `DisplayBrightnessCap` 1600 |
| 레벨 = 목표 × headroom (Q1) | headroom 1.2에서 600 → 720, 800 → 960, 1000 → 1200. 계산과 같다 |
| cap (Q2, D3) | min(1200, 1600) = 1200을 한 번 쓰고 레벨만 바뀌었다. `osCapLimited` 없음 |
| 범위 밖 (D1, P6) | `nits 1200`은 `targetOutOfRange(1200.0)`로 거부, 엔진이 꺼지고 600/600으로 돌아왔다 |
| 램프 (Q2) | `watch-A.csv`(50ms 간격)에서 960까지 약 0.25초 동안 단계적으로 올랐다 |
| reset (D4, P5) | `off`·종료 뒤 약 1초에 600/600. 관계식 `BLNitsCap` ≈ max(레벨, N100)이 맞아 `resetUnverified` 없음 |
| 종료 경로 | Ctrl+C 코드 130, ⌃⌥⌘B 코드 3, `quit` 코드 0. 쓴 뒤에는 흔들기가 끝날 때까지(1.00초) 기다리고 끝났다 |
| 엔진 사건 | 네 실행 모두 없음 |

사용자가 눈으로 본 것: `nits 600`, `800`, `1000` 모두 눈으로 확인할 수 있을 만큼 충분히 밝아졌다. #46 완료 기준 2를 채운다.

### D2 새 규칙: `AvailableHeadroom` (#104, 2026-12-02)
`RequestedHeadroom`처럼 CoreBrightness `EDRState`에 있는 `AvailableHeadroom`을 더해, D2는 `min(Headroom, AvailableHeadroom)`을 NSScreen headroom과 비교한다(`DirectEngine.headroomAgrees`, 값은 `DisplaySnapshot.cbdEffectiveHeadroom`). 근거는 `d2-p3500` 측정이다: P3-500에서 NSScreen 1.0, `Headroom` 1.2, `Available` 1.0이라 옛 규칙은 147/950만 맞았고 새 규칙은 948/950이 맞았다. XDR(NSScreen 1.2, `Headroom` 1.2, `Available` 7.09)은 555/559로 옛 규칙과 같다. `Available`이 없거나 0 이하면 `Headroom`만 쓴다(옛 규칙). 허용 오차 1%와 연속 3번 한도는 그대로다. 이 열의 위치는 아래 CSV 열 표에 있다.

### 7.3 알게 된 것
1. **첫 쓰기가 CoreBrightness 읽기를 기다린다.** `nits` 뒤 첫 쓰기까지 B-hotkey에서 약 0.3초였다(명령 20:35:02.587, 첫 레벨 변화 02.880). probe()에서 읽은 `DisplayBrightnessCap`이 3초보다 오래돼, 엔진이 주기 읽기의 첫 CoreBrightness 결과를 기다렸다(`DirectEngine.maxCapAge`). 앱은 probe를 시작할 때 한 번만 하므로, 처음 켤 때마다 이만큼 늦는다. NFR-6(100ms)과 맞지 않아 앱 연결 때 정한다.
2. **흔들기 때 잠깐 어두워진다.** reset의 첫 단계(슬라이더 −1/64)에서 레벨이 약 577nit로 약 0.45초 내려갔다가 600으로 돌아왔다(`watch-A.csv` 20:35:07.176 → 07.626).
3. 부스트 중 NSScreen headroom과 CoreBrightness `Headroom`·`RequestedHeadroom`은 내내 1.2였다. D가 레벨을 써도 macOS가 보는 headroom은 바뀌지 않았다(R4 가설 3과 같다). HDR 감지 값이 D 쓰기로 흔들리지 않는다는 뜻이다.
4. **엔진이 꺼진 동안 headroom이 1.0으로 내려간 구간이 있었다.** M1(엔진을 켜지 않음)에서 20:37:26–20:37:51 동안 슬라이더는 1.0 그대로인데 NSScreen headroom이 1.2 → 1.0, 레벨·cap이 600 → 500으로 함께 내려갔다가 돌아왔다. 레벨 = SDR 500 × headroom 관계가 그대로 보인다. 사용자 기억으로는 이때 Space를 옮겨 다녔다. 1.2를 요청하던 무언가(무엇인지는 모름, `hdr-signal-results.md` 1)가 다른 Space로 가며 사라진 것으로 보인다(추론). 다시 볼 때는 Space를 옮기며 `probe watch`로 headroom을 본다. headroom이 1.0일 때 D는 레벨 = 목표 × 1.0을 쓰므로, 200%에서 레벨 1000이 되고 SDR 흰색은 그대로 1000nit여야 한다(가설). 측정 때 headroom이 1.2인지 1.0인지에 따라 같은 200%에서 레벨이 달라지므로, 측정 기록에서 함께 본다.


## 8. R6 C1 결정: 앱 연결에서 받아들인 것 (2026-11-25)
메뉴바 앱이 D 엔진을 쓰기 시작하면서(`Packages/AppIntegration`) §7.3의 두 가지를 이렇게 정했다. 화면 확인(Issue R6 C1 1–8) 전이라 아래 판단은 **화면 확인으로 다시 본다.**

### 8.1 reset 흔들기의 577nit 깜빡임을 받아들인다 (§7.3-2, Q8)
부스트를 끌 때 흔들기 첫 단계(슬라이더 −1/64)에서 레벨이 600 → 약 577nit로 약 0.45초 내려갔다가 돌아온다. C1에서는 **엔진 흔들기를 고치지 않고 받아들인다.**
- 이유: BoostEngines를 더 고치면 macOS가 작은 변화에 레벨을 다시 쓰는지 다시 시험해야 하고, C1 범위(앱 연결)를 넘는다.
- 확인: 화면 확인 6번에서 끌 때 깜빡임이 거슬리는지 본다. 거슬리면 C2 이후에 흔들기 폭(1/64 → 더 작게)이나 단계 시간을 다시 정한다.
- 앱은 부스트 → 1.0 아래로 갈 때 `[resetBoost, setSystemBrightness(x)]`의 순서를 바꿔 `setSystemBrightness(x)`를 먼저 부른다(`BrightnessActionRunner.reordered`). 엔진의 흔들기가 reset을 부를 때의 슬라이더 위치(1.0)를 기억해 0.5초 뒤 되돌리기 때문이다(§6, `DirectEngine.startWiggle`). 그러면 흔들기가 x 둘레에서 일어난다.
- → #97에서 보통 끄기(키·메뉴로 부스트에서 100% 이하)는 `release()`로 바뀌었다(흔들지 않고 곡선으로 macOS 100% 값까지 내려온다). 비상 경로(긴급 해제, 오류, 앱 종료, 크래시 다음 실행, HDR 물러남)는 그대로 흔든다.

### 8.2 첫 apply 0.3초 지연은 미리 데워 줄인다 (§7.3-1, Q6)
엔진은 `probe()`가 읽은 `DisplayBrightnessCap`을 3초 동안 쓴다(`DirectEngine.maxCapAge`). 앱은 부스트할 것 같은 때 `probe()`를 다시 부른다: 시작, 넘긴 키나 메뉴 슬라이더가 1.0에 닿을 때, 메뉴를 열 때, 깨어날 때. 부스트 중에는 부르지 않고, 1초 안에 다시 부르지 않는다. 대기 중 주기 타이머는 없다(NFR-6).
- 1.0에 3초 넘게 머문 뒤 올리면 여전히 0.3초 늦을 수 있다.
- 앱은 부스트 진입 지연을 로그로 남긴다(`log show --predicate 'subsystem == "AlwaysBrightDisplay" AND category == "Runner"'`의 "부스트 진입 지연"). 메뉴 슬라이더로 100% 아래에서 올라가는 경로는 macOS 램프(0.25–0.3초)와 겹치지 않으려고 슬라이더를 1.0으로 쓴 뒤 0.3초를 기다려 apply하므로, 이 경로의 지연은 이 값이 더해진다.

### 8.3 `restoreSystemValues()` (Q13)
앱이 부스트 중에 크래시하거나 `kill -9`로 죽으면 다음 실행이 되돌린다. 새 실행의 엔진은 `touched == false`라 `reset()`만으로는 흔들지 않으므로, `DirectEngine.restoreSystemValues()`가 `probe()` 뒤 쓴 적이 없어도 흔들기를 시작한다. probe 전에는 아무것도 하지 않는다.

## 9. 블랙박스 기록 보는 법 (#77, Refs #70)
가끔만 나는 엔진 문제(#70)를 재현하지 못해, 앱이 엔진 사건 앞뒤의 값을 스스로 통합 로그에 남긴다. `log stream`이나 `probe watch`를 미리 켜 두지 않아도 된다. 설정 항목은 없고 늘 켜져 있다.

### 9.1 무엇이 언제 남나
| 항목 | 내용 |
|---|---|
| 읽는 때 | 부스트 중에만. 엔진과 같은 간격(0.25초, CoreBrightness 1초). 엔진의 스냅숏이 아니라 블랙박스가 따로 읽는다(읽기만 하고 프레임버퍼·슬라이더에 쓰지 않는다) |
| 들고 있는 것 | 최근 10초치 스냅숏. 평소에는 줄을 쓰지 않는다 |
| 기록을 부르는 사건 | `overwritten`, `turnedOff`(이유 모두), `resetUnverified` |
| 덩어리 | 머리 줄 → 사건 앞 10초(들고 있던 것 전부, 사건 때 한꺼번에) → 사건 뒤 10초(들어오는 대로) → 끝 줄 |
| 이어 붙임 | 뒤 구간 안에 부르는 사건이 또 나면 같은 덩어리에 사건 줄을 넣고, 뒤 구간을 그 사건에서 10초로 늘린다 |
| 부스트가 끝나도 | 열린 뒤 구간은 마저 읽는다(꺼진 뒤 macOS가 무엇을 하는지 보려는 것). 열린 덩어리가 없으면 부스트가 끝날 때 바로 멈춘다. 부스트가 끝난 뒤에 열린 덩어리도 뒤 10초 동안 다시 읽고, 끝나면 멈춘다 |
| 앱이 끝날 때 | 열린 덩어리가 있으면 끝 줄(`앱 종료`)을 쓰고 읽기를 멈춘다 |
| 맥락 줄(`Context`) | Space 바뀜, 앞 앱 바뀜(번들 ID만)을 날 때마다 한 줄. 부스트 중이 아니어도 남고, 덩어리가 열려 있으면 그 안에도 한 줄 들어간다 |
| 엔진 줄 | `headroom 불일치 N번째` 줄이 `info`에서 `notice`로 올라가 디스크에 남는다(범주 `DirectEngine`) |

주의: `resetUnverified`는 reset 흔들기가 끝난 뒤(약 1–2초)에 나므로 부스트가 이미 끝나 있다. 이 사건의 앞 구간은 부스트가 끝날 때까지 읽은 값이고(사건에서 10초 안에 든 것만), 뒤 구간은 사건부터 10초 동안 다시 읽는다. 읽기가 멈춰 있던 동안은 값이 없어서, 앞 구간 마지막 줄과 `+0.00초` 줄 사이에 틈이 있고 상대 시각에 그대로 보인다(예: `-1.75초` 다음 줄이 `+0.00초`).

### 9.2 보는 법
zsh에서는 `log`가 셸 내장 명령과 겹쳐서 `/usr/bin/log`로 쓴다.
```
/usr/bin/log show --predicate 'subsystem == "AlwaysBrightDisplay" AND (category == "BlackBox" OR category == "EngineEvents")' --last 1h --style compact
```

1.0부터 하위 시스템은 `BrightDisplay`이다(이 기록의 명령은 그 전 이름이다).

Space·앞 앱 바뀜까지 같이 보려면 `category == "Context"`를 더한다. `headroom 불일치` 줄까지 보려면 `category == "DirectEngine"`도 더한다(subsystem이 같다).

### 9.3 줄 예
`#N`은 덩어리 번호(앱을 켠 뒤 1부터), 시각은 첫 사건 기준 상대 시각(앞은 `-`, 뒤는 `+`, 초)이다. 없는 값은 `-`다.
```
EngineEvents  엔진 사건 overwritten(level: Optional(1000.0), cap: Optional(1200.0)) → 기록만
BlackBox      블랙박스 #3 사건 overwritten(level: Optional(1000.0), cap: Optional(1200.0)) 앞 구간 41개
BlackBox      블랙박스 #3 -10.00초 level=1200.0 cap=1200.0 screen=1.200 slider=1.000 hdr=0 dbc=1600(0.4초 전) cbd=1.200/1.200(0.4초 전) auto=0(0.4초 전)
BlackBox      …
BlackBox      블랙박스 #3 +0.00초 level=1000.0 cap=1200.0 screen=1.000 slider=1.000 hdr=0 dbc=1600(0.6초 전) cbd=1.000/1.000(0.6초 전) auto=0(0.6초 전)
Context       맥락 Space 바뀜
BlackBox      블랙박스 #3 +0.50초 Space 바뀜
BlackBox      블랙박스 #3 +0.75초 앞 앱 com.apple.Safari
BlackBox      블랙박스 #3 끝: 시간 다 됨, 사건 1개, 뒤 구간 39개
```
줄의 값: `level`·`cap`은 `AppleCLCD2`의 레벨·`BLNitsCap`(nit), `screen`은 NSScreen headroom, `slider`는 macOS 밝기 슬라이더(0–1), `hdr`은 HDR 보임(0/1), `dbc`는 `DisplayBrightnessCap`(nit), `cbd`는 CoreBrightness `Headroom`/`RequestedHeadroom`, `auto`는 자동 밝기(0/1). `dbc`·`cbd`·`auto`는 1초마다 읽는 값이라 괄호에 읽은 지 몇 초 됐는지가 있다. 읽은 값이 오래돼 보이면(예: 1초 넘게) 그 값은 믿지 않는다.

위 줄은 모양을 보이려고 만든 예이고 실측 값이 아니다.

## 10. `direct-lab release-check` (확인 1 자동 실행, Refs #88)
Q12 가(보통으로 부스트를 끌 때 엔진이 레벨·cap을 macOS 100% 값으로 직접 써서 내려오고, 맞으면 흔들지 않음)를 쓰기 전에, **엔진이 macOS 값을 써 둔 상태가 흔들기로 macOS가 다시 쓴 상태와 같은가**를 확인한다. 손으로 하는 순서는 실수가 잦아, 사용자는 실행만 하고 진행·기록·판정은 프로그램이 한다. 근거는 §5·§7의 관찰(엔진이 쓴 값은 슬라이더가 바뀌기 전까지 남고, 슬라이더가 바뀌면 macOS가 자기 값에서 다시 쓴다)이다.

구현: `Packages/BoostEngines/Sources/direct-lab/ReleaseCheck*.swift`. 앱 코드(BoostEngines 라이브러리, AppIntegration, 앱)는 바꾸지 않는다.

### 10.1 실행
```sh
cd Packages/BoostEngines
swift run direct-lab release-check
swift run direct-lab release-check --rounds 5 --out ~/bright-data/direct-lab/my-run
```

| 인자 | 값 | 기본값 | 뜻 |
|---|---|---|---|
| `--rounds` | 1–10 | 3 | 바퀴 수 |
| `--out` | 폴더 | `~/bright-data/direct-lab/release-check-<yyyyMMdd-HHmmss>/` | `events.csv`, `samples.csv`, `summary.txt`를 쓸 폴더. 이미 있으면 덮어쓰지 않고 종료 |

`--stage`는 받지 않는다(단계 ③ 규칙 고정). 모르는 인자, 틀린 값, 같은 인자 두 번도 거부한다(코드 64). 걸리는 시간은 바퀴당 약 13초, 3바퀴면 1분 안팎이고 시작할 때 터미널에 보여 준다. 화면이 잠깐 밝아졌다 돌아온다.

미리 해 둘 것: 전원 연결, 자동 밝기 끔(켜져 있으면 시작하지 않는다). 메뉴바 앱은 켜 둬도 된다(도구가 끄고, 끝나면 다시 켠다). 손쉬운 사용·입력 모니터링 권한은 필요 없다.

### 10.2 시작 전 (하나라도 안 되면 쓰기 전에 종료, 코드 1)
1. direct-lab 시작 절차: 내장 디스플레이 → `AppleCLCD2`와 두 키 읽기 → 기록 파일 → DisplayServices 심볼과 `CanChange` → `corebrightnessdiag`로 `DisplayBrightnessCap`(없으면 종료)과 자동 밝기(켜져 있으면 "시스템 설정 > 디스플레이에서 자동 밝기를 꺼 주세요"로 종료, 못 읽으면 경고만) → ⌃⌥⌘B·신호 등록
2. 메뉴바 앱(`io.github.seungheon8086.AlwaysBrightDisplay`)이 켜져 있으면 `NSRunningApplication.terminate()`. 5초 안에 꺼지지 않으면 종료. 꺼진 뒤 3초 기다린다(앱의 되돌리기 흔들기).
3. 슬라이더에 같은 값을 다시 쓰고 Get으로 확인(§2 시작 조건과 같다). 이 값이 끝에 되돌릴 시작 값이다.
4. 슬라이더가 1.0이 아니면 `setSmoothly(1.0)` 후 1초
5. 화면 잠자기 막기(`IOPMAssertionCreateWithName`, `PreventUserIdleDisplaySleep`)
6. 기준 값 B: 레벨, cap, 슬라이더가 0.5초 동안 안 바뀐 값과 그 순간 `Brightness_Scale`. 5초 안에 안정되지 않으면 종료

### 10.3 한 바퀴 (N번, 바퀴 사이 2초)

| 단계(`phase`) | 하는 일 | 다음 조건 |
|---|---|---|
| `control_down` | 아무것도 쓰지 않은 상태에서 `setSmoothly(15/16)` | 1초 |
| `control_up` | `setSmoothly(1.0)` | 1초. 레벨·cap이 B와 1nit 넘게 다르면 요약 "참고"에 적는다(계속 진행) |
| `boost` | cap → B.cap × 1.2, 그다음 level → B.level × 1.2 | 둘 다 다시 읽기 일치 뒤 2초 |
| `write_back` | level → B.level, 그다음 cap → B.cap (레벨 ≤ cap 유지) | 둘 다 다시 읽기 일치 |
| `hold` | 아무것도 안 함 | 3초 |
| `test_down` | `setSmoothly(15/16)` | 1초 |
| `test_up` | `setSmoothly(1.0)` | 1초 |

- 쓰기 하나는 direct-lab 단계 ③ 경로와 같다: (cap이면 `DisplayBrightnessCap` 다시 읽기) → `DirectWriteRules` 검사(400–1000nit, 원래 값 B ±25%, 레벨 ≤ cap, cap ≤ `DisplayBrightnessCap`) → 0.5초 안정 → 쓰기 → 다시 읽기. 안정 중 값이 바뀌면 `unstable_skip`을 적고 0.5초를 다시 기다린다(5초 넘으면 실패).
- 1.2배가 규칙에 걸리면 규칙 안의 가장 큰 값으로 낮춘다: cap은 B.cap × 1.25, 1000, `DisplayBrightnessCap` 중 작은 값, level은 B.level × 1.25, 1000, 부스트 cap 중 작은 값. 낮췄으면 `summary.txt`에 적는다. B보다 올릴 수 없으면 쓰기 전에 종료.
- 두 목표 값은 16.16 고정소수 눈금으로 내림한다(nit × 65536을 정수로 내림). 프레임버퍼가 16.16으로 저장하므로 눈금 위 값은 쓴 그대로 다시 읽히고, "level ≤ 지금 cap" 검사가 반올림 차이로 걸리지 않는다. 첫 실행(2026-11-30 02:01, `release-check-20261130-020138`)에서 B가 600이 아니라 599.99993896(= 39321596 / 65536)이라, B × 1.2를 그대로 쓰면 다시 읽은 cap(719.99992371)보다 level(719.99992676)이 커서 규칙이 거부했다. 눈금 내림만으로 생긴 차이는 "낮춤"으로 적지 않는다.
- 규칙 거부, 쓰기 거부(`kern_return_t`), 다시 읽기 불일치는 그 바퀴를 실패로 적고 restore 후 종료(코드 1).

### 10.4 안전 장치
- `boost`에서 쓰기 호출까지 간 뒤로 `test_up`이 끝날 때까지는 "쓴 적 있음"이다. `test_up`이 끝나면 macOS가 슬라이더 변화로 자기 값을 다시 쓴 상태라 "쓴 적 없음"으로 돌린다.
- 쓴 적 있음일 때 끝나는 모든 비정상 경로(⌃⌥⌘B, Ctrl+C·SIGTERM, 오류, 기록 실패, 제한 시간)는 restore(§2의 흔들기, δ = 1/64)를 한 번 하고 끝낸다. `control_*` 단계처럼 쓴 적 없음이면 restore하지 않는다. 되돌리지 않고 끝나는 길(`detach` 같은)은 없다.
- 정상으로 끝날 때는 마지막 레벨·cap이 B와 1nit 넘게 다를 때만 restore를 한 번 하고 요약에 적는다.
- 끝내기 순서: restore(필요하면) → 슬라이더를 시작 값으로 `setSmoothly` 후 1초 → 메뉴바 앱을 껐으면 다시 켬 → `summary.txt`와 터미널에 요약 → 종료 사건 → 종료 코드. ⌃⌥⌘B·Ctrl+C·SIGTERM으로 멈추면 restore만 하고 바로 끝낸다(슬라이더 되돌리기·앱 다시 켜기를 하지 않고 요약에 적는다). restore 도중 다시 멈춤 요청이 오면 기다리지 않고 슬라이더를 제자리로 쓰고 끝낸다.
- 제한 시간: 예상 시간 + 60초. 넘으면 위와 같이 끝낸다(코드 2).

종료 코드: 0 끝까지 마침, 1 시작 조건·쓰기 실패·기록 실패, 2 제한 시간, 3 ⌃⌥⌘B, 64 인자 오류, 130·143 SIGINT·SIGTERM.

### 10.5 기록
- `events.csv`: §3과 같은 열. `stage`는 3, `original_*`는 B(재기 전에는 시작 때 읽은 값)다. 단계가 바뀔 때마다 `note` 한 줄(`detail`이 `phase=<단계>`, 바퀴 안이면 ` round=<N>`). 기준 값, 낮춘 값, 앱 끄기·켜기도 `note`로 남는다.
- `samples.csv`: `t_ms,wall,round,phase,level,cap,slider,brightness_scale`. `control_*`·`test_*` 동안은 4ms마다, 나머지는 50ms마다 읽는다. `t_ms`는 시작부터의 단조 시계(ms), `round`는 바퀴 밖이면 빈 칸, `brightness_scale`은 `AppleCLCD2`의 `Brightness_Scale`을 `IORegistryEntryCreateCFProperty`로 읽은 값(읽기만, 없으면 빈 칸).
- 읽기는 메인 큐 4ms 타이머에서 한다(읽기 객체가 메인 스레드용이라). 실제 간격은 요약의 "읽기 간격"(중간값·최대)으로 확인한다.

### 10.6 판정 (`summary.txt`와 터미널에 같은 내용)
바퀴마다 아래 표를 만들고 끝에 결론 한 줄을 쓴다. 기준 값(nit)은 Claude가 정했고 요약에도 적는다.

| 항목 | 계산 | 같음 기준 |
|---|---|---|
| ① 써 둔 값 유지 | `hold` 3초 동안 레벨·cap이 B에서 가장 많이 벗어난 값 | 1nit 안이면 "유지", 아니면 "macOS가 덮어씀". 정보이고 결론에 넣지 않는다 |
| ② 내림 첫 변화 | `setSmoothly`를 부른 뒤 레벨이 처음 바뀐 값과 시각: test와 control | 정보이고 결론에 넣지 않는다. "첫 화면 갱신 시점에 따라 달라짐" |
| ③ 내림 곡선 | level 변화량(끝 값 − 시작 값)의 25·50·75·90%에 처음 닿은 시각(부른 때부터, 맞추지 않음)을 test와 control에서 구해 같은 비율끼리 뺀다. 읽은 두 점 사이에서 목표를 지나면 두 점을 선으로 이어 구한다 | 차이의 최대가 16ms 이하(120Hz 갱신 두 번). `detail` 예: `도달 시각 차이 25% +2 · 50% −4 · 75% +1 · 90% −3ms (최대 4ms, 기준 16ms)`(test − control). 둘 다 1nit 미만으로 바뀌면 "둘 다 안 바뀜"으로 같음, 한쪽만 안 바뀌면 다름, 어느 비율에 닿지 못하면 다름 |
| ④ 내림 끝 값 | 1초 뒤 레벨·cap: test 대 control | 1nit 안 |
| ⑤ 올림 첫 변화·곡선·끝 값 | `*_up`에 ②–④와 같은 계산 | 같은 기준 |
| ⑥ 끝 상태 | `test_up` 뒤 레벨·cap·`Brightness_Scale`: B와 | 레벨·cap 1nit 안, `Brightness_Scale`은 같은 값(둘 다 읽었을 때만 비교) |

- 도달 시각으로 바꾼 이유(2026-11-30): 읽은 값을 유지한 계단 곡선을 부른 시각에 맞춰 비교했을 때도, 첫 변화에 맞추고 control끼리 흔들림을 기준에 넣었을 때도 ③·⑤가 "다름"이었다. 원인은 엔진이 아니라 판정이 macOS 램프의 화면 갱신 단위를 못 견디는 것이었다. macOS 레벨은 약 8ms마다 한 계단(초반 13–19nit)씩 바뀌고 가끔 한 번 건너뛴다. 읽은 값을 유지한 계단끼리 비교하면 갱신 한 번 어긋남이 그대로 최대 차이가 되고, control끼리도 5.5–14.3nit 차이가 난다. 첫 계단 값은 부른 시각과 첫 갱신 사이 간격에 따라 달라지고 test·control 중 어느 쪽이 큰지가 실행마다 뒤집혀서 ②는 정보로 바꿨다. 25·50·75·90% 도달 시각으로 보면 test−control 차이가 두 기록 모두 ±9ms 안이고 control끼리(최대 6ms)와 비슷하다. 기준 16ms는 이 값에 7ms 여유를 둔 것이다. 출처: `release-check-20261130-020918`, `release-check-20261130-215121`(각 3바퀴), 분석은 `Claude outputs/smooth/release-check-results-3.md`.
- 결론: 모든 바퀴에서 ③–⑥이 같으면(①·②는 정보) "가 확인: 엔진이 macOS 값을 써 둔 상태는 흔들기 뒤와 같다". 하나라도 다르면 "다름:"과 바퀴·항목·값. 끝까지 못 돌면 "판정 못 함:"과 이유.
- 결과는 사용자가 실행한 뒤 `docs/measurements/`에 따로 적는다.
