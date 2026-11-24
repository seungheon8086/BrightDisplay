# B 엔진 방향 선택지: 공개 자료 조사 (0단계 0-7 준비)

조사일: 2026-11-24 · 시험 환경: macOS 27.2.1(26B131), MacBook Pro 16" M1 Pro(MacBookPro18,1) · 쓰는 곳: 0-7 엔진 결정 ADR

0-5에서 공개 API `compositingFilter` 곱하기 오버레이(B)는 다른 앱 창과 섞이지 않았고, 0-6 #26에서 계속 다시 그려도 같았다(`b-engine-prototype.md` §2–3). 남은 방향은 셋이다. 이 문서는 방향별 근거와 비용을 모으고 **결정은 하지 않는다**.

- ① 비공개 API B: 창에 거는 필터를 WindowServer(화면 합성 프로세스) 쪽에서 처리하게 해서 다른 앱 창과 곱한다.
- ② 화면 캡처 후 다시 그리기: ScreenCaptureKit(SCK)으로 화면을 받아 k배로 EDR 창에 다시 그린다.
- ③ B 없이 D만.

- 클린룸
  - 쓴 자료: Apple 문서·WWDC·포럼, 오픈소스 앱의 README·PR 설명·이슈·릴리스 노트, 블로그, Apple 메일링 리스트 보관글.
  - 다른 앱(BetterDisplay, Lunar, BrightIntosh, BrightXDR, Overbright 등)의 소스·실행 파일은 보지 않았다. 디스어셈블리도 하지 않았다(사용자 결정 2026-11-24: 공개 자료만, ①은 시험으로 확인).
  - 검색 결과 발췌에 비공개 CGS 함수 선언을 담은 코드(gist)와 터미널 앱 소스(docs.rs)가 일부 보였다. 열지 않았고 근거로 쓰지 않았다. 비공개 이름은 Apple 메일링 리스트·위키에 나온 것만 이름과 뜻으로 적는다.
  - 미러 사이트는 출처로 쓰지 않았다.
- 확인 표시
  - [열람]: 원문 주소를 열어 읽었다. 웹 열람 도구가 요약해 준 경우가 많아, 문장은 옮기지 않고 요약만 적었다.
  - [검색 요약]: 검색 결과 발췌로만 확인했다.
  - [저장소]: 이 저장소의 기록(0-5·0-6 시험, 0-4 코드 확인)이다.
  - [막힘]: 열지 못했다.
- 근거 유형: 공식(Apple 문서·DTS), 커뮤니티(README·이슈·블로그), 시험(0-5·0-6 우리 기록), 추론(근거는 있으나 확인 안 함), 모름(공개 자료 없음)
- 기존 문서의 주장은 ID(B1-16, D7-9 등)로 가리킨다. 이 문서의 새 ID는 E로 시작한다.

## 1. 요약

- E-요약1. ①은 공개 자료만으로는 되는지 알 수 없다. 시험이 필요하다. (확신도 낮음)
  - Apple 문서는 Core Image 필터가 붙은 레이어를 앱 프로세스 안에서 그린다고 한다(E1-1). 0-5가 쓴 `compositingFilter`가 CIFilter라서 곱하기가 앱 안에서만 일어나고, 그래서 다른 앱 창이 안 섞였을 수 있다(추론).
  - 비공개 필터(`CAFilter` 계열)는 WindowServer 안에서 그려진다는 설명이 있다(E1-3). 다만 그 설명은 창 안 합성만 다루고, 이름만 있는 곱하기 필터가 뒤쪽 다른 앱 창에 곱해지는지는 어떤 자료에도 없다(E1-3, E1-4).
  - BetterDisplay는 macOS 27.0(M5)에서 "compositor filter overlay"를 쓴다고 하지만 방식은 공개돼 있지 않다(E1-5). 클린룸 때문에 우리가 알아낼 길이 없다.
- E-요약2. ②는 공개 API만으로 만들 수 있다(P3 해당 없음). 비용이 구조적이다. (확신도 중간)
  - 화면 기록 권한이 필요하다. macOS 15에서 월 1회 재확인이 생겼고(E2-5) 26·27 현황은 자료를 못 찾았다.
  - 사용자가 보는 화면이 "최소 한 프레임 늦은 복사본"이 된다. 공식 지연 수치는 없다(E2-3).
  - 캡처되지 않는 창(보호 콘텐츠, 캡처 제외 설정 창)은 오버레이에 가려진다(E2-6, 추론).
  - 반면 곱셈을 우리 셰이더에서 하므로 합성 색 공간을 모르는 문제(B5-2)는 없어진다(추론).
- E-요약3. 같은 27.2.1에서 곱하기 오버레이가 된다는 공개 주장이 있다. Overbright(14" M6 측정)다(E0-3). 우리 M1 Pro에서는 안 됐다. 차이의 원인은 모른다. M1 Pro + 27.x에서 오버레이 계열이 된다는 보고는 못 찾았다.
- E-요약4. ③을 고르면 문서 약 26곳(CLAUDE.md 4, requirements.md 5, plan.md 17)이 바뀐다(§6). 가장 큰 변화는 "D가 막히면 대체가 없다"는 것이다. 다른 앱들은 대부분 대체 경로를 둔다(E3-3).
- E-요약5. 공개 자료로 더 알 수 있는 것은 거의 다 모았다. 남은 것은 시험이다(§8). 사용자 결정에 따라 ①을 먼저 시험으로 확인하는 순서로 정리했다.

## 2. 새 개념 (짧게)

- 프로세스 안/밖 렌더링: 앱이 창 내용을 자기 프로세스에서 합성해서 완성본을 넘기는 방식(안)과, 레이어 트리를 WindowServer가 직접 그리는 방식(밖). 다른 앱 창은 WindowServer만 안다. 그래서 "뒤에 있는 다른 앱 창과 섞는" 효과는 밖에서 그려져야 가능해 보인다(추론).
- `CAFilter`: Core Animation 안의 비공개 필터 클래스. 공개 `CIFilter`와 달리 WindowServer 안에서 쓰인다는 설명이 있다(E1-3).
- SkyLight/CGS: WindowServer와 대화하는 비공개 프레임워크·함수 묶음. 이 문서에서는 이름만 적는다.
- ScreenCaptureKit(SCK): 화면·창·앱을 GPU 버퍼로 받는 공개 프레임워크. 사용자의 "화면 및 시스템 오디오 기록" 권한(TCC)이 필요하다.
- 화면 기록 권한(TCC): 앱이 다른 앱 화면을 읽을 때 사용자가 한 번 허용해야 하는 권한.

## 3. 주장 표

날짜는 자료가 밝힌 날짜다. 표시가 없으면 "날짜 표시 없음"이라고 적었다. 확인 열은 위 표시를 쓴다.

### 3.0 공통 정황 (세 방향 모두에 걸림)

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| E0-1 | 공개 API 곱하기 오버레이는 늘 배율 색의 불투명한 면이었다. 변형 다섯 가지, 전체·왼쪽 절반, 계속 다시 그리기(#26)도 같았다. | 시험 | `b-engine-prototype.md` §2–3 | 2026-11-24 · M1 Pro · 27.2.1 | [저장소] |
| E0-2 | Apple DTS: 다른 앱의 SDR 휘도를 바꾸는 공개 API나 조합은 모른다. EDR 속성은 앱이 만든 레이어에만 적용된다. 권고는 Feedback 제출(FB25178506). 질문자가 비공개 API와 "화면 캡처 후 HDR로 다시 보이기"를 미리 제외했고, 답은 ①·②를 평가하지 않았다. 스레드에 EDR 오버레이·`compositingFilter` 언급은 없다. | 공식(DTS) | Apple Developer Forums 850208 | 2026-10-08 게시(10-13 수정) · 2021 M1 Max 질문 | [열람] |
| E0-3a | Overbright README: macOS 27.2 이후 direct가 안 되거나 macOS가 쓰기를 받지 않으면 오버레이로 넘어간다. 오버레이는 내장 화면 전체를 덮는 HDR 레이어이고, 그 밑을 곱한다. 감마 표는 쓰지 않는다. 오버레이 측정 기종은 14" M6(Mac18,1)·27.2.1이다. M1 Pro는 시험하지 않았다. | 커뮤니티(README) | https://github.com/nickxma/overbright (포크 사본) | 2026-11-24 열람 · 27.2.1 | [열람] |
| E0-3b | 같은 README: 오버레이는 스크린샷·녹화에 보이지 않고 클릭을 받지 않는다고 적었다. 확인 방법은 적지 않았다. | 커뮤니티(README) | 위와 같음 | 2026-11-24 열람 | [열람] |
| E0-3c | 같은 README: Spaces·Mission Control 전환 중 macOS가 곱하기 없이 레이어를 그려 흰 번쩍임이 보인다. 전환 중 레이어를 숨겨 줄였지만 없애지 못했다. 그래서 direct가 기본이다. | 커뮤니티(README) | 위와 같음 | 2026-11-24 열람 | [열람] |
| E0-3d | 같은 README: HDR 모드에서 백라이트가 피크에 닿으면 macOS가 일반 흰색을 약 9% 어둡게 그려 오버레이가 그만큼 보정한다(D7-9와 같음). 끈 뒤 약 15초 HDR 모드가 남고 그동안 흰색이 약 7% 어둡다. 첫 단계는 약 0.3초 램프가 먼저 걸린다. 9%는 한 기종에서만 쟀다. | 커뮤니티(README) | 위와 같음 | 2026-11-24 열람 | [열람] |
| E0-3e | E0-3c의 "곱하기가 빠진 채 그려진 레이어"는 0-5의 늘 흰 면과 모양이 같다. 우리 환경에서는 전환 때만이 아니라 늘 그랬다. 같은 현상의 상시판인지는 모른다. | 추론 | E0-1, E0-3c | — | — |
| E0-4 | BrightIntosh #301: macOS 27 beta에서 창 모드 부스트는 되지만 전체 화면 SDR 영상(YouTube·Netflix)에서 약 10초 뒤 부스트가 사라진다. 기종·방식·답글 없음. | 커뮤니티(이슈) | https://github.com/niklasr22/BrightIntosh/issues/301 | 2026-07-13 · 27 beta | [열람] |
| E0-5 | 제3자 앱 이슈(panes-menubar #28)가 BrightIntosh의 곱하기 EDR 오버레이를 M5 Pro·27.0.1용 대체로 들이려 했고 PR로 닫았다. 페이지에는 27에서 동작한다는 시험 결과가 없다. 2차 보고이므로 증거로 약하다. | 커뮤니티(이슈, 2차) | https://github.com/nicholaspsmith/panes-menubar/issues/28 | 2026-10-13 개설, 11-02 닫음 · M5 Pro · 27.0.1 | [열람] |
| E0-6 | macOS 27.2 릴리스 노트를 옮긴 기사의 발췌에는 외장 디스플레이를 연결하면 디스플레이 설정이 제대로 복원되지 않을 수 있다는 알려진 문제가 있다. 발췌 범위에서는 오버레이·EDR 동작 변경 언급이 보이지 않았다. 전문은 열지 못했다. | 공식(릴리스 노트, 2차 인용) | https://9to5mac.com/2026/10/26/macos-27-2-golden-gate-now-available-heres-everything-new/ | 2026-10-26 | [검색 요약] |

### 3.1 ① 비공개 API B

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| E1-1 | AppKit은 레이어 트리를 앱 밖(프로세스 밖)에서 그리는 쪽을 선호하지만, Core Image 필터가 붙은 레이어가 있으면 앱 프로세스 안으로 옮긴다. `compositingFilter`·`backgroundFilters`·`contentFilters`로 필터를 걸면 자동으로 안으로 옮겨진다. | 공식 | `NSView.layerUsesCoreImageFilters`, https://developer.apple.com/documentation/appkit/nsview/layerusescoreimagefilters.md | macOS 10.9+, 문서 현재판(저작권 2026) | [열람] |
| E1-2 | 해석(추론): 0-5의 곱하기는 CIFilter(`CIMultiplyBlendMode`)였으므로 앱 안에서 합성되고, 뒤쪽 다른 앱 창은 그 합성에 들어오지 못한다. 0-5의 늘 흰 면과 맞는다. 다만 E0-3의 Overbright가 같은 계열(곱하기 compositing 필터)로 M6에서 된다고 주장하므로 이것만으로는 설명이 부족하다. | 추론 | E1-1, E0-1, E0-3a | — | — |
| E1-3 | 비공개 `CABackdropLayer`+`CAFilter`: 블러·채도 같은 필터가 WindowServer 안에서 그려진다. 글쓴이는 macOS에서는 창 안 합성(NSVisualEffectView 쪽)만 된다고 적었고, 다른 프로세스 창을 뒤로 읽는지는 다루지 않았다. 별도로 `CAPluginLayer`는 WindowServer 창을 거울처럼 비출 수 있다고 한다. 이 글은 Sierra 시절 기준이라 27에서의 동작은 모른다. | 커뮤니티(블로그) | https://aditya.vaidyam.me/blog/2018/02/17/ ; https://medium.com/@avaidyam/capluginlayer-cabackdroplayer-f56e85d9dc2c | 2018-02-17 · Sierra 시절 | [열람] / [검색 요약] |
| E1-4 | `CAFilter` 정적 필터 중 `multiplyColor`(RGBA 4개를 입력으로 색 성분을 곱함)가 있다고 커뮤니티 위키가 정리한다. 레이어 자체에 곱하는지 뒤 콘텐츠에 곱하는지는 적혀 있지 않다. | 커뮤니티(위키) | https://theapplewiki.com/wiki/Dev:CAFilter | 날짜 표시 없음(페이지 연령 약 650일) | [검색 요약] |
| E1-5 | BetterDisplay 개발자: direct와 색표를 모두 끄면 "compositor filter overlay"가 대체로 쓰이고, 채도 조절도 같은 기법이다. macOS 27.0·M5에서 App Store의 Touch ID 시트가 이 오버레이에 가려지는 문제가 보고됐고, 개발자는 macOS 보안 설계로 설명했다(D3-2와 같은 글, 이번에 토론 본문 확인). 사용자 보고로는 App Store 안에서만 생겼고 로그인·시스템 설정의 Touch ID는 정상이었다. 이 오버레이의 구현 방식(공개/비공개)은 공개돼 있지 않다. | 커뮤니티(개발자·사용자) | https://github.com/waydabber/BetterDisplay/discussions/5814 | 2026-09-16 · M5 · 27.0 | [열람] |
| E1-6 | 비공개 `CGSAddWindowFilter` 등으로 10.5의 창에 Core Image 필터를 붙이는 방법이 퍼져 있었다. Apple DTS(Animation and Printing) 답: 비공개 API는 OS 업데이트에 깨질 수 있어 쓰지 말고, 필터는 WindowServer가 창 밑 내용을 다시 그리게 해서 CPU를 더 쓴다. 27에서의 동작은 모른다. | 공식(DTS, 구) + 커뮤니티 | Cocoa-dev 2008-08, https://lists.apple.com/archives/Cocoa-dev/2008/Aug/msg02080.html (질문 쪽 msg02076) | 2008-08-24~25 · 10.5 | [검색 요약] |
| E1-7 | 비공개 SkyLight 호출이 조용히 막힌 사례: 창을 다른 Space로 옮기는 SLS 함수들이 macOS 15 이후 SIP가 켜진 상태에서 막혀 한 앱이 쓰지 않기로 했다. 또 다른 오픈소스 프레임워크는 비공개 SkyLight로 모든 창 위의 공간에 창을 띄운다고 소개한다. | 커뮤니티(블로그·README) | https://shiftplus.app/blog/macos-spaces-without-disabling-sip/ ; https://github.com/Lakr233/SkyLightWindow | 약 2026-07 (페이지 표시 126일 전) ; 약 2025-05 (549일 전) | [검색 요약] |
| E1-8 | 비공개 필터 오버레이가 쓸 비공개 클래스는 Objective-C 클래스다. CLAUDE.md의 "비공개 함수는 `dlopen`/`dlsym`" 규칙은 함수 기준이므로, 클래스를 어떻게 불러올지(런타임 이름 조회)는 규칙에 적혀 있지 않다. | 저장소 규칙 대조 | CLAUDE.md "비공개 API" | — | [저장소] |
| E1-9 | M1 Pro + 27.x에서 ① 계열(비공개 필터 오버레이)이 동작한다는 공개 보고는 찾지 못했다. 같은 27.x에서 "오버레이"가 된다는 보고는 있으나 방식이 공개 API인지 비공개인지 불명이다(E0-3, E1-5). | 모름 | §9 | — | — |

### 3.2 ② 화면 캡처 후 다시 그리기

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| E2-1 | SCK는 화면 내용을 GPU 메모리 기반 버퍼로 주고, 크기·색 형식 변환을 하드웨어 가속으로 한다. 디스플레이의 기본 해상도와 프레임 속도까지 받을 수 있고, 120Hz 화면의 창이 계속 갱신되면 스트림도 최대 120fps로 온다. 프레임 속도·크기·픽셀 형식은 스트림을 다시 만들지 않고 바꿀 수 있다. | 공식(WWDC) | WWDC22 10155·10156, https://developer.apple.com/videos/play/wwdc2022-10155 | 2022 | [검색 요약] |
| E2-2 | 자기 앱·창을 캡처에서 빼는 방법은 공개 API다. `SCContentFilter`는 디스플레이 전체에서 지정한 창을 뺀 것, 지정한 앱을 뺀 것(예외 창 지정 가능) 등을 만든다. 앱 단위로 빼면 그 앱의 창이 새로 생겨도 같이 빠질 것이다(추론). Apple 샘플도 자기 앱을 앱 단위로 뺀다(B4-5 본문). | 공식 + 추론 | https://developer.apple.com/documentation/screencapturekit/sccontentfilter.md ; Forums 808016 | 문서 현재판 | [검색 요약] / [열람] |
| E2-3 | 지연의 공식 수치는 없다. SCK 지연을 재려던 질문(PTS와 표시 시각이 `CACurrentMediaTime`과 어긋남)에 DTS는 엔지니어링 조사가 필요하다고만 답했고 수치는 나오지 않았다. 구조상(추론) 캡처는 합성이 끝난 프레임을 받으므로 다시 그린 화면은 최소 한 프레임 늦다. 120Hz면 한 프레임이 약 8.3ms(1000÷120)다. 실제 지연은 모른다. | 모름 + 추론 | Forums 785046 | 2025-05 | [열람] |
| E2-4 | SCK 캡처는 화면 기록 권한이 필요하다. macOS 15(Sequoia)에서 이 권한 앱에 "한 달간 허용" 재확인 알림이 생겼다. 베타에서는 매주였다가 월 1회로 줄었고, 재부팅·로그아웃 때 묻는 것은 없어졌다. SCK만 쓰는 앱도 대상이다. 정식판에도 재확인이 남았다는 보도가 있다. 26·27에서 바뀌었는지는 자료를 못 찾았다. | 커뮤니티(보도) | https://www.macrumors.com/2024/08/15/macos-sequoia-screen-recording-app-permissions/ ; https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/ ; https://tidbits.com/2024/09/23/how-to-avoid-sequoias-repetitive-screen-recording-permissions-prompts/ | 2024-08-14 ~ 2024-09-23 · macOS 15 | [검색 요약] |
| E2-5 | 전체 화면 SCK 캡처에서 일부 창이 빠지는 보고: Teams 공유 컨트롤과 CleanShot 오버레이가 캡처에 없는데 실제 화면에는 보이고 클릭을 받는다. 답글·날짜·버전 없음. 원인으로는 창의 `sharingType = .none`이 가장 그럴듯하지만(추론) 글에는 없다. | 커뮤니티(포럼) | Forums 761155 | 날짜 미표시 | [열람] |
| E2-6 | 캡처할 수 없는 콘텐츠가 있다. DRM 영상은 시스템 스크린샷에서 검게 나온다(Mozilla 버그 기록, Daring Fireball 글). DTS: 앱이 캡처를 막는 좋은 방법은 모르고, 시스템이 그렇게 하는 곳은 DVD 플레이어와 AVFoundation의 HLS 보호 재생이다(B4-3). 이런 창이 오버레이 밑에 있으면 복사본에 없어 화면에서 사라져 보일 것이다(추론). 불투명 오버레이가 실제 화면을 덮기 때문이다. | 커뮤니티 + 공식(DTS) + 추론 | https://bugzilla.mozilla.org/show_bug.cgi?id=1876826 ; https://tech.slashdot.org/story/25/03/03/0245252/ ; Forums 760234 | 약 2024 ; 2025-03-03 ; 2024-07-23 | [검색 요약] |
| E2-7 | HDR 캡처: `SCStreamConfiguration.captureDynamicRange`(SDR, `hdrLocalDisplay`, `hdrCanonicalDisplay`)는 macOS 15.0+다. 로컬 디스플레이 프리셋은 같은 화면에서 캡처하고 다시 그리는 용도라고 한다. HDR에는 10비트 이상과 HLG/PQ 전달 함수가 필요하다는 설명이 있다. 이 발표는 SDR 내용이 HDR 캡처에서 어떻게 되는지, 1.0 위 값이 headroom인지 다루지 않는다. | 공식(WWDC) | WWDC24 10088, https://developer.apple.com/videos/play/wwdc2024/10088/ ; https://developer.apple.com/documentation/screencapturekit/sccapturedynamicrange.md | 2024 · macOS 15.0+ | [열람] / [검색 요약] |
| E2-8 | Tahoe에서 SCK HDR 스트림·스크린샷이 1.0 위 값을 못 준다는 질문이다. 글에 인용된 도구 분석문은 시스템 한계로 봤다. 기존 조사(B4-10)는 작성자가 색 공간을 지정하지 않으면 1.0 위 값이 나온다고 스스로 해결했다고 적었다. 이번에는 원문 전체를 다시 확인하지 못해 해결 여부가 자료 안에서 갈린다. 27.2.1에서 어떤지는 모른다. | 커뮤니티(포럼) | Forums 815971 | 2026-02 · Tahoe | [검색 요약] |
| E2-9 | 캡처 후 필터를 적용해 같은 화면에 되돌려 보내는 상용 앱 기능이 있다: BetterDisplay v3.5.3의 "셀프 스트리밍"과 비디오 필터 창. 화면 일부에 포화·색조·블렌드 효과를 준다. HDR/EDR 렌더링은 Apple Silicon에서만이고, 알려진 문제로 전체 화면 스트림이 마우스를 움직일 때 끊기고 EDR 모드에서 밝기가 바뀌면 필터 창이 다시 시작된다. 부스트 용도인지, 지연·CPU 수치는 적혀 있지 않다. | 커뮤니티(릴리스 노트) | https://github.com/waydabber/BetterDisplay/releases/tag/v3.5.3 | 4월(연도 미표시), v3.5.3 | [열람] |
| E2-10 | 전체 화면 캡처의 부하 참고: OBS 이슈 하나가 M2 Max 내장 XDR을 직접 캡처할 때 GPU가 약 40%라고 적었다(외장 4K 240Hz는 약 80%). OBS 환경이라 우리 구성의 수치가 아니다. | 커뮤니티(이슈, 참고) | https://github.com/obsproject/obs-studio/issues/10636 | 날짜 미확인 · M2 Max | [검색 요약] |
| E2-11 | EDR 출력 경로는 B1-2~B1-4, B1-8, B1-16에 정리돼 있다. `CAMetalLayer`(extended linear P3, `rgba16Float`)에 캡처 버퍼×k를 그린다. 곱셈을 우리 셰이더에서 하면 어떤 색 공간에서 곱할지를 우리가 정한다. 그래서 곱하기 합성의 색 공간을 모른다는 문제(B5-2)는 없어진다(추론). 적용 headroom은 min(요청, 가능)이다(B1-16). | 공식 + 추론 | B1, B5 | — | — |
| E2-12 | ②를 "공개 API만"의 대체로 보는 시각은 DTS 질문에서 제외 조건으로 올라왔다("화면 캡처 후 HDR 재표시"). Apple이 이 방식의 가부를 답한 기록은 못 찾았다. | 모름 | E0-2 | — | [열람] |

### 3.3 ③ B 없이 D만

| # | 주장 | 근거 유형 | 출처 | 날짜·기기·버전 | 확인 |
|---|---|---|---|---|---|
| E3-1 | D가 M1 Pro 16"·27.2.1에서 되는지 아직 모른다. 다음 확인이 R4다(`claude/10-phase0-6-r4.md` §7). 공개 사례는 26.4에서 M1 Pro로 개발자가 시험했다는 BetterDisplay(D2-3), 27.2.1·14" M6 측정과 16" M1 Max 패널 값만 확인한 Overbright(D7-7)다. M1 Pro + 27.x 공개 확인은 없다(D3-6). | 모름 + 커뮤니티 | d-engine-public.md §2, §7 | 2026-03 ~ 11 | [저장소] |
| E3-2 | D 경로의 선례는 막힌 적이 있다. 26.3에서 프리셋 경로가 막혔다(D1-1~D1-6). 같은 일이 D(프레임버퍼 속성 쓰기)에도 생길 수 있다. Overbright도 27.2.1에서 "macOS 26.3이 비슷한 경로를 막았다"고 경고한다(E0-3). | 커뮤니티 | d-engine-public.md §2.1; E0-3a | 2025-12 ~ 2026-11 | [저장소] / [열람] |
| E3-3 | 알려진 앱들은 대체 경로를 둔다. BetterDisplay: direct → 색표 → compositor filter overlay(E1-5). Overbright: direct → overlay(E0-3a). Solis는 드라이버 직접 방식과 HDR 때 물러남을 주장하며, 오버레이를 쓴다는 설명은 D6-4에 없다(검증 불가). | 커뮤니티 | E1-5, E0-3a, D6-4 | 2026-09 ~ 11 | [열람] / [저장소] |
| E3-4 | B가 없으면 D가 안 되는 상태에서 앱은 부스트를 줄 수 없다. 이때의 동작(사용 불가 표시, 100%에 머묾)은 요구사항에 정의가 없다(§6). | 저장소 대조 | requirements.md §3, FR-8 | — | [저장소] |

## 4. 규칙 대조

표시: 해당 없음 / 걸리지 않음 / 확인 필요 / 걸림(위반 가능). 근거 열은 위 주장 ID다. "확인 필요"는 공개 자료로 판단할 수 없어 시험이나 설계 결정이 필요하다는 뜻이다.

| 규칙 | ① 비공개 API B | ② 캡처 후 다시 그리기 | ③ D만 |
|---|---|---|---|
| P4 색 보존(감마·ColorSync 쓰기 금지, 톤 관계 유지) | 감마를 쓰지 않는다(걸리지 않음). 톤 관계는 필터가 선형 광량에서 곱하는지에 달렸다. 합성 색 공간을 모른다(B5-2). **확인 필요** (E1-2, E1-4) | 감마를 쓰지 않는다. 곱셈을 우리 셰이더에서 하므로 선형 곱셈을 직접 보장할 수 있다(추론, E2-11). 단 캡처 색 공간·HDR 캡처 설정에 따라 입력이 달라질 수 있다. **확인 필요** (E2-7) | D는 감마를 쓰지 않고 백라이트를 올린다. 픽셀이 바뀌지 않는다. 걸리지 않음 (D 쪽 근거는 `d-engine-public.md`) |
| P3 비공개 API 격리(SystemBridge, BoostEngines, Tools/probe 안) | 비공개 클래스·필터 이름을 BoostEngines 안에만 둘 수 있다. 다만 CLAUDE.md 규칙은 함수의 `dlopen`/`dlsym`을 말하고, 후보는 ObjC 클래스·키 문자열이라 문구가 맞지 않는다(E1-8). **설계 결정 필요** | 공개 API만 쓴다. 해당 없음 | 변화 없음 (D의 비공개 호출은 이미 격리 대상) |
| P5 안전한 실패(오류·종료·크래시 시 원복) | 오버레이 창은 앱 프로세스에 속한다. 앱이 죽으면 창도 사라진다고 보는 것이 자연스럽다(추론). 단 WindowServer 쪽에 남는 상태가 있는지는 모른다. **확인 필요** | 앱이 멈추면(hang) 오버레이가 마지막 프레임을 계속 보여 화면이 얼어 보인다(E2-6 이어서 §5). 크래시는 창이 사라져 복구된다(추론). 멈춤 감시와 `reset()` 설계가 필요하다. **확인 필요** | 엔진 `reset()`이 D의 원복을 맡는다. 변화 없음. D가 안 되면 부스트가 없을 뿐이다 |
| P6 SDR ≤ 1000 nit (엔진 자체 상수로 확인) | k 상한을 엔진 상수로 걸 수 있다. 다만 곱셈 결과가 실제로 몇 nit인지 앱이 읽을 수 없다. HDR 모드에서 흰색이 약 9% 어둡게 그려지는 보정(E0-3e)을 쓰면 실제가 요청 k를 넘을 수 있어, 보정을 포함해 상한을 확인해야 한다. **확인 필요** | ①과 같다. 우리 셰이더가 k를 정하므로 상한 확인은 쉽다. 단 보정을 넣을 때 위와 같은 주의가 필요하다. **확인 필요** | D의 상한은 R4 이후 확정. 변화 없음 |
| NFR-2 선형 광량 균일 배율 | 위 P4와 같음 | 셰이더에서 선형 공간 곱셈으로 구현 가능(추론). 시험 필요 | D는 광량이 아니라 백라이트라서 픽셀이 불변 |
| FR-6 HDR 감지 | 오버레이가 EDR 콘텐츠라 다른 앱의 HDR과 구분이 어렵다(plan.md:118). **확인 필요** | 우리 창이 EDR 출력이라 같은 문제다. 게다가 캡처 입력에 HDR이 들어올 때 처리가 필요하다(E2-7) | D만 쓰면 이 문제가 사라진다(plan.md:118의 조건이 없어짐) |
| P1/P2 (전원·발열로 제한 금지, OS 보호 비우회) | 앱이 제한을 걸지 않는다. OS 보호는 건드리지 않는다. 걸리지 않음 | 같음 | 같음 |
| 픽셀 보존(스크린샷·스포이트) | 오버레이는 합성 단계 이후라 스크린샷에는 안 찍힌다고 알려져 있으나, macOS 15 이후 캡처 제외 설정과의 상호작용은 plan.md:277이 위험으로 둔다. **확인 필요** | 스크린샷이 우리 창(복사본)을 찍을 수 있다. 캡처 제외(`sharingType = .none`)로 막을 수 있는지 시험이 필요하다(E2-2, E2-6) | 픽셀 불변. 걸리지 않음 |

## 5. 사용자 비용

공개 자료로 확인된 것과 추론, 모르는 것을 구분했다.

| 항목 | ① 비공개 API B | ② 캡처 후 다시 그리기 | ③ D만 |
|---|---|---|---|
| 권한 | 추가 권한 없음(추론) | **화면 기록 권한 필요**. macOS 15에서 월 1회 재확인이 생김(E2-4). 26·27 현황은 못 찾음 | 없음 |
| 지연 | 없음에 가까움(합성 단계, 추론) | 최소 한 프레임. 공식 수치 없음(E2-3). iPhone 슬로모션으로 직접 재야 함 | 없음 |
| 전력·발열 | 모름. 전체 화면 EDR 오버레이라 GPU 합성 부담은 있을 것(추론) | 캡처 + 전체 화면 재그리기라서 가장 클 가능성(E2-10의 OBS GPU 사례 참고, 추론). P1에 따라 앱이 제한하지 않으므로 사용자 선택에 맡겨야 함 | D는 백라이트 소비가 늘 뿐 별도 GPU 부담 없음 |
| 스크린샷·스포이트 | 위 §4 | 위 §4 | 문제 없음 |
| HDR 감지 | 어려움(FR-6) | 어려움(FR-6). 캡처에 EDR 값이 들어오는지는 `captureDynamicRange` 시험 필요(E2-7) | 쉬움(자기 오버레이가 없음) |
| 다중 디스플레이·Spaces | 모름. 창 단위 오버레이는 Spaces·전체화면 앱에서 따로 처리해야 함(E1-7의 Spaces 글 참고) | SCK 필터를 디스플레이 단위로 둘 수 있음(E2-1). 전체화면 앱·Spaces 전환 시 스트림 재구성 필요(추론) | D는 디스플레이 하드웨어 단위. 외장 디스플레이는 범위 밖(NFR-4) |
| 시스템 UI(Touch ID 시트, App Store 시트 등) | 오버레이가 가린다는 사례(BetterDisplay #5814, E1-5)가 있음 | 캡처되지 않는 창은 불투명 오버레이 때문에 가려짐(E2-6) | 해당 없음 |
| 앱이 멈췄을 때 | 오버레이가 남음. 계속 흰 곱셈 면이 보일 수 있음 | 마지막 프레임이 남아 화면이 얼어 보임 | 해당 없음 |
| 업데이트 내성 | 비공개 이름이 OS 업데이트로 바뀔 수 있음(P3로 격리해도 동작은 중단) | 공개 API라 상대적으로 안정(추론). 권한 정책이 바뀔 수 있음 | D도 26.3 사례처럼 막힐 수 있음(E3-2) |

## 6. ③ B 없이 D만: 바뀌는 곳

이 문서는 아래 파일을 고치지 않았다. 선택이 정해지면 사용자가 정한다. `docs/plan.md`는 claude.ai 기획서의 내보내기 사본이라 원본(claude.ai)에서 고쳐야 한다. 줄 번호는 2026-11-24 `grep`으로 확인했다.

| 파일 | 줄 | 지금 내용 | 바뀔 수 있는 것 |
|---|---|---|---|
| `CLAUDE.md` | 11 | 엔진 전략: 주 D, 대체 B | 대체 엔진 문장 삭제 또는 "보류" |
| `CLAUDE.md` | 44 | P4: B 엔진은 감마를 안 건드려 규칙에 안 걸린다 | B를 쓰지 않으면 문장 정리 |
| `CLAUDE.md` | 62 | 구조: BoostEngines에 `OverlayEngine(B)` | `OverlayEngine` 삭제 또는 보류 표시 |
| `CLAUDE.md` | 86 | 빌드: B 시제품 `overlay-lab` 실행 | 시제품 유지 여부에 따라 |
| `docs/requirements.md` | 46 | FR-6: B 사용 중 감지 못 함 | B가 없으면 조건 삭제 |
| `docs/requirements.md` | 54 | FR-10: 엔진 선택 자동·D·B | "자동·D" 또는 선택 UI 제거 |
| `docs/requirements.md` | 70–71 | §3 엔진 표: B 대체 엔진 | B 행 삭제 또는 보류 |
| `docs/requirements.md` | 94 | D·B 공통 노출 비교 | B 부분 삭제 |
| `docs/requirements.md` | 95 | M7: 반반 화면, B만 | M7 측정 대상 정리 |
| `docs/plan.md` | 66, 70, 85, 96, 118, 145, 153, 179, 182, 219, 258–266(특히 263 M7), 270, 274, 275, 277, 305, 337 | FR-6, FR-10, 엔진 설명, 엔진 표, `kind` 열거형(`.overlay`), 자동 선택(D 다음 B), 로드맵 B 시제품, D·B 측정, 모듈 표, M2–M10 엔진 열, 위험 표("B로 전환", B 캡처 오염), 폴더 트리, 결정 기록 | 위 항목 정리(원본에서) |
| 코드 | — | `OverlayEngine`, `overlay-lab`과 `--redraw` 변형, `EngineKind.overlay` | 삭제·보류 결정. `BoostEngine` 프로토콜을 엔진 하나로 유지할지 결정 |
| 새 요구사항 | — | D가 안 될 때 동작이 정의되어 있지 않다(E3-4) | "사용 불가 표시, 100%에 머묾" 같은 동작을 FR로 추가할지 결정 |

세어 보면 CLAUDE.md 4곳, requirements.md 5곳, plan.md 17곳(M2–M10 엔진 열 258–266은 한 덩어리로 셈)이라 합쳐 26곳이다. 요약의 "약 25곳"은 이 어림이다. 코드와 새 요구사항은 별도다.

## 7. 0-7 ADR에 넘길 선택지

결정은 사용자가 한다. 아래는 선택지와 장단점이다. 추천은 맨 끝에 따로 적었다.

### 선택지

| 선택지 | 내용 | 장점 | 단점 |
|---|---|---|---|
| O1. D만 (③) | B 구현을 끝낸다. D가 안 되면 부스트 없음 | 코드·문서·규칙이 단순해진다. 픽셀 불변과 캡처 무영향이 유지된다(P4). 비공개 필터·화면 기록 권한 문제를 피한다 | D가 막히면 대체가 없다(E3-3, E3-4). 다른 앱들이 둔 안전망이 없다. 26.3 선례가 있다(E3-2). R4 결과를 모르는 상태에서 닫는다 |
| O2. ①을 대체로 (조건부) | 비공개 필터 시험(T-B1)이 통과하면 B를 비공개 API로 다시 구현 | 사용자 권한 추가 없음, 지연 없음(추론). 기존 B 구조(엔진 프로토콜)를 살린다 | 공개 자료로는 되는지 모른다(E-요약1). 비공개 API 규칙 문구 정리가 필요하다(E1-8). OS 업데이트에 약하다. 시험 코드는 Claude가 새로 써야 한다 |
| O3. ②를 대체로 | SCK 캡처 → EDR 창에 k배로 그린다 | 공개 API만. 곱셈을 우리 셰이더에서 하므로 선형 곱셈을 보장하기 쉽다(추론) | 화면 기록 권한, 지연, 전력, 가려지는 창, 멈춤 시 얼어 보임(§5). 구조가 가장 무겁다 |
| O4. 보류 후 재결정 | R4(D 확인)와 T-B1(필터 시험) 결과를 본 뒤 결정. 그때까지 B 코드는 동결 | 정보가 늘기 전에 지우지 않는다. 시험 비용이 작다 | 결정이 미뤄진다. 0단계 마무리가 R4와 T-B1에 걸린다 |

### ADR이 정해야 할 것 (사용자 결정)

1. B(`OverlayEngine`, `overlay-lab`)를 삭제할지, 동결해 두고 재개 조건을 적을지.
2. `BoostEngine` 프로토콜을 엔진 하나로도 유지할지.
3. D를 쓸 수 없을 때 앱이 어떻게 보일지(요구사항에 새로 쓸지, §6의 마지막 줄).
4. 비공개 API 규칙 문구에 ObjC 클래스·필터 이름을 포함할지(O2를 고를 때만).
5. 선택에 따라 FR-6, FR-10, M7과 plan.md의 엔진 열을 어떻게 정리할지.

### Claude의 추천 (참고용, 결정은 사용자)

추천: **O4(보류) → 시험 결과에 따라 O1 또는 O2**. 이유는 세 가지다.
- 지금 모은 공개 자료만으로는 ①의 성패를 알 수 없고(E-요약1), 시험 비용은 작다.
- ②는 비용이 구조적이라(§5) ①이 안 될 때만 검토할 값이 있다.
- D의 결과(R4)가 없으면 ③으로 닫는 것은 안전망을 미리 버리는 일이다(E3-3).
다만 시험을 미루는 비용(0단계 일정)이 크다면 O1로 닫고 B를 "재개 조건 있는 동결"로 두는 것도 합리적이다. 반대로 ①시험 전에 O2·O3 구현을 시작하는 것은 권하지 않는다.

## 8. 모르는 것과 시험 후보

### 모르는 것

| ID | 모르는 것 | 왜 중요한가 |
|---|---|---|
| U-1 | 0-5의 불투명 흰 면이 "앱 안 렌더링" 때문인지(E1-2), 아니면 다른 원인인지. Overbright는 같은 계열이 M6에서 된다고 주장한다(E0-3a) | ①의 성패 예측 |
| U-2 | 비공개 필터(`CAFilter` 계열)가 다른 앱 창과 곱해지는지 | ① 전체 |
| U-3 | SCK 지연·전력의 실제 값(M1 Pro, 27.2.1) | ② |
| U-4 | 26·27에서 화면 기록 권한 재확인 주기 | ② |
| U-5 | 하드웨어 커서·시스템 UI가 캡처·곱셈에 들어가는지 | ①②의 보이는 결과 |
| U-6 | 27.2.1에서 SCK HDR 캡처(`hdrLocalDisplay` 등)가 SDR 값 1.0 초과를 돌려주는지(E2-7, E2-8) | ② |
| U-7 | BetterDisplay의 compositor overlay가 어떤 방식인지(E1-5) | ① 참고. 클린룸 때문에 우리가 알 수 없다 |
| U-8 | 곱셈 결과 실제 nit와 HDR 모드 약 9% 보정(E0-3d)이 P6 상한과 만나는 값 | ①② 공통, P6 |

### 시험 후보

화면을 바꾸는 시험은 사용자가 직접 한다. 안전 규칙은 `claude/08-phase0-5.md` §1.1을 따른다(`--area left`, 터미널은 오른쪽, ⌃⌥⌘B, 120초 자동 종료). 이 문서 작업에서는 아무것도 실행하지 않았다.

| ID | 시험 | 누가 | 새 코드 | 알 수 있는 것 |
|---|---|---|---|---|
| T-B2 | 기존 `overlay-lab`의 흰 면 상태에서 `probe watch`(읽기 전용)로 백라이트·적용 헤드룸이 k를 따라가는지 본다 | 사용자 실행 | 없음 | U-1의 한 쪽(오버레이가 실제로 헤드룸을 올리는지) |
| T-B1 | `overlay-lab`에 비공개 필터 변형을 추가해 다른 앱 창과 곱해지는지 본다. 통과하면 BrightMeter로 최소 측정 | Claude 작성 + 사용자 실행 | BoostEngines에 새 코드, 새 Issue 필요 | U-2, U-8 |
| T-B3 | 위가 통과하면 Touch ID 시트·App Store 시트 등 시스템 UI 덮임 확인 | 사용자 | 없음 | U-5, E1-5 |
| T-C1 | `Tools/probe`에 읽기 전용 SCK 시험: 프레임 간격, 권한 프롬프트, `sharingType = .none`·DRM·Touch ID 시트 캡처 여부, HDR 캡처 값 | Claude 작성 + 사용자 실행 | Tools/probe에 새 코드 | U-3, U-4, U-5, U-6 |
| T-C2 | 캡처→EDR 창 시제품. 지연은 iPhone 슬로모션, 전력은 측정 | Claude 작성 + 사용자 실행 | BoostEngines에 새 코드 | U-3, U-8 |

권장 순서: T-B2(코드 없음) → T-B1 → (통과 못 하면) T-C1 → T-C2. R4(D)는 다른 세션에서 진행한다.

## 9. 못 찾은 것과 쓰지 않은 것

- 못 찾은 것
  - M1 Pro 16" + macOS 27.x에서 곱하기 오버레이가 된다는 공개 보고(E1-9). 있는 것은 M6(Overbright, E0-3)와 M5(BetterDisplay, E1-5)다.
  - SCK의 공식 지연 수치(E2-3).
  - macOS 26·27에서 화면 기록 권한 재확인 주기의 변화(E2-4는 macOS 15 기사).
  - BetterDisplay wiki 쪽 페이지는 열람 한도(RATE_LIMIT) 때문에 읽지 못했다([막힘]). 미러 사이트 정보는 쓰지 않았다.
- 쓰지 않은 것
  - 다른 앱의 소스와 실행 파일, 디스어셈블리. 검색 결과에 보인 gist·docs.rs 발췌(비공개 CGS 선언을 담은 코드)는 열지 않았다.
  - 미러·재게시 사이트.
  - 비공개 심볼 이름은 이 문서에 쓰지 않았다. 필요하면 Apple 메일링 리스트·문서에 있는 이름만 `docs/research/private-apis.md`에 출처와 함께 따로 기록한다.

## 10. 출처

날짜는 자료가 밝힌 날짜, 확인 표시는 머리말의 정의다. 같은 주소를 여러 주장이 쓸 때 ID를 달았다.

| 주장 | 출처 | 확인 |
|---|---|---|
| E0-2, E2-12 | Apple Developer Forums 850208 (DTS 답변, 2026-10-08) | [열람] |
| E0-3a–d | https://github.com/nickxma/overbright (포크 사본, README) | [열람] |
| E0-4 | https://github.com/niklasr22/BrightIntosh/issues/301 (2026-07-13) | [열람] |
| E0-5 | https://github.com/nicholaspsmith/panes-menubar/issues/28 (2026-10-13~11-02) | [열람] |
| E0-6 | https://9to5mac.com/2026/10/26/macos-27-2-golden-gate-now-available-heres-everything-new/ | [검색 요약] |
| E1-1 | https://developer.apple.com/documentation/appkit/nsview/layerusescoreimagefilters.md | [열람] |
| E1-3 | https://aditya.vaidyam.me/blog/2018/02/17/ ; https://medium.com/@avaidyam/capluginlayer-cabackdroplayer-f56e85d9dc2c | [열람] / [검색 요약] |
| E1-4 | https://theapplewiki.com/wiki/Dev:CAFilter | [검색 요약] |
| E1-5 | https://github.com/waydabber/BetterDisplay/discussions/5814 (2026-09-16) | [열람] |
| E1-6 | https://lists.apple.com/archives/Cocoa-dev/2008/Aug/msg02080.html | [검색 요약] |
| E1-7 | https://shiftplus.app/blog/macos-spaces-without-disabling-sip/ ; https://github.com/Lakr233/SkyLightWindow | [검색 요약] |
| E2-1 | https://developer.apple.com/videos/play/wwdc2022-10155 (WWDC22 10155·10156) | [검색 요약] |
| E2-2 | https://developer.apple.com/documentation/screencapturekit/sccontentfilter.md ; Forums 808016 | [검색 요약] / [열람] |
| E2-3 | Apple Developer Forums 785046 (2025-05) | [열람] |
| E2-4 | https://www.macrumors.com/2024/08/15/macos-sequoia-screen-recording-app-permissions/ ; https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/ ; https://tidbits.com/2024/09/23/how-to-avoid-sequoias-repetitive-screen-recording-permissions-prompts/ | [검색 요약] |
| E2-5 | Apple Developer Forums 761155 | [열람] |
| E2-6 | https://bugzilla.mozilla.org/show_bug.cgi?id=1876826 ; https://tech.slashdot.org/story/25/03/03/0245252/ ; Forums 760234 | [검색 요약] |
| E2-7 | https://developer.apple.com/videos/play/wwdc2024/10088/ ; https://developer.apple.com/documentation/screencapturekit/sccapturedynamicrange.md | [열람] / [검색 요약] |
| E2-8 | Apple Developer Forums 815971 (2026-02) | [검색 요약] |
| E2-9 | https://github.com/waydabber/BetterDisplay/releases/tag/v3.5.3 | [열람] |
| E2-10 | https://github.com/obsproject/obs-studio/issues/10636 | [검색 요약] |
| 저장소 | `docs/research/b-engine-prototype.md`, `b-engine-public.md`, `d-engine-public.md`, `docs/requirements.md`, `docs/plan.md`, `CLAUDE.md` | [저장소] |
