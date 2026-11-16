# AlwaysBrightDisplay — 1차 조사: 유사 프로젝트 & 기술 타당성

- 작성일: 2026-11-06
- 대상 기기: MacBook Pro 16" (2021, M1 Pro), 내장 Liquid Retina XDR
- 사용자 목표: SDR 밝기 범위를 0–500 nit → 0–1000 nit로 확장. macOS 기본 설정처럼 자연스럽게 조작. 감마 값을 건드리지 않고 OS 기능을 이용(Photoshop 등 색 작업에서 색 틀어짐 방지).
- 참고: 이 문서는 조사 시점의 기록이다. 이후 확정된 결정은 `docs/requirements.md`와 `docs/plan.md`를 따른다.

---

## 1. 결론 요약

1. **하드웨어는 가능하다.** Apple 공식 스펙상 이 패널은 전체 화면 1000 nit를 지속할 수 있고, SDR 500 nit 제한은 소프트웨어 정책이다.
2. **"공개 API만으로, 감마 없이, OS가 SDR 기준 밝기 자체를 올리는" 방법은 현재 없다.**
   - Apple DTS(개발자 기술 지원)가 포럼에서 다른 앱의 SDR 휘도를 조절하는 공개 API(조합 포함)는 없다고 답했다. NSScreen의 EDR 값은 읽기 전용이다.
   - 가장 네이티브했던 "프리셋 편집" 방식은 macOS 26.3에서 Apple이 의도적으로 차단했다(범위 밖 프리셋 자동 삭제).
3. 현행 macOS(26.3+ / 27)에서 감마를 쓰지 않는 현실적 경로는 두 가지다.
   - **B. EDR 오버레이(곱셈 합성)**: 공개 API, 감마 테이블 미사용. 다만 컴포지터 단계에서 픽셀 값을 곱하는 방식이다.
   - **D. 직접 하드웨어 밝기 제어**: 픽셀은 그대로 두고 백라이트를 올린다. 비공개 API를 써야 하고 실험 단계다.
4. 제안: 요구사항 3번을 "구현 제약"에서 **측정 가능한 품질 기준(색 보존)** 으로 다시 정의하고, Phase 0에서 B와 D를 이 Mac에서 실측 비교해 엔진을 결정한다.

---

## 2. 하드웨어 / OS 사실

| 항목 | 내용 | 출처 |
|---|---|---|
| M1 Pro 16" 스펙 | XDR 1000 nit 지속(전체 화면), 1600 nit 피크(HDR 전용), SDR 500 nit | Apple 기술 사양 111901 |
| 1000 nit의 의미 | 일반 동작 조건, D65 화이트포인트에서 전체 화면으로 지속 가능한 휘도 (커스텀 레퍼런스 모드의 "전체 화면 기능으로 휘도 제한" 옵션 설명) | Apple 지원 문서 mchl50ecf3c4 |
| 후속 기종 | M3: SDR 600 nit. M4: 밝은 야외에서 SDR 최대 1000 nit (자동 관리, 슬라이더로 수동 도달 불가). M1 Pro에는 해당 없음 | MacRumors, iDownloadBlog |
| EDR 기본 개념 | 픽셀 값 1.0 = 현재 SDR 최대 밝기. 패널이 더 밝게 낼 수 있으면 그 위가 headroom | Apple Metal 문서 |
| SDR 상한을 정하는 곳 | WindowServer와 corebrightnessd(CoreBrightness)가 주변광 센서 값에 따라 SDR 상한을 관리. 관련 내부 심볼(CBEDR의 brightnessCap/panelMax, CBDisplayModuleSKL의 getSDRNitsCapped 등)은 export되지 않아 사용자 공간에서 링크 불가 | Alin Panaitiu(Lunar 개발자) 2022 조사 |
| 공개 API 여부 | EDR 옵트인(CAMetalLayer.wantsExtendedDynamicRangeContent 등)은 앱 자신의 레이어에만 적용. 다른 앱의 SDR 휘도를 바꾸는 공개 API 없음. Feedback FB25178506이 개선 요청으로 접수됨 | Apple Developer Forums 850208 (DTS 답변) |
| 발열·전력 | 높은 주변 온도에서 패널 밝기가 제한될 수 있음. 1000 nit 사용 시 배터리 소모 큼 | Digital Trends, iOSHacker |

---

## 3. 유사 프로젝트

| 이름 | 형태 | 방식 | 비고 |
|---|---|---|---|
| Vivid | 유료, Mac App Store | 표준 Apple API를 쓴다고만 밝힘 (세부 비공개) | 분할 화면 무료 체험. 경쟁사 비교 페이지에 하이라이트 날아감 등 색 문제 보고 언급. 실측이 약 700 nit였다는 포럼 보고도 있음 |
| BrightIntosh | 오픈소스(GPL-3.0), App Store | 기본 모드는 감마 계열로 추정(f.lux 충돌·HDR 영상 클리핑이 알려진 문제). 오버레이 대체 모드 제공 | macOS 14.6+. 오버레이 모드는 색이 더 정확하지만 Mission Control/Spaces 전환 시 미적용, 스크린샷 도구 방해 |
| Lunar | 상용(일부 무료) | 구 XDR Brightness → "Full Range"(프리셋 기반, BetterDisplay 개발자와 공동 개발) | Full Range는 HDR 클리핑 없음·자동 밝기 유지·토글 시 1–2회 깜빡임. macOS 26.3에서 차단되어 톤매핑 방식으로 대체 |
| BetterDisplay | 상용(Pro) | 4가지: Direct(26.3+, 실험) / 구 Native 프리셋(26.3에서 불가) / Color table / Metal | 방식이 가장 다양하고 공개 이슈 트래커에 기술 정보가 많음 |
| DisplayBuddy UltraBright | 상용 | 비공개 | 1600 nit까지 확장 |
| xdr-boost | 오픈소스(약 250줄 Swift) | 보이지 않는 Metal 오버레이 + multiply 합성 + EDR 값 > 1.0 | 색 보존을 "주장"하지만 측정 데이터 없음 |
| BrightXDR | 오픈소스 PoC(GPL-3.0) | MetalKit 오버레이 + 블렌딩 필터 | Spaces 전환 중 미적용, 미리보기·영상 재생 중 흰 화면 문제 |
| Fullbright | 오픈소스(MIT) | 2×2 px EDR CAMetalLayer 창으로 EDR 유도 후 감마 테이블 스케일, 60 Hz로 재적용 | 전형적인 감마 방식 |

---

## 4. 구현 방식 분류

모든 방식은 두 단계로 나뉜다. (1) 패널 백라이트를 SDR 상한 위로 올린다. (2) SDR 콘텐츠가 그 빛을 쓰도록 다시 매핑한다. 차이는 (2)를 어디서 하느냐다.

### A. 감마(컬러) 테이블 — 요구사항 위배
- 원리: 작은(보이지 않는) EDR 콘텐츠로 디스플레이를 EDR 모드로 만든 뒤, 디스플레이 감마 테이블을 1.0 이상으로 스케일해 SDR 출력을 올린다.
- 사례: Fullbright, BrightIntosh 기본 모드(추정), BetterDisplay color table, 구 Lunar XDR.
- 문제: HDR 영상 클리핑, f.lux 등 감마를 쓰는 앱과 충돌. BetterDisplay 개발자에 따르면 자동 밝기가 켜져 있으면 macOS가 컬러 테이블을 SDR·HDR 전체 범위에 적용해 1000 nit 부근 하이라이트가 뭉개지고, EDR 모드를 벗어난 뒤 감마·콘트라스트가 틀어질 수 있다.

### B. EDR 오버레이(곱셈 합성) — 공개 API, 감마 미사용
- 원리: 화면 전체를 덮는 투명 창에 EDR 값(>1.0)을 가진 Metal 레이어를 multiply로 합성 → 컴포지터가 아래의 모든 픽셀에 k배를 곱한다.
- 사례: xdr-boost, BrightXDR, BrightIntosh 오버레이 모드, BetterDisplay Metal.
- 장점: 감마 LUT·ColorSync 보정을 건드리지 않는다. 선형 광량 공간에서 균일하게 곱해지면 색 관계가 보존된다(이론상).
- 문제: Mission Control/Spaces 전환 중 미적용, 스크린샷 도구 방해, 흰 화면 깜빡임(BrightXDR), HDR 콘텐츠 과다 밝기·클리핑, GPU 부하·전력 증가.
- 검증 필요: 실제 합성 공간(선형인지), 색 보존 정도, 하드웨어 커서 밝기 불일치 여부, headroom이 줄어들 때(발열 등) SDR 클리핑.

### C. 프리셋 편집 (BetterDisplay 구 Native, Lunar Full Range) — 가장 네이티브, 현재 차단
- 원리: Apple Display Preset의 SDR 밝기 상한을 스펙 이상으로 편집 → OS가 SDR 범위 자체를 1600 nit까지 인식. 감마·오버레이 없음, HDR 클리핑 없음, 시스템 슬라이더·자동 밝기 그대로 동작.
- 상태: macOS 26.3에서 Apple이 의도적으로 차단. 베타 1–2에서 관련 API가 스펙 초과 값을 거부하기 시작했고, 베타 3부터 그런 프리셋을 자동 삭제. 26.4에서는 프로그램으로 만든 프리셋도 Night Shift 등과 호환되지 않게 됨. SIP 해제 우회도 서명된 dyld 캐시를 수정해야 해서 현실적이지 않음.
- 결론: 요구사항에 가장 부합했지만 현행 macOS에서는 사용 불가. macOS 26.2 이하에 머무는 경우에만 의미가 있다.

### D. 직접 하드웨어 밝기 제어 (BetterDisplay Direct, 2026-03~) — 실험적, 비공개
- 원리(공개된 범위): 앱이 내장 XDR 패널의 하드웨어 밝기를 직접 관리해 범위를 넓힌다. 컬러 테이블 미사용, HDR 클리핑 없음, 0–1600 nit. 구체적인 API는 공개되지 않음.
- 요구 조건: macOS 26.3+, 내장 XDR만, 사용 중 자동 밝기 꺼짐. 패널은 여전히 전력·온도에 따라 출력을 제한할 수 있음.
- 문제: Spaces 전환 등에서 밝기가 Apple 100%로 튀는 현상. M1 Pro에서 아무 변화 없었던 사례와 500 nit에 고정된 사례. 검증되지 않은 기종에서 화면이 꺼져 재부팅이 필요할 수 있다는 경고.
- 결론: "픽셀 무변경"이라는 요구사항 3번의 취지에 가장 가까운 현행 경로. 하지만 리버스 엔지니어링이 필요하고, C처럼 언제든 막힐 수 있다.

### (검토 후 제외) E. 가상 디스플레이 + HDR 톤매핑 스트리밍
- 내장 디스플레이를 흉내 내는 가상 디스플레이에 그린 화면을 HDR로 톤매핑해 스트리밍하는 아이디어. 자원 소모·지연이 커서 제외.

---

## 5. 요구사항 기준 비교

| 기준 | A 감마 | B 오버레이 | C 프리셋 | D 직접 |
|---|---|---|---|---|
| 감마 테이블 미사용 | ✗ | ✓ | ✓ | ✓ |
| 픽셀 무변경 (밝기를 OS/하드웨어가 담당) | ✗ | ✗ | ✓ | ✓ |
| 공개 API만 사용 | ✓ | ✓ | ✗ | ✗ |
| HDR 하이라이트 보존 | ✗ | △ | ✓ | ✓ (보고 기준) |
| macOS 26.3+ / 27 동작 | ✓ | ✓ | ✗ | △ (실험) |
| Mac App Store 배포 | ✓ | ✓ | ✗ | ✗ |
| 시스템 슬라이더·자동 밝기와 자연스러운 연동 | △ | △ | ✓ | △ |

### 요구사항 3번 재정의 제안 (확인 필요)
- R3-1. 디스플레이 감마 테이블과 ColorSync 프로파일을 변경하지 않는다.
- R3-2. 부스트는 SDR 출력의 선형 광량 균일 배율이어야 한다. 색도와 톤 관계를 보존하고 SDR 채널 클리핑이 없어야 한다.
- R3-3. HDR 콘텐츠 처리 정책을 명시한다 (보존 / 감쇠 / 해제).
- R3-4. OS의 발열·전력 보호를 우회하지 않는다.
- 검증 방법: 테스트 패턴(그레이 램프, 원색·보조색 패치, 피부톤, 하이라이트 스텝) + 분할 화면 A/B 비교 + 가능하면 1000 nit 이상 측정 가능한 컬러리미터로 휘도·색도 측정.

---

## 6. 다음 단계 제안 (초안)

- 구조: 0–1000 nit 단일 밝기 축(0–500 = macOS 시스템 밝기, 500–1000 = 부스트) + 교체 가능한 부스트 엔진(B / D / 26.2 이하 한정 C) + 공통 UX(밝기 키 연장, 메뉴바, OSD) + 정책·안전장치(배터리, 저전력, 발열, HDR, 잠자기·잠금 복구, 긴급 해제) + 진단·검증 도구.
- Phase 0: 기술 검증 (엔진 PoC + 실측 → 진행 여부 결정)
- Phase 1: MVP
- Phase 2: 고도화 (주변광 연동, HDR 정책)
- Phase 3: 배포

---

## 7. 열린 질문 (사용자 확인 필요)

1. macOS 정확한 버전 (`sw_vers -productVersion`)
2. 요구사항 3번 완화 방향: 공개 API만(B) / 비공개 API 허용(D) / 둘 다 실측 후 결정
3. 배포 범위: 개인용 / GitHub 오픈소스 / Mac App Store / 직접 배포(Developer ID)
4. 부스트를 켠 채로 색 작업을 하는지, 야외·가독성 용도인지
5. HDR 콘텐츠가 있을 때의 동작
6. 배터리·발열 정책 기본값
7. UX: 밝기 키 연장 방식, 주변광 연동 여부, OSD
8. 개발 환경: Xcode, Apple Developer Program, 컬러리미터 보유 여부

---

## 8. 출처

- Apple, MacBook Pro (16-inch, 2021) 기술 사양 — https://support.apple.com/111901
- Apple, Mac에서 사용자 지정 레퍼런스 모드 만들기 — https://support.apple.com/guide/mac-help/mchl50ecf3c4
- Apple Developer Forums, Public API for system-wide SDR luminance control on built-in XDR? — https://developer.apple.com/forums/thread/850208
- Apple, Performing your own tone mapping (Metal) — https://developer.apple.com/documentation/metal/performing-your-own-tone-mapping
- BetterDisplay #5049 (26.3 프리셋 차단) — https://github.com/waydabber/BetterDisplay/issues/5049
- BetterDisplay #4983 (26.3+ Direct 논의) — https://github.com/waydabber/BetterDisplay/discussions/4983
- BetterDisplay #5242 (Direct 업스케일링 테스트) — https://github.com/waydabber/BetterDisplay/issues/5242
- BetterDisplay 가이드, XDR/HDR 밝기 업스케일링 — https://betterdisplay.pro/guide/tutorials/xdr-and-hdr-brightness-upscaling/
- BetterDisplay Wiki — https://github.com/waydabber/BetterDisplay/wiki/XDR-and-HDR-brightness-upscaling
- Lunar 6.6.0 릴리스 노트 — https://newreleases.io/project/github/alin23/Lunar/release/v6.6.0
- Lunar 변경 기록 — https://lunar.fyi/changelog
- Alin Panaitiu, Trying to get past the 500 nits limit of the MacBook Pro — https://alinpanaitiu.com/blog/over-500nits-failed/
- BrightIntosh — https://github.com/niklasr22/BrightIntosh , https://mac.softpedia.com/get/System-Utilities/BrightIntosh.shtml
- Vivid (App Store) — https://apps.apple.com/us/app/id6443470555
- DisplayBuddy vs Vivid — https://displaybuddy.app/displaybuddy-vs-vivid
- xdr-boost — https://github.com/levelsio/xdr-boost
- BrightXDR — https://github.com/starkdmi/BrightXDR
- Fullbright — https://github.com/137137137/Fullbright
- MacRumors, M3 MacBook Pro 20% 밝은 디스플레이 — https://www.macrumors.com/2023/10/30/new-macbook-pros-20-percent-brighter-displays/
- iDownloadBlog, M4 MacBook Pro 디스플레이 — https://www.idownloadblog.com/?p=1017716
- 9to5Mac, macOS 27 HDR 변경 — https://9to5mac.com/?p=1072530
