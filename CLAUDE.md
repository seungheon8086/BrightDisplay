# CLAUDE.md

## 프로젝트
AlwaysBrightDisplay는 MacBook Pro 16" (2021, M1 Pro) 내장 XDR 디스플레이의 SDR 최대 밝기를 macOS 기본 상한(약 500nit)에서 1000nit까지 넓히는 메뉴바 앱이다. 감마 테이블을 건드리지 않고, macOS 밝기 슬라이더가 길어진 것처럼 동작하게 한다.

- 지원 범위: macOS 27.x. 확인 기종은 M1 Pro 16"이고, 내장 XDR이 있는 다른 MacBook Pro는 기종 목록으로 실험적 허용한다(NFR-4). 외장 디스플레이는 대상이 아니다.
- 밝기 표현: 내부에서 0–200%를 쓴다. 100%는 macOS 최대 밝기(N100), 200%는 1000nit다.
  - %는 슬라이더 위치이고 nit와 비례하지 않는다. 100–200% 구간은 N100에서 1000nit까지 같은 EV 간격 16단계로 나눈다 (FR-3).
  - N100은 XDR 프리셋의 `PresetMaxSDRLuminance`로 정한다(없으면 500). 설정에서 덮어쓸 수 있다.
  - %는 화면에 숫자로 보여주지 않는다 (FR-1).
- 엔진 전략: 주 엔진은 D(직접 하드웨어 밝기 제어), 대체 엔진은 B(EDR 오버레이)다. 감마 테이블(A)과 프리셋 편집(C, 프리셋 내용을 고쳐 SDR 상한을 올리는 방식)은 쓰지 않는다. 이미 있는 Apple 프리셋을 고르는 것은 D 엔진이 부스트하는 동안 XDR(P3-1600)과 Apple Display(P3-500) 사이에서만 쓴다(`docs/adr/0001-preset-switch.md`).

## 문서
- 기획서: `docs/plan.md` (아키텍처, 역할 분담, 검증 계획)
- 요구사항은 전부 `docs/requirements.md`에 있다.
- 조사 기록: `docs/research/feasibility.md` (조사 당시 기록이라 이후 결정과 다를 수 있다)
- plan.md의 `[embedded content]` 자리(모듈 구성, 상태 머신, 로드맵, 계산값 표)는 파일 안에 내용이 없다. 이 정보가 필요하면 Claude는 추측하지 않고 묻는다.
- 현재 진행 단계는 git log와 GitHub Issues로 판단한다. plan.md의 체크박스는 갱신하지 않는다.
- docs/requirements.md와 docs/research/는 저장소가 원본이다.
- docs/plan.md는 claude.ai 기획서의 내보내기 사본이라 직접 고치지 않는다. 고칠 게 있으면 나에게 알린다.

## 나와 Claude의 역할
나는 Swift와 macOS 개발을 배우는 중이다. Swift 코드는 직접 쓰지 않고, 설계를 정하고 PR을 읽어 승인한다. 설명은 한국어로 하고, 새 개념이 나오면 짧게 설명한다.

| 영역 | 담당 |
|---|---|
| 설계 결정 | 나 |
| PR 리뷰와 승인 | 나 |
| ADR (설계 결정 기록) | 나 |
| 측정 분석 (`Tools/measure`, Python) | 나 |
| 모든 Swift 코드와 테스트 (BrightnessCore, SystemBridge, BoostEngines, Tools/probe, Tools/meter-ios, UI, HDR 감지, 밝기 키 입력) | Claude |

- 설계 결정이란 다른 모듈이 쓰는 타입과 함수의 모양(이름, 입력, 출력), 경계값과 범위 밖 입력의 처리, 오류 처리 방식, 테스트로 확인할 항목이다.
  - Claude는 이것을 대신 정하지 않는다. 구현 전에 선택지와 장단점을 보여 주고 내 결정을 기다린다.
  - 정한 결정은 작업 Issue 본문이나 `docs/adr/`에 있다. 거기에 없는 결정이 필요하면 묻는다.
  - 이유: 설계를 직접 정하는 것이 이 프로젝트에서 내가 배우는 부분이다.
- 내부 구현(비공개 함수 나누기, 변수 이름, 계산 순서)은 Claude가 정하고, PR 설명에 "Claude가 정한 것"으로 따로 적는다.
- PR에 처음 나오는 Swift 개념은 PR 설명에서 짧게 설명한다.

## 절대 규칙
- 색 보존 (P4): 디스플레이 감마 테이블이나 ColorSync 프로파일을 바꾸는 API를 호출하지 않는다. 읽기만 하는 호출은 괜찮다.
  - 이유: 부스트를 켠 채 Photoshop·Lightroom으로 색 작업을 하므로 색과 톤 관계가 틀어지면 안 된다.
  - `CGDisplayRestoreColorSyncSettings()` 같은 "되돌리기" 함수도 쓰기에 해당하므로 쓰지 않는다.
  - 프리셋 선택 전환(XDR ↔ P3-500)은 색 보존에 걸리지 않는다고 본다. 두 프리셋은 색 관련 키(백색점 D65, 감마 2.2, 색 공간, SDR 최대 500nit)가 모두 같고 HDR 최대(1600/500nit)와 EDR 여유만 다르다. 측광으로 확인하지는 않았다. 다른 프리셋으로는 바꾸지 않는다.
  - B 엔진(EDR 오버레이)은 감마를 건드리지 않으므로 이 규칙에 걸리지 않는다.
- 밝기 상한 (P6, NFR-3): SDR 밝기는 1000nit를 넘기지 않는다. 1600nit 피크는 지원하지 않는다. BrightnessCore와 각 엔진이 각자 상한을 확인한다. 엔진은 Core의 상한 상수를 가져다 쓰지 않고 자기 상수로 확인한다.
- 안전한 실패 (P5): 오류, 긴급 해제, 앱 종료, 크래시가 생기면 원래 밝기로 되돌린다. 엔진의 `reset()`은 어떤 상태에서 호출되어도 안전해야 한다.
- 사용자 주권과 OS 보호 (P1, P2): 앱은 배터리·전원·발열을 이유로 밝기를 낮추지 않는다. 패널과 OS의 자체 보호 동작은 통제하지도 우회하지도 않는다.
- 클린룸:
  - Apple 프레임워크(비공개 프레임워크 포함)와 공개된 문서·글·이슈 토론만 분석한다. 비공개 API는 SystemBridge, BoostEngines, Tools/probe, Tools/osd-lab 안에서만 쓴다 (P3).
  - 다른 앱(BetterDisplay, Lunar 등)의 실행 파일은 분석하지 않는다.
  - GPL 프로젝트(BrightIntosh, BrightXDR 등)의 코드는 복사하지 않는다.
  - Apple 바이너리나 덤프를 저장소에 올리지 않는다.
  - 참고한 자료는 문서에 출처를 남긴다.

## 구조 규칙
폴더 구조와 폴더별 역할은 README.md의 "폴더 구조"에 있다. 폴더를 더하거나 옮기면 그 트리도 같이 고친다.
@README.md

- BrightnessCore는 다른 패키지(SystemBridge, BoostEngines)에 의존하지 않는다. Foundation만 쓰고 AppKit, SwiftUI도 import하지 않는다.
- AppIntegration은 BrightnessCore, SystemBridge, BoostEngines에 의존한다. 앱은 AppIntegration만 연결하고, 세 패키지는 AppIntegration에 의존하지 않는다. 앱과 AppIntegration은 비공개 API를 직접 부르지 않는다(P3).
- 앱과 `Packages/`의 패키지는 `Tools/probe`에 의존하지 않는다. 조사용 코드가 앱에 들어가지 않게 하기 위해서다.
- 앱과 `Packages/`의 패키지는 `Tools/meter-ios`에 의존하지 않고, `Tools/meter-ios`도 `Packages/`에 의존하지 않는다. 측정 도구와 앱 코드를 서로 떼어 두기 위해서다.
- 앱과 `Packages/`의 패키지는 `Tools/osd-lab`에 의존하지 않고, `Tools/osd-lab`도 `Packages/`에 의존하지 않는다. 시험 도구와 앱 코드를 서로 떼어 두기 위해서다.

### 비공개 API
- 비공개 함수는 `dlopen`/`dlsym`으로 실행 중에 불러온다. 비공개 프레임워크에 직접 링크하지 않는다. (잠정: 0단계 후 ADR로 확정)
- 심볼이 없거나 호출이 실패해도 앱이 죽지 않고, 엔진의 `probe()`가 "사용 불가"를 돌려준다.
- 사용하는 비공개 심볼마다 이름, 찾은 방법, 확인한 macOS 버전을 `docs/research/private-apis.md`에 기록한다.
- AppKit 비공개 메서드를 `@objc`로 덮어쓰는 것도 비공개 API 사용으로 본다. `dlsym` 심볼과 같은 기록 규칙을 따른다.
- 앱 샌드박스는 끈다(R6 C1). 키 탭(손쉬운 사용), IORegistry 쓰기, `corebrightnessdiag` 실행이 샌드박스에서 막히기 때문이다.

## 빌드·테스트
- 앱 빌드: `xcodebuild -project AlwaysBrightDisplay/AlwaysBrightDisplay.xcodeproj -scheme AlwaysBrightDisplay build`
- 패키지 테스트: 각 패키지 폴더에서 `swift test`. 테스트는 Swift Testing으로 쓴다.
- SystemBridge `swift test`에는 이 Mac에서 진단 이름을 실제로 찾는 테스트가 있다. macOS 업데이트 뒤 실패하면 앱 고장이 아니라 NFR-5 점검 신호다(`docs/os-update-check.md`).
- macOS 업데이트 점검: `Tools/os-check/run.sh [--patch]`. 화면을 바꾸고 엔진을 켜므로 사용자가 직접 실행한다. Claude Code는 `bash -n`과 `--dry-run`만 돌린다(`docs/os-update-check.md`).
- 측정 앱: Xcode에서 `Tools/meter-ios/BrightMeter.xcodeproj`를 열어 iPhone에 설치한다. 시뮬레이터에는 카메라가 없다.
- B 시제품: `Packages/BoostEngines`에서 `swift run overlay-lab`. 화면을 바꾸므로 사용자가 직접 실행한다.
- D 시험: `Packages/BoostEngines`에서 `swift run direct-lab --stage N`. 화면을 바꾸므로 사용자가 직접 실행한다. `swift run direct-lab release-check`는 확인 1(엔진이 macOS 값을 써 둔 상태가 흔들기 뒤와 같은지)을 자동으로 진행·판정한다. 화면을 바꾸므로 사용자가 직접 실행한다.
- D 엔진 실측: `Packages/BoostEngines`에서 `swift run direct-engine-lab --native-max <nit>`. 화면을 바꾸므로 사용자가 직접 실행한다.
- 밝기 키 시험: `Packages/BoostEngines`에서 `swift run key-lab [--swallow up|down|all]`. 손쉬운 사용 권한이 필요하고 키 입력을 바꿀 수 있으므로 사용자가 직접 실행한다.
- OSD 조사: `Tools/probe`에서 `swift run probe osd methods`(읽기만). `swift run probe osd show --filled N --total M`은 화면에 OSD를 띄우므로 사용자가 직접 실행한다.
- 프리셋 조사: `Tools/probe`에서 `swift run probe preset list [--keys]`(읽기만). `swift run probe preset set <PresetUniqueID>`는 화면을 바꾸므로 사용자가 직접 실행한다(Claude Code는 실행하지 않는다. 되돌리기도 자동이 아니다).
- 밝기 램프 기록: `Tools/probe`에서 `swift run probe ramp [초]`. 읽기만 하지만 키 탭과 `log stream`을 쓰므로 사용자가 직접 실행한다(키 시각은 터미널에 입력 모니터링 권한 필요, 없으면 건너뜀). `swift run probe ramp-suite`는 밝기 키를 합성해 6가지를 자동으로 재고 앱을 끄고 켠다. 손쉬운 사용 권한도 필요하다. 사용자가 직접 실행한다. `swift run probe ramp-smooth`는 macOS 슬라이더를 직접 써서 밝기를 바꾼다(앱을 끄고, 사용자가 직접 실행).
- OSD 재현 시험: `Tools/osd-lab`에서 `swift run osd-lab`. 창을 띄우고 화면을 캡처하므로 사용자가 직접 실행한다(터미널에 화면 기록 권한 필요). `record`의 키 시각은 터미널에 입력 모니터링 권한이 필요(없으면 건너뜀). 테스트는 `swift test`.
- 배포 타깃: macOS 27.0, 측정 앱은 iOS 27.0

## git
- main에서 직접 작업하지 않는다. 기능 브랜치를 만들고 PR로 합친다.
- 브랜치 이름은 `종류/짧은-설명` 형식으로, 영어 kebab-case를 쓴다. 예: `feat/direct-engine-probe`, `research/displayservices`
- Claude가 하는 일: 브랜치 만들기, 파일 작성, `git status`·`git diff` 확인, 커밋 메시지와 PR 설명 초안 작성.
- 내가 하는 일: commit, push, PR 생성, 머지, 태그.
- 커밋 메시지는 `종류: 한국어 설명` 형식이다. 종류는 feat, fix, docs, refactor, test, chore 중 하나이고, 콜론 앞에 공백을 두지 않는다. 예: `feat: 밝기 키 가로채기 추가`
- Claude가 쓴 코드를 커밋할 때는 `Co-Authored-By: Claude <noreply@anthropic.com>` 줄을 넣는다. Claude는 커밋 메시지 초안에 이 줄을 포함한다.
- PR 설명은 한국어로 쓰고, 무엇을 바꿨는지, 왜 바꿨는지, 어떻게 확인했는지를 적는다. 관련 Issue가 있으면 `Closes #번호`를 넣는다.
