# D 엔진 화면 확인 기록 (R5, #46, 2026-11-25)

`direct-engine-lab`(`Packages/BoostEngines`, PR #48, main ebb7634)의 `events.csv` 4개다. 폴더 이름은 실행할 때 `--out`에 준 이름이고, 파일 내용은 원본(`~/bright-data/direct-engine-lab/`) 그대로다. 결과 해석은 `docs/research/d-engine-lab.md` §7에 있다.

- 환경: macOS 27.2.1(26B131), MacBookPro18,1. 자동 밝기·True Tone·Night Shift 끔, 전원 연결, 슬라이더 16/16. `--native-max 500`(N100 잠정값)
- 열의 뜻: `docs/research/d-engine-lab.md` §6.5. 레벨·cap은 nit다.
- `probe watch` 기록(`watch-A.csv`)은 저장소 밖에 둔다(`~/swift-practice/probe-notes/r5-20261125/`). 20:34:52 이후(B-hotkey)만 들어 있다.
- BrightMeter 사진 측정(C, 완료 기준 3)은 아직 없다. 셔터음을 낼 수 없는 환경이라 하지 못했다.

## 실행 목록

| 폴더 | 시각(11-25) | 친 명령 | 본 것 | 종료 |
|---|---|---|---|---|
| A-check | 20:32–20:33 | nits 600, status, nits 800, status, nits 1000, status, nits 1200(거부), nits 1000, status, off, status, quit | 레벨 720 → 960 → 1200, cap 1200. 1200은 `targetOutOfRange`로 거부되고 엔진이 꺼져 600/600으로 돌아옴. off 뒤 600/600 | 0 |
| B-sigint | 20:34 | nits 800, Ctrl+C | 레벨 960 뒤 흔들기 1.00초, 600/600 | 130 |
| B-hotkey | 20:35 | nits 800, ⌃⌥⌘B | 같음 | 3 |
| M1 | 20:36–20:37 | note, Ctrl+C | 측정 시작 전 중단(셔터음). 엔진을 켜지 않았다 | 130 |

- 네 실행 모두 엔진 사건(`turnedOff`, `resetUnverified`, `overwritten` 등)이 한 번도 없다.
- `DisplayBrightnessCap`은 내내 1600이었다. cap은 min(1200, 1600) = 1200이라 `osCapLimited`도 없다.
- M1에서 20:37:26–51 동안 엔진이 꺼진 채 headroom 1.0, 레벨·cap 500이 된 구간이 있다(`d-engine-lab.md` §7.3의 4). 사용자 기억으로는 그때 Space를 옮겨 다녔다.
