# D 쓰기 실험 기록 (0-6 R4, #34, 2026-11-24)

`direct-lab`(`Packages/BoostEngines`, PR #37·#38)의 `events.csv` 13개다. 폴더 이름은 실행할 때 `--out`에 준 이름이고, 파일 내용은 원본(`~/bright-data/direct-lab/`) 그대로다. 결과 해석은 `docs/research/d-engine-lab.md` §5에 있다.

- 환경: macOS 27.2.1(26B131), MacBookPro18,1. 자동 밝기·True Tone·Night Shift 끔, 전원 연결. 시작 슬라이더는 실행마다 다르다(아래 표).
- 열의 뜻: `docs/research/d-engine-lab.md` §3. 레벨·상한은 nit(16.16 고정소수를 나눈 값)다.
- `probe watch` 기록(`watch-*.csv`)은 0-6 규칙에 따라 저장소 밖에 둔다(`~/swift-practice/probe-notes/r4-20261124/`). §5의 `Brightness_Scale`, 밝기 키 뒤 값 변화, CoreBrightness 값은 그 기록에서 읽었다.
- BrightMeter 사진 측정(③)은 아직 없다. 하면 이 폴더 또는 `docs/measurements/iphone/`에 더한다.
- A–D는 PR #37 빌드(626d79e + bb455ab), C2 이후는 PR #38 빌드(6ee7647)다. D에서 Ctrl+C가 무시된 문제는 #38에서 고쳤다.

## 실행 목록

| 폴더 | 시각(11-24) | 단계 | 시작 슬라이더 / 레벨 | 친 명령 | 본 것(사용자 `note`·대화) | 종료 |
|---|---|---|---|---|---|---|
| A-stage1 | 21:00–21:02 | ① | 1.0 / 598.69 | level 580, Enter, level 480, restore, quit | 580 차이 없음, 480 어두워짐 | 0 |
| B-timers | 21:03–21:06 | ① | 1.0 / 600 | level 480(확인 안 함) | 15초 자동 되돌림 | 2(120초) |
| C-hotkey | 21:06 | ① | 1.0 / 600 | level 480, Enter, quit | ⌃⌥⌘B 누르지 않음 | 0 |
| D-sigint | 21:10 | ① | 0.8125 / 371.18 | level 480(거부), quit | Ctrl+C 무시됨(대화) | 0 |
| C2-hotkey | 21:28–21:29 | ① | 0.6875 / 270.72 | level 480·200·400(모두 거부), ⌃⌥⌘B | 쓰기 없음 | 3 |
| D2-sigint | 21:29 | ① | 1.0 / 600 | level 480, Enter, Ctrl+C | restore match | 130 |
| C3-hotkey | 21:43 | ① | 0.8125 / 370.95 | level 400(거부), ⌃⌥⌘B | 쓰기 없음. 시험 불성립 | 3 |
| E-detach-key | 21:43–21:44 | ① | 1.0 / 600 | level 480, Enter, detach | 어두워짐, 밝기 키로 풀림 | 0 |
| C3b-hotkey | 21:49–21:50 | ① | 0.875 / 435.03 | level 400, Enter, ⌃⌥⌘B | 쓴 상태에서 restore | 3 |
| F-detach-logout | 21:50–21:51 | ① | 1.0 / 600 | level 480, Enter, detach | 어두워짐, 밝기 키로 풀림(로그아웃 안 함) | 0 |
| H-stage2 | 21:53–21:54 | ② | 1.0 / 600 | level 620, Enter, level 700, Enter, restore, quit | 둘 다 달라진 것 없음 | 0 |
| I-stage3-eye | 21:54–21:56 | ③ | 1.0 / 600 | cap 720(세 번), cap 1000·800(거부), restore, quit | cap만으로는 달라진 것 없음 | 0 |
| I2-stage3-eye | 21:58–21:59 | ③ | 1.0 / 597.81 | cap 720, Enter, level 720, Enter, restore, quit | 720에서 유의미하게 밝아짐 | 0 |

- 종료 칸은 `events.csv`의 마지막 사건이 적은 코드다. C3는 사용자가 친 `echo $?`가 0이었는데, 다른 명령이 사이에 끼었을 가능성이 있다(기록은 3).
- `D-sigint`의 거부 두 개(21:10:42, 45)는 슬라이더를 1.0으로 올린 뒤인데, 원래 값(371.18)이 갱신되지 않아 ±25% 규칙에 걸렸다. 원래 값은 덮어쓰기를 감지할 때만 갱신한다(§2 단계 규칙).
- 잘못 친 명령(`ㅣㄷㅍ디 480`, `leven 400`, `c`, `원래`)은 `error` 사건으로 남아 있다. 상태에는 영향이 없었다.
- `I2-stage3-eye`의 마지막 `quit` 줄은 사용자가 슬라이더를 14/16으로 내린 뒤다.
- G(재부팅 복구)는 하지 않았다. F의 로그아웃도 하지 않았다(보류 결정, `d-engine-lab.md` §5.1).
