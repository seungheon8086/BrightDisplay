# D 엔진과 디스플레이 프리셋 조사 기록: XDR ↔ P3-500, 2026-12-01–02 (#102, #104)

프리셋을 바꾸면 HDR 때 D 엔진이 어떻게 되는지, 프리셋을 코드로 바꿀 수 있는지, 두 프리셋의 색 키가 같은지, 엔진의 headroom 확인(D2)이 어떤 값과 맞는지를 잰 시험 다섯 개를 요약한다. 결정은 `docs/adr/0001-preset-switch.md`에 있다.

환경: MacBookPro18,1, macOS 27.2.1 (26B131). 프리셋은 시험마다 다르다(아래 표).

원본 기록은 저장소에 올리지 않는다.

| 시험 | 때(KST) | 프리셋 | 도구 | 원본 |
|---|---|---|---|---|
| Q1 stay | 12-01 19:59–20:01 | P3-500 | `feat/engine-skip-headroom-check`(1e8609f), `--hdr-policy stay --skip-headroom-check` | `~/bright-data/direct-engine-lab/hdr-Q1` |
| Q2 back-off | 12-01 20:01–20:05 | P3-500 | 같은 도구, `--hdr-policy back-off --skip-headroom-check` | `~/bright-data/direct-engine-lab/hdr-Q2/events.csv` |
| 프리셋 전환 1 | 12-01 20:41–20:43 | XDR ↔ P3-500 | `research/probe-display-preset`(06423b8), `probe preset set` | `~/bright-data/probe-preset/20261201/` |
| 프리셋 전환 2 | 12-01 21:20 | XDR ↔ P3-500 | `probe watch --cbd-ms 250`(0.05초 간격)을 켜 둔 채 `probe preset set` | `~/bright-data/probe-preset/20261201/` (`5-watch.csv`, `5-to-sdr.txt`, `6-to-xdr.txt`) |
| D2 규칙 | 12-02 15:56–15:59 | P3-500(2판) | #104 E6 | `~/bright-data/issue-104/d2-p3500-2/` (비교용 `d2-p3500/`는 실수로 XDR에서 돈 1판) |

## 1. P3-500에서 HDR 재생 (Q1, Q2)

| | Q1 stay | Q2 back-off |
|---|---|---|
| 부스트 | level 500 → 1000, cap 1200 | 같음 |
| HDR 재생 중 level | **1000 그대로** (재생 약 1분) | 재생 표시 뒤 약 0.1초에 `backedOffForHDR`, level 500 |
| macOS 덮어쓰기 | 한 번도 없음 (`overwritten`, `reapplied`, `turnedOff` 없음) | 물러난 동안 macOS가 백라이트를 올리지 않음 (level 500 고정) |
| 잃은 것 | 없음 | 부스트. 재생 약 55초 + 닫은 뒤 약 14초 동안 500nit |
| HDR 영상 | SDR처럼 눌려 보임 | 같음 |
| 끈 뒤 | level 500, `BLNitsCap` 1200 그대로, `resetUnverified` | reset 세 번 모두 `resetUnverified` (level 500, cap 1200) |

- 두 시험 모두 Chrome이 `RequestedHeadroom` 5.0을 요청했고(XDR 프리셋은 16) CoreBrightness `Headroom`도 5.0까지 올랐다. NSScreen headroom은 1.0 그대로, level도 그대로였다. 감지 규칙(둘 중 하나라도 1.5 초과)은 이 프리셋에서도 HDR로 본다(`hdr=1`).
- Chrome이 요청을 놓는 데 닫은 뒤 약 11–12초 걸렸다.
- Q2에서 off 뒤 샘플 한 번만 level 436.6, NSScreen headroom 1.2였고 1초 뒤 500/1.0으로 돌아왔다. 같은 시각에 명령이나 표시가 없고 한 번뿐이라 설명하지 못했다.
- Q1이 끝나고 약 25초 뒤 시작한 Q2는 처음부터 cap 1200이었다. 이 프리셋에서는 흔들기 뒤 macOS가 cap을 다시 쓰지 않아 엔진이 쓴 값이 남는다.

## 2. 프리셋 전환 (프리셋 전환 1·2)

| 단계 | 결과 | 확인까지 | 값 변화 |
|---|---|---|---|
| 목록 | 51칸, 유효 11. 그때 [1] P3-500, 공장 기본 [0] XDR | – | – |
| XDR → P3-500 | 성공, setter true | 177.9ms | level 600 → 500은 +223ms에 끝, BLNitsCap 600 → 500은 +725ms까지 |
| P3-500 → XDR | 성공, setter true | 163.8ms | level 500 → 521(+716ms) → 600(+2219ms). macOS가 약 2초에 걸쳐 올림 |
| 같은 프리셋으로 | "이미 그 프리셋", setter를 부르지 않음 | – | – |

- 1단계(→XDR)는 첫 출력이 덮였거나 그 사이 시스템 설정에서 바뀌어, P3-500 → XDR 첫 전환의 기록은 없다.
- 사용자 관찰: 바꿀 때마다 잠깐 깜빡임. 시스템 설정의 (색) 프로파일은 바뀌지 않음.
- 바꾼 프리셋은 프로세스가 끝나도 유지된다.
- `probe watch`를 켠 두 번째 시험(확인까지 157.5ms, 170.1ms):
  - XDR → P3-500: 한 샘플(0.05초) 안에 level 600 → 500, BLNitsCap 600 → 500, NSScreen headroom 1.2 → 1.0, 잠재 headroom 16 → 5가 모두 바뀐다. 램프 없음. CoreBrightness는 MaxHeadroom 16 → 5, PanelMax 1600 → 500, BrightnessCap 1600 → 500, AvailableHeadroom 3.2 → 1.0이 되고, `Headroom`은 1.0에서 1.2로 약 2초에 걸쳐 올라 1.2에 머문다(NSScreen은 1.0 그대로). RequestedHeadroom은 내내 1.2.
  - P3-500 → XDR: 잠재 headroom 5 → 16은 바로 바뀌고, level과 NSScreen headroom은 약 2.05초에 걸쳐 함께 오른다(level 500 → 600, headroom 1.0 → 1.2, 매 샘플 level ≈ 500 × headroom).
- 첫 시험의 `probe preset set`이 찍은 NSScreen headroom이 2초 동안 안 바뀐 것은 probe 쪽 문제였다. 계속 떠 있는 `watch`에서는 level과 같은 샘플에서 바뀌었다.
- 백라이트 기준이 프리셋마다 다르다. 슬라이더 끝에서 XDR은 level 600, NSScreen headroom 1.2이고, P3-500은 level 500, headroom 1.0이다.
- 전환은 양쪽 방향 모두 BLNitsCap을 다시 쓴다.

## 3. 색 키 비교

프리셋 전환 1에서 두 프리셋의 키를 비교했다. 키 47개 가운데 다른 것은 넷이다.

| 다른 키 | XDR | P3-500 |
|---|---|---|
| `PresetMaxHDRLuminance` | 1600 | 500 |
| `PresetHostMaxPotentialEDRHeadroom` | 16 | 5 |
| 이름 | Apple XDR Display (P3-1600 nits) | Apple Display (P3-500 nits) |
| ID | `58627742a50b43f0bfbab725628fcbc7` | `b090775a2e2444dbb1eee57bfcb0b57a` |

같은 것: 백색점 D65(0.3127/0.329), 감마 2.2, 색 공간, 보정 공간, SDR 최대 500, 슬라이더 최대 500.

측광으로 확인하지는 않았다. 프리셋 키 비교만 했다.

## 4. D2: 엔진의 headroom 확인 (D2 규칙)

NSScreen headroom과 비교할 값을 바꿔 가며, 허용 오차 1%(`headroomTolerance`)로 맞은 샘플 수를 센다.

| 비교 값 | P3-500 | XDR |
|---|---|---|
| `Headroom`만 (옛 규칙) | 147/950 | – |
| `AvailableHeadroom`만 | – | 168/559 |
| `min(Headroom, AvailableHeadroom)` | **948/950** | **555/559** |

- P3-500에서 어긋난 2개는 슬라이더가 움직인 순간(15:59:14)의 한 샘플씩이다. 연속으로 어긋난 적은 없다.
- XDR에서 어긋난 4개는 HDR이 켜질 때 headroom이 오르는 0.5초 동안 연속 3개(250ms 간격)와 HDR을 닫을 때 1개다. 옛 규칙도 이 구간에서 똑같이 어긋난다.
- 옛 규칙은 P3-500에서 부스트 중 1.2 대 1.0, HDR 중 5 대 1.0이라 켜자마자 `headroomMismatch`로 꺼진다. `AvailableHeadroom`만 쓰면 XDR에서 부스트 중 7.09 대 1.2다.
- P3-500 단계별 값:

| 구간 | NSScreen | CB Headroom | CB Requested | CB Available | level / cap (nit) |
|---|---|---|---|---|---|
| 시작 | 1.0 | 1.2 | 1.2 | 1.0 | 500 / 500 |
| 부스트 켬 (15:57:18) | 1.0 | 1.2 | 1.2 | 1.0 | 1000 / 1200 (0.25초 만에) |
| HDR 재생 (15:57:44–15:58:43) | 1.0 | 1.2 → 5.0 (2초 램프) | 5.0 | **1.0** | 1000 / 1200 |
| 탭 닫음 (15:58:43) | 1.0 | 5.0 → 1.2 (2초 램프) | 1.2 | 1.0 | 1000 / 1200 |
| 끔 (15:59:08) | 1.0 | 1.2 | 1.2 | 1.0 | 500 / **1200** (`resetUnverified`) |
| XDR로 전환 (15:59:35) | 1.0 → 1.2 | 1.0 → 1.2 | – | 3.2 | 500 → 600 / 500 → 600 (2초 램프) |

- P3-500의 `AvailableHeadroom`은 PanelMax 500을 SDR 흰색 nit로 나눈 값으로 보인다(슬라이더 0.984에서 SDR 480.5, Available 1.041 = 500/480.5).
- `AvailableHeadroom`은 250ms 주기 값이라 슬라이더가 빠르게 움직일 때 NSScreen(50ms)과 최대 약 2%, 한 샘플씩 어긋났다.
- HDR 탭 닫기 메모(15:58:30)와 Requested가 내려간 시각(15:58:43) 사이가 13초다.
- HDR 감지(`hdr_visible`)는 P3-500에서도 재생 중 1, 닫은 뒤 0이었다.
- 2판 stay: HDR 재생 내내 level 1000, cap 1200, 덮어쓰기 0.
- 1판(XDR에서 실수로 돈 기록): stay로 HDR을 재생하자 macOS가 level을 654로 덮어썼고, 엔진이 다시 쓰려던 값 1575nit가 상한 검사로 막혀 꺼졌다(`writeFailed`, P6). XDR HDR 중에도 `min(Headroom 5.18, Available 3.2) = 3.2 = NSScreen 3.2`로 맞았다.

## 5. 엔진이 남긴 BLNitsCap 1200

P3-500에서 엔진을 끄면 level은 500으로 돌아오지만 `BLNitsCap`은 1200으로 남는다(Q1·Q2·D2 모두). XDR로 전환하면 cap이 정리된다. D2 시험에서 전환 직후 cap이 500.5로 내려왔고, level과 함께 2초 동안 600까지 올라갔다.

## 결론
- P3-500에서는 HDR 재생이 백라이트를 쓰지 않는다. stay는 부스트가 유지되고, back-off는 부스트만 잃는다.
- 프리셋은 코드로 바꿀 수 있고(확인까지 약 0.16–0.18초, 짧은 깜빡임), 바꾼 프리셋은 앱이 끝나도 남는다.
- 두 프리셋은 색 관련 키가 모두 같다. 다른 것은 HDR 최대, EDR 최대 여유, 이름, ID뿐이다. 측광 확인은 하지 않았다.
- D2 비교 값은 `min(Headroom, AvailableHeadroom)`이 두 프리셋 모두 맞는다.
- 엔진이 남긴 cap 1200은 XDR 전환이 정리한다.
