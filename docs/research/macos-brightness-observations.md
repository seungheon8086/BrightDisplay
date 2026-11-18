# macOS 밝기 관리 관찰 (0단계 0-1, 0-2)

확인 환경: macOS 27.2.1 (26B131), MacBookPro18,1, 프리셋 Apple XDR Display (P3-1600 nits), 자동 밝기 끔, 2026-11-18

macOS는 슬라이더 위치를 nit로 바꾸는 식을 갖고 있고, 패널로 가는 백라이트 값은 그 nit에 EDR headroom을 곱한 값으로 보인다. True Tone은 HDR에서도 켜져 있고, EDR이 기준으로 삼는 SDR 흰색만 1.3배로 잡는다.

- 도구: `Tools/probe`(PR #9), `/usr/libexec/corebrightnessdiag status-info`, `ioreg`. 모두 읽기만 한다.
- 원본 출력, 관찰 기록(CSV), 공장 보정값의 실제 숫자는 저장소에 올리지 않는다. 키 이름은 `docs/research/private-apis.md`에 있다.
- 열 이름 접두어: `ds.` DisplayServices, `cbd.` corebrightnessdiag, `ioreg.` IORegistry.

## 1. 슬라이더 위치와 nit

슬라이더 위치 s(0–1)에서 `cbd.Display.DisplayNitsKey`는 log2(nit) = M × s + B 두 구간 식으로 정해진다.

| 구간 | M | B | 끝점 |
|---|---|---|---|
| 1/16 ≤ s < 1/2 | 11.724 (`Slider.M1`) | 1.267 (`Slider.B1`) | 1/16 → 4nit, 1/2 → 140nit |
| 1/2 ≤ s ≤ 1 | 3.673 (`Slider.M2`) | 5.293 (`Slider.B2`) | 1/2 → 140nit, 1 → 500nit |

- 16칸 모두 `DisplayNitsKey`가 이 식과 0.00003nit 안에서 같았다. `NitsToUserBrightnessTable`(17개, 0/16칸은 0nit)은 이 식을 소수 둘째 자리에서 반올림한 값이라 최대 0.01nit쯤 다르다.
- 한 칸의 변화: 1/16 → 8/16칸은 ×1.662(0.73 EV), 8/16 → 16/16칸은 ×1.172(0.23 EV). 부스트 한 칸(N100 = 500nit일 때 1/16 EV)은 위쪽 macOS 한 칸의 약 1/3.7이다.
- `DisplayServicesGetBrightness`가 돌려주는 위치는 float라 칸에서 1 ulp쯤 벗어나 있다. 예: 14/16 = 0.87499994, 15/16 = 0.93749994. 칸과 비교할 때 허용 오차가 필요하다.

## 2. 밝기 키

- 한 칸(15번)은 정확히 1/16, Option+Shift(4번)는 정확히 1/64 움직였다.
- 칸 사이 위치에서 키를 누르면 늘 칸 위로 간다. 정확히 1/16을 더하지는 않는다.

| 방향 | 누르기 전 (칸) | 누른 뒤 (칸) | 읽기 |
|---|---|---|---|
| 올림 | 11.633 | 12 | 바로 위 칸 |
| 올림 | 12.653 | 13 | 바로 위 칸 |
| 내림 | 7.185 | 6 | 내림(floor)한 칸에서 한 칸 더 |
| 내림 | 12.693 | 11 | 내림한 칸에서 한 칸 더 |
| 내림 | 6.930 | 6 | 위 칸(7)에 가까워 7에서 한 칸으로 보임 |

- 다섯 개 모두 "floor(칸 + ε) ± 1"로 설명되고, 이때 ε는 0.07 이상 0.31 미만이다. ε 값은 표본이 더 있어야 정할 수 있다.
- 변화 시간
  - `ds.DisplayServicesGetBrightness`: 0.05초 단위로 바로 바뀐다.
  - `ioreg.IOMFBBrightnessLevel`: 약 300ms에 걸쳐 점점 느려지며 목표에 닿는다.
  - `cbd.Display.DisplayNitsKey`: 이 사이에 읽으면 중간값이 나온다.

## 3. 백라이트 값과 EDR headroom

- `ioreg.IOMFBBrightnessLevel`(16.16 고정소수점)은 안정된 뒤 `DisplayNitsKey` × `cbd.Display.EDRState.Headroom`과 같았다. 예: 500 × 1.2 = 600, 140 × 1.2 = 168, 363.71 × 1.0 = 363.71.
- EDR headroom
  - 평소: 1.0
  - 밝기 키를 누른 뒤(OSD가 뜰 때): 1.2. 10초 넘게 유지되다가 1.0으로 내려왔다.
  - HDR 영상을 재생하는 중: 16
- `probe watch`를 켜도 headroom은 바뀌지 않았다(관찰자 효과 없음).
- 측정에 주는 뜻: 밝기 키를 누른 뒤에는 headroom이 1.0으로 돌아올 때까지 기다리고 나서 찍는다(M1, M3).

## 4. True Tone

- HDR이 켜진 상태(headroom 16)에서도 True Tone은 꺼지지 않았다. `ColorAdaptationActive`가 true이고 흰색점 목표 (0.341, 0.350)도 HDR이 없을 때와 같다. 끄면 D65 (0.3127, 0.3290)가 되고 색 행렬은 단위 행렬이 된다.
- `Display.AppliedCompensations.HarmonyComp`는 True Tone의 밝기 보정이다. 켜면 1.3, 끄면 1.0이고 `HarmonyEnabled`가 함께 바뀐다.
- `EDRState.SDR`은 `DisplayNitsKey` × `HarmonyComp`이고 500에서 잘린다. `EDRState.AvailableHeadroom`은 1600 / `EDRState.SDR`이다(켬 3.38, 끔 4.40, 약 0.38스톱 차이).
- `IOMFBBrightnessLevel`에는 `HarmonyComp`가 곱해지지 않았다(True Tone 켬, headroom 1.0에서 363.71).
- 한계: 진단 도구는 상태만 보여 준다. 화면 색에 흰색점이 실제로 적용되는지는 M4에서 확인한다.

## 5. 실시간 값이 아닌 것

- `ioreg.IODisplayParameters` 아래 값(`BrightnessMilliNits`, `brightness`, `rawBrightness`, `BrightnessMicroAmps`)과 `ioreg.AmbientBrightness`는 밝기를 16칸 바꾼 3분 동안 한 번도 바뀌지 않았다. 지금 기준으로는 nit 후보가 아니다.

## 6. 도구 출력의 특징

- `corebrightnessdiag status-info`를 파이프로 받으면 `</plist>` 뒤에 군더더기가 붙을 때가 있다. Python `plistlib`은 거부하고, Swift `PropertyListSerialization`은 받아 준다. 파일로 저장한 출력에는 없었다.

## 0-4에서 확인할 것

- 패널로 가는 마지막 지시가 `IOMFBBrightnessLevel`인지. headroom이 1.2일 때 SDR 픽셀이 1/1.2로 줄어, SDR 흰색의 실제 밝기가 `DisplayNitsKey`로 유지되는지(M1 비율 측정과 함께).
- `HarmonyComp`(×1.3)가 백라이트에는 곱해지지 않고 `EDRState.SDR`에만 곱해지는 이유, 그리고 실제 밝기에 주는 영향.
- `ioreg.BLNitsCap`, `cbd.Display.BrightnessLimit`(500–567)이 무엇에 따라 바뀌는지.
- 칸 사이 위치의 키 규칙(ε).
