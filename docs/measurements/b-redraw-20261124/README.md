# B 다시 그리기 재시험 기록 (0-6, #26, 2026-11-24)

`overlay-lab`(`Packages/BoostEngines`, PR #28)의 `events.csv` 3개다. 폴더 이름은 실행할 때 `--out`에 준 이름이고, 파일 내용은 원본 그대로다. 결과 해석은 `docs/research/b-engine-prototype.md` §3에 있다.

- 환경: macOS 27.2.1(26B131), MacBookPro18,1. 시험 조건(True Tone, 자동 밝기, 전원 등)은 맞추지 않았다. 육안 확인과 기록용이다.
- 열의 뜻: `docs/research/b-engine-prototype.md` §1.3. `redraw` 열과 `sample`의 `draws=N skipped=M`이 있다.
- 세 실행 모두 `--area left --path metal`(기본 나머지: match, multiply, root, immediate, inset 0). 터미널은 화면 오른쪽 절반, 왼쪽 절반에는 내용이 있는 창을 두었다.

## 실행 목록

| 폴더 | 시각(11-24) | `--redraw` | 친 명령 | 본 것(사용자) | 다시 그린 횟수(`sample`) | 종료 |
|---|---|---|---|---|---|---|
| redraw-check-1 | 15:06–15:07 | continuous | k 1.25, k 2, off, ⌃⌥⌘B | 흰 면만, 밑의 창이 전혀 비치지 않음(대화로 알림, `note` 없음) | 초당 약 74–79(건너뜀 41–47). 15:07:00–02에 3초 동안 0 | 3 |
| redraw-once-1 | 15:14–15:16 | once | k 1.25, note white(켠 뒤 약 6초), note white(약 88초), k 2, note white(약 4초), off, ⌃⌥⌘B | 흰 면 | 값을 바꿀 때 1 | 3 |
| redraw-burst-1 | 15:16–15:18 | burst | k 1.25, note white(약 3초), note white(약 94초), k 2, note white(약 3초), note white(약 17초), off, ⌃⌥⌘B | 흰 면 | 바꾼 뒤 0.5초에 약 40, 그 뒤 초당 3–4 | 3 |

- `redraw-check-1`은 코드 PR 머지 전 화면 확인(#26 Claude 제안 7)을 겸했다.
- `redraw-burst-1`은 앞 실행을 끈 지 약 16초 뒤에 켜서, 시작 때 NSScreen current가 1.78이었다(끈 뒤 약 15초 남는 현상, b-engine-prototype §2.3).
