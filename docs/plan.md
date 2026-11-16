# AlwaysBrightDisplay 프로젝트 기획서

Nov 6, 2026 · @Seungheon

## 개요

AlwaysBrightDisplay는 MacBook Pro 내장 XDR 디스플레이의 SDR 최대 밝기를 500nit에서 1000nit까지 넓히는 메뉴바 앱이다. 감마 테이블을 건드리지 않고, macOS 밝기 슬라이더가 길어진 것처럼 동작한다.

### 배경

- M1 Pro 16" 패널은 전체 화면 1000nit를 계속 유지할 수 있지만, macOS는 SDR을 500nit로 묶어 둔다 ([Apple 기술 사양](https://support.apple.com/111901)).
- 기존 앱 대부분은 감마(컬러) 테이블이나 화면 오버레이로 밝기를 올린다. 그래서 색이 틀어지거나 HDR 하이라이트가 잘린다.
- OS가 밝기 범위 자체를 넓히던 프리셋 방식은 macOS 26.3에서 Apple이 의도적으로 막았다 ([BetterDisplay #4983](https://github.com/waydabber/BetterDisplay/discussions/4983)).

### 목표

1. SDR 밝기를 1000nit까지 확장한다. 상한은 1000nit로 고정한다.
2. 부스트 중에도 Photoshop·Lightroom 작업이 가능할 만큼 색조와 톤 관계를 유지한다.
3. 밝기 키와 슬라이더가 macOS 기본 동작의 연장처럼 느껴지게 한다 (총 32단계).
4. 설계 결정, 측정 근거, 개발 과정을 공개 저장소로 남겨 포트폴리오로 쓴다.

### 비목표

- 1600nit 피크 밝기 사용
- 외장 디스플레이 지원
- 배터리·발열에 따른 자동 제한
- 주변광에 따라 밝기를 자동으로 올리는 기능 (M4 MacBook Pro 방식)
- Mac App Store 배포 (비공개 API를 쓰기 때문)

## 사용자와 사용 시나리오

1차 사용자는 개발자 본인이고, 대상은 컴퓨터 지식이 있는 XDR MacBook Pro 사용자다.

1. 밝은 곳에서 화면이 어두우면 밝기 키를 계속 눌러 1000nit까지 올린다.
2. 부스트를 켠 채 Photoshop·Lightroom으로 사진을 보정한다. 색조와 톤 관계는 그대로 유지되어야 한다.
3. Lightroom에서 HDR 사진을 열면 메뉴바에 HDR 표시가 뜬다. 필요하면 사용자가 직접 밝기를 낮춘다.
4. 잠자기에서 깨어나면 직전 밝기로 돌아온다. 재부팅하면 100%에서 시작한다.
5. 문제가 생기면 긴급 해제 단축키로 즉시 원래 밝기로 돌아간다.

## 설계 원칙

모든 기능 결정은 아래 여섯 원칙을 따른다.

| 원칙 | 내용 |
| --- | --- |
| P1. 사용자 주권 | 배터리·전원·발열을 이유로 기능을 제한하거나 낮추지 않는다. 앱은 정보를 알려줄 뿐, 대신 판단하지 않는다. |
| P2. OS·하드웨어 보호 존중 | 패널과 OS가 스스로 하는 보호 동작은 통제하지도, 우회하지도 않는다. |
| P3. 비공개 API 격리 | 비공개 API는 교체 가능한 모듈 안에만 둔다. OS 업데이트로 깨지면 그 모듈만 고친다. |
| P4. 색 보존 우선 | 디스플레이 감마 테이블과 ColorSync 프로파일을 바꾸지 않는다. |
| P5. 안전한 실패 | 오류가 나면 원래 밝기로 되돌린다. 사용 방식 강요(P1)와는 별개의 안전장치다. |
| P6. 패널 보호 상한 | SDR 밝기는 1000nit를 넘기지 않는다. 1600nit 피크는 지원하지 않는다. |

## 요구사항

부스트 범위는 실제 밝기 0–1000nit이고, 내부에서는 0–200%로 표현한다 (100% = macOS 최대, 200% = 1000nit).

### 기능 요구사항

| ID | 요구사항 |
| --- | --- |
| FR-1 | 밝기 범위는 0–1000nit. "200%"는 슬라이더 표현용이며 화면에 숫자로 보여주지 않는다. |
| FR-2 | 100%에서 밝기 키를 계속 누르면 확장 구간으로 넘어간다. 전체가 32단계(macOS 16 + 부스트 16)로 느껴지게 하고, Option+Shift 1/4칸 조절도 지원한다. |
| FR-3 | 부스트 16칸은 같은 EV 간격으로 나눈다. 100%의 실제 밝기(N100)에서 1000nit까지 등비로 나눈다. |
| FR-4 | OSD는 macOS 26 이후의 위치·형태를 따른다. 100%를 넘으면 막대 왼쪽부터 사용자가 지정한 색이 덧입혀진다. 숫자는 표시하지 않는다. |
| FR-5 | Dock 아이콘 없는 메뉴바 앱. 메뉴에 2색 슬라이더, HDR 표시, 엔진 상태, 설정을 둔다. |
| FR-6 | HDR 콘텐츠가 감지되면 메뉴바에 표시만 한다. 기본값은 부스트 중에만 표시. B 엔진에서는 "감지 불가"로 표시한다. |
| FR-7 | 부스트에 들어가면 macOS 자동 밝기를 끄고(기본값), 100% 이하로 돌아오면 원래 설정으로 되돌린다. |
| FR-8 | 잠자기·잠금 해제 후 직전 밝기 복원. 재부팅·로그인 때는 100%로 시작(설정 변경 가능). 긴급 해제 단축키. 종료·크래시 시 원래 밝기로 복원. |
| FR-9 | 배터리·발열에 따른 제한 기능은 두지 않는다 (P1). |
| FR-10 | 설정 항목: 덧입힘 색, HDR 표시 범위, 자동 밝기 처리, 로그인 시 시작 상태, 긴급 해제 단축키, 엔진 선택(자동·D·B), 로그인 시 자동 실행. |

### 비기능 요구사항

| ID | 요구사항 |
| --- | --- |
| NFR-1 | 부스트 엔진은 공통 인터페이스 뒤에 두고, 비공개 API 코드는 엔진·어댑터 안에 격리한다 (P3). |
| NFR-2 | 부스트는 SDR 출력의 선형 광량 균일 배율이어야 한다. 색조·톤 관계를 보존하고 SDR 채널 클리핑이 없어야 한다. |
| NFR-3 | 1000nit 상한은 밝기 계산 코어와 각 엔진이 각각 제한한다. 한쪽에 버그가 있어도 넘지 않는다. |
| NFR-4 | 공식 지원은 macOS 27.x와 M1 Pro 16". 다른 XDR MacBook Pro는 실험적, 외장 디스플레이는 대상 외. |
| NFR-5 | macOS 업데이트 전후에 엔진 동작을 확인하는 점검 절차를 둔다. 26.3에서 프리셋 방식이 막힌 선례가 있으므로, 베타가 나온 27.3도 업데이트 전에 확인한다 ([Macworld](https://www.macworld.com/article/671123/how-to-install-macos-monterey-beta.html)). |
| NFR-6 | 키 입력부터 밝기 반영까지 체감 지연이 없어야 한다 (목표 100ms 이내). 대기 중에는 이벤트 기반으로 동작해 CPU를 거의 쓰지 않는다. |

## 기술 접근

주 엔진은 백라이트를 직접 올리는 D 방식이고, 화면 오버레이로 밝히는 B 방식을 대체 엔진으로 함께 만든다.

### 엔진 전략

- macOS는 SDR 상한을 WindowServer와 corebrightnessd 내부에서 관리하고, 관련 기능을 외부 앱에 열어 두지 않았다 ([Alin Panaitiu](https://alinpanaitiu.com/blog/over-500nits-failed/)).
- Apple DTS도 다른 앱의 SDR 밝기를 조절하는 공개 API는 없다고 답했다 ([Apple Developer Forums](https://developer.apple.com/forums/thread/850208)).
- 그래서 비공개 API를 쓰되, 교체 가능한 엔진 안에 격리한다 (P3).

| 엔진 | 원리 | 역할 | 강점 | 약점 |
| --- | --- | --- | --- | --- |
| D. 직접 하드웨어 밝기 제어 | 패널 백라이트를 SDR 상한 위로 직접 올림 | 주 엔진 | 픽셀 값 불변. 화면 색·스크린샷·스포이드에 영향 없음 | 비공개·실험적. EDR 모드가 아닐 때 가장 잘 동작 ([#4983](https://github.com/waydabber/BetterDisplay/discussions/4983)). 사용 중 자동 밝기 꺼짐 ([가이드](https://betterdisplay.pro/guide/tutorials/xdr-and-hdr-brightness-upscaling/)) |
| B. EDR 오버레이(곱셈 합성) | 투명 Metal 레이어로 모든 픽셀에 배율을 곱함 | 대체 엔진 | 공개 API만 사용 | 스크린샷·스포이드에 부스트가 섞일 수 있음 ([Product Hunt](https://www.producthunt.com/p/jobpath/how-apps-hide-windows-from-screen-capture-and-what-broke-in-macos-15)). HDR 감지 불가 |
| 프리셋 편집 | 프리셋의 SDR 상한을 스펙 이상으로 편집 | 제외 | 가장 OS다운 방식 | macOS 26.3부터 차단 ([#4983](https://github.com/waydabber/BetterDisplay/discussions/4983)) |
| 감마 테이블 | 디스플레이 감마를 1.0 이상으로 스케일 | 제외 | 공개 API | 색 틀어짐, HDR 클리핑 (P4 위배) |

### 32단계 밝기 매핑

- 0–16칸(0–100%)은 macOS 시스템 밝기를 그대로 쓴다.
- 16–32칸(100–200%)은 N100에서 1000nit까지 같은 EV 간격으로 나눈다. Option+Shift를 누르면 1/4칸씩 움직인다.
- 계산 결과는 코어와 엔진에서 각각 1000nit로 자른다 (NFR-3).

```latex
L_k = N_{100} \cdot \left( \frac{1000}{N_{100}} \right)^{k/16}, \quad k = 0, 1, \ldots, 16
```

&#91;embedded content: 계산값 · N100 = 500nit 가정 · 16–32칸\]

- 부스트 한 칸은 macOS 한 칸보다 체감 변화가 작다. macOS 16칸이 최저 2nit([iDownloadBlog](https://www.idownloadblog.com/?p=1017716))부터 500nit까지 체감상 고르게 나뉘어 있다고 가정하면, 500→1000nit 전체가 macOS 평균 한 칸의 약 2.5배 폭이기 때문이다.
- 실제 macOS 곡선은 0단계에서 실측한다. N100은 앱이 nit 값을 읽을 수 있으면 그 값을, 아니면 실측값을 쓴다. Lunar가 M 시리즈 Mac에서 Apple 디스플레이의 실제 nit 값을 읽으므로 가능성이 있다 ([TidBITS](https://tidbits.com/?p=61985)).

### HDR 감지

- D 엔진에서는 NSScreen의 EDR 여유값(maximumExtendedDynamicRangeColorComponentValue)으로 감지한다. 화면에 EDR 콘텐츠가 있으면 이 값이 1.0보다 커진다 ([Apple Developer Forums](https://www.developer.apple.com/forums/thread/810008)). 0단계에서 실제로 확인한다.
- B 엔진은 오버레이 자체가 EDR 콘텐츠라 다른 앱의 HDR과 구분할 수 없다.
- 200%에서는 HDR 여유가 피크 1600nit 기준으로도 1.6배(약 0.7스톱)만 남는다. Lightroom은 SDR 기준 위로 남는 밝기를 HDR 범위로 쓰므로, 부스트 중에는 HDR 편집 화면이 눌려 보인다 ([Adobe Community](https://community.adobe.com/questions-675/how-do-i-make-sure-lr-is-recognizing-my-display-s-full-hdr-range-979939)). 엔진과 관계없는 물리적 한계다.

### 시스템 연동

| 기능 | 방법 | 공개 여부 |
| --- | --- | --- |
| 밝기 키 가로채기 | 시스템 키 이벤트 탭 (손쉽게 사용 권한 필요) | 공개 |
| 시스템 밝기 읽기·쓰기 | DisplayServices 계열 (후보) | 비공개 |
| 자동 밝기 끄기·복원 | CoreBrightness 계열 (후보, 0단계에서 확인) | 비공개 |
| 실제 nit 읽기 | 후보 조사 (0단계) | 비공개 |
| 잠자기·잠금·화면 변경 감지 | NSWorkspace·NSScreen 알림 | 공개 |
| HDR 감지 | NSScreen EDR 값 | 공개 |
| OSD | 테두리 없는 패널, 메뉴바 아래 오른쪽 위 ([MacRumors](https://www.macrumors.com/2025/06/11/macos-tahoe-all-the-little-changes/)) | 공개 |

## 아키텍처

밝기 계산은 외부 의존이 없는 BrightnessCore 한 곳에 모으고, 비공개 API는 SystemBridge와 BoostEngine 두 모듈에만 둔다.

&#91;embedded content: 모듈 구성 · 런타임 8개 모듈\]

밝기 키, 메뉴바 슬라이더, 시스템 이벤트는 모두 BrightnessCore로 들어간다. Core는 0–100% 구간이면 SystemBridge로 macOS 밝기를, 100–200% 구간이면 BoostEngine으로 부스트를 바꾸고, 그때마다 OSD를 갱신한다.

### 엔진 인터페이스

```swift
protocol BoostEngine {
    var kind: EngineKind { get }                 // .direct(D) 또는 .overlay(B)
    var capabilities: EngineCapabilities { get } // 픽셀 불변 여부, HDR 감지 가능 여부
    func probe() async -> EngineAvailability     // 이 기기·OS에서 쓸 수 있는지
    func apply(targetNits: Double) throws        // 1000nit를 넘으면 거부 (상한 2차 확인)
    func reset()                                 // 원래 밝기로 즉시 복귀
}
```

- 앱을 시작할 때 `probe()`로 쓸 수 있는 엔진을 고른다. 설정의 엔진 선택이 "자동"이면 D를 먼저 시도하고, 안 되면 B를 쓴다.
- 측정 분석 도구(`Tools/measure`, Python)는 앱과 분리된 별도 도구다.

### 상태 흐름

&#91;embedded content: 상태 머신 · 상태 4개, 전환 6개\]

엔진 오류와 긴급 해제 키는 부스트에서 곧바로 안전 복귀로 이어진다. 일반 상태의 잠자기·잠금은 macOS가 그대로 처리한다.

## 개발 단계

목표 일정은 두지 않고, 단계마다 관문(완료 기준)을 통과하면 다음 단계로 넘어간다.

&#91;embedded content: 로드맵 · 5단계, 관문 3개\]

### 단계별 할 일

**준비**

- [ ] Swift·SwiftUI 기초 학습 (학습 순서 1–2번)
- [ ] git 기초를 익히고 GitHub 비공개 저장소 만들기
- [ ] 빈 메뉴바 앱을 만들어 첫 커밋

**0단계 · 기술 검증**

- [ ] D 엔진: 후보 비공개 프레임워크 조사와 시제품 (약 2주, Claude)
- [ ] B 엔진: Metal 오버레이 시제품 (Claude)
- [ ] 앱에서 실제 nit 값을 읽을 수 있는지 확인
- [ ] M1 측정: macOS 16칸 곡선과 N100 (사용자)
- [ ] D·B로 1000nit 도달과 색 유지 측정 (M2–M6)
- [ ] 엔진 결정을 ADR로 기록

**1단계 · MVP**

- [ ] BrightnessCore: 32단계 매핑, 상태 머신, 단위 테스트
- [ ] SystemBridge: macOS 밝기 읽기·쓰기
- [ ] 밝기 키 입력과 OSD
- [ ] 선택한 엔진 연동, 긴급 해제, 종료 시 복원
- [ ] 저장소 공개 전환

**2단계 · 고도화**

- [ ] HDR 감지와 메뉴바 표시
- [ ] 자동 밝기 끄기·복원
- [ ] 설정 창 (FR-10)
- [ ] 예외 상황: Spaces·전체 화면·외장 연결·잠자기 (M10)
- [ ] OS 업데이트 점검 체크리스트 (NFR-5)

**3단계 · 마무리**

- [ ] 측정 보고서 (사진·그래프)
- [ ] README와 데모 영상
- [ ] ADR 정리, DMG 배포 결정

## 역할 분담과 학습 계획

구현은 사용자가 직접 하고, 위험이 큰 저수준 연구만 Claude가 맡는 "b 중심" 방식으로 확정했다(2026-11-13). 기초 강의와 전체 관리는 Project 채팅이, 코딩과 디버깅은 Claude Code가 맡는다.

| 모듈 | 난이도 | 담당 | 메모 |
| --- | --- | --- | --- |
| BrightnessCore | 쉬움 | 사용자 | 순수 Swift 로직. 첫 과제로 적합 |
| HDR 감지 | 쉬움 | 사용자 | NSScreen 값 관찰 |
| 메뉴바 UI·설정 | 쉬움\~보통 | 사용자 | SwiftUI [MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra) |
| OSD | 보통 | 사용자 (Claude 안내) | AppKit 패널, 애니메이션 |
| 밝기 키 입력 | 보통\~어려움 | 함께 (Claude가 골격) | C 기반 이벤트 탭, 손쉽게 사용 권한 |
| SystemBridge | 어려움 | Claude 골격 → 사용자 검토 | 비공개 API 래핑 |
| B 엔진 | 어려움 | Claude 주도 (원하면 이후 사용자가 재작성) | Metal 오버레이, 창 레벨 |
| D 엔진 | 매우 어려움 | Claude 주도 → 사용자 검토·문서화 | 비공개 프레임워크 분석 |
| 측정 분석 | 사용자 강점 | 사용자 | Python·NumPy로 RAW 처리 |

- D 엔진을 Claude가 맡는 이유: 경험 많은 macOS 개발자도 사용자 공간에서 500nit 제한을 넘는 데 실패한 기록이 있는 영역이다 ([Alin Panaitiu](https://alinpanaitiu.com/blog/over-500nits-failed/)).
- D 연구 중 테스트 빌드 실행과 결과 관찰은 사용자 Mac에서 한다. Claude의 작업 환경은 macOS가 아니기 때문이다.
- AI 개발 경험(Python·데이터 분석)은 측정 분석에서 그대로 강점이 된다. "측정 데이터로 검증한 프로젝트"라는 포트폴리오의 차별점이다.

### 학습 순서

1. Swift 기초: 옵셔널, 값 타입, 프로토콜, 에러 처리, async/await ([The Swift Programming Language](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/))
2. SwiftUI 기초 → MenuBarExtra로 빈 메뉴바 앱 만들기
3. 단위 테스트(Swift Testing). 첫 과제는 BrightnessCore의 32단계 매핑과 그 테스트
4. AppKit 기초: 테두리 없는 패널, NSWorkspace 알림
5. C 연동 읽기: 이벤트 탭과 비공개 API 래퍼 코드를 읽고 검토할 수 있는 수준

### 진행 방식

- Claude가 단계마다 과제와 참고 자료를 주고, 사용자의 PR을 리뷰한다.
- Claude가 작성한 커밋에는 공동 작성자 표기가 남는다. README에도 AI와 협업했다는 사실을 밝힌다.
- 설계 결정 기록(ADR)은 사용자가 직접 쓴다.

## 검증 계획

부스트가 색을 유지한 채 정확히 1000nit에 닿는지 소니 미러리스로 측정해 확인한다. 합격 기준은 같은 조건에서 5회 측정한 반복 오차를 잣대로 삼는다.

### 측정 환경

- 삼각대 고정, 수동 노출(ISO·조리개·셔터·화이트밸런스 고정), RAW 촬영, 주변광 일정
- 셔터는 백라이트 깜빡임의 영향이 없도록 충분히 느리게 한다.
- 테스트 패턴은 앱의 측정 모드로 띄운다: 전체 화면 흰색, 그레이 스텝, 원색·보조색 패치, 피부톤 패치.
- 스팟 측광은 절대 기준으로, RAW 선형 값은 세밀 비교용으로 쓴다. 부스트 한 칸(1/16 EV)은 측광 표시 단위보다 작다.
- 결과는 사진·데이터·그래프로 `docs/measurements/`에 남긴다.

### 측정 항목

| 항목 | 방법 | 엔진 | 합격 기준 |
| --- | --- | --- | --- |
| M1 macOS 16칸 곡선 | 칸마다 전체 화면 흰색을 스팟 측광과 RAW로 기록 | 공통 | 곡선 기록, N100 확정 |
| M2 부스트 칸 간격 | 칸마다 RAW 선형 값 비교 | D·B | 이웃 칸 비율 1.044배(1/16 EV) ± 반복 오차 |
| M3 1000nit 도달 | 100%와 200%를 스팟 측광 | D·B | +1 EV(RAW 비율 2.0) ± 반복 오차 |
| M4 색 유지 | 색 패치의 RGB 채널 비율을 부스트 전후 비교 | D·B | 차이가 반복 오차 이내 |
| M5 노출 비교법 | 200%는 셔터 t, 100%는 셔터 2t로 촬영 | D·B | 두 RAW가 반복 오차 이내로 일치 |
| M6 픽셀 불변 | 부스트 전후 스크린샷 비교 | D | 비트 단위로 동일 |
| M7 반반 비교 | 화면 절반만 오버레이 적용 | B | 육안으로 색조 차이 없음 |
| M8 장시간 관찰 | 1000nit 흰색 30분, 5분마다 측광 | D·B | 기록만 한다 (P1·P2) |
| M9 HDR 상황 | Lightroom HDR 사진, HDR 영상 재생 | D·B | HDR 표시 동작, 밝기 튀 여부 기록 |
| M10 시스템 이벤트 | 잠자기·잠금·Spaces·전체 화면·외장 연결 | D·B | 직전 밝기 복원, 오류 시 안전 복귀 |

## 리스크와 대응

가장 큰 리스크는 Apple이 OS 업데이트로 D 방식을 막는 것이고, 대응은 엔진 격리와 B 대체 엔진이다.

| 리스크 | 영향 | 대응 |
| --- | --- | --- |
| OS 업데이트로 D 방식 차단 (26.3의 프리셋 차단 선례) | 높음 | 엔진 격리(P3), 업데이트 전 점검(NFR-5), B로 전환 |
| M1 Pro에서 D가 동작하지 않음 (기종별로 엇갈린 보고, [BetterDisplay #5242](https://github.com/waydabber/BetterDisplay/issues/5242)) | 높음 | 0단계 약 2주 뒤 결정, 안 되면 B로 진행 |
| D 사용 중 화면 꺼짐 (검증 안 된 기종에서 재부팅이 필요할 수 있다는 경고, #5242) | 높음 | 긴급 해제 단축키, 종료 시 복원, 재부팅 시 100% 시작 |
| B의 캡처 오염: macOS 15 이후 창 캡처 제외 설정이 ScreenCaptureKit과 시스템 스크린샷에서 무시됨 ([Product Hunt](https://www.producthunt.com/p/jobpath/how-apps-hide-windows-from-screen-capture-and-what-broke-in-macos-15)) | 중간 | D 우선, B 사용 시 문서로 고지 |
| HDR 콘텐츠와 D의 충돌: D는 EDR 모드가 아닐 때 가장 잘 동작 ([BetterDisplay #4983](https://github.com/waydabber/BetterDisplay/discussions/4983)) | 중간 | HDR 표시로 사용자가 판단, 0단계에서 동작 확인 |
| HDR 여유 감소: SDR 밝기를 올릴수록 HDR에 쓸 여유가 줄어듦 ([Adobe Community](https://community.adobe.com/questions-675/how-do-i-make-sure-lr-is-recognizing-my-display-s-full-hdr-range-979939)) | 중간 | 물리적 한계로 문서화, HDR 표시 |
| 사용자의 macOS 개발 경험 부족 | 중간 | 쉬운 모듈부터 구현, 어려운 모듈은 Claude가 골격 |
| 빌드마다 손쉽게 사용 권한이 풀림 | 낮음 | Apple Developer 팀 서명으로 빌드 |
| 장시간 고휘도 사용 시 패널이 전력·온도에 따라 스스로 출력을 제한 ([BetterDisplay 가이드](https://betterdisplay.pro/guide/tutorials/xdr-and-hdr-brightness-upscaling/)) | 낮음 | 기록만 하고 우회하지 않음 (P2) |

## 프로젝트 운영

코드는 `~/Desktop/Bright` 폴더에서 git으로 관리한다. 처음부터 GitHub 비공개 저장소(이름 AlwaysBrightDisplay)에 올리고, MVP 시점에 공개로 전환한다.

### 저장소와 작업 방식

- 공개로 바꾸면 그동안의 커밋 기록이 그대로 보인다. 문제를 풀어온 과정 자체가 포트폴리오가 된다.
- 비공개 기간에는 화면이 꺼질 위험이 있는 실험 코드를 공개하지 않아도 된다.
- Issues로 할 일을 관리하고, Milestones로 단계를 나눈다 (준비·0·1·2·3단계).
- 기능마다 브랜치를 만들고 PR로 합친다. 혼자 작업해도 PR 설명을 쓴다.
- 단계가 끝날 때 태그를 붙인다.
- 커밋 메시지는 영어 접두어에 한국어 설명을 붙인다. 예: `feat: 밝기 키 가로채기 추가`

### 폴더 구조

```
Bright/
├── App/                 메뉴바 앱 (Xcode 프로젝트)
├── Packages/
│   ├── BrightnessCore/  순수 로직 + 테스트
│   ├── SystemBridge/    시스템 연동 (비공개 API 격리)
│   └── BoostEngines/    DirectEngine(D), OverlayEngine(B)
├── Tools/measure/       Python 측정 분석
├── docs/
│   ├── research/        조사 문서
│   ├── adr/             설계 결정 기록
│   └── measurements/    측정 결과
├── README.md            한국어
└── LICENSE              MIT
```

### 문서·라이선스·서명

- README는 한국어로 쓴다. 저장소 설명(About)과 토픽만 검색용으로 영어 한 줄을 둔다.
- 라이선스는 MIT다. GPL 프로젝트(BrightIntosh, BrightXDR 등)의 코드는 복사하지 않고, 참고한 자료는 출처를 밝힌다.
- 클린룸 원칙: Apple 프레임워크와 공개 자료만 분석한다. 다른 앱의 실행 파일은 분석하지 않고, Apple 바이너리나 덤프는 저장소에 올리지 않는다.
- 빌드는 Apple Developer 팀 서명으로 한다. 공증된 DMG 배포 여부는 3단계에서 정한다.

## 결정 기록

지금까지의 결정은 모두 2026-11-06 논의에서 정했다. 새 결정은 표 맨 위에 추가하고, 중요한 것은 `docs/adr/`에 ADR로 옮긴다.

| 날짜 | 결정 | 이유 |
| --- | --- | --- |
| 2026-11-06 | 협업은 b 중심: 사용자가 구현하고 위험한 연구는 Claude가 맡음 (2026-11-13 확정) | 포트폴리오 코드를 직접 설명할 수 있어야 함 |
| 2026-11-06 | 앱·저장소 이름 AlwaysBrightDisplay, 코드 위치 `~/Desktop/Bright` | iCloud 데스크탑 동기화 꺼짐 |
| 2026-11-06 | 자동 밝기는 부스트 진입 시 끄고, 100% 이하로 돌아오면 복원 | D 엔진 조건, 사용자 설정 존중 |
| 2026-11-06 | 총 32단계, 부스트 16칸은 같은 EV 간격 | macOS 슬라이더가 늘어난 느낌 |
| 2026-11-06 | 상한 1000nit 고정, 1600nit 미지원 | 패널 보호 |
| 2026-11-06 | HDR 콘텐츠는 메뉴바 표시만, 자동 동작 없음 | 사용자가 직접 판단 |
| 2026-11-06 | 배터리·발열 자동 제한 없음 | 사용자 주권 |
| 2026-11-06 | 메뉴바 중심 앱, OSD에 숫자 없음 | 슬라이더만으로 충분 |
| 2026-11-06 | 비공개 저장소로 시작해 MVP 때 공개, MIT, README 한국어 | 과정이 보이는 포트폴리오 |
| 2026-11-06 | D를 주 엔진, B를 대체 엔진으로 | 픽셀 불변, 캡처에 영향 없음 |
| 2026-11-06 | 비공개 API 허용, 모듈로 격리 | 공개 API로는 불가능 (Apple DTS 답변) |
| 2026-11-06 | 프리셋 방식 제외 | macOS 26.3부터 차단 |
| 2026-11-06 | 감마 테이블 방식 배제 | Photoshop 등에서 색이 틀어짐 |

## 열린 질문

- [x] 협업 방식: b 중심 방식으로 확정할지 (역할 분담과 학습 계획)
- [ ] 0단계: macOS 16칸의 실제 nit 곡선과 N100 값
- [ ] 0단계: 앱에서 실제 nit 값을 읽을 수 있는지
- [ ] 0단계: D 엔진이 M1 Pro·macOS 27.2에서 동작하는지, HDR 감지가 되는지
- [ ] 3단계: 공증된 DMG를 배포할지

## 참고 자료

- [MacBook Pro (16-inch, 2021) 기술 사양 – Apple](https://support.apple.com/111901)
- [Mac에서 사용자 지정 레퍼런스 모드 만들기 – Apple](https://support.apple.com/guide/mac-help/mchl50ecf3c4)
- [Public API for system-wide SDR luminance control on built-in XDR? – Apple Developer Forums](https://developer.apple.com/forums/thread/850208)
- [maximumExtendedDynamicRangeColorComponentValue 동작 – Apple Developer Forums](https://www.developer.apple.com/forums/thread/810008)
- [Trying to get past the 500 nits limit of the MacBook Pro – Alin Panaitiu](https://alinpanaitiu.com/blog/over-500nits-failed/)
- [Direct Brightness Upscaling in macOS 26.3+ – BetterDisplay #4983](https://github.com/waydabber/BetterDisplay/discussions/4983)
- [Direct brightness upscaling for the built-in XDR display – BetterDisplay #5242](https://github.com/waydabber/BetterDisplay/issues/5242)
- [XDR/HDR 밝기 업스케일링 가이드 – BetterDisplay](https://betterdisplay.pro/guide/tutorials/xdr-and-hdr-brightness-upscaling/)
- [How apps hide windows from screen capture – and what broke in macOS 15 – Product Hunt](https://www.producthunt.com/p/jobpath/how-apps-hide-windows-from-screen-capture-and-what-broke-in-macos-15)
- [macOS Tahoe: All the Little Changes – MacRumors](https://www.macrumors.com/2025/06/11/macos-tahoe-all-the-little-changes/)
- [macOS 베타·업데이트 일정 – Macworld](https://www.macworld.com/article/671123/how-to-install-macos-monterey-beta.html)
- [Lunar 6.0 – TidBITS](https://tidbits.com/?p=61985)
- [M4 MacBook Pro 디스플레이 – iDownloadBlog](https://www.idownloadblog.com/?p=1017716)
- [Lightroom HDR 범위 – Adobe Community](https://community.adobe.com/questions-675/how-do-i-make-sure-lr-is-recognizing-my-display-s-full-hdr-range-979939)
- 유사 프로젝트: [xdr-boost](https://github.com/levelsio/xdr-boost), [BrightIntosh](https://github.com/niklasr22/BrightIntosh)
- 학습: [The Swift Programming Language](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/), [MenuBarExtra – Apple](https://developer.apple.com/documentation/swiftui/menubarextra)
- 프로젝트 문서: `claude/01-feasibility-research.md`(조사), `claude/02-requirements.md`(요구사항)
