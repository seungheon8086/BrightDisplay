# AlwaysBrightDisplay

MacBook Pro 내장 XDR 디스플레이의 HDR 밝기 여유를 써서, 일반(SDR) 화면의 최대 밝기를 macOS 기본 상한(약 500nit)보다 높은 1000nit까지 넓혀 주는 메뉴바 앱입니다.

감마 테이블이나 색 프로파일을 건드리지 않고, macOS 밝기 슬라이더가 위로 길어진 것처럼 동작합니다. 그래서 부스트를 켠 채 Photoshop·Lightroom으로 색 작업을 해도 색과 톤 관계가 바뀌지 않는 것을 목표로 합니다.

> [!WARNING]
> 이 앱은 Apple이 문서로 공개하지 않은 비공개 API와 시스템 값을 씁니다. macOS 업데이트로 언제든 동작하지 않게 될 수 있고, Apple이 지원하는 방법이 아닙니다. 아래 [주의](#주의)를 먼저 읽어 주세요.

## 기능

- **밝기 키 연장**: macOS 밝기가 최대(16/16)일 때 밝기 키를 더 누르면 부스트 구간으로 넘어갑니다. 내리면 거꾸로 돌아옵니다. macOS 16단계 + 부스트 16단계, 모두 32단계처럼 느껴지게 했고 ⌥⇧ 세밀 조절(1/4칸)도 됩니다.
- **같은 간격의 부스트 단계**: 부스트 16칸은 macOS 최대 밝기(N100, 기본 500nit)에서 1000nit까지를 같은 EV 간격(1/16 EV, 약 4.4%)으로 나눕니다.
- **밝기 OSD**: 밝기 키를 누르면 macOS 26 이후의 밝기 OSD와 같은 자리·모양으로 0–200% 전 구간을 보여 줍니다. 100%를 넘은 부분은 막대 위에 덧입힌 색으로 보입니다. 숫자(%, nit)는 보여 주지 않습니다.
- **메뉴바 메뉴**: 2색 밝기 슬라이더, 엔진 상태, HDR 표시, XDR 토글, 긴급 해제 단추가 있습니다. Dock 아이콘은 없습니다.
- **HDR과 함께 쓰기**: 기본 설정 "부스트할 때 XDR 끄기"를 켜 두면, 부스트하는 동안 디스플레이 프리셋을 Apple Display(P3-500)로 바꿨다가 부스트를 끄면 XDR로 되돌립니다. 이 동안에는 HDR 영상이 보여도 밝기를 유지합니다.
- **안전한 실패**: 긴급 해제 단축키, 앱 종료, 잠자기, 크래시 뒤에 원래 밝기와 프리셋으로 돌아갑니다.
- **설정 창**: OSD 재질·크기·색, 시작할 때 밝기, 로그인 시 자동 실행, 긴급 해제 단축키 녹화, macOS 업데이트 뒤 쓰는 진단 탭.

## 지원 환경

| 항목 | 내용 |
|---|---|
| 확인한 기기 | MacBook Pro 16" (2021, M1 Pro, `MacBookPro18,1`)에서 만들고 확인했습니다 |
| 실험적 | 내장 XDR 디스플레이가 있는 다른 MacBook Pro 전부 (M1 Pro/Max 2021부터 M6까지, PROLED XDR 모델 포함). 같은 종류의 패널이라 될 것으로 보지만 시험하지 않았습니다. 식별자 목록은 아래 펼침 블록에 있습니다 |
| 그 밖의 기종 | 13" M2 MacBook Pro, MacBook Air처럼 XDR 디스플레이가 없는 기종은 앱이 "지원하지 않는 기종"으로 부스트를 막습니다 |
| macOS | 27.0 이상. 27.2.1 (26B131)에서 확인했습니다 |
| 디스플레이 | 내장 디스플레이만. 외장 디스플레이는 대상이 아닙니다 |
| 디스플레이 프리셋 | Apple XDR Display (P3-1600 nits)와 Apple Display (P3-500 nits). 그 밖의 프리셋(Photography, Adobe RGB 등)에서는 부스트하지 않습니다 |

<details>
<summary>실험적으로 허용하는 기종 식별자</summary>

내장 디스플레이가 Liquid Retina XDR 또는 PROLED XDR인 MacBook Pro입니다. 출처: [Apple, MacBook Pro 모델 확인하기](https://support.apple.com/108052) (2026-12-03 확인). 13" M2(`Mac14,7`)는 XDR이 아니라 뺍니다.

| 모델 | 식별자 | 지원 |
|---|---|---|
| 16" 2021 (M1 Pro) | MacBookPro18,1 | 확인됨 |
| 16" 2021 (M1 Max) | MacBookPro18,2 | 실험적 |
| 14" 2021 (M1 Pro·Max) | MacBookPro18,3, MacBookPro18,4 | 실험적 |
| 14" 2023 (M2 Pro·Max) | Mac14,5, Mac14,9 | 실험적 |
| 16" 2023 (M2 Pro·Max) | Mac14,6, Mac14,10 | 실험적 |
| 14" Nov 2023 (M3) | Mac15,3 | 실험적 |
| 14" Nov 2023 (M3 Pro·Max) | Mac15,6, Mac15,8, Mac15,10 | 실험적 |
| 16" Nov 2023 (M3 Pro·Max) | Mac15,7, Mac15,9, Mac15,11 | 실험적 |
| 14" 2024 (M4) | Mac16,1 | 실험적 |
| 14" 2024 (M4 Pro·Max) | Mac16,6, Mac16,8 | 실험적 |
| 16" 2024 (M4 Pro·Max) | Mac16,5, Mac16,7 | 실험적 |
| 14" (M5) | Mac17,2 | 실험적 |
| 14" (M5 Pro·Max) | Mac17,7, Mac17,9 | 실험적 |
| 16" (M5 Pro·Max) | Mac17,6, Mac17,8 | 실험적 |
| 14" PROLED XDR (M5 Pro·Max, OLED) | Mac17,11, Mac17,13 | 실험적 |
| 16" PROLED XDR (M5 Pro·Max, OLED) | Mac17,10, Mac17,12 | 실험적 |
| 14" (M6), Liquid Retina XDR | Mac18,1 | 실험적 |

`Mac18,1`(M6 14")과 `MacBookPro18,1`(M1 Pro 16")은 다른 식별자입니다. 글자 전체가 같을 때만 같은 기종으로 봅니다.

</details>

### 실험적 기종에서

실험적 기종은 시험하지 않았습니다. 이 기종에서는 메뉴 엔진 상태 아래에 회색 줄 "실험적 지원 기종"이 보입니다.

문제가 있을 때는 물론, **잘 될 때도** 알려 주세요. 메뉴의 "문제 알리기…"를 누르면 [기종 보고 양식](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/new?template=model-report.yml)이 열리고 기종·macOS 버전·N100이 미리 채워집니다. **설정 > 진단 > 복사**로 복사한 진단 글을 양식에 붙여넣어 주세요. 직접 만든 프리셋 이름이 들어갈 수 있으니 올리기 전에 확인해 주세요.

## 설치

### 릴리스에서 받기

[Releases](https://github.com/seungheon8086/AlwaysBrightDisplay/releases/latest)에서 `BrightDisplay-1.0.zip`을 받습니다.

1. zip을 더블클릭해 풀고, `AlwaysBrightDisplay.app`을 응용 프로그램 폴더로 옮깁니다.
   - 로그인 시 자동 실행은 앱이 응용 프로그램 폴더에 있어야 켜집니다.
2. 앱을 엽니다. Apple 공증을 받지 않은 앱이라 처음에는 macOS가 열지 않고 경고를 띄웁니다. **완료**를 누릅니다.
3. **시스템 설정 > 개인정보 보호 및 보안**을 열고 아래쪽 "보안"에서 AlwaysBrightDisplay 옆의 **그래도 열기**를 누릅니다. 암호를 넣고 한 번 더 **열기**를 누릅니다.
4. 메뉴바에 해 아이콘이 생깁니다. 이 과정은 처음 한 번만 하면 됩니다.

> [!NOTE]
> 1.0은 Apple 공증 없이 배포합니다. 공증한 DMG는 다음 버전(1.2)에서 낼 예정입니다.

<details>
<summary>받은 파일이 맞는지 확인하기 (선택)</summary>

터미널에서 아래를 실행해 나온 값이 릴리스 노트의 SHA-256과 같은지 봅니다.

    shasum -a 256 ~/Downloads/BrightDisplay-1.0.zip

</details>

### 직접 빌드하기

필요한 것: Xcode 27.2 이상, Apple ID(Xcode 서명용)

1. 저장소를 받습니다.
   ```sh
   git clone https://github.com/seungheon8086/AlwaysBrightDisplay.git
   cd AlwaysBrightDisplay
   ```
2. Xcode에서 `AlwaysBrightDisplay/AlwaysBrightDisplay.xcodeproj`를 엽니다.
3. 타깃 **AlwaysBrightDisplay** > **Signing & Capabilities**에서 **Team**을 자기 계정으로 바꿉니다.
4. **Product > Archive**로 빌드한 뒤 **Distribute App > Custom > Copy App**으로 `.app`을 꺼내 `/Applications`(응용 프로그램)로 옮깁니다.
   - 로그인 시 자동 실행은 앱이 응용 프로그램 폴더에 있어야 켜집니다.
5. 앱을 엽니다. 메뉴바에 해 아이콘이 생깁니다.

## 처음 설정

1. **손쉬운 사용 권한**: 처음 열면 macOS가 손쉬운 사용 권한을 묻습니다. 밝기 키를 앱이 받으려면 필요합니다. 놓쳤다면 메뉴의 "시스템 설정 열기"를 누르거나 **시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용**에서 AlwaysBrightDisplay를 켭니다.
   - 릴리스 앱과 직접 빌드한 앱처럼 서명이 다른 앱으로 바꾸면 이 권한을 껐다 켜야 할 수 있습니다.
2. **macOS 자동 밝기**: 기본 설정에서는 macOS 자동 밝기가 켜져 있으면 부스트하지 않습니다. **시스템 설정 > 디스플레이 > 자동으로 밝기 조절**을 끄거나, 앱 설정 > 일반 > "macOS 자동 밝기를 따름"을 켭니다. 앱은 macOS 자동 밝기 설정을 직접 바꾸지 않습니다.
3. **디스플레이 프리셋**: **시스템 설정 > 디스플레이 > 프리셋**이 Apple XDR Display 또는 Apple Display(P3-500)인지 확인합니다.
4. **N100(macOS 최대 밝기의 흰색 밝기)**: 디스플레이 프리셋의 값을 자동으로 씁니다. 값이 틀린 것 같으면 설정 > 일반에서 덮어쓸 수 있습니다.

## 사용법

| 하고 싶은 것 | 방법 |
|---|---|
| 부스트 켜기 | macOS 밝기를 끝까지 올린 뒤 밝기 키(F2)를 더 누릅니다. 또는 메뉴 슬라이더를 가운데(100%)보다 오른쪽으로 끕니다 |
| 세밀하게 조절 | ⌥⇧ + 밝기 키 (1/4칸) |
| 부스트 끄기 | 밝기 키(F1)로 100% 아래까지 내리거나 메뉴 슬라이더를 왼쪽으로 끕니다 |
| 바로 원래 밝기로 | 긴급 해제 단축키 **⌃⌥⌘B** 또는 메뉴의 "긴급 해제" |
| XDR 프리셋 직접 고르기 | 메뉴의 "XDR" 토글. 끄면 Apple Display(P3-500)입니다 |
| 설정 열기 | 메뉴의 "설정…" (⌘,) |

### 긴급 해제 단축키

다른 앱을 쓰는 중에도 **⌃⌥⌘B**를 누르면 부스트를 끄고 원래 밝기로 돌아갑니다. 설정 > 일반 > "긴급 해제 단축키"에서 다른 조합으로 녹화해 바꿀 수 있고, 끌 수는 없습니다. 다른 앱이 이미 쓰는 조합이면 ⌃⌥⌘B로 대신하고, 그것도 등록하지 못하면 메뉴의 "긴급 해제" 단추만 쓸 수 있습니다.

### HDR 콘텐츠

- **"부스트할 때 XDR 끄기" 켬 (기본)**: 부스트를 켜고 끌 때 프리셋이 바뀌면서 화면이 한 번 깜빡입니다. 부스트 중에는 HDR 영상·사진이 SDR처럼 톤 매핑되어 보이고, 밝기는 그대로입니다. 메뉴에 "HDR 표시 중 (부스트 유지)"가 보입니다.
- **끔**: XDR 프리셋 그대로 부스트합니다. HDR 콘텐츠가 보이면 부스트를 잠시 내려 macOS에 맡기고, HDR이 사라지면 다시 올립니다.

### 앱이 비정상 종료되었을 때

다음에 앱을 열면 밝기와 프리셋을 되돌리고 메뉴에 알려 줍니다. 그 전에라도 밝기 키를 한 번 누르면 macOS가 원래 밝기를 다시 씁니다. 프리셋이 Apple Display(P3-500)로 남아 있으면 앱을 다시 열거나 **시스템 설정 > 디스플레이 > 프리셋**에서 직접 되돌려 주세요.

## 주의

- **비공개 API**: 앱은 DisplayServices·CoreDisplay의 문서 없는 함수, 디스플레이 IORegistry 값 쓰기, `corebrightnessdiag` 읽기, AppKit 비공개 메서드를 씁니다. 그래서 앱 샌드박스를 끄고 빌드하며, Mac App Store에 낼 수 없습니다. 쓰는 이름과 찾은 방법은 [`docs/research/private-apis.md`](docs/research/private-apis.md)에 있습니다.
- **macOS 업데이트**: 업데이트 뒤에는 설정 > 진단 탭에서 앱이 쓰는 기능이 남아 있는지 확인해 주세요. 부스트에 필요한 기능이 없어지면 메뉴에 빨간 경고가 뜨고 부스트하지 않습니다. 개발 쪽 점검 절차는 [`docs/os-update-check.md`](docs/os-update-check.md)에 있습니다.
- **밝기 상한**: SDR 밝기는 1000nit(Apple이 밝힌 전체 화면 지속 밝기)를 넘기지 않습니다. 밝기 계산 코어와 엔진이 각자 상한을 확인합니다. 1600nit 피크는 쓰지 않습니다.
- **배터리와 발열**: 앱은 배터리·전원·발열을 이유로 밝기를 낮추지 않습니다. 밝게 쓸수록 배터리가 빨리 닳고 열이 납니다. 패널이 열 때문에 스스로 밝기를 낮추는 동작은 앱이 막거나 우회하지 않습니다.
- **색**: 감마 테이블과 ColorSync 프로파일을 바꾸지 않고 백라이트만 올립니다. 픽셀 값이 그대로라 스크린샷과 스포이드 값도 바뀌지 않습니다. 다만 색 유지를 카메라로 잰 보고서는 아직 없습니다.
- **책임**: MIT 라이선스대로 아무 보증 없이 제공합니다. 쓰는 동안 생기는 문제는 사용자 책임입니다.

## 알려진 제한

- "부스트할 때 XDR 끄기"를 끄고 XDR 프리셋에서 쓰면, HDR이 끝난 뒤 다시 밝아질 때까지 수십 초 걸릴 수 있습니다. 기본 설정(켬)에서는 생기지 않습니다. ([#102](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/102))
- 메뉴 슬라이더로 macOS 밝기 중간쯤에서 부스트 구간까지 빠르게 끌면, 첫 시도가 바로 꺼지고 화면이 두 번 깜빡일 수 있습니다. 한 번 더 올리면 됩니다. 밝기 키로 올릴 때는 생기지 않습니다. ([#111](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/111))
- XDR·P3-500 밖의 프리셋(Photography, Adobe RGB 등)에서는 부스트하지 않습니다. 메뉴에 주황색 줄로 알려 줍니다. ([#112](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/112))
- 밝기 수치(200% = 1000nit)는 앱이 패널에 요청하는 값입니다. 카메라로 잰 결과는 아직 없습니다.
- 외장 디스플레이를 연결한 상태의 동작은 확인하지 않았습니다. 부스트 중에 외장 디스플레이를 꽂거나 뺄 때도 마찬가지입니다.
- 부스트 중 전체 화면 앱의 Space로 넘어가면 가끔 2–3초 동안 SDR 밝기로 떨어졌다가 돌아옵니다. ([#70](https://github.com/seungheon8086/AlwaysBrightDisplay/issues/70))
- HDR 콘텐츠를 닫은 뒤에도 메뉴의 "HDR 표시 중" 줄이 약 14초 남아 있습니다.
- 실험적 기종은 확인하지 않았습니다. 프리셋 짝(XDR과 P3-500에 해당하는 것)을 못 찾으면 자동 전환 없이 부스트하고, 이때는 Photography 같은 프리셋에서도 부스트를 막지 못합니다.
- PROLED XDR(OLED) 모델은 백라이트가 없는 패널이라 동작이 다를 수 있습니다.
- macOS 최대 밝기가 이미 1000nit 이상인 디스플레이에서는 부스트하지 않습니다.

## AI 협업

이 프로젝트는 설계와 구현을 사람과 AI가 나눠 맡아 만들었습니다.

- **사람(저장소 주인)**: 요구사항과 설계 결정(모듈 사이의 타입·함수 모양, 경계값, 오류 처리, 테스트 항목), PR 리뷰와 승인, 실기기 측정과 화면 확인
- **Claude ([Claude Code](https://claude.com/claude-code))**: Swift 코드와 테스트 전부, 조사 문서 초안, 커밋 메시지·PR 설명 초안

Claude는 설계 결정을 대신 정하지 않고 선택지를 보여 준 뒤 결정을 기다립니다. 정한 결정은 각 Issue 본문과 PR 설명에 남아 있고, 협업 규칙은 [`CLAUDE.md`](CLAUDE.md)에 있습니다. Claude가 쓴 커밋에는 `Co-Authored-By: Claude` 줄이 붙어 있습니다.

클린룸 원칙도 지켰습니다. Apple 프레임워크와 공개된 문서·글·이슈만 분석했고, 다른 앱(BetterDisplay, Lunar 등)의 실행 파일은 분석하지 않았으며, GPL 프로젝트(BrightIntosh, BrightXDR 등)의 코드는 가져오지 않았습니다. 참고한 자료는 각 문서에 출처를 적었습니다.

## 폴더 구조

```
Bright/
├── AlwaysBrightDisplay/          메뉴바 앱 (Xcode 프로젝트). 메뉴와 설정 창 같은 화면
│   └── AlwaysBrightDisplay/
│       └── Settings/             설정 창 화면
├── Packages/                     앱이 쓰는 로컬 Swift 패키지
│   ├── BrightnessCore/           밝기 단계 계산과 상태 머신 (순수 로직)
│   ├── SystemBridge/             내장 디스플레이, 밝기 키, HDR 감지 같은 시스템 연동. 비공개 API는 여기에 모은다
│   ├── BoostEngines/             밝기를 넓히는 엔진
│   │   └── Sources/
│   │       ├── BoostEngines/     DirectEngine(D, Direct/)과 OverlayEngine(B)
│   │       ├── LabSupport/       시험 도구들이 같이 쓰는 CSV·콘솔·로그 코드
│   │       └── *-lab/            엔진 시험 도구 (direct-lab, direct-engine-lab, overlay-lab, key-lab)
│   └── AppIntegration/           상태 머신·밝기 키·엔진을 앱에 잇는 연결 로직. OSD/는 밝기 OSD
├── Tools/                        앱에 들어가지 않는 조사·측정 도구
│   ├── probe/                    비공개 API와 시스템 상태 조사 CLI
│   ├── meter-ios/                iPhone 카메라 밝기 측정 앱 (BrightMeter 앱 + MeterCore 패키지)
│   ├── os-check/                 macOS 업데이트 점검 자동 실행 (`run.sh`, NFR-5)
│   └── osd-lab/                  macOS 밝기 OSD 재현·비교 도구 (독립 Swift 패키지)
└── docs/
    ├── plan.md                   기획서
    ├── requirements.md           요구사항 (FR, NFR)
    ├── os-update-check.md        macOS 업데이트 점검 절차 (NFR-5)
    ├── adr/                      설계 결정 기록 (ADR). 결정 하나가 파일 하나, 목록은 adr/README.md
    ├── research/                 조사 기록
    └── measurements/             측정 결과. 시험 하나가 폴더 하나 (`<엔진>-<시험>-<날짜>/`, 안에 README.md)
```

각 패키지의 `Tests/`에는 그 패키지의 테스트가 있다.

자주 찾는 것:

- 요구사항: `docs/requirements.md`
- 쓰고 있는 비공개 API 목록: `docs/research/private-apis.md`
- macOS 업데이트 뒤 점검: `docs/os-update-check.md`
- 측정 결과와 그 해석: `docs/measurements/<시험 폴더>/README.md`

패키지끼리 어느 쪽으로 의존해도 되는지는 [CLAUDE.md](CLAUDE.md)의 "구조 규칙"에 있다.

## 개발 환경

- macOS 27.2.1
- Xcode 27.2
- Swift 6.4.2
- VS Code 1.146.0
- GitHub CLI (gh) 2.104.0

빌드와 테스트 명령은 [CLAUDE.md](CLAUDE.md)의 "빌드·테스트"에 있습니다.

## 라이선스

[MIT](LICENSE)
