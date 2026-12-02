# macOS 업데이트 점검 절차 (NFR-5)

macOS 업데이트 전후에 앱이 OS에 기대는 것이 그대로인지 확인하는 순서다. 결정은 2026-12-01 사용자가 정했고, 앱 안 진단은 #101에서 들어왔다. 판정 결과는 `docs/measurements/os-check-<macOS 빌드>-<yyyyMMdd>/README.md`에 남긴다.

처음 쓴 환경: macOS 27.2.1 (26B131), MacBookPro18,1.

## 1. 무엇을 확인하나: 앱이 OS에 기대는 가정

| # | 가정 | 깨지면 | 근거 | 보는 단계 |
|---|---|---|---|---|
| A1 | DisplayServices 심볼 4개(`GetBrightness`, `SetBrightness`, `SetBrightnessSmooth`(선택), `CanChangeBrightness`)가 있고 읽기 함수는 0을 돌려준다 | 슬라이더를 못 읽고 못 씀 → 엔진·0–100% "사용 불가". `Smooth`만 없으면 계단으로 물러남 | `research/private-apis.md` | S1, S2 |
| A2 | `disp0`/`AppleCLCD2`에 `IOMFBBrightnessLevel`·`BLNitsCap`이 있고, 써서 다시 읽으면 같은 값이며 실제 빛이 바뀐다 | D 엔진 "사용 불가" 또는 쓰기 거부 | `research/private-apis.md`, `research/d-engine-lab.md` §5 | S1, S2 |
| A3 | `corebrightnessdiag status-info`에 키 5개(`DisplayBrightnessCap`, `EDRState.Headroom`, `RequestedHeadroom`, `CBAutoBrightnessEnabled`, `EDRState.AvailableHeadroom`)가 있다 | probe 실패, HDR 물러남·자동 밝기 판단 못 함. `AvailableHeadroom`이 없으면 P3-500 프리셋 부스트가 D2(headroom 불일치)로 꺼짐 | `research/private-apis.md` "읽는 키" | S1 |
| A4 | 레벨 = SDR 목표 × headroom (macOS 관계식) | 200%가 1000nit가 아님(밝기가 틀림) | `research/d-engine-lab.md` §7.2 | S2 |
| A5 | reset 흔들기 뒤 macOS가 자기 값을 다시 쓴다(`BLNitsCap` ≈ max(레벨, N100)) | 끈 뒤 원래 밝기로 안 돌아옴(P5) | `research/d-engine-lab.md` §7.2 | S2 |
| A6 | 엔진이 macOS 100% 값을 써 두면 macOS는 그 값을 덮지 않고, 다음 슬라이더 변화도 흔들기 뒤와 똑같이 시작한다(`release()`의 전제) | 보통 끄기 뒤 밝기가 틀리거나 다음 키에서 튐 | `research/d-engine-lab.md` §10 | S3 |
| A7 | macOS 밝기 램프: 8ms 간격, 약 256–268ms, ease-out. `Smooth`의 인자는 변화량. 비교 기준은 기준 기록(§4 아래) | 앱 램프가 macOS와 어긋나 보임(체감) | `research/brightness-ramp.md`, `research/private-apis.md` | S4 |
| A8 | `NSPanel` 비공개 메서드 4+1개(인코딩 `B16@0:8`, `@16@0:8`), `CGSMainConnectionID`·`CGSSetWindowBackgroundBlurRadius`가 있다 | OSD 유리 모습이 뿌옇거나 모서리가 네모(기능은 됨) | `research/private-apis.md` | S1, S5 |

## 2. 언제

1. **기준 기록**: 지금 쓰는 macOS(27.2.1)에서 §3 전체를 한 번 하고 남긴다. 절차 리허설을 겸하고 실제 걸린 시간을 적는다.
2. **자동 업데이트 설치 끄기**: 시스템 설정 > 일반 > 소프트웨어 업데이트 > 자동 업데이트(ⓘ)에서 "macOS 업데이트 설치"를 끈다. 다운로드는 켜 둬도 된다. macOS는 설치 뒤 되돌리기 어렵다(다시 설치해야 함).
3. **설치 전**: 새 버전이 나오면 공개 자료를 본다. BetterDisplay 릴리스 노트(Direct XDR control), Overbright README·이슈(direct 방식). 문제 보고가 있으면 설치를 미루고 `research/d-engine-public.md`에 줄을 더한다.
4. **설치 직후**: §3을 업데이트 크기에 맞게 하고 결과를 남긴다.

## 3. 단계

### 업데이트 크기별 범위

| 업데이트 | 예 | 할 단계 |
|---|---|---|
| 기준 기록, 메이저·마이너 | 27.3, 27.4, 28.0 | S1–S6 전부 |
| 패치 | 27.3.1, 보안 응답 | 필수만: S1, S2, S3, S5 필수 1–5. 필수가 하나라도 실패·경고면 S4, S5 선택, S6까지 |

빌드 번호만 바뀌는 재배포는 패치로 본다.

### 자동 실행 (`Tools/os-check/run.sh`)
아래 S1–S6은 스크립트 하나로 순서대로 돌릴 수 있다. 스크립트는 빌드, 도구 실행, 엔진 명령 입력, 기록 모으기를 하고, 눈으로 볼 곳(S1 진단 저장, S2 밝기, S5, S6)에서는 멈추고 묻는다. 판정은 하지 않는다. 끝나면 기록 폴더를 보고 §4 표를 채운다.

```sh
Tools/os-check/run.sh            # 전체 S1–S6 (기준 기록, 메이저·마이너)
Tools/os-check/run.sh --patch    # 패치: S1, S2, S3, S5 필수. 끝에 나머지(S4, S5 선택, S6)를 더 돌릴지 묻는다
Tools/os-check/run.sh --dry-run  # 할 일만 보여 준다(화면 안 바뀜, 아무것도 쓰지 않음)
```

- 스크립트의 기록은 `<기록 폴더>/run-<HHmmss>/`에 모인다: `meta.txt`(환경), `steps.csv`(단계별 시각·종료 코드), `checks.csv`(눈 확인 답), 각 도구 기록. 앱 진단 파일과 probe 램프 기록은 원래 자리에 쓰이고, 스크립트가 그 경로를 `run-<HHmmss>/`에 적어 둔다.
- S5 필수 4("종료")는 앱을 끄므로 스크립트에서는 S5의 마지막에 묻는다.
- 아래 단계별 설명은 손으로 돌릴 때도 그대로 쓴다.

### 준비 (모든 단계 공통)
- 전원 연결, 자동 밝기·True Tone·Night Shift 끔, 슬라이더 16/16
- 기록 폴더: `~/bright-data/os-check/<macOS 빌드>-<yyyyMMdd>/` (`sw_vers -buildVersion`). 앱 진단의 "파일로 저장"도 이 폴더에 쓴다
- 저장소 main 최신. 새 OS에서는 Xcode·Command Line Tools가 다시 동의를 요구할 수 있다(`sudo xcodebuild -license`). 빌드가 안 되면 OS 문제가 아니라 도구 문제인지 먼저 본다

### S1. 읽기 (필수, 1분, 화면 안 바뀜)
- `sw_vers > <기록 폴더>/os.txt`
- 앱을 빌드해 켜고 설정 > 진단에서 결과를 본다. "파일로 저장"(기록 폴더에 `diagnostics-<시각>.txt`), "복사"해서 판정 README에 붙인다
- `cd Packages/SystemBridge && swift test`: 실제 Mac 진단 테스트(이름 15개, 키 7개)가 통과하는지. 실패하면 메시지에 빌드와 빠진 이름이 나온다
- 통과: 진단 결론 "모두 있음"(22개). 아니면 항목의 영향(부스트 / 부드러움·HDR·자동 밝기 / OSD 모양 / 프리셋 전환)을 보고 §5로

### S2. 엔진 쓰기 (필수, 3분, 화면 밝아짐)
메뉴바 앱은 끈다.
```sh
cd Packages/BoostEngines
swift run direct-engine-lab --native-max 500 --out <기록 폴더>/engine; echo "종료 코드 $?"
```
명령 순서: `status` → `nits 600` → `nits 800` → `nits 1000` → `status` → `off` → `nits 1200`(거부 확인) → `quit`

통과 (events.csv와 터미널):
- probe가 `available`, 기종 `supported`
- 각 `nits n` 뒤 레벨 = n × headroom(1nit 안) (A4). cap은 목표와 상관없이 첫 apply에 min(1000 × headroom, `DisplayBrightnessCap`)을 한 번 쓰고 그대로다(headroom 1.2면 1200)
- `off`·`quit` 뒤 약 1초에 레벨·cap이 시작 값(1nit 안), `resetUnverified` 없음 (A5)
- `nits 1200`이 `targetOutOfRange(1200.0)`로 거부 (P6)
- `DisplayBrightnessCap`이 27.2.1의 1600에서 바뀌면 경고. 경고면 Mac이 식은 상태(전원 연결, 10분 쉼)에서 `Tools/probe`의 `swift run probe snapshot`으로 한 번 더 읽어 같이 적는다(열 제한으로 잠깐 낮아진 것인지 가르기 위해). 1200 미만이면 200%에서 `osCapLimited`가 나고 1000nit에 못 닿는다고 메모한다
- 눈으로: 600 → 800 → 1000에서 확실히 밝아진다(A2의 "실제 빛")

### S3. release-check (필수, 1분, 화면 잠깐 밝아짐)
```sh
cd Packages/BoostEngines
swift run direct-lab release-check --out <기록 폴더>/release-check; echo "종료 코드 $?"
```
- 통과: 종료 코드 0, 결론 "가 확인: 엔진이 macOS 값을 써 둔 상태는 흔들기 뒤와 같다" (A6)
- "다름"이면 `--rounds 5 --out <기록 폴더>/release-check-2`로 한 번 더. 그래도 다르면 ④⑥(끝 값·끝 상태)이 다름 → 실패, ③⑤(곡선)만 다름 → 경고
- 같이 볼 것(정보): ① hold 동안 B에서 0nit 근처인지, ④ 내림 끝 값(27.2.1: 511.74), `Brightness_Scale`(27.2.1: 65946). 바뀌었으면 메모

### S4. 램프 (선택, 10분)
- `Tools/probe`에서 `swift run probe ramp-smooth`(앱 끔): `Smooth` 변화량 동작과 곡선 (A7)
- `swift run probe ramp-suite --app <앱 경로>`: macOS 키 램프와 앱 키 램프(손쉬운 사용 권한). `--app`이 없으면 앱 기록(나·다·라)을 건너뛴다. 앱 경로는 `xcodebuild -project AlwaysBrightDisplay/AlwaysBrightDisplay.xcodeproj -scheme AlwaysBrightDisplay -showBuildSettings | grep -m1 BUILT_PRODUCTS_DIR`이 보여 주는 폴더 안의 `AlwaysBrightDisplay.app`
- 비교 기준: 기준 기록 `docs/measurements/os-check-26B131-20261201/`의 같은 기록(같은 구간끼리). 같은 빌드의 기록끼리도 최대 18ms 달랐다
- 비교 방법: 25·50·75·90% 도달 시각과 끝 시각을 **키 눌림부터**(`ramp-suite`: 각 `summary.txt` 구간의 "직전 키 … 지연" + 도달 시각) 또는 **기록 시작부터**(`ramp-smooth`: 구간 시작 + 도달 시각) 잰다. 구간 시작끼리 비교하지 않는다. 읽기가 첫 변화를 놓치면 구간 시작이 늦게 잡혀(10%·25% 도달이 0ms로 보임) 같은 빌드에서도 30ms 넘게 달라 보인다. 같은 까닭으로 구간 "걸린 시간"도 짧게(예: 233ms) 잡힐 수 있다
- 경고: 같은 구간의 도달 시각이나 끝 시각이 기준 기록과 24ms 넘게 다름 → "곡선 다시 재기" Issue

### S5. 앱 화면 확인 (필수 5개 + 선택)
최신 main으로 빌드한 앱을 켠다. 메뉴의 엔진 상태가 "엔진: 준비됨"(부스트 중이면 "엔진: 부스트 중")이고, 진단 경고 줄(빨강)이 없는지 먼저 본다. 아래 "부스트"는 밝기 키로 최대(16/16)를 넘겨 올린 상태다.

필수 (하는 일 → 통과)
1. 밝기 올림 키(F2)로 최대까지 올리고 몇 번 더 누른다 → 평소 최대보다 더 밝아지고 앱 OSD가 뜬다
2. 부스트 상태에서 밝기 내림 키(F1)로 100% 아래까지 내린다 → 번쩍이거나 튀지 않고 부드럽게 내려온다(`release()`)
3. 다시 부스트한 뒤 긴급 해제 단축키(기본 ⌃⌥⌘B, 설정에서 바꿨으면 그 키) → 바로 평소 최대 밝기로 돌아온다
4. 다시 부스트한 뒤 메뉴에서 "종료" → 평소 밝기로 돌아온다 (P5)
5. 다시 부스트한 뒤 HDR 영상(예: YouTube HDR)을 재생 → 잠깐 어두워지고(물러남) 메뉴에 HDR 표시, 영상을 끄면 다시 밝아진다

선택
6. OSD 모습: 유리 투명, 둥근 모서리 바깥에 네모 없음, 뒤 흐림 (A8)
7. 전체 화면 앱과 Space 전환 중 키 → OSD가 맞는 화면에, 밝기 유지 (#70·#82)
8. 잠자기 → 깨기 → 밝기 유지(설정한 대로)
9. 앱 시작 밝기, 로그인 시 실행

### S6. B 엔진 (선택, D 실패 때 필수)
D가 막혔을 때 대체 엔진이 살아 있는지 본다. `Packages/BoostEngines`에서 `swift run overlay-lab --area left`(터미널은 화면 오른쪽 절반에. `research/b-engine-prototype.md` §1 안전 규칙), 명령은 같은 문서 순서. 시제품은 곱하기 오버레이가 덮은 영역을 흰 면으로 만드는 알려진 문제가 있다(같은 문서 §2). 통과: 기준 기록과 같은 동작(`nits`마다 밝기가 오르고 `off`·`quit`에 돌아옴). 흰 면 자체는 실패가 아니다.

## 4. 판정 표 (`docs/measurements/os-check-<빌드>-<yyyyMMdd>/README.md`에 채움)

| 단계 | 항목 | 결과 (통과·경고·실패) | 값·메모 |
|---|---|---|---|
| S1 | 진단 결론, 실제 Mac 테스트 | | 진단 글 붙임 |
| S2 | probe available | | |
| S2 | 레벨 = 목표 × headroom | | headroom: |
| S2 | reset 복귀, resetUnverified 없음 | | |
| S2 | 1200 거부 | | |
| S2 | `DisplayBrightnessCap` | | 값: |
| S3 | release-check 결론 | | 폴더: |
| S4 | 램프 (선택) | | 기준 기록과 최대 차이: |
| S5 | 필수 1–5 | | |
| S5 | 선택 6–9 | | |
| S6 | B (선택) | | |

전체 결론: **통과**(실패 없음) · **경고 있음**(앱 그대로 쓰고 Issue) · **실패**(§5)

통과하면 `research/private-apis.md`의 각 "확인한 macOS" 줄에 새 빌드를 더한다. S1에서 이름만 본 것은 "이름 확인", S2·S3에서 호출까지 본 것은 "호출 확인"으로 나눠 적는다.

기준 기록: `docs/measurements/os-check-26B131-20261201/README.md` (27.2.1, 2026-12-01). S4·S6은 이 기록과 비교한다.

## 5. 실패했을 때

앱이 스스로 막는 것은 A1–A3(사용 불가)뿐이다. 켜지기는 하는데 틀리는 경우(A4–A6)는 사람이 막는다.

| 깨진 가정 | 앱이 하는 일 | 사람이 할 일 |
|---|---|---|
| A1–A3 (심볼·키 없음, 쓰기 거부) | 엔진 probe가 "사용 불가"를 메뉴에 보이고 부스트가 안 켜진다(안전). 시작 때 진단에서 부스트 항목이 없음·다름이면 메뉴에 빨간 줄 | Issue("macOS <빌드>에서 D 사용 불가") + 기록 첨부. B 연결(엔진 선택)을 앞당긴다. `research/d-engine-public.md`에 공개 보고가 있는지 찾는다 |
| A4 (밝기가 틀림) | 켜진다. 200%가 1000nit가 아닐 수 있다 | 부스트를 쓰지 않는다(README에 알림). Issue + S2 기록으로 관계식 다시 보기 |
| A5 (안 돌아옴) | 끈 뒤 밝기가 남을 수 있다 | 부스트를 쓰지 않는다. 밝기 키 위·아래 한 번으로 풀린다(`research/d-engine-lab.md` §6.1). Issue |
| A6 (release 전제) | 보통 끄기 뒤 밝기가 틀리거나 다음 키에서 튈 수 있다 | Issue. 고칠 길: 보통 끄기를 흔들기로 되돌리기 |
| A7 (램프) | 체감만 다르다 | 경고. "곡선 다시 재기" Issue |
| A8 (OSD 모습) | OSD는 뜨지만 모습이 다르다 | 경고. osd-lab으로 다시 보기 |

## 6. 한계
- 걸리는 시간은 각 도구 문서의 값을 더한 추정이다. 기준 기록 때 실제 시간을 적는다.
- 이 절차는 지금 앱이 기대는 것만 본다. 새 OS가 새 동작(예: 다른 밝기 상한 정책)을 더하면 S2·S5에서 "이상함"으로만 보일 수 있으니 메모를 남긴다.
- 1000nit 도달·색 유지를 빛으로 재는 일(NFR-2)은 이 절차에 넣지 않았다. 레벨 값과 눈으로만 본다.
