# D 엔진(백라이트 직접 제어) 공개 자료 (0단계 0-4)

확인 날짜: 2026-11-19 (원 보고서 2026-11-19 작성, 같은 날 원문과 다시 대조, #13) · 0-6 R1 갱신 2026-11-24 (§7, #24)

이 문서는 macOS 26.3 이후 내장 XDR의 SDR 밝기를 500nit 위로 올리는 방법에 대한 공개 자료를 모은다. 0-6(D 엔진 연구)의 위험 판단에 쓴다.

- 클린룸: 다른 앱(BetterDisplay, Lunar, Solis 등)은 공개 이슈·토론, 릴리스 노트, 가이드, 제품 페이지만 근거로 썼다. 실행 파일과 소스 코드는 보지 않았다. GPL 프로젝트(BrightIntosh 등)는 앱 스토어 소개만 봤다.
- 인용은 출처마다 짧은 구절 하나까지만 쓰고, 나머지는 요약했다. 비공개 이름은 이름과 뜻만 적는다.
- 확인 표시
  - [열람]: 원문을 직접 열어 읽었다.
  - [검색 요약]: 검색 결과 발췌만 봤다.
  - [막힘]: 원문을 열지 못했다.
- 근거 유형
  - 공식: Apple 문서
  - 커뮤니티: 이슈·토론·블로그·포럼·다른 앱의 공개 문서. "(개발자)"는 BetterDisplay 개발자의 글이다.
  - 경쟁 제품 주장: 상용 앱 제작자의 설명. 검증 불가.
  - 가설: 자료에서 추론했고 확인하지 않았다.
  - 0-4 확인: `docs/research/brightness-chain.md`의 관찰·코드 확인과 같은 내용이다. 상태 표기는 그 문서를 따른다.
- 날짜는 GitHub가 표시하는 UTC 날짜다.

## 1. 요약

| 질문 | 요약 | 확신도 |
|---|---|---|
| 26.3에서 막힌 것 | 프리셋 경로가 막혔다. beta 1·2에서 범위 밖 프리셋을 받지 않게 됐고, beta 3부터 부팅 때 프리셋을 검증해 실패한 것을 지운다. 거부되는 필드 이름은 공개되지 않았다. Apple 공식 언급은 없다. | 높음(무엇이 막혔나), 낮음(필드) |
| BetterDisplay direct upscaling (#5242) | 앱이 패널 밝기를 직접 관리하는 실험 기능이다. macOS 26.4에서 M1 Pro부터 M5 Max까지 동작 보고가 있고, 개발자가 M1 Pro로 직접 테스트했다. 원리는 EDR·색표·Metal 없이 피크 밝기를 바꾸는 다른 방법이라고만 밝혔다. | 높음(동작 기종), 낮음(구체 API) |
| macOS 27 상태 | BetterDisplay 5에 direct 기능이 유지된다. 27.0·M5에서 사용 보고가 있다. PROLED MBP는 지원하지 않는다. M1 Pro + 27.x 공개 보고는 없다. (11-24) macOS에서 M1 Pro + 27.x 보고는 여전히 없다(§7). | 중간 |
| Apple 공식 자료 | 사용자 레퍼런스 모드로 SDR 피크를 500nit 위로 올릴 수 있다는 언급은 없다. 26.3 이후 변경 설명도 없다. | 중간 |
| 열·제한 | Apple은 고온·고휘도가 이어지면 밝기를 제한한다고 안내한다. 개발자는 패널이 지속 1000nit 정격이라 그 위에서는 패널 보호가 밝기를 낮춘다고 설명한다. | 높음(제한 존재), 낮음(신호 이름) |
| 27.2 이후 새 공개 사례 (11-24 추가, §7) | 오픈소스 앱 Overbright는 27.2 이후 기본 방식으로 내장 프레임버퍼의 문서 없는 속성 `BLNitsCap`·`IOMFBBrightnessLevel`을 직접 쓴다고 설명한다. M1 Pro는 시험하지 않았다. Linux에서는 14" M1 Pro의 DCP가 500nit 값 위의 스왑 밝기를 받아 밝아졌다는 보고가 있다(측정 없음). | 중간(방식 설명), 낮음(M1 Pro·macOS) |
| 그 밖의 D 방식 글 | 2022년 Lunar 개발자 블로그가 밝기 경로를 분석했다(실패 기록). 상용 앱 Solis는 디스플레이 드라이버의 밝기 상한을 올린다고 주장한다(검증 불가). | 중간 |

## 2. 주장 표

### 2.1 26.3에서 막힌 것

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D1-1 | 26.3 beta에서 native XDR upscaling 토글이 켜지지 않게 됐다. 개발자는 26.3이 프로그램으로 만든 사용자 프리셋 전반을 막는 것 같다고 봤다. 사용자 프리셋을 만들다 WindowServer가 크래시했다고 적었다. | 커뮤니티(개발자) | BetterDisplay #4929 | 2025-12-16 · MBP · 26.3 beta 1 | [열람] |
| D1-2 | beta 1·2에서는 내부 프리셋 API가 범위 밖 프리셋을 받지 않았다. 저장된 프리셋 파일을 고치면 우회할 수 있었다. 우회는 최초 설정 때 재부팅 1회가 필요했고 v4.1.2–v4.1.3에만 들어갔다. | 커뮤니티(개발자) | #4983 (2026-03-11 개발자 답글), #4929 (2025-12-17, 2026-01-13), Releases v4.1.3 | 2025-12 – 2026-01-22 · 26.3 beta 1·2 | [열람] |
| D1-3 | beta 3부터 부팅 때 모든 프리셋을 같은 알고리즘으로 검증한다. 실패한 프리셋은 `luminance out of range` 오류와 함께 지운다. 개발자는 검증 단계가 로그에 보인다고 적었다. | 커뮤니티(개발자) | #4983 | 2026-03-11 글 · 26.3 beta 3 이후 | [열람] |
| D1-4 | #5049: beta 1–2에서 관련 API가 사양보다 높은 밝기 값을 거부했다. beta 3에서는 그런 값을 담은 프리셋을 지운다. 개발자는 Apple의 의도로 해석했다. | 커뮤니티(개발자) | #5049 | 2026-01-27 · 26.3 beta 3 | [열람] |
| D1-5 | v4.1.5는 26.3의 강화된 프리셋 검증 때문에 native XDR upscaling을 뺐다(#4936, #5049). | 커뮤니티(릴리스 노트) | Releases v4.1.5 | 2026-02-11 · 26.3 | [열람] |
| D1-6 | Lunar v6.9.6은 26.3이 native XDR 알고리즘을 막아 tone-mapping 방식으로 돌아갔고, Enhance Contrast도 껐다. v6.9.7은 26.3 이상에서 "Unlock preset" 기능을 지웠다. | 커뮤니티(변경 기록) | Lunar changelog | 2026-01-30, 2026-02-12 | [열람] |
| D1-7 | 26.4에서 더 잠겨, 프로그램으로 만든 프리셋에서는 Night Shift 같은 기본 기능도 쓸 수 없게 됐다고 개발자가 적었다. | 커뮤니티(개발자) | #4983 | 2026-03-20 · 16" M3 Max · 26.4 | [열람] |
| D1-8 | 거부되는 필드가 무엇인지는 공개 원문에 없다. 개발자 표현은 "디스플레이 범위 밖", "사양보다 높은 밝기", `luminance out of range`까지다. Solis 제작자는 패널의 기본 SDR 정격(500 또는 600nit)을 넘는 지속 SDR 밝기를 검증한다고 설명한다. SDR 휘도 상한 검증일 가능성이 높다. | 커뮤니티(개발자) + 경쟁 제품 주장(검증 불가) + 가설 | #4983, #5049; Solis "BetterDisplay brightness stopped working on macOS 26.3" | 2026-09-12 갱신(Solis 글) | [열람] |
| D1-9 | 의도였는지에 대한 개발자 판단은 여러 번 바뀌었다. 2025-12-17에는 의도적으로 보인다고 했고, 12-31에는 부산물로 봤다. 2026-01-27·02-12에는 의도적이라고 했다. 04-08에는 새 디스플레이 제품을 위한 변경의 부작용 쪽으로 기울었다. 색표 기반 소프트웨어 업스케일링은 막지 않았다는 점이 근거였다. | 커뮤니티(개발자) | #4929, #4983, #5242 | 2025-12-17 – 2026-04-08 | [열람] |
| D1-10 | Apple 릴리스 노트에 프리셋 검증 변경 언급은 없다. 26.3 패치 노트 요약은 Apple이 공개한 새 기능이 없다고 적는다. 디스플레이·프리셋 언급도 없다. | 커뮤니티(2차 자료) | Mr. Macintosh, macOS Tahoe 26.3 | 2026-02-12 갱신 · 26.3 (25D125) | [열람] |
| D1-11 | 한 사용자는 프리셋 검증 알고리즘이 `ProDisplayLibrary.framework`에 있다고 적었다. 이 프레임워크가 dyld 공유 캐시 안에 있어 패치가 비현실적이라고도 했다. 근거는 제시하지 않았다. | 커뮤니티 | #4983 | 2026-02-16, 03-11 · 26.3 | [열람] |

### 2.2 BetterDisplay direct upscaling (#5242)

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D2-1 | 26.3부터 쓸 수 없는 native upscaling을 대신하는 실험 기능이다. 본문은 HDR을 자르지 않고, 색표 조정이 필요 없고, SDR 0–1600nit 범위를 준다고 설명한다. 테스트되지 않은 MBP는 화면이 꺼져 재부팅이 필요할 수 있다고 경고한다. | 커뮤니티(개발자) | #5242 본문 | 2026-03-26 · 26.4 | [열람] |
| D2-2 | 앱이 패널 밝기를 직접 관리한다. 그래서 자동 밝기, 제어 센터 밝기, 앱이 관리하지 않는 키보드 밝기와 함께 쓸 수 없다. | 커뮤니티(개발자) | #5242 본문; BetterDisplay Guide "Device Control" | 2026-03-26 | [열람] |
| D2-3 | 본문의 확인 기종(26.4): M1 Pro·Max, M2 Pro, M3 Max, M4 Pro, M5 Pro·Max. 개발자는 M3 Max와 M1 Pro MBP로 테스트했다. 사용자 보고로 16" M1 Max, 14" M5, M5 Max, 14" M4 Pro(26.4 beta)가 있다. 개발자는 모든 MBP 세대에서 동작한다고 정리했다. | 커뮤니티(개발자, 사용자) | #5242 | 2026-03-27 – 04-15 · 26.4 | [열람] |
| D2-4 | M1 Pro에서 "안 됨" 보고는 두 건이다. 14" M1 Pro·26.4 사용자는 옵션을 켜도 변화가 없다고 했다. 개발자는 앱 메뉴의 "Brightness Upscaling (Direct)"도 켜야 한다고 답했고, 후속 답은 없다. M1 MBP 사용자도 500nit에 머문다고 했고 같은 답을 받았다. 하드웨어 미지원으로 확인된 M1 Pro 사례는 없다. | 커뮤니티 | #5242 | 2026-04-02, 04-26 · 14" M1 Pro · 26.4 (25E246) | [열람] |
| D2-5 | 공개된 원리는 한 줄이다. EDR을 켜거나 색표·Metal을 쓰지 않고 피크 밝기를 바꾸는 다른 방법을 찾아 프리셋 문제를 피했다고 했다. 꼼수에 가깝고, Apple이 싫어할 수 있어 망설인다고도 적었다. 구체 API는 밝히지 않았다. | 커뮤니티(개발자) | #4983 | 2026-03-11 · 16" M3 Max · 26.3–26.4 | [열람] |
| D2-6 | 직접 제어 중에는 macOS 기본 밝기 값이 1.0에 머물고, 앱이 패널 밝기를 따로 바꾼다. 다른 앱이나 시스템이 기본 밝기를 다시 적용하면 패널 밝기가 리셋된다. 앱은 밝기 변경 알림을 받으면 약 1.5초 뒤(디바운스) 자기 설정을 복원한다. 값이 어긋나지 않는 리셋은 앱이 모를 수 있다. | 커뮤니티(개발자) | #5242 | 2026-03-30 · 26.4 | [열람] |
| D2-7 | 초기 구현은 P3-600 프리셋과 자동 밝기 끔이 필요했다. P3-600은 HDR 가능 프리셋이라 HDR이 잘리지 않는다. 대신 macOS가 HDR을 피크 600nit 기준으로 톤매핑하고, 그 결과가 사용자가 고른 밝기로 다시 매핑된다. | 커뮤니티(개발자) | #4983 | 2026-03-20 · 16" M3 Max · 26.4 | [열람] |
| D2-8 | HDR 동적 범위가 레퍼런스 모드보다 좁다(테스트 패턴에서 약 1200–1300nit까지 구분). 밝기를 올리면 SDR과 HDR이 함께 올라가고, 톤매핑은 늘어난 헤드룸을 따르지 않는다. 개발자는 정확성이 중요한 HDR 편집에는 권하지 않았다. | 커뮤니티(개발자) | #5242 | 2026-03-28, 03-29 · 26.4 | [열람] |
| D2-9 | 가이드의 요구조건은 기본 Apple 밝기 제어, 지원되는 XDR 프리셋, SDR 피크보다 높은 HDR 피크다. 진입할 때 자동 밝기를 끄고 이전 프리셋·밝기·자동 밝기 상태를 저장해 종료 때 복원한다. 기본 범위는 0–1600nit다. 최대값은 보고된 HDR 한계가 기본이고 시스템 최대값을 넘지 못한다. 전력·온도 때문에 패널이 밝기를 제한할 수 있다. | 커뮤니티(앱 공식 가이드) | BetterDisplay Guide "Increase desktop brightness on an XDR or HDR display", "Device Control" | 날짜 표기 없음 · v5.x | [열람] |
| D2-10 | PROLED MBP에서는 direct 제어를 쓸 수 없다. 가이드는 이 기종의 HDR 동작과 충돌한다고 설명한다. | 커뮤니티(앱 공식 가이드) | Guide "Device Control" | PROLED 모델 | [열람] |
| D2-11 | HDR 콘텐츠가 보이면 디스플레이가 EDR 모드로 자동 전환된다. 사라지면 돌아오면서 밝기가 리셋되고, 앱이 몇 초 안에 보정했다. 개발자는 EDR을 고정하는 옵션(Force EDR mode)을 넣었다. | 커뮤니티(개발자) | #5242 | 2026-05-03, 05-04 · 26.4 | [열람] |
| D2-12 | Force EDR mode는 긴 잠자기 뒤 CPU를 많이 쓰고 앱이 멈출 수 있다(#5441, v4.3.4 알려진 문제). 27.0·M5에서 EDR 전환마다 화면이 1–2초 어두워졌고 Force EDR로 해결됐다는 보고가 있다. 개발자는 다음 버전부터 기본으로 켠다고 답했다. 가이드는 기본 켬이고, 다른 외장 Apple 디스플레이도 EDR 모드로 들어갈 수 있다고 적는다. 같은 가이드의 튜토리얼 화면 설명은 "꺼짐"이라 문서 안에서 다르다. | 커뮤니티 | #5441; #5803; Guide | 2026-05-19; 2026-09-11, 09-21 · Mac17,2 (M5) · 27.0 · v4.3.6 | [열람] |
| D2-13 | 1000nit 초과는 어두운 화면에서 잘 된다. 패널은 지속 1000nit 정격이라, 밝은 화면이면 패널 보호가 빠르게 밝기를 낮춘다. 개발자는 이것이 정상이고 direct 고유 문제가 아니라고 했다. 기본 설정에서 1000nit는 슬라이더 약 70%다. | 커뮤니티(개발자) | #5242 | 2026-03-29, 04-10 | [열람] |
| D2-14 | True Tone과 함께 동작한다. | 커뮤니티(개발자) | #5242 | 2026-03-27 · 26.4 | [열람] |
| D2-15 | 해제할 때 복원이 실패하는 경우가 있다. 한 사용자는 direct를 끈 뒤 프리셋이 600nit 프리셋에 남거나 자동 밝기 상태가 달라졌다고 보고했다. 개발자는 기억한 정보가 덮어써질 수 있다고 인정했다. v5.3.1은 macOS가 이전 밝기·프리셋을 바로 적용하지 못하면 다시 시도하게 고쳤다. | 커뮤니티 | #5242; #6084; Releases v5.3.1 | 2026-04-21; 2026-11-18 | [열람] |
| D2-16 | 안정판 v4.3.3에 direct upscaling(#5242)이 실험 기능으로 들어갔다. 같은 판에 최소·최대 nit 범위(#5252), CLI 토글(#5388), Shortcuts 동작(#5400)도 있다. #5242의 마일스톤은 v4.3.0(pre-release, 05-11)이다. BetterDisplay 공식 사이트는 macOS 26.3 이상에서 direct를 지원한다고 적는다. | 커뮤니티(릴리스 노트, 공식 사이트) | Releases v4.3.3; #5242; betterdisplay.pro | 2026-05-15; 2026-11-19 열람 | [열람] |

### 2.3 macOS 27 상태

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D3-1 | BetterDisplay 5는 macOS 26.3 이상과 27을 지원한다. macOS 27.3용 기능을 담은 v5.3.1 pre-release에도 Direct XDR control 복원 수정이 있어, 기능이 유지되고 있다. | 커뮤니티(릴리스 노트) | Releases v5.3.1; README | 2026-11-18 | [열람] |
| D3-2 | 27.0·M5 MBP 사용자에게 개발자가 direct 제어를 권했다. 같은 답에서, direct와 색표 제어를 모두 끄면 쓰이는 compositor 필터 오버레이를 포함해 모든 오버레이가 App Store·Touch ID 화면과 충돌한다고 설명했다(macOS 보안 설계). 이 이슈의 실제 원인은 사용자가 채도 설정으로 찾았다. | 커뮤니티(개발자) | #5813 | 2026-09-16 · M5 · 27.0 | [열람] |
| D3-3 | 27.0·M5에서 direct를 쓰는 사용자가 EDR 전환 때 화면이 어두워진다고 보고했다(D2-12). 27.0에서도 direct 자체는 동작한다. | 커뮤니티 | #5803 | 2026-09-11 · Mac17,2 · 27.0 | [열람] |
| D3-4 | 27에서 잠자기 뒤 밝기가 최소·최대로 튀고 제어 센터 OSD가 남는 문제(#5846)가 v5.1.1에서 고쳐졌다. | 커뮤니티(릴리스 노트) | Releases v5.1.1 | 2026-10-06 · 27.x | [열람] |
| D3-5 | PROLED MBP는 direct를 지원하지 않는다. v5.3.x는 PROLED 밝기 제어 호환성을 따로 조정했다. | 커뮤니티 | Guide; Releases v5.3.1 | 2026-11 | [열람] |
| D3-6 | M1 Pro + macOS 27.x에서 direct 동작 여부를 다룬 공개 보고는 없다. Solis는 27.2에서 M1 Pro부터 M5 Max까지 테스트했다고 주장한다. | 경쟁 제품 주장(검증 불가) | Solis 제품 페이지 | 2026-11-19 열람 | [열람] |
| D3-7 | Lunar 최신판은 v6.11.3이다. 27 관련 기록은 v6.11.0 크래시 수정과 v6.11.1 메뉴 클릭 수정뿐이고, direct 방식 기록은 없다. | 커뮤니티(변경 기록) | Lunar changelog | 2026-07-14 – 10-25 | [열람] |
| D3-8 | (참고) 감마 표 API `CGSetDisplayTransferByTable`가 M5 Pro·Max·Neo에서 화면에 반영되지 않는 버그가 27.2까지 남아 있다. Apple DTS가 27.0.1·M5 Max에서 재현했다고 답했다. M1 Pro 문제는 아니다. BetterDisplay가 M5에서 direct를 권하는 배경이다. | 공식(DTS 답변) + 커뮤니티 | Apple Developer Forums 819331; Discussion #5137 | 2026-03 – 2026-11 초 · M5 Pro·Max · 26.3–27.2 | [열람] (최신 답 본문은 재확인 못 함) |

### 2.4 Apple 공식 자료

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D4-1 | 사용자 레퍼런스 모드에는 "최대 휘도"(nit)와 "전체 화면에서 휘도 제한"(1000nit 제한) 옵션이 있다. MBP 14·16(2021 이후)에서도 나타난다. SDR 피크를 500nit 위로 올릴 수 있다는 언급은 없다. | 공식 | Apple 사용 설명서 "Mac에서 사용자 설정 레퍼런스 모드 생성하기" | macOS 27판 | [열람] |
| D4-2 | MBP 기본 "Apple XDR Display (P3-1600 nits)"는 피크 1600nit XDR을 지원한다. "Apple Display (P3-500 / P3-600 nits)"는 내장 디스플레이 전형 최대 500/600nit 범위다. PROLED는 P3-2000이다. 26.3 이후 변경 설명은 없다. | 공식 | Apple 지원 "Use reference modes with your Apple display" | 2026-11-05 갱신 | [열람] |
| D4-3 | 2021년 사용자 보고: 시스템 환경설정의 사용자 프리셋 화면은 SDR 최대 밝기를 500nit 넘게 넣으면 잘랐다. | 커뮤니티 | MacRumors 포럼 스레드 2319768 | 2021-10-27 · 기기 표기 없음(새 miniLED MBP 스레드) | [열람] |
| D4-4 | BetterDisplay native 방식은 프로그램으로 만든 프리셋으로 SDR 밝기 범위를 다시 정의했다. EDR 모드가 필요 없고 HDR도 잘리지 않았다. 26.3 검증은 UI가 막던 범위를 프로그램 경로에서도 막은 것으로 보인다. | 커뮤니티(개발자) + 가설 | #4929 | 2026-01-27 | [열람] |
| D4-5 | (참고) Apple은 PROLED MBP의 SDR 밝기가 매우 밝은 환경에서 2000nit까지 올라간다고 명시한다. 기종마다 SDR 상한 정책이 다르다. | 공식 | PROLED XDR Display Technical Paper (PDF) | 2026-10 | [열람] |

### 2.5 열·제한

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D5-1 | 메뉴 막대나 제어 센터에 경고 아이콘이 보이면 디스플레이가 제한된 밝기로 동작 중이다. 실내 온도가 높고 매우 밝은 콘텐츠를 오래 보면 생길 수 있다. Apple은 자원 많이 쓰는 앱 종료, 기본 레퍼런스 모드, 온도 낮추기, HDR 창 닫기, 5–10분 잠자기를 권한다. 77°F(25°C) 미만에서도 계속되면 서비스를 받으라고 한다. 이 문서는 2022-02에 처음 보도됐다. | 공식 | Apple 지원 101865; MacRumors 2022-02-04 기사 | 2025-12-19 게시일 · MBP XDR | [열람] |
| D5-2 | 패널은 지속 1000nit 정격이다. 그 위에서는 밝은 콘텐츠면 패널 보호가 수 초 안에 밝기를 낮추고, 어두운 콘텐츠가 오면 다시 올라간다. | 커뮤니티(개발자) | #5242 | 2026-04-10 | [열람] |
| D5-3 | 1600nit 피크는 작은 창과 짧은 시간에만 나오고, 그 뒤 하드웨어가 점차 낮춘다(ABL). | 커뮤니티(개발자) | #4929 | 2026-01-07 · M4 MBP · 26.3 beta | [열람] |
| D5-4 | 패널 출력을 높이면 전력과 열이 는다. 지속 전체 화면 밝기는 작은 하이라이트 피크보다 낮을 수 있다. 흰 화면에서 상단이 떨어지면 지속 출력 제한일 수 있으니 최대값을 낮추라고 안내한다. | 커뮤니티(앱 공식 가이드) | Guide "Increase desktop brightness…" | v5.x | [열람] |
| D5-5 | macOS가 패널 온도 상한을 강제해 해가 되기 전에 밝기를 끌어내린다고 한다. Solis는 "패널의 열 신호"를 읽어 일찍 낮춘다고 주장하지만 신호 이름은 밝히지 않았다. | 경쟁 제품 주장(검증 불가) | Solis 제품 페이지 FAQ | 2026-11-19 열람 | [열람] |
| D5-6 | macOS에 하드 온도 임계값이 있어 디스플레이가 뜨거우면 밝기를 제한한다는 커뮤니티 글이 있다. | 커뮤니티 | MPU Talk, "Lunar breaks past the MacBook Pro brightness limit of 500nits" | 2022-03-24 | [열람] |
| D5-7 | `SLSDisplayIsThermallyLimited`를 다룬 공개 글은 찾지 못했다. 이 이름은 0-4 분석에서 SkyLight의 export 이름으로만 확인했다(뜻: 디스플레이가 열 때문에 제한 중인지). | 0-4 확인(이름만) | brightness-chain.md §4 | macOS 27.2.1 | — |

### 2.6 그 밖의 D 방식 글

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D6-1 | Lunar 개발자 블로그는 WindowServer 로그의 `commitBrightness` 줄(sdr, headroom, limit 값)을 보여 준다. 일반 조명에서는 SDR 400nit, 강한 주변광에서는 500nit가 상한이었다. 사용자 공간에서 상한을 올리는 데는 실패했다. | 커뮤니티(블로그) | Alin Panaitiu, "Trying to get past the 500 nits limit of the MacBook Pro (and failing)" | 2022-02-04 · 14" M1 Max · macOS 버전 표기 없음 | [열람] |
| D6-2 | 같은 글은 CoreBrightness의 내보내지 않은 메서드 이름을 나열한다. 예: `CBNVRAM`의 `backlightNitsMax`·`setBacklightNitsMax:`(백라이트 최대 nit 읽기·쓰기로 보임), `CBDisplayModuleSKL`의 `panelMaxNitsOverride:`·`handleBrightnessCapOverride:`(패널 최대 nit·밝기 상한 덮어쓰기로 보임), `CBEDR`의 `setBrightnessCap:`. 뜻은 이름에서 읽은 것이다. macOS 27에서는 확인하지 않았다. | 커뮤니티(Apple 프레임워크 분석 글) + 가설(뜻) | 위와 같음 | 2022-02-04 | [열람] |
| D6-3 | CoreBrightness가 SDR nit·headroom·상한을 WindowServer에 보내고 `commitBrightness`로 확정하는 구조는 macOS 27.2.1에도 있다. 백라이트 지시는 SDR nit × 적용 headroom이고, 상한은 max(500, min(보정 × SDR nit × headroom, 1600))이다. 로그 모양은 2022년 글과 다르다. | 0-4 확인(확인됨, 코드 확인) | brightness-chain.md §1 단계 6·7, 단계별 메모 7, §6 | macOS 27.2.1 · M1 Pro 16" | — |
| D6-4 | Solis는 디스플레이 드라이버가 노출하는 밝기 레벨과 밝기 상한을 올려 백라이트를 직접 구동한다고 설명한다. HDR 콘텐츠로 EDR 헤드룸이 오르면 물러나 macOS에 맡기고, 크래시 핸들러에서도 원래 밝기를 복원한다고 한다. App Sandbox에서는 백라이트를 제어할 수 없어 앱 스토어판에는 부스트가 없다고 적었다. 같은 글은 26.3 이후 BetterDisplay가 오버레이 방식으로만 후퇴했다고 쓰는데, BetterDisplay는 v4.3.x부터 direct를 제공하므로 정확성이 낮다. | 경쟁 제품 주장(검증 불가) | Solis 제품 페이지, 26.3 안내 글; Product Hunt | 2026-09-12 갱신 · macOS 13–27 · M1 Pro–M5(주장) | [열람] |
| D6-5 | Lunar "Full Range XDR"(v6.6.0)은 BetterDisplay 개발자와 함께 만든 방식이다. HDR을 자르지 않고 자동 밝기를 유지했으며 MBP XDR에서만 동작했다. 26.3에서 "Unlock preset"이 지워진 것으로 보아 프리셋 기반이었고, D 방식은 아니다. | 커뮤니티(변경 기록) + 가설 | Lunar changelog | 2024-02-09 | [열람] |
| D6-6 | BrightIntosh는 MacBook Pro의 HDR 기능으로 최대 밝기를 올린다고 소개한다. LumiMax는 EDR 오버레이를 쓴다고 소개한다. Vivid는 표준 Apple API로 HDR 범위를 쓴다고만 적는다. 셋 다 D가 아니라 EDR 계열(B)로 보인다. | 커뮤니티(제품 소개) + 가설(Vivid 분류) | 앱 스토어 BrightIntosh, Vivid; AlternativeTo LumiMax | 2026-11-19 열람 | [열람] |

## 3. 0-6에 주는 뜻

### 3.1 0-4 결정과의 관계
- N100은 슬라이더 1.0의 SDR nit다. `DisplayNitsKey` 최대값 500이다(brightness-chain.md §3).
- 1000nit 상한(P6)은 SDR 흰색 nit에 건다. 슬라이더 nit × 부스트 배율 ≤ 1000이다. DCP가 스스로 곱하는 `Brightness_Scale`은 넣지 않는다(논리 nit 기준).
- D가 어떤 값을 바꾸는지는 0-6에서 정해진다. 그 값을 SDR 흰색 nit로 바꾸는 관계를 찾아야 같은 상한을 확인할 수 있다(brightness-chain.md §3 "엔진별 적용").
- BetterDisplay의 direct 기본 범위(0–1600nit)는 우리 상한과 다르다. 1000nit는 Apple의 지속 전체 화면 정격과 같다(D2-9, D2-13).

### 3.2 가능성
- 내장 XDR 백라이트를 직접 제어하는 방식은 macOS 26.4–27.x에서 공개적으로 쓰이고 있다. M1 Pro 동작도 개발자가 확인했다(D2-3).
- 26.3에서 막힌 것은 프리셋 경로다. D와는 다른 경로다(D1-2–D1-5).
- 27.0에서 direct 사용 보고가 있고, 2026-11-18 릴리스에도 기능이 유지된다(D3-1–D3-3).
- 가설: BetterDisplay가 말한 요구조건 "SDR 피크보다 높은 HDR 피크"는 0-4의 `AvailableHeadroom` = min(16, 1600 ÷ `EDRState.SDR`)과 관계가 있어 보인다(brightness-chain.md §1 단계 5).
- 0-6 착수 근거는 충분하다(확신도 중간–높음).
- (11-24) 다른 앱이 같은 종류의 직접 제어를 공개 설명했다. 쓰는 값이 0-4 단계 6·7의 `BLNitsCap`·`IOMFBBrightnessLevel`이다(D7-4). 가설: D 경로 후보 1순위는 이 두 속성 쓰기다(R2 ⑥에서 확인, §7.2).

### 3.3 위험
1. Apple이 막을 수 있다. 개발자도 가능성을 인정했다(D1-9, #5242 2026-04-08).
2. 시스템이 밝기를 다시 쓴다. EDR 모드 전환, 제어 센터, 자동 밝기, 잠자기 복귀, 공간 전환, 다른 앱의 재적용이 패널 밝기를 리셋한다(D2-6, D2-11, D3-4). 값이 어긋나지 않는 리셋은 놓칠 수 있다.
3. 0-4에서 백라이트 지시는 SDR nit × 적용 headroom이었다. HDR 콘텐츠가 보이면 headroom이 오르고 macOS가 1600까지 올린다(brightness-chain.md §3). 가설: D가 바꾼 값과 macOS의 headroom 처리가 겹치는 지점이 위 2번 리셋의 원인일 수 있다.
4. EDR 고정에는 부작용이 있다. CPU 과다와 멈춤 보고가 있고(#5441), 다른 외장 Apple 디스플레이도 EDR로 들어갈 수 있다(D2-12). 상시 EDR은 B 엔진과 경계가 겹친다.
5. 프리셋 의존: 초기 구현은 P3-600 프리셋이 필요했고, 그러면 HDR이 600nit 기준으로 톤매핑된다(D2-7, D2-8). 프리셋 선택은 프리셋 편집(C)과 다르다. 하지만 원래 프리셋으로 되돌리는 일이 P5 대상에 들어간다. 톤매핑 변화는 감마·ColorSync를 바꾸지 않아 P4 문구에 걸리지 않는다. 그래도 HDR 사진 작업의 톤 관계에는 영향이 있을 수 있다.
6. 복원 실패: macOS가 복원 값을 바로 적용하지 않는 경우가 있다(D2-15).
7. 자동 밝기·제어 센터 밝기와 함께 쓸 수 없다(D2-2). 밝기 키를 앱이 받아야 한다.
8. 열: 1000nit 근처에서도 밝은 화면이면 패널 보호가 밝기를 낮출 수 있다(D2-13, D5-1–D5-4). P2에 따라 이 동작은 우회하지 않는다.
9. M1 Pro 16" + macOS 27.2.1 조합의 공개 확인은 없다(D3-6). 0-6 probe가 첫 확인이 된다. (11-24) macOS에서는 여전히 없다. Linux에서 M1 Pro 하드웨어 단서가 하나 있다(D7-10).
10. (11-24) P2: `BLNitsCap`은 상한이다. macOS 열 제한이 이 값을 거쳐 걸린다면, D가 이 값을 덮어쓰는 것은 OS 보호 우회가 된다. 0-4에서 열 제한 경로는 보지 않았다. Linux 사례는 DCP가 요청하는 패널 온도 값을 펌웨어가 상수로 돌려줘서 높은 밝기에서 열 보호가 작동하지 않는다고 적었다(D7-11). R2 ⑦에서 본다. (11-24 R2) 거친다. CoreBrightness의 상한 식 바깥에 min(`DisplayBrightnessCap`, …)이 있다(`brightness-chain.md` §7.2, 코드 확인).
11. (11-24) 문서 없는 프레임버퍼 속성을 쓰는 방식이라 macOS 업데이트로 막힐 수 있다(D7-4 README의 경고). 위 1번(26.3 프리셋 선례)과 같은 종류의 위험이다.

### 3.4 0-6에서 확인할 것
- [ ] 27.2.1 M1 Pro 16"에서 패널 밝기를 500nit 위로 올리는 경로가 있는지. 실측 nit.
- [ ] D가 바꾸는 값과 SDR 흰색 nit의 관계(P6 확인용).
- [ ] 리셋 조건: HDR 동영상 열기·닫기, Mission Control, 공간 전환, 잠자기·깨기, 제어 센터 열기, 자동 밝기 켬. 주기와 감지 신호(알림).
- [ ] 기본 P3-1600 프리셋에서 되는지, 다른 프리셋이 필요한지. 프리셋에 따른 HDR 톤매핑 차이.
- [ ] True Tone·Night Shift를 켠 상태의 영향.
- [ ] 앱 종료·크래시·강제 종료 뒤 원래 밝기로 돌아오는지. 복원 값이 늦게 적용되는지.
- [ ] 1000nit 흰 화면을 오래 유지할 때 밝기 하강 시점과 폭, 101865 경고 아이콘(관찰만).
- [ ] EDR 고정이 필요하다면 CPU·전력 영향.
- [ ] direct 제어 중 `IOMFBBrightnessLevel`·`BLNitsCap` 관찰값의 변화(brightness-chain.md §1 단계 6·7).
- [ ] (11-24) 프레임버퍼 속성 `IOMFBBrightnessLevel`·`BLNitsCap` 쓰기를 macOS가 받는지, 누가 쓸 수 있는지, macOS가 언제 덮어쓰는지(R2 ⑥, R4).
- [ ] (11-24) macOS 열 제한이 `BLNitsCap`을 거치는지. 거친다면 열 제한 중에 D가 물러나는 방법(R2 ⑦, P2).

## 4. 사용자가 정할 설계 선택지

선택지와 장단점만 적는다. 결정은 사용자가 한다.

### 4.1 Apple 디스플레이 프리셋을 바꿔도 되는가
| 선택지 | 장점 | 단점 |
|---|---|---|
| 프리셋은 건드리지 않는다. 기본 프리셋에서 되는 경우에만 D를 쓴다. | 사용자 환경이 바뀌지 않는다. 복원할 대상이 적다. | 다른 프리셋이 꼭 필요하면 D를 쓸 수 없다. |
| D를 켤 때 Apple 기본 프리셋 중 하나(예: P3-600)로 바꾸고, 끌 때 되돌린다. | BetterDisplay 초기 구현과 같은 조건이다. | HDR이 600nit 기준으로 톤매핑된다. 복원 실패 사례가 있다(D2-15). P5 복원 대상이 늘어난다. |

### 4.2 HDR 콘텐츠가 보일 때 D는 어떻게 하는가
| 선택지 | 장점 | 단점 |
|---|---|---|
| EDR 모드를 계속 켜 둔다(Force EDR 같은 방식). | 전환 때 밝기가 흔들리지 않는다(D2-12). | CPU·멈춤 보고, 다른 외장 디스플레이 영향. 백라이트 지시가 SDR 흰색보다 커질 수 있어 P6 확인 방법에 영향이 있다. |
| 물러나서 macOS에 맡기고, HDR이 끝나면 다시 올린다(Solis가 주장하는 방식). | HDR이 macOS 기본대로 보인다. | HDR 재생 중에는 부스트가 꺼진다. 전환 감지가 필요하다. |
| 아무것도 고정하지 않고, 리셋을 감지하면 다시 적용한다(BetterDisplay 기본 동작). | 구현 단위가 작다. | 전환 때마다 몇 초씩 밝기가 흔들린다. |

### 4.3 시스템이 밝기를 리셋할 때의 정책
| 선택지 | 장점 | 단점 |
|---|---|---|
| 알림을 받으면 디바운스 후 다시 적용한다. | 불필요한 쓰기가 적다. | 값이 어긋나지 않는 리셋은 놓친다(D2-6). |
| 주기적으로 값을 확인해 다시 적용한다. | 놓치는 리셋이 적다. | 전력·부하가 늘고, 다른 앱과 다툼이 생길 수 있다. |
| 정해진 횟수 안에 다시 적용하지 못하면 원래 밝기로 돌아가고 D를 끈다. | P5와 맞는다. | 사용자가 부스트가 꺼진 이유를 모를 수 있다. |

### 4.4 자동 밝기
| 선택지 | 장점 | 단점 |
|---|---|---|
| D를 켤 때 자동 밝기를 끄고, 끌 때 원래 상태로 되돌린다. | 사용자가 따로 할 일이 없다. | 앱이 사용자 설정을 바꾼다. 복원 실패 위험이 있다(D2-15). |
| 자동 밝기가 켜져 있으면 D를 쓸 수 없다고 알리고 사용자가 끄게 한다. | 앱이 설정을 바꾸지 않는다. | 한 단계가 더 생긴다. |

## 5. 찾지 못한 것
- 26.3 프리셋 검증에 대한 Apple 공식 언급. 검색어: "macOS Tahoe 26.3 release notes display preset luminance XDR". Apple 보안 노트는 열지 않았다. → (11-24) 여전히 못 찾음. Eclectic Light의 26.3 변경 정리에도 없다[검색 요약]. 검색어: "macOS Tahoe 26.3 release notes custom display preset luminance validation".
- 거부되는 필드의 정확한 이름. #4929, #4936, #4983, #5049, #5137에 없다. → (11-24) 여전히 못 찾음. 검색어: "\"luminance out of range\" macOS preset XDR".
- BetterDisplay direct가 쓰는 구체 API. 개발자가 밝히지 않았다. → (11-24) v5.3.2와 Guide에서도 밝히지 않았다. 다른 앱 Overbright가 같은 종류의 방식을 속성 쓰기로 설명했다(D7-4). BetterDisplay가 같은 방식인지는 모른다.
- M1 Pro + macOS 27.x direct 공개 보고. GitHub 이슈 검색 `is:issue direct upscaling updated:>2026-08-01`, Discussions 검색 `direct upscaling 27`. → (11-24) macOS 보고는 여전히 없다. Overbright는 M1 Pro를 시험하지 않았고 16" M1 Max·27.2는 패널 값만 확인했다(D7-7). Linux M1 Pro 사례가 있다(D7-10). GitHub 이슈 검색 페이지는 robots 규칙으로 열지 못해 웹 검색으로 찾았다. 검색어: "MacBook Pro M1 Pro macOS 27.2 brightness above 500 nits direct backlight BetterDisplay works".
- `SLSDisplayIsThermallyLimited`를 다룬 공개 글. 검색어: "SLSDisplayIsThermallyLimited", "\"ThermallyLimited\" display brightness macOS SkyLight". → (11-24) 이름이 나온 글은 찾았다(D7-14, 2022년 HN 댓글). 동작을 설명한 글은 여전히 없다.
- Lunar GitHub 이슈의 26.3 토론. 변경 기록만 봤다. → (11-24) 보지 않았다. GitHub 이슈 검색 페이지가 robots 규칙으로 막혔고, 웹 검색("alin23 Lunar github issue macOS 26.3 XDR brightness preset broken")에서는 변경 기록(D1-6)만 나왔다.
- Lunar v7. v6.11.0 변경 기록이 2026-09–10 출시를 예고했지만 상태는 보지 않았다. → (11-24) 아직 나오지 않았다(D7-12).
- BetterDisplay Guide "Apple Display Preset" 페이지(direct의 프리셋 처리 세부). 열지 않았다. → (11-24) 열었다(D7-3).
- Apple Developer Forums 819331의 최신 DTS 답 본문. 재확인 때 본문이 표시되지 않았다. → (11-24) 열었다(D7-13). 페이지에는 상대 날짜만 있다.

## 6. 출처
모두 2026-11-19에 열람했다(표시가 따로 있는 것 제외).

BetterDisplay
- #5242 Direct brightness upscaling for the built-in XDR display: https://github.com/waydabber/BetterDisplay/issues/5242
- Discussion #4983 Direct Brightness Upscaling in macOS 26.3+: https://github.com/waydabber/BetterDisplay/discussions/4983
- #4929 Native XDR Brightness Upscaling for Tahoe 26.3 (beta): https://github.com/waydabber/BetterDisplay/issues/4929
- #5049 Use software brightness upscaling instead of native XDR upscaling on macOS 26.3+: https://github.com/waydabber/BetterDisplay/issues/5049
- Discussion #5137 Brightness Upscaling not working in 26.3: https://github.com/waydabber/BetterDisplay/discussions/5137
- #5441 Force EDR mode heavy CPU usage: https://github.com/waydabber/BetterDisplay/issues/5441
- Discussion #5803 Force EDR mode isn't documented: https://github.com/waydabber/BetterDisplay/discussions/5803
- #5813 App Store with Brightness Upscaling, macOS 27.0: https://github.com/waydabber/BetterDisplay/issues/5813
- #6084 Turning off direct XDR control can leave the wrong brightness or preset: https://github.com/waydabber/BetterDisplay/issues/6084
- Releases: https://github.com/waydabber/BetterDisplay/releases (v4.1.3, v4.1.5, v4.3.3, v4.3.4, v5.1.1, v5.3.1)
- README: https://github.com/waydabber/BetterDisplay
- 공식 사이트: https://betterdisplay.pro/
- Guide "Increase desktop brightness on an XDR or HDR display": https://betterdisplay.pro/guide/tutorials/xdr-and-hdr-brightness-upscaling/
- Guide "Device Control": https://betterdisplay.pro/guide/interface-reference/settings/displays/display/device-control/

Lunar
- Changelog: https://lunar.fyi/changelog
- Alin Panaitiu, "Trying to get past the 500 nits limit of the MacBook Pro (and failing)", 2022-02-04: https://alinpanaitiu.com/blog/over-500nits-failed/

Apple
- If the brightness is limited on your MacBook Pro with Liquid Retina XDR display or Apple Pro Display XDR: https://support.apple.com/en-us/101865
- Use reference modes with your Apple display: https://support.apple.com/en-us/108321
- Mac에서 사용자 설정 레퍼런스 모드 생성하기(macOS 27판): https://support.apple.com/ko-kr/guide/mac-help/mchl50ecf3c4/mac
- PROLED XDR Display Technical Paper: https://www.apple.com/macbook-pro/proled-xdr-display/pdf/PROLED_XDR_Display_Technical_Paper.pdf
- Apple Developer Forums 819331: https://developer.apple.com/forums/thread/819331

기타
- Solis 제품 페이지: https://heysolis.com/
- Solis, "BetterDisplay brightness stopped working on macOS 26.3": https://heysolis.com/macos-26-3-betterdisplay-brightness
- Product Hunt, Solis: https://www.producthunt.com/products/solis-4
- Mr. Macintosh, macOS Tahoe 26.3: https://mrmacintosh.com/macos-tahoe-26-3-update-everything-you-need-to-know/
- MacRumors 포럼 2319768: https://forums.macrumors.com/threads/is-jailbreaking-our-way-to-higher-sdr-brightness-on-the-new-miniled-macs-possible.2319768/
- MacRumors, 2022-02-04: https://www.macrumors.com/2022/02/04/macbook-pro-2022-limited-brightness/
- MPU Talk: https://talk.macpowerusers.com/t/lunar-breaks-past-the-macbook-pro-brightness-limit-of-500nits/28317
- 앱 스토어 BrightIntosh: https://apps.apple.com/us/app/brightintosh/id6452471855
- 앱 스토어 Vivid: https://apps.apple.com/us/app/id6443470555
- AlternativeTo LumiMax: https://alternativeto.net/software/lumimax/about/

저장소 안
- `docs/research/brightness-chain.md` (0-4 결과)

## 7. 0-6 R1 갱신 (2026-11-24, #24)

확인 날짜: 2026-11-24. 11-19 이후 자료를 찾고 §5 "찾지 못한 것"을 다시 찾았다. 표시 규칙은 머리말과 같다.

- 클린룸: 오픈소스 앱(Overbright 등)도 다른 앱과 같은 규칙으로 README, PR 설명, 이슈 글만 읽었다. 소스 코드와 실행 파일은 보지 않았다(CLAUDE.md "공개된 문서·글·이슈 토론만").
- GitHub가 연속 열람을 막아(rate limit) 몇 페이지는 여러 번 시도했다. GitHub 이슈 검색 페이지는 robots 규칙으로 열 수 없었다.

### 7.1 주장 표

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| D7-1 | BetterDisplay v5.3.2(pre-release)에는 direct를 끈 뒤 밝기·프리셋 복원을 다시 시도하는 수정(#6084)과, 임시 복원 값을 설정 백업에서 빼는 수정이 있다. direct의 원리 설명은 없다. M1이나 PROLED가 아닌 MBP를 다룬 줄도 없다. | 커뮤니티(릴리스 노트) | Releases v5.3.2 | 2026-11-19 | [열람] |
| D7-2 | #6084는 개발자가 v5.3.1 마일스톤에 연 수정 기록이다. macOS가 복원 값을 바로 적용하지 못할 때가 있어 다시 시도한다는 내용뿐이고, 기종·OS·실패 모양·이유는 없다. | 커뮤니티(개발자) | #6084 | 2026-11-18 | [열람] |
| D7-3 | BetterDisplay Guide "Apple Display Preset": Direct XDR Upscaling은 이 메뉴의 한 항목이다. 조건은 Apple 밝기 제어·프리셋 지원, 기본 프리셋의 HDR 한계가 SDR 한계보다 높을 것, Apple 하드웨어 밝기 제어와 내장 direct 제어 권한(앱 설정)이 켜져 있을 것이다. 들어갈 때 프리셋·밝기·자동 밝기 상태를 저장하고 자동 밝기를 끈다. 일반 프리셋을 고르면 빠져나오고, 그 프리셋이 돌아갈 값이 된다. 바로 복원하지 못하면 저장 값을 두고 다시 시도한다. PROLED는 쓸 수 없다. | 커뮤니티(앱 공식 가이드) | Guide "Apple Display Preset" | 날짜 표기 없음 | [열람] |
| D7-4 | 오픈소스 앱 Overbright(MIT)의 README: macOS 27.2 이후 기본 방식 "direct"는 내장 디스플레이 프레임버퍼의 문서 없는 값 두 개, 상한 `BLNitsCap`과 레벨 `IOMFBBrightnessLevel`을 직접 쓴다. 시스템 백라이트를 읽고 바꾸는 데는 비공개 DisplayServices를 쓴다. 쓴 값은 다시 읽어 보고, macOS가 받지 않으면 오버레이 방식으로 넘어간다. 값을 쓰는 함수 이름은 README에 없다. macOS 업데이트로 막힐 수 있다고 경고한다. | 커뮤니티(오픈소스 README) | Overbright README(원본·포크) | 2026-11-24 열람 · 27.2 이후 | [열람] |
| D7-5 | 같은 README의 direct 동작: 밝기 %는 표준 흰색의 배수이고 상한 `maxNits`는 기본 1000(700–1300)이다. M1/M2에서 꼭대기는 200%다. HDR이 보이면 headroom만큼 백라이트를 올려 일반 흰색을 유지하되 패널 피크의 81%를 넘지 않는다. macOS는 주변광·HDR 전환 때 약 2초 램프로 백라이트를 다시 쓰고, 앱은 0.25초 조용해진 뒤 한 번 다시 적용한다. 사용자가 밝기를 낮추면 부스트가 끝난다. headroom 1.2짜리 투명 화소 하나를 두어 시스템 배너가 램프를 일으키지 않게 하는 옵션이 있다. | 커뮤니티(오픈소스 README) | 위와 같음 | | [열람] |
| D7-6 | 복원: 부스트가 끝날 때, 앱을 끝낼 때, 크래시 뒤 다음 실행 때 이전 값을 되돌린다. 바꾸기 전에 복구 표시를 남긴다. 가설: 프로세스가 죽어도 쓴 값이 남는다는 전제의 설계다. | 커뮤니티 + 가설 | 위와 같음 | | [열람] |
| D7-7 | Overbright 확인 기종: 14" M6(Mac18,1)·27.2.1은 카메라로 실측, 16" M1 Max(MacBookPro18,2)·27.2는 패널 값만 확인(빛 측정 없음). M1 Pro를 포함한 다른 XDR MBP는 "될 것으로 예상, 시험 안 함"이다. M1 Max에서는 내장 패널 서비스가 예상과 달리 `IOMobileFramebufferAP`였다고 PR #4에 적었다. | 커뮤니티 | README; PR #4 | 2026-11-11 – 11-24 | [열람] |
| D7-8 | (참고, P4로 우리가 쓰지 않는 경로) Overbright PR #4: 27.2에서 감마 표가 내장 패널의 빛을 더 이상 바꾸지 않았다(EDR 유무와 무관). EDR이 시작될 때 표가 있으면 macOS가 일반 콘텐츠를 줄이지 않아 흰색이 백라이트 피크까지 갔다. | 커뮤니티(개발자) | PR #4 | 2026-11-11 · 14" MBP · 27.2.1 | [열람] |
| D7-9 | (B 참고) 같은 PR의 오버레이: 화면 전체 EDR 레이어에 곱하기 compositing 필터를 걸고 계속 다시 그린다(값을 바꾼 뒤 0.5초는 120fps, 쉴 때 4Hz). 다시 그리지 않은 레이어는 약 1초 뒤 필터를 잃고 불투명한 면이 된다고 적었다. 14" 27.2.1에서 내장 카메라로 확인했다. HDR 피크에서 macOS가 흰색을 약 9% 어둡게 그려 그만큼 보정한다. 끈 뒤 HDR 모드가 약 13–15초 남는다(0-5의 약 15초 관찰과 비슷). | 커뮤니티(개발자 측정) | PR #4; README | 2026-11-11 · 14" MBP · 27.2.1 | [열람] |
| D7-10 | linux-aurora #459: 14" M1 Pro(j314s, t6000), Linux, DCP 펌웨어 13.5. 커널 모듈로 DCP 스왑 메시지의 밝기 값(부동소수 형식)을 실행 중 고쳐 쓰니, 드라이버의 500nit 값보다 큰 값에서 단계마다 밝아졌다(눈으로 판단, 1600nit 요청까지). 측정기는 쓰지 않았다. | 커뮤니티 | linux-aurora #459 | 2026-11-12 · 14" M1 Pro · Linux | [열람] |
| D7-11 | 같은 글: 약 550nit 위에서는 펌웨어가 보고하는 전류(iDAC) 코드가 최대값에서 멈추고, DCP 로그에 nit→DBV 변환 범위 밖 오류가 나온다. 작성자는 읽기 값이 실제 출력보다 낮게 보인다고 봤다. DCP가 요청하는 패널 온도 값을 펌웨어가 상수로 돌려줘서 높은 밝기에서 열 보호가 작동하지 않는 상태라고 적었다. 실제 휘도·전력·온도는 시험하지 않았다. macOS 언급은 없다. | 커뮤니티 + 가설 | 위와 같음 | | [열람] |
| D7-12 | Lunar 최신판은 여전히 v6.11.3이다. v7은 나오지 않았다. 10월 이후 기록에 XDR이나 500nit 초과 관련 줄은 없다. | 커뮤니티(변경 기록) | Lunar changelog | 2026-10-25(v6.11.3) | [열람] |
| D7-13 | Forums 819331: 가장 최근 DTS 답(약 3주 전)은 27.0.1·M5 Max 내장 디스플레이에서 재현했고 버그가 열려 있다고 했다. 사용자들은 27.2·27.2.1에서도 그대로라고 보고했다(M5 Pro·Max). M1 Pro와 direct 언급은 없다. | 공식(DTS 답변) + 커뮤니티 | Forums 819331 | 2026-11 초–중순(상대 날짜) | [열람] |
| D7-14 | `SLSDisplayIsThermallyLimited`는 2022년 HN 댓글(Lunar 개발자)에 CoreBrightness `-[CBDisplayModuleSKL hasThermalMitigation]`, `-[CBThermalBrightnessCap getCurrentCap]`, `setJetMode:`와 함께 이름만 나온다. 시스템이 디스플레이 온도를 보고 밝기를 제한한다는 설명뿐이다. | 커뮤니티(이름 목록) | Hacker News 30220144 | 2022-02-05 | [열람] |
| D7-15 | 다른 오픈소스 앱(overnits는 공개 API만 쓴다고 소개, brightboi, milesjaffee/Overbright, stansful/overbright-swift)이 검색에 나왔다. 열지 않았다. brightboi #18 발췌에는 EDR이 켜진 동안 `IOMFBBrightnessLevel`이 약 1597에 머물렀다는 관찰이 있다. | 커뮤니티 | 검색 결과 | 2026-09 – 11 | [검색 요약] |

### 7.2 0-6에 주는 뜻
- D 경로(가설): 27.2.1의 D 후보 1순위는 내장 프레임버퍼 서비스의 속성 `IOMFBBrightnessLevel`·`BLNitsCap` 쓰기다.
  - 서비스: M1 Pro 16"에서는 `disp0` 아래 `AppleCLCD2`다(0-4 확인). Overbright는 M1 Max에서 `IOMobileFramebufferAP`를 봤다(D7-7).
  - probe가 이미 읽는 키다(`private-apis.md` "IORegistry").
- 비공개 여부(가설): README는 값을 쓰는 함수를 밝히지 않았다. IORegistry 속성 쓰기라면 공개 IOKit 함수로 문서 없는 키를 쓰는 셈이라 비공개 심볼이 필요 없을 수 있다. 반대로 kext가 권한을 검사하거나 다른 경로가 필요할 수도 있다. R2 ⑥에서 확인한다.
- P6 관계(가설): 이 경로라면 D가 바꾸는 값은 백라이트 지시(brightness-chain.md 단계 7)다. SDR 화소 배율이 1 ÷ 적용 headroom(단계 8)이므로 SDR 흰색 nit ≈ `IOMFBBrightnessLevel` ÷ 적용 headroom이다(DCP 배율 제외). 09 §4-4(프로토콜) 결정 때 쓴다. Overbright가 HDR 중에 headroom만큼 백라이트를 올린다는 설명(D7-5)도 같은 관계로 읽힌다.
- 리셋: macOS가 주변광·HDR 전환 때 램프로 다시 쓴다는 설명(D7-5)은 BetterDisplay의 설명(D2-6, D2-11)과 같은 방향이다.
- 복원: 프로세스가 죽은 뒤에도 값이 남는다는 전제의 설계가 Overbright에도 있다(D7-6). 11-24 안전 수칙 결정(시작 때 원래 값 기록, `restore`, 확인 타이머)과 방향이 같다.
- M1 Pro: macOS 공개 확인은 여전히 없다. Linux 사례(D7-10)는 M1 Pro DCP 펌웨어가 500nit 위 스왑 밝기를 받았다는 단서다. 다만 펌웨어 판(13.5)이 macOS 27.2.1의 것과 다르다.
- 측정: Linux 사례에서 펌웨어 읽기 값은 약 550nit 위에서 멈췄다(D7-11). 시스템 값만으로는 실제 빛을 알 수 없다는 0-3 마감 때의 판단과 맞는다.
- (11-24 R2 결과, `brightness-chain.md` §7)
  - D 경로: 내장 프레임버퍼 kext가 이 속성들을 런타임 속성 이름으로 받아 DCP에 넘긴다(코드 확인). DCP가 받는지는 R4에서 본다.
  - 비공개 여부: kext 경로에 권한 검사가 없다(코드 확인). IOKit 일반 층(MAC·샌드박스)은 보지 않았다.
  - 리셋: WindowServer는 밝기·상한 계산값이 바뀔 때만 다시 보낸다(코드 확인). 위 리셋 설명과 맞는다.
  - P6 관계: 그대로 가설이다.
- 이 문서의 앞부분: §3.3 위험 1–8은 그대로다. 9번에 덧붙이고 10·11번을 더했다. §3.4에는 두 항목을 더했다. §1 요약에 한 줄을 더했다.

### 7.3 R2·R4에 넘길 단서
R2 (정적 분석)
- ⑥ DCP kext의 속성 쓰기 처리(11-24 범위에 더함)
  - 받는 키(`IOMFBBrightnessLevel`, `BLNitsCap` 등)와 권한 검사
  - 쓴 값이 DCP로 가는 길. 스왑 밝기(`IOMobileFramebufferSwapSetBrightness`)와 같은 값인지
  - WindowServer·CoreBrightness가 덮어쓰는 조건
  - 서비스 이름 차이(`AppleCLCD2`, `IOMobileFramebufferAP`)
- ⑦ 열 제한 경로(11-24 범위에 더함): CoreBrightness `CBThermalBrightnessCap`(`getCurrentCap`), `-[CBDisplayModuleSKL hasThermalMitigation]`, 0-4에서 이름을 본 `ThermalMitigationMinCap`, SkyLight `SLSDisplayIsThermallyLimited`가 `getBrightnessLimit`(`BLNitsCap`)과 어떻게 이어지는지
- DisplayServices의 시스템 백라이트 설정: Overbright가 쓴다고 적었다. export 목록은 이미 있다(`private-apis.md`). 새 대상은 아니다.

R4 (쓰기 실험)
- 안전 수칙을 다듬을 후보
  - 쓰기 전 원래 값 기록
  - 쓴 뒤 다시 읽기
  - macOS 램프 중에는 쓰지 않기(D7-5·D7-6)
- 화면 꺼짐: BetterDisplay는 경고하고(D2-1), Overbright README에는 언급이 없다. 경고는 그대로 둔다.
- 재부팅 복구: Linux 사례의 "재부팅 뒤에도 동작"은 모듈이 부팅마다 다시 쓰는 구조라 근거가 되지 않는다. 첫 쓰기 실험에서 직접 확인한다(11-24 안전 수칙 결정).
- 시스템 읽기 값과 실제 빛이 다를 수 있다(D7-11). 최소 실측에서 카메라로 본다.

### 7.4 B 쪽 단서
- D7-9는 곱하기 필터 오버레이가 계속 다시 그리면 동작한다는 주장이다.
- 0-5의 `overlay-lab`은 값을 바꿀 때만 한 번 그렸다(`WindowOverlaySystem`). 0-5에서는 켜는 순간부터 흰 면이었으므로 "약 1초 뒤"와는 모양이 다르다. 원인이 같은지는 모른다(가설).
- 11-24 결정: 0-6 중에 짧은 B 시험을 끼워 넣는다. 따로 Issue를 만든다.
- (11-24 결과, #26) 계속 다시 그려도(`continuous`, 초당 약 75번) 흰 면이었다. `once`·`burst`도 같다. 이 구성에서는 재현되지 않았다(`b-engine-prototype.md` §3).

### 7.5 출처 (2026-11-24 열람)
BetterDisplay
- Release v5.3.2(pre-release): https://github.com/waydabber/BetterDisplay/releases/tag/v5.3.2
- #6084(다시 열람): https://github.com/waydabber/BetterDisplay/issues/6084
- Guide "Apple Display Preset": https://betterdisplay.pro/guide/interface-reference/app-menu/device-menu/apple-display-preset/

오픈소스 앱 (README·PR 설명만)
- Overbright README: https://github.com/JJ22007/overbright
- Overbright 포크 README: https://github.com/nickxma/overbright
- Overbright PR #4 "One 0–160% brightness scale, one indicator, boost fixed for macOS 27.2": https://github.com/JJ22007/overbright/pull/4
- [검색 요약] brightboi #18: https://github.com/joaodavidsilva/brightboi/issues/18
- [검색 요약] overnits: https://github.com/kanapitsas/overnits

Linux
- linux-aurora #459 "j314s (MacBook Pro 14" M1 Pro): writing a larger bl_value takes the backlight well past 500 nits; the readbacks hide it": https://github.com/omacom/linux-aurora/issues/459

Lunar, Apple, 기타
- Lunar changelog(다시 열람): https://lunar.fyi/changelog
- Apple Developer Forums 819331(다시 열람): https://developer.apple.com/forums/thread/819331
- Hacker News 30220144(2022-02-05): https://news.ycombinator.com/item?id=30220144
- [검색 요약] Eclectic Light, "What has changed in macOS Tahoe 26.3?"(2026-02-11): https://eclecticlight.co/2026/02/11/what-has-changed-in-macos-tahoe-26-3/
