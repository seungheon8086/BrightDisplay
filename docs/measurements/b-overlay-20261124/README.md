# B 시제품 시험 기록 (0-5, 2026-11-24)

`overlay-lab`(`Packages/BoostEngines`, PR #23)의 `events.csv` 20개다. 폴더 이름은 실행할 때 `--out`에 준 이름이고, 파일 내용은 원본 그대로다(gzip 안 함). 결과 해석은 `docs/research/b-engine-prototype.md` §2에 있다.

- 환경: macOS 27.2.1(26B131), MacBookPro18,1. 시험 조건(True Tone, 자동 밝기, 전원 등)은 맞추지 않았다. 육안 확인과 기록용이다.
- 열의 뜻: `docs/research/b-engine-prototype.md` §1.3
- `lab-check-*`(03:15–03:45)는 시험 옵션 열(`filter_on`, `reveal`, `inset`)을 넣기 전 빌드로 돌려서 헤더에 그 세 열이 없다. `white-*`(12:37 이후)에는 있다. 두 묶음을 같은 코드로 읽을 때는 열 이름으로 읽어야 한다.
- `lab-check-4`는 없다(실행하지 않음). 원본 폴더는 `Claude outputs/`에 그대로 있다.

## 실행 목록

| 폴더 | 시각(11-24) | 변형 | 친 명령 | 본 것(사용자) | 종료 |
|---|---|---|---|---|---|
| lab-check-1 | 03:15 | 기본(full) | 빈 줄만 | 켜지 않음(`k` 없음) | 자동 종료(당시 10초), 코드 2 |
| lab-check-2 | 03:32–03:33 | 기본(full) | k 1.25, k 1, k 2, k 1, off, off, Ctrl+C | 흰 면, k 2에서 더 밝음 | 130 |
| lab-check-3 | 03:33–03:34 | 기본(full) | k 1.25, ⌃⌥⌘B | 흰 면 | 3 |
| lab-check-5 | 03:34 | 기본(full) | k 1.25, Ctrl+C | 흰 면 | 130 |
| lab-check-6 | 03:40–03:42 | 기본(full) | k 1.25 | 흰 면 | 자동 종료 120초, 코드 2 |
| lab-check-7 | 03:42–03:45 | 기본(full) | k 1.25 | 흰 면, 2분간 조작 못 함 | 자동 종료 120초, 코드 2 |
| white-1-base | 12:37–12:38 | left | k 1.25, off, Ctrl+C | 흰 면 | 130 |
| white-3-deferred | 12:41 | left, deferred | k 1.25, off, k 2, off, Ctrl+C | 흰 면 | 130 |
| white-2-sublayer | 12:42 | left, sublayer | k 1.25, off, Ctrl+C | 흰 면 | 130 |
| white-4-inset | 12:43 | left, inset 1 | k 1.25, k 2, off, Ctrl+C | 흰 면 | 130 |
| white-5-layer | 12:44 | left, layer | k 1.25, k 2, off, Ctrl+C | 흰 면 | 130 |
| white-0-hotkey | 12:56 | left | k 1.25, note white, off, Ctrl+C | 흰 면(⌃⌥⌘B 누르지 않음) | 130 |
| white-f1-base | 12:56–12:57 | full | k 1.25, k 2, off, note white, Ctrl+C | 흰 면 | 130 |
| white-f2-deferred | 12:57 | full, deferred | k 1.25, off, note white, Ctrl+C | 흰 면 | 130 |
| white-f3-sublayer | 12:57 | full, sublayer | k 1.25, note white, off, Ctrl+C | 흰 면 | 130 |
| white-f4-inset | 12:58 | full, inset 1 | k 1.25, off, note white, Ctrl+C | 흰 면 | 130 |
| white-f5-layer | 12:58 | full, layer | k 1.25, note white, off, Ctrl+C | 흰 면 | 130 |
| white-6-over | 13:05 | left, over | k 1.25, k 2, note ok, quit | 뒤의 내용이 비침 | 0 |
| white-7-hotkey | 13:06 | left | k 1.25, ⌃⌥⌘B | 흰 면 | 3 |
| white-8-kill | 13:06–13:07 | left | k 1.25, (다른 탭) kill -9 | 흰 면이 사라짐 | 기록 없음(SIGKILL) |

- 변형 칸에 적지 않은 값은 기본값이다: metal, match, multiply, root, immediate, inset 0
- `lab-check-*`의 "본 것"은 13:00 무렵 사용자 확인("늘 흰 면이었다")을 반영했다.
- `lab-check-2`에는 터미널에 잘못 친 `echo $?` 한 줄이 `error` 사건(모르는 명령)으로 남아 있다. 오버레이 상태에는 영향이 없었다.
