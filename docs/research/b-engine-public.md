# B 엔진(EDR 오버레이) 공개 API와 제약 (0단계 0-5 준비)

확인 환경: macOS 27.2 SDK(Xcode, `MacOSX27.2.sdk`), 공개 문서·포럼·README, 2026-11-18 조사, 2026-11-19 원문 재대조 (#13)

B 엔진은 화면 전체에 EDR 오버레이를 덮어 SDR 콘텐츠를 배율 k만큼 밝게 보이게 하는 대체 엔진이다. 이 문서는 그 엔진에 필요한 공개 API와 제약을 공개 자료로 정리한다.
- 0-4 결과와 겹치는 내용은 `docs/research/brightness-chain.md`를 가리킨다.
- 결정(brightness-chain §3): N100은 슬라이더 1.0의 SDR nit(`DisplayNitsKey` 최대 500)다. 1000nit 상한(P6)은 SDR 흰색 nit에 건다(슬라이더 nit × k ≤ 1000). DCP `Brightness_Scale`은 넣지 않는다.

- 클린룸
  - 쓴 자료: Apple 문서·WWDC·SDK 헤더, Apple Developer Forums, 공개 글·이슈, 다른 앱의 README·릴리스 노트·제품 문서·App Store 설명.
  - 다른 앱의 실행 파일과 소스 코드는 보지 않았다. GPL 프로젝트(BrightXDR, BrightIntosh)는 README만 봤다.
  - 미러 사이트는 출처로 쓰지 않았다. 원본을 못 연 곳은 [막힘]으로 남겼다.
- 확인 표시
  - [열람]: 원문을 열어 확인했다.
  - [검색 요약]: 검색 결과 발췌로만 확인했다.
  - [막힘]: 이 세션의 허용 목록이나 사이트 오류 때문에 열지 못했다.
  - [SDK]: macOS 27.2 SDK 헤더를 읽기 전용으로 확인했다. 헤더 문장은 옮기지 않고 파일 이름과 줄 번호로 가리킨다.
- 근거 유형
  - 공식: Apple 문서, WWDC, SDK 헤더, DTS 답변
  - 커뮤니티: 포럼 일반 글, README, 기사. 경쟁사 비교 페이지는 "신뢰도 낮음"을 붙인다.
  - 0-4: brightness-chain.md에서 확인됨·코드 확인인 내용
  - 추론: 근거는 있지만 확인하지 않았다(brightness-chain의 "가설"과 같은 뜻).
  - 모름: 공개 자료를 찾지 못했다.
- 설계 결정은 하지 않는다. 4절은 선택지와 장단점만 적는다.

## 1. 요약

- B1. EDR 콘텐츠를 띄우는 공개 API (확신도: API 존재 높음, headroom이 오르는 조건 중간)
  - 경로는 둘이다. (가) `CAMetalLayer.wantsExtendedDynamicRangeContent` + `rgba16Float` + extended linear 색 공간. (나) macOS 26의 `CALayer.preferredDynamicRange`·`contentsHeadroom`과 headroom 태그 `CGColor`.
  - `CALayer.wantsExtendedDynamicRangeContent`는 macOS 26에서 deprecated다. `CAMetalLayer`의 같은 이름 속성은 deprecated가 아니다.
  - 적용 headroom은 min(요청, 가능)이다(0-4). 창 크기·투명도·가려짐이 요청에 주는 영향은 공개 자료에 없다.
  - `contentsHeadroom`으로 요청을 k에 맞출 수 있는지가 첫 시험 후보다.
- B2. 다른 앱 창 위에서 곱하기 (확신도 낮음~중간)
  - 공식 문서는 `compositingFilter`가 레이어와 "그 뒤 콘텐츠"를 합성한다고만 한다. 다른 프로세스 창이 들어가는지는 밝히지 않는다.
  - 다른 창과 섞인다고 공식으로 적힌 것은 `NSVisualEffectView`의 `behindWindow`(정해진 재질만)뿐이다.
  - 공개 사례(xdr-boost, BrightXDR)는 README에서 곱하기·블렌딩 오버레이가 동작한다고 설명한다. 문서에 없는 동작에 기대는 셈이다.
  - 곱하기 대신 반투명 덧칠을 하면 검정이 뜨고 대비·채도가 줄어 P4·NFR-2를 어긴다(추론).
- B3. 오버레이 창 설정 (확신도 중간~높음)
  - DTS가 macOS 26에서 시험한 조합: accessory 정책, nonactivating `NSPanel`, `.screenSaver` 레벨, `canJoinAllSpaces`·`canJoinAllApplications`·`fullScreenAuxiliary`·`stationary`. `.floating`·`.statusBar`는 전체 화면 콘텐츠 아래다.
  - 레벨 값으로 보면 메뉴 막대와 Dock은 덮을 것이다(추론). 커서와 잠금 화면은 모름.
- B4. 캡처에서 빼기(M6) (확신도 낮음, 보고가 엇갈림)
  - DTS: sharing state는 CGWindow 수준에서만 작동하고, 캡처를 막는 공개 API는 없다.
  - 2026-11 macOS 26.6.2 시험 글: `.none` 창이 SCK·`screencapture`·`CGWindowListCreateImage`에서 모두 빠졌다.
  - macOS 26부터 스크린샷 앱에 HDR(HEIF) 형식이 있다. 27.2.1에서 경로별로 시험해야 한다.
- B5. 색과 톤 (확신도 중간)
  - 중립 회색 (k,k,k)로 곱하면 채널마다 같은 배율이라 RGB 비율이 유지된다(추론). WindowServer의 합성 색 공간은 모름.
  - k × 화소 값이 headroom을 넘으면 채널별로 잘린다. HDR 콘텐츠도 곱해져 하이라이트가 잘린다(BrightIntosh README).
  - True Tone 보정은 백라이트 지시에 곱해지지 않고 EDR 예산과 상한에만 들어간다(0-4 코드 확인). 물리 확인은 0-3에서 한다.
- B6. 시스템 이벤트와 안정성 (확신도 낮음~중간)
  - 공개 사례는 Spaces 전환 중 부스트 꺼짐, Spaces 썸네일의 흰 화면, 잠금·잠자기 뒤 밝기 풀림을 보고한다.
  - headroom 변화는 `NSApplicationDidChangeScreenParametersNotification`으로 알려진다. 다만 0-4 probe에서는 NSScreen EDR 값이 늘 1.2로 읽혔다(brightness-chain §4).
- B7. 전력·열 (확신도 중간)
  - Apple은 EDR이 전력을 많이 쓸 수 있으니 필요할 때만 켜라고 한다. `contentsHeadroom`은 쓰는 headroom을 줄여 전력을 아끼는 용도다.
  - Apple 지원 문서는 밝은 콘텐츠를 오래 띄우고 방이 더우면 "limited brightness"가 된다고 한다. 대처에 HDR 창 닫기가 있다. B 오버레이는 화면 전체 EDR 창이라 이 조건에 해당한다(추론). P1·P2에 따라 앱은 따르기만 한다.

## 2. 주장 표

### 2.0 SDK 심볼 (macOS 27.2 SDK, 2026-11-19 재확인)

| # | 심볼 | 가용 버전·상태 | 위치 [SDK] |
|---|---|---|---|
| S1 | `CAMetalLayer.wantsExtendedDynamicRangeContent` | macOS 10.11+, deprecated 아님 | QuartzCore/CAMetalLayer.h:128 |
| S2 | `CAMetalLayer.EDRMetadata` (`CAEDRMetadata`) | macOS 10.15+ | CAMetalLayer.h:137, CAEDRMetadata.h:15 |
| S3 | `CALayer.wantsExtendedDynamicRangeContent` | macOS 14.0 도입, macOS 26.0 deprecated | CALayer.h:455–456 |
| S4 | `CALayer.preferredDynamicRange` (`CALayer.DynamicRange`: automatic, standard, constrainedHigh, high) | macOS 26.0+ | CALayer.h:60–91, 469–470 |
| S5 | `CALayer.contentsHeadroom` | macOS 26.0+ | CALayer.h:480–481 |
| S6 | `CALayer.toneMapMode` (`CALayer.ToneMapMode`: automatic, never, ifSupported) | macOS 15.0+ | CALayer.h:41–56, 461 |
| S7 | `CGColor(headroom:colorSpace:red:green:blue:alpha:)`, `CGColor.contentHeadroom` | macOS 26.0+ | CGColor.h:58–63, CoreGraphics.apinotes:65–66 |
| S8 | `kCGColorSpaceExtendedLinearDisplayP3`, `kCGColorSpaceExtendedLinearSRGB` | 10.14.3+, 10.12+ | CGColorSpace.h:151–152, 195–196 |
| S9 | `NSScreen.maximumExtendedDynamicRangeColorComponentValue`, `…Potential…`, `…Reference…` | 10.11+, 10.15+, 10.15+ | AppKit/NSScreen.h:89–97 |
| S10 | `NSScreen.CGDirectDisplayID` (Swift `cgDirectDisplayID`) | macOS 26.0+ | NSScreen.h:73 |
| S11 | `CALayer.compositingFilter`, `filters`, `backgroundFilters` | 오래된 API | CALayer.h:660–670 |
| S12 | `CIFilter.multiplyBlendMode()`, `multiplyCompositing()` | CIFilterBuiltins | CIFilterBuiltins.h:2524–2525 |
| S13 | `NSWindow.sharingType`, `.none`, `.readOnly` (`.readWrite`는 macOS 15.0 deprecated) | 10.5+ | NSWindow.h:86–89, 522, 1069 |
| S14 | `NSWindow.CollectionBehavior` `canJoinAllSpaces`, `stationary`, `fullScreenAuxiliary`, `canJoinAllApplications`(13.0+) | — | NSWindow.h:129–149 |
| S15 | `NSWindow.ignoresMouseEvents`, `NSPanel.isFloatingPanel`, `nonactivatingPanel` 스타일 | — | NSWindow.h:795, NSPanel.h:15, NSWindow.h:66 |
| S16 | 창 레벨: Dock 20, mainMenu 24, status 25, popUpMenu 101, overlay 102, screenSaver 1000, assistiveTechHigh 1500, cursor = maximum − 1 | — | CGWindowLevel.h:60–81 |
| S17 | `CGWindowListCreateImage` | macOS 15에서 obsolete | CGWindow.h:271–274 |
| S18 | `SCStreamConfiguration.captureDynamicRange`(SDR, HDRLocalDisplay, HDRCanonicalDisplay), `SCScreenshotManager.captureImage(in:)` | 15.0+, 15.2+ | ScreenCaptureKit/SCStream.h:96–99, 390; SCScreenshotManager.h:161 |
| S19 | 이벤트 알림: `NSApplicationDidChangeScreenParametersNotification`, `NSWindowDidChangeScreenNotification`, `NSWindowDidChangeOcclusionStateNotification`, `NSWorkspaceWillSleep`·`DidWake`·`ScreensDidSleep`·`ScreensDidWake`·`SessionDidResignActive`·`ActiveSpaceDidChange`, `CGDisplayRegisterReconfigurationCallback` | — | NSApplication.h:652; NSWindow.h:942, 985; NSWorkspace.h:322–339; CGDisplayConfiguration.h:235 |

- 27.2 SDK의 `CAMetalLayer.pixelFormat` 주석(CAMetalLayer.h:73–75)은 지원 형식을 BGRA8 두 개만 적는다. Apple 문서 목록(B1-5)이 더 길다. 헤더 주석이 오래된 것으로 보인다(추론).
- SDK 이름은 타입 검사로 확인할 수 있다.

### B1. EDR 콘텐츠를 띄우는 공개 API

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B1-1 | `CAMetalLayer`에서 EDR을 켠 렌더링 컨텍스트가 화면에 하나라도 있으면, 그 화면의 모든 콘텐츠가 1.0 대신 현재 최대 EDR 값에서 잘린다. | 공식 | CAMetalLayer.h:124–129 [SDK] | 27.2 SDK |
| B1-2 | macOS EDR 설정은 `wantsExtendedDynamicRangeContent` 켜기, `kCGColorSpaceExtendedLinearDisplayP3`, `RGBA16Float`, 1.0 위 값 그리기다(코드 17:52). extended 색 공간이 아니면 색 관리가 1.0 위 값을 자른다. | 공식 | WWDC21 "Explore HDR rendering with EDR", https://developer.apple.com/videos/play/wwdc2021/10161/ [열람] | 2021 |
| B1-3 | headroom = 디스플레이의 현재 최대 nit ÷ SDR 흰색 nit이다. 밝기와 주변광에 따라 바뀌고, headroom을 넘는 값은 잘린다. 샘플은 macOS에서 `draw()`마다 `maximumExtendedDynamicRangeColorComponentValue`를 다시 읽는다(9:35). | 공식 | WWDC22 "Display EDR content with Core Image, Metal, and SwiftUI", https://developer.apple.com/videos/play/wwdc2022-10114 [열람] | 2022 |
| B1-4 | 최대 EDR 값은 보통 1.0이다. 화면의 어떤 렌더링 컨텍스트가 EDR을 요청하면 시스템 능력과 조건에 따라 1.0보다 커질 수 있다. 값이 바뀌면 `NSApplicationDidChangeScreenParametersNotification`이 온다. Potential은 설정이 맞으면 잘림 없이 그릴 수 있는 최대, Reference는 reference 렌더링 최대(지원 안 하면 0)다. | 공식 | NSScreen.h:87–97 [SDK]; WWDC21(29:00) [열람] | 27.2 SDK |
| B1-5 | `CAMetalLayer.pixelFormat` 허용 형식은 `bgra8Unorm`(기본값), `bgra8Unorm_srgb`, `rgba16Float`, `rgb10a2Unorm`, `bgr10a2Unorm`, `bgra10_xr`, `bgra10_xr_srgb`, `bgr10_xr`, `bgr10_xr_srgb`다. | 공식 | https://developer.apple.com/documentation/quartzcore/cametallayer/pixelformat.md [열람] | 문서 현재판, macOS 10.11+ |
| B1-6 | `CAMetalLayer.EDRMetadata`가 nil이면 톤 매핑 없이 그리고, 최대 EDR 값을 넘는 값은 잘릴 수 있다. nil이 아니면 톤 매핑될 수 있다. | 공식 | CAMetalLayer.h:131–138 [SDK] | 27.2 SDK |
| B1-7 | macOS 26에서 `CALayer.wantsExtendedDynamicRangeContent`는 deprecated되었고 `preferredDynamicRange`로 옮기라고 한다. `preferredDynamicRange`로 EDR을 켜려면 CGColor나 contents에 1.0보다 큰 headroom 태그가 있어야 한다. 헤더상 기본값은 `standard`다. | 공식 | CALayer.h:437–470 [SDK] | macOS 26.0+ |
| B1-8 | `contentsHeadroom`은 레이어 contents가 쓰는 EDR headroom이다. 적게 쓸 때 정하면 전력 영향을 줄일 수 있고, `CAMetalLayer`는 이 값으로 drawable이 필요한 headroom을 밝힐 수 있다. 기본 0은 "태그 없음"이고 0과 1 사이는 정의되지 않았다. 문서 페이지에는 선언만 있다. | 공식 | CALayer.h:472–481 [SDK]; https://developer.apple.com/documentation/quartzcore/calayer/contentsheadroom.md [열람] | macOS 26.0+ |
| B1-9 | DTS: 27.2 SDK에서 `CAMetalLayer`의 EDR 속성은 deprecated가 아니다. `CALayer.preferredDynamicRange` 대신 이것을 쓸 문서상 성능 이유는 찾지 못했다. 문서상 차이는 톤 매핑이다(WWDC23 인용: `CALayer` 쪽은 contents를 톤 매핑하고 `CAMetalLayer`는 하지 않는다). `toneMapMode`는 `CAMetalLayer` drawable에도 적용된다. | 공식(DTS) | Forums 856834, https://developer.apple.com/forums/thread/856834 [열람] | 2026-11 중순(페이지 상대 날짜), 27.2 SDK |
| B1-10 | Apple 문서는 렌더링 방식을 표준, constrained HDR(SDR과 섞인 다중 창), full HDR(전체 화면·편집) 셋으로 나눈다. 문서 샘플 주석은 `preferredDynamicRange` 기본값을 automatic이라고 적어 헤더(standard)와 다르다. | 공식 | "Enhancing high dynamic range image rendering", https://developer.apple.com/documentation/coregraphics/adopting-advancements-in-hdr-image-rendering.md [열람] | 문서에 날짜·버전 표시 없음 |
| B1-11 | `CGColor(headroom:…)`로 headroom 태그가 붙은 색을 만들 수 있다. 색 공간은 HDR이나 extended range RGB여야 한다. | 공식 | CGColor.h:54–63 [SDK] | macOS 26.0+ |
| B1-12 | EDR은 SDR처럼 display-referred다. 표준 범위 값은 전과 같게 보인다. 허용 범위는 디스플레이 능력과 현재 밝기에 따라 바뀐다. Pro Display XDR 같은 디스플레이는 확장 범위가 늘 SDR보다 크다. | 공식 | "Displaying HDR content in a Metal layer", https://developer.apple.com/tutorials/data/documentation/metal/displaying-hdr-content-in-a-metal-layer.md [열람] | 문서 현재판 |
| B1-13 | iOS의 `currentEDRHeadroom` 문서는 headroom이 화면 설정과 EDR 콘텐츠 표시 여부에 따라 바뀐다고 적는다. macOS 문서에서 같은 문장은 찾지 못했다. | 공식(iOS) | https://developer.apple.com/documentation/uikit/uiscreen/currentedrheadroom.md [열람] | iOS 16+ |
| B1-14 | HDR 콘텐츠가 보일 때만 밝기와 색 매핑이 바뀌고, 사라지면 돌아간다. Finder 미리보기 영상이 1–2초에 걸쳐 밝아지는 관찰이 있다. | 커뮤니티 | michelf.ca "Brighter than White — EDR on Macs", https://michelf.ca/blog/2020/brighter-than-white-edr-on-macs/ [열람] | 2020-12-05, iMac 5K(2014), macOS 11.0.1·10.15.7 |
| B1-15 | EDR 콘텐츠가 "보여야" headroom이 오르는지, 창 크기·투명도·가려짐이 영향을 주는지 다룬 공식 자료는 없다. WWDC22도 다루지 않는다. | 모름 | 5절 | — |
| B1-16 | 적용 headroom = min(요청, 가능 headroom)이다. 평소 요청은 1.0, 밝기 OSD 뒤 1.2, HDR 영상 재생 중 16이었다. 식은 brightness-chain §1 단계 5. B 오버레이가 태그 없이 그릴 때 무엇을 요청하는지, `contentsHeadroom` = k로 요청을 k로 낮출 수 있는지는 모른다. | 0-4 + 모름 | brightness-chain.md §1 단계 5 | macOS 27.2.1 |

### B2. 다른 앱의 창 위에서 곱하기

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B2-1 | `CALayer.compositingFilter`는 레이어와 그 뒤 콘텐츠를 합성하는 Core Image 필터다. nil이면 source-over다. composite operation 계열 필터를 권한다. macOS에서는 붙인 뒤 매개변수를 키 경로로 바꿔야 한다. iOS 레이어는 지원하지 않는다. 다른 프로세스 창에 대한 언급은 없다. | 공식 | https://developer.apple.com/documentation/quartzcore/calayer/compositingfilter.md [열람]; CALayer.h:649–660 [SDK] | 문서 현재판, macOS 10.5+ |
| B2-2 | `NSView.compositingFilter`는 뷰 레이어의 `compositingFilter`를 쓰며 뷰 내용과 배경을 합성한다. 레이어가 없으면 효과가 없다. | 공식 | https://developer.apple.com/documentation/appkit/nsview/compositingfilter.md [열람] | macOS 10.5+ |
| B2-3 | `backgroundFilters`는 레이어 배경에 적용되고 루트 레이어는 이 속성을 무시한다. 창 밖 콘텐츠에 적용되는지는 적혀 있지 않다. | 공식 | CALayer.h:667–670 [SDK] | 27.2 SDK |
| B2-4 | `NSVisualEffectView`의 `behindWindow`는 창 뒤의 데스크탑이나 다른 창과 섞고 흐리게 한다. 정해진 재질만 쓰며 임의 블렌딩은 아니다. | 공식 | https://developer.apple.com/documentation/appkit/nsvisualeffectview/blendingmode-swift.enum/behindwindow.md [열람]; NSVisualEffectView.h:72–78 [SDK] | macOS 10.10+ |
| B2-5 | macOS 12.5.1에서 사용자 정의 CIFilter를 `CALayer.compositingFilter`로 쓰면 `outputImage`가 호출되지 않는다는 질문이 있다. 답글은 없다. 기본 제공 필터만 쓸 수 있다는 뜻으로 보인다(추론). | 커뮤니티 + 추론 | Forums 713706, https://developer.apple.com/forums/thread/713706 [열람] | 2022-09-04, macOS 12.5.1 |
| B2-6 | xdr-boost README: 보이지 않는 Metal 오버레이를 곱하기 합성으로 띄우고 1.0 위 EDR 값으로 백라이트를 올린다. 흰 끼나 물 빠진 색이 없다고 설명한다. | 커뮤니티(README) | https://github.com/levelsio/xdr-boost [열람] | MIT, macOS 12+, M1 Pro/Max 이상, 날짜 표시 없음 |
| B2-7 | MaxBrightness README가 모든 콘텐츠 위 HDR 곱하기 오버레이와 클릭 통과를 설명한다는 검색 발췌가 있다. 원본을 열지 못했다. | 커뮤니티(README) | https://github.com/byterwanderer/MaxBrightness [막힘] | 날짜 미상 |
| B2-8 | BrightXDR README: MetalKit로 EDR 색 공간의 투명한 색 CIImage를 창들 위에 덮고 색 블렌딩 필터를 적용하는 개념 증명이다. 유지보수 중단. 참고 자료로 WWDC22 10114·10113과 Apple 샘플 "Funky Overlay Window"를 든다. | 커뮤니티(README) | https://github.com/starkdmi/brightxdr [열람] | GPL-3.0, 날짜 표시 없음 |
| B2-9 | BetterDisplay는 Metal XDR/HDR 업스케일 방식(Apple Silicon·Intel)을 제공한다. 이 방식이 오버레이 필터 기반이고 HDR 콘텐츠를 과하게 밝힐 수 있다는 설명은 위키 본문과 v2.2.1 릴리스 노트에 있으나 원본을 열지 못했다. | 커뮤니티(제품 문서) | 기능 목록 위키 https://github.com/waydabber/BetterDisplay/wiki/List-of-free-and-Pro-features [열람]; 위키 https://github.com/waydabber/BetterDisplay/wiki/XDR-and-HDR-brightness-upscaling [막힘]; 릴리스 https://github.com/waydabber/BetterDisplay/releases/tag/v2.2.1 [막힘] | 기능 목록 2026-09-09 수정 |
| B2-10 | 공식 문서는 다른 앱 창과의 임의 블렌딩을 허용한다고도 금지한다고도 적지 않는다. 공개 사례가 어떤 필터를 어떤 레이어에 거는지는 코드에만 있어 보지 않았다. | 추론 | B2-1~B2-9 | — |
| B2-11 | 곱하기 없이 source-over로 덧칠하면(색 c, 불투명도 a) 결과는 a·c + (1−a)·원래 값이다. 검정이 a·c만큼 뜨고 원래 콘텐츠는 (1−a)배로 줄어 대비·채도와 톤 곡선이 바뀐다. NFR-2(선형 균일 배율)와 맞지 않는다. | 추론(계산) | — | — |

0-5 시제품 결과(2026-11-24, macOS 27.2.1): 곱하기 합성은 다른 앱 창과 섞이지 않았다. `docs/research/b-engine-prototype.md` §2

### B3. 오버레이 창 설정

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B3-1 | 다른 앱의 전체 화면 Space 위에 창을 띄우려면 accessory 활성화 정책(또는 `LSUIElement`), nonactivating `NSPanel`, `.screenSaver` 레벨, collectionBehavior `canJoinAllSpaces`·`canJoinAllApplications`·`fullScreenAuxiliary`·`stationary`, floating panel 켜기, `hidesOnDeactivate` 끄기가 필요하다. `.floating`·`.statusBar`는 전체 화면 콘텐츠 아래다. Safari·QuickTime·YouTube 전체 화면에서 시험했다. | 공식(DTS) | Forums 826308, https://developer.apple.com/forums/thread/826308 [열람] | 2026-05, macOS 26 |
| B3-2 | `stationary`는 Mission Control의 영향을 받지 않고 데스크탑 창처럼 제자리에 있게 한다. `canJoinAllApplications`는 Stage Manager와 전체 화면에서 모든 앱에 합류한다. `primary`·`auxiliary`·`canJoinAllApplications`는 서로 배타적이라 창마다 하나만 쓴다. | 공식 | https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct.md [열람]; NSWindow.h:129–149 [SDK] | 13.0+ (canJoinAllApplications) |
| B3-3 | 레벨은 창 순서보다 우선한다. 한 레벨의 가장 아래 창도 그 아래 레벨의 맨 위 창을 가린다. | 공식 | https://developer.apple.com/documentation/appkit/nswindow/level-swift.struct.md [열람] | 문서 현재판 |
| B3-4 | `.screenSaver`(1000)는 Dock(20)·메뉴 막대(24)·팝업 메뉴(101)보다 위다. 그래서 메뉴 막대와 Dock은 덮일 것이다. 커서 레벨은 최댓값 − 1로 훨씬 위다. | 공식(헤더) + 추론 | CGWindowLevel.h:60–81 [SDK] | 27.2 SDK |
| B3-5 | 예전 Apple 개념 문서는 화면 보호기 레벨 위에 창을 두는 정해진 레벨은 없다고 적고, 그 레벨 + 1을 쓰는 방법만 든다. 사용자 정의 레벨은 권하지 않는다. | 공식(구 문서) | "Window Layers and Levels", https://developer.apple.com/library/mac/documentation/Cocoa/Conceptual/WinPanel/Concepts/WindowLevel.html [열람] | 2009-11-27 |
| B3-6 | 클릭 통과는 `NSWindow.ignoresMouseEvents`로 한다. 공개 사례(MaxBrightness)가 쓴다는 검색 발췌가 있으나 원본을 열지 못했다. | 공식(헤더) + 커뮤니티 | NSWindow.h:795 [SDK]; B2-7 [막힘] | — |
| B3-7 | BrightXDR README 한계: Spaces를 오가는 동안 HDR 밝기가 꺼지고, 데스크탑이나 Spaces 썸네일에 흰 화면이 보일 수 있다. | 커뮤니티(README) | https://github.com/starkdmi/brightxdr [열람] | 날짜 표시 없음 |
| B3-8 | 커서가 오버레이에 곱해지는지(하드웨어 커서 평면 여부), 잠금 화면·로그인 창 위에 오버레이가 보이는지 다룬 공개 자료는 없다. | 모름 | 5절 | — |

### B4. 스크린샷·화면 녹화에서 빼기 (M6)

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B4-1 | `NSWindowSharingNone`은 다른 프로세스가 창 내용을 읽을 수 없게 한다. 기본값은 `.readOnly`다. `.none`이면 여러 시스템 서비스에 참여하지 못한다는 경고가 있다. deprecated 표시는 없다. | 공식 | NSWindow.h:80–89, 520–522 [SDK] | 27.2 SDK |
| B4-2 | `CGWindowListCreateImage`는 sharing type이 none인 창을 넣지 않는다고 적혀 있지만, 이 함수가 macOS 15에서 obsolete다. | 공식 | CGWindow.h:265–274 [SDK] | macOS 15+ |
| B4-3 | DTS: sharing state는 CGWindow 수준에서만 작동한다. 화면 녹화·원격 제어 앱은 최종 합성 화면을 잡으므로 영향을 받지 않고, 이는 의도된 설계다. 앱이 캡처를 막는 좋은 방법은 모른다. | 공식(DTS) | Forums 760234, https://developer.apple.com/forums/thread/760234 [열람] | 2024-07-23 |
| B4-4 | DTS: "At this time there are no public APIs for preventing screen capture." (macOS 15.4+ SCK 질문에 대한 답) | 공식(DTS) | Forums 792152, https://developer.apple.com/forums/thread/792152 [열람] | 2025-07-08, macOS 15.4+ |
| B4-5 | Apple SCK 샘플에서 다른 앱의 `.none` 창이 캡처 시작 때는 빠졌다가 필터를 다시 만들면 나타났다. QuickTime 녹화는 바로 잡았다. DTS는 조사가 필요하다고 답했고 FB21115847이 제출됐다. | 커뮤니티 + DTS | Forums 808016, https://developer.apple.com/forums/thread/808016 [열람 2026-11-18, 11-19 재확인 때 사이트 오류] | 2025-11, 버전 미기재 |
| B4-6 | macOS 26.6.2에서 `.none` 창은 SCK(제외 창 없는 필터), `screencapture`, `CGWindowListCreateImage` 세 경로 모두에서 픽셀 0개였다. 일반 창은 모두 잡혔다. 시스템 스크린샷 단축키, QuickTime, 화상회의 앱은 시험하지 않았다. SCK 목록에는 창 제목과 위치가 남는다. | 커뮤니티(시험 글) | dev.to, https://dev.to/gianlucabave/how-i-made-a-window-invisible-to-screen-sharing-on-macos-and-checked-that-it-really-is-png [열람] | 2026-11-03, macOS 26.6.2 |
| B4-7 | macOS 15부터 SCK가 `.none`을 무시한다는 정리 글: 레거시 CG 경로, Chrome `getDisplayMedia`, Firefox는 존중하고 QuickTime, 시스템 스크린샷(Cmd+Shift+3/4/5), Zoom, Teams, Safari, 새 OBS는 무시한다. macOS 26·27은 다루지 않는다. B4-6과 어긋난다. | 커뮤니티(글) | Product Hunt(JobPath), https://www.producthunt.com/p/jobpath/how-apps-hide-windows-from-screen-capture-and-what-broke-in-macos-15 [열람]; Tauri #14200, https://github.com/tauri-apps/tauri/issues/14200 [열람] | 2026-04경("7mo ago" 표시), macOS 15 / Tauri 날짜 표시 없음 |
| B4-8 | Apple의 `NSWindow.SharingType.none` 문서가 이 값을 레거시 상수로 설명하고 캡처 숨기기에 쓰지 말라고 한다는 2차 보고가 있다. 원문은 열지 못했다. 27.2 SDK 헤더(B4-1)에는 그런 문구가 없다. | 커뮤니티(2차) | Kopya, https://kopya.ai/en/guides/how-screen-capture-exclusion-works [열람]; Apple 문서 https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none [막힘] | 2026-09-22 |
| B4-9 | macOS 26 이후 지원 모델의 스크린샷 앱에는 캡처 형식 SDR(PNG)과 HDR(HEIF)이 있다. HDR 캡처는 SDR 디스플레이에서는 SDR로 보인다. | 공식 | Apple 지원 "Take a screenshot on Mac", https://support.apple.com/en-is/102646 [열람]; Mac 사용 설명서, https://support.apple.com/en-is/guide/mac-help/mh26782 [열람] | 2026-09-14 게시 / macOS 27 설명서 |
| B4-10 | SCK HDR 스트림·스크린샷이 1.0으로 톤 매핑된 값만 준다는 질문이 있었다. 작성자는 색 공간을 지정하지 않으면 1.0 위 값이 나온다고 스스로 해결했다. Apple 답글은 없다. | 커뮤니티 | Forums 815971, https://developer.apple.com/forums/thread/815971 [열람] | 2026-02, Tahoe 언급 |
| B4-11 | EDR이 켜지는 동안 앱의 스크린샷이 과노출처럼 찍히고(EDR 이미지를 SDR로 자름), 켜지거나 꺼질 때 검은 프레임이 나오기도 한다. | 커뮤니티 | michelf.ca, https://michelf.ca/blog/2020/brighter-than-white-edr-on-macs/ [열람] | 2020-12-05, macOS 11.0.1 |
| B4-12 | DTS는 macOS가 스크린샷을 찍었다는 알림을 보내지 않는 것으로 안다고 답했다(단정은 아님). 캡처 순간에만 오버레이를 끄는 방식은 공개 API로 어렵다. | 공식(DTS) | Forums 760234 [열람] | 2024-07 |
| B4-13 | 27.2.1에서 `.none`이 경로별로 지켜지는지는 공개 자료로 결론 낼 수 없다. 오버레이가 빠져도 그 아래 SDR 픽셀 값이 부스트 전과 같은지(M6)는 따로 봐야 한다. | 추론 | B4-1~B4-12 | — |

### B5. 색과 톤 (P4, M4)

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B5-1 | 중립 회색 (k,k,k)로 곱하면 채널마다 같은 배율이라 RGB 비율이 유지된다. 감마 인코딩 공간에서 합성해도 순수 거듭제곱 곡선이면 배율이 k^γ로 바뀔 뿐 균일하다. sRGB처럼 어두운 부분에 직선 구간이 있으면 아주 어두운 톤에서 배율이 조금 달라진다. | 추론(계산) | — | — |
| B5-2 | WindowServer가 EDR 모드에서 어떤 색 공간(선형/감마)으로 창을 합성하는지 밝힌 공개 자료는 없다. | 모름 | 5절 | — |
| B5-3 | headroom을 넘는 EDR 값은 잘린다. k × 화소 값이 headroom을 넘으면 채널별로 잘려 채도가 높은 색의 색조가 바뀐다(추론). | 공식 + 추론 | WWDC21, WWDC22 [열람] | — |
| B5-4 | 오버레이는 HDR 픽셀에도 곱해진다. BrightIntosh README는 동작 중 HDR 영상이 잘린다고 적는다(방식은 README에 자세히 없음). BetterDisplay 위키의 "Metal 방식이 HDR을 과하게 밝힐 수 있다"는 원본을 열지 못했다. | 커뮤니티 | https://github.com/niklasr22/BrightIntosh [열람]; BetterDisplay 위키 [막힘] | BrightIntosh 날짜 표시 없음 |
| B5-5 | Vivid의 App Store 버전 기록에 색 관련 수정이 있다: 창 관리 도구 사용 시 과포화된 밝기(2.6), 일부 사용자에게 색이 포화되던 문제(2.9). 기사도 일부 앱에서 색이 부정확할 수 있다고 적었다. | 커뮤니티(제품 문서·기사) | App Store "Vivid", https://apps.apple.com/us/app/id6443470555 [열람]; Digital Trends, https://digitaltrends.com/computing/vivid-app-doubles-brightness-of-macbook-pro [열람] | 2.6 2023-06-13, 2.9 2024-03-11 / 기사 2022-07-15 |
| B5-6 | EDRmax는 밝기와 True Tone에 따라 시간이 지나며 바뀔 수 있다. EDR은 사용자 시각 적응에 맞춰 흰점·검정점·기준 흰색 밝기·dynamic range를 조정한다. Night Shift는 다루지 않는다. | 공식 | WWDC21 [열람] | 2021 |
| B5-7 | True Tone 보정 `HarmonyComp`(켬 1.3, 끔 1.0)는 EDR 예산(가능 headroom)과 상한 계산에만 들어가고 백라이트 지시에는 들어가지 않는다. 그래서 True Tone은 B가 쓸 수 있는 가능 headroom을 줄이는 쪽으로만 작용한다. 실제 휘도 확인은 0-3 카메라 시험에서 한다. True Tone 색 행렬이 합성 뒤 선형 행렬로 적용된다면 스칼라 곱하기와 바꿔 놓아도 같아 색 관계는 유지된다(추론). | 0-4 + 추론 | brightness-chain.md §1 단계 3·4·5·9, §2 ③ | macOS 27.2.1 |
| B5-8 | 내장 XDR + 자동 밝기 켬 + EDR 활성일 때 `CGSetDisplayTransferByTable` 표가 SDR만이 아니라 EDR 전체(SDR+HDR)에 곱해진다는 보고가 있다. 자동 밝기를 끄면 이전 동작으로 돌아간다. DTS는 별도 버그로 올리라고 답했다. B는 감마를 쓰지 않지만, f.lux 같은 감마 앱과 함께 시험할 때 변수다. | 커뮤니티 + DTS | Forums 819331(스레드 작성자 Steve4442의 글), https://developer.apple.com/forums/thread/819331 [열람] | 2026-03, macOS 26.3.1·26.4 RC |
| B5-9 | 백라이트를 높게 두고 LCD로 빛을 막으면, 검정 누설은 줄지 않아 흰색 대비 검정이 밝아지고 전력이 든다는 설명이 있다. 0-4에서 백라이트 지시 = SDR nit × 적용 headroom임을 확인했다. 그래서 적용 headroom h가 k보다 크면 검정 누설이 h/k배 늘 수 있다. h = k면 D 엔진과 같은 조건이다(추론). 미니 LED 로컬 디밍이 얼마나 줄이는지는 측정해야 한다. | 커뮤니티 + 0-4 + 추론 | Forums 682834(작성자 미상 답글), https://developer.apple.com/forums/thread/682834 [열람]; brightness-chain.md §1 단계 7·8 | 날짜 표시 없음, 2017 13" MBP·macOS 11.3 |
| B5-10 | SDR 픽셀을 1/h로 줄였다가 백라이트로 되돌리는 과정의 계조(밴딩) 손실을 다룬 자료는 없다. | 모름 | 5절 | — |

### B6. 시스템 이벤트(M10)와 안정성

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B6-1 | 최대 EDR 값이 바뀌면 `NSApplicationDidChangeScreenParametersNotification`이 온다. WWDC21 샘플도 이 알림을 등록한다(29:00). 발표 음성은 `NSWindowDidChangeScreen`을 말해 코드와 다르다. | 공식 | NSScreen.h:87 [SDK]; WWDC21 [열람] | — |
| B6-2 | macOS 26(26.2 포함)에서 외장 HDR 디스플레이가 잠자기·깨우기 뒤 화면에 EDR 콘텐츠가 있어도 최대 EDR 값이 1.0에 멈췄다. Sequoia에서는 정상이었다고 한다. DTS는 엔지니어링 조사가 필요하다고 답했다. | 커뮤니티 + DTS | Forums 810008, https://www.developer.apple.com/forums/thread/810008 [열람] | 2025-12, macOS 26.2, 외장 |
| B6-3 | xdr-boost README: 뚜껑, 잠금, 잠자기, 외장 디스플레이 연결 뒤 몇 초 안에 밝기를 되살리는 감시 루프가 있다. 재부팅하면 꺼진 상태로 시작하고, 긴급 종료 명령이 있다. | 커뮤니티(README) | https://github.com/levelsio/xdr-boost [열람] | 날짜 표시 없음 |
| B6-4 | BrightXDR README: Spaces 전환 중 HDR 밝기가 꺼지고, Spaces 썸네일에 흰 화면이 보인다. | 커뮤니티(README) | https://github.com/starkdmi/brightxdr [열람] | 날짜 표시 없음 |
| B6-5 | Vivid의 App Store 버전 기록: Mac이 잠긴 상태에서 켤 수 없던 문제 수정(2.6), 화면 잠금·해제 뒤 밝기가 줄던 문제 수정과 Tahoe 지원(2.12). 경쟁 제품 비교 페이지는 잠자기·뚜껑 닫기 뒤 밝기 초기화를 단점으로 든다(리뷰 한 건 근거, 신뢰도 낮음). | 커뮤니티 | App Store "Vivid", https://apps.apple.com/us/app/id6443470555 [열람]; DisplayBuddy, https://displaybuddy.app/displaybuddy-vs-vivid [열람] | 2.6 2023-06-13, 2.12 2025-08-08 / 2026-04-05 |
| B6-6 | BetterDisplay 위키가 소프트웨어 업스케일 방식은 EDR 알림으로 인한 CPU 급증 때문에 주변광 센서 연동을 끈다고 설명한다는 것을 2026-11-18에 미러로 봤다. 원본을 열지 못했다. | 커뮤니티(제품 문서) | https://github.com/waydabber/BetterDisplay/wiki/XDR-and-HDR-brightness-upscaling [막힘] | — |
| B6-7 | 프로세스가 죽으면 WindowServer가 그 창을 치우므로 크래시 때 오버레이는 사라질 것이다(P5에 유리). 공식 문장은 찾지 못했다. | 추론 | S19 | — |

### B7. 전력·열

| # | 주장 | 근거 유형 | 출처 | 날짜·버전 |
|---|---|---|---|---|
| B7-1 | `CALayer`의 EDR 속성을 켜면 전력 소비에 큰 영향이 있을 수 있으니 EDR 콘텐츠를 보일 때만 켜라고 헤더에 적혀 있다. | 공식 | CALayer.h:444–445 [SDK] | 27.2 SDK |
| B7-2 | 밝은 픽셀은 전력을 더 쓰고, 부동소수 버퍼는 대역폭을 더 쓴다. CAEDRMetadata 톤 매핑은 처리 단계를 하나 더한다. WWDC21은 "only enable EDR when the user will see the difference"라고 정리한다. | 공식 | WWDC21(31:35 코드 뒤 설명) [열람] | 2021 |
| B7-3 | `contentsHeadroom`을 정하면 dynamic range를 조금만 쓸 때 전력 영향을 줄일 수 있다. | 공식 | CALayer.h:472–481 [SDK]; Forums 856834 [열람] | macOS 26.0+ |
| B7-4 | 방이 덥고 아주 밝은 콘텐츠를 오래 띄우면 "limited brightness"가 된다. 대처: 자원을 많이 쓰는 앱 종료, reference 모드, 실내 온도 낮추기, HDR 창 닫거나 숨기기, 5–10분 잠자기. 25°C 미만에서 계속되면 수리 문의. | 공식 | Apple 지원 "If the brightness is limited on your MacBook Pro with Liquid Retina XDR display or Apple Pro Display XDR", https://support.apple.com/en-us/101865 [열람] | 2025-12-19 게시 |
| B7-5 | B 오버레이는 시스템이 보기에 화면 전체 EDR 창이라 B7-4의 조건에 해당한다. 제한이 걸리면 가능 headroom이 낮아질 것이고, P1·P2상 앱은 우회하지 않고 따라가야 한다(추론). 고온 제한은 0-4에서 관찰하지 않았다(brightness-chain §2 ④). | 추론 | B7-4, 요구사항 P1·P2 | — |
| B7-6 | 기사: Vivid로 밝기를 넓히면 HDR 영상을 종일 보는 것과 같아 배터리가 빨리 준다. 개발자는 디스플레이 온도가 5–10% 오를 수 있고 더우면 macOS가 밝기를 제한한다고 했다. BetterDisplay 위키의 전력 설명은 원본을 열지 못했다. | 커뮤니티 | Digital Trends, https://digitaltrends.com/computing/vivid-app-doubles-brightness-of-macbook-pro [열람]; BetterDisplay 위키 [막힘] | 2022-07-15 |
| B7-7 | 적용 headroom h가 k보다 크면 백라이트(SDR nit × h)가 필요 이상 높아져 전력·발열이 늘고 "limited brightness"에 더 빨리 닿을 수 있다(추론). | 0-4 + 추론 | brightness-chain.md §1 단계 7; B5-9 | — |

## 3. 0-5 시제품에 주는 뜻

### 3.1 될 것 (공개 근거가 있음)
- EDR 요청: `CAMetalLayer` EDR 설정(B1-2) 또는 macOS 26+의 `CALayer.preferredDynamicRange` + headroom 태그 색(B1-7, B1-11). 배포 타깃이 27.0이라 macOS 26 API를 조건 없이 쓸 수 있다.
- headroom 읽기와 변화 감지: NSScreen 값 세 개와 화면 매개변수 알림(B1-4, B6-1). 단 0-4 probe에서 이 값이 늘 1.2로 읽혔다(3.2).
- 창 구성: 클릭 통과, 모든 Spaces, 전체 화면 앱 위(DTS 확인 조합, B3-1).
- 반반 비교(M7): 오버레이 창을 화면 절반 크기로 하면 된다. Vivid가 분할 화면 모드를 제공한다고 기사가 적었다(iMore, https://www.imore.com/vivid-new-app-doubles-your-macs-display-brightness-system-wide [열람], 2022-04-05).

### 3.2 안 될 수 있는 것 (근거가 없거나 엇갈림)
- 다른 앱 창과의 곱하기: 공식 근거가 없다(B2-10). OS 업데이트로 바뀔 수 있다.
- 캡처 제외(M6): DTS와 최신 시험 글이 엇갈린다(B4-3~B4-8). HDR 캡처에서는 결과가 또 다를 수 있다(B4-9, B4-10).
- HDR 콘텐츠와 겹침(M9): 곱하기가 HDR 픽셀도 키운다(B5-4). 요구사항 FR-6의 "B 사용 중 HDR 감지 불가"와 같은 방향이다.
- 요청 headroom 제어: 태그 없는 오버레이가 16을 요청하면 백라이트가 필요 이상 오른다(B1-16, B5-9, B7-7).
- NSScreen 값 신뢰성: 0-4 probe에서 NSScreen EDR 값이 HDR 재생 중에도 1.2로 읽혔다. 원인은 모른다(brightness-chain §4·§5). B가 이 값으로 k를 제한한다면 먼저 원인을 봐야 한다.
- 커서, 잠금 화면, 노치 영역, Mission Control 썸네일에서의 모습(B3-8, B6-4).
- 이벤트 뒤 재적용: 공개 사례가 모두 잠자기·잠금·Spaces 뒤 부스트가 풀리는 문제를 다뤘다(B6-3~B6-5).

### 3.3 먼저 시험할 것 (후보)
- 아래 T1–T9는 사용자가 화면을 보며 직접 실행할 시험의 후보다. 무엇을 0-5 완료 조건으로 삼을지는 사용자가 정한다.
- 공통 준비
  - 기록: NSScreen 최대 EDR 값, corebrightnessd 로그의 `EDR.applied`, WindowServer 로그 "setting display edr to", 카메라 RAW(요구사항 5절).
  - 안전: 긴급 종료 키를 두고, 터미널에서 프로세스를 끌 수 있게 한다. 밝은 흰 화면을 오래 띄우는 시험은 기록만 한다(P1·P2).
  - 시험 화면: 회색 단계(0, 5, 10, 20, 50, 80, 100%)와 원색(R, G, B, P3 포화색) 패치 이미지를 다른 앱으로 띄운다.

| ID | 목적 | 절차 초안 | 볼 것 |
|---|---|---|---|
| T1 | headroom이 오르는 조건(B1) | ① 1×1pt 창, ② 화면 1/4 창, ③ 전체 화면 창에 EDR 레이어를 띄운다. 화소 값 1.0만 / k(1.25, 1.5, 2.0)로 각각 그린다. `contentsHeadroom` 미설정과 = k를 비교한다. 불투명도 0, 다른 창에 가려진 경우도 본다. | 적용 headroom, NSScreen 값, 백라이트(측광)가 언제 오르는지. 요청이 k로 줄어드는지 |
| T2 | 다른 앱 위 곱하기(B2) | 화면 왼쪽 절반에만 오버레이를 띄우고 곱하기 계열 `compositingFilter`를 건다. source-over 반투명 덧칠과 비교한다. (가) Metal 레이어, (나) headroom 태그 `CGColor` 배경의 일반 `CALayer`를 각각 본다. | 왼쪽만 밝아지는지, 오른쪽은 그대로인지, 검정이 뜨는지 |
| T3 | 곱하기가 일어나는 색 공간(B5-1, B5-2) | T2 상태에서 k를 1.25/1.5/2.0으로 바꾸며 회색 단계를 RAW로 찍는다. 같은 셔터로 부스트를 끈 사진과 비교한다. | 패치마다 선형 배율이 같은지, k^2.2 근처인지, 어두운 패치만 어긋나는지 |
| T4 | 캡처 제외(M6, B4) | `sharingType` `.none`과 `.readOnly`에서 Cmd+Shift+3, Cmd+Shift+4(창), Cmd+Shift+5(SDR·HDR 형식 각각), `screencapture` 명령, QuickTime 녹화로 찍는다. 부스트를 끈 상태 캡처와 비교한다. | 오버레이가 들어가는지, 빠질 때 픽셀 값이 부스트 전과 같은지, HDR 캡처의 최댓값 |
| T5 | 창이 덮는 범위(B3, M10 일부) | B3-1 조합으로 전체 화면 오버레이를 띄우고 메뉴 막대, 노치 주변, Dock, 커서, 알림, 전체 화면 앱, Mission Control, Spaces 전환, Stage Manager, 화면 보호기, 잠금 화면, 로그인 창을 본다. | 각 요소가 곱해지는지, 깜박임, 흰 화면 |
| T6 | HDR과 함께(M9, B5-4) | k = 1.5, 2.0에서 HDR 영상과 HDR 사진을 띄운다. | 적용 headroom 변화, 하이라이트 잘림, HDR 창 밖 SDR 밝기 변화 |
| T7 | 시스템 이벤트(M10, B6) | 잠자기·깨우기, 뚜껑, 잠금·해제, 해상도 변경, 자동 밝기·True Tone·Night Shift 켜고 끄기, 앱 강제 종료. | 부스트 유지·해제·이상 상태, 알림 순서, 강제 종료 뒤 원래 밝기 복귀(P5) |
| T8 | True Tone·Night Shift와 색(B5-6~B5-8) | T3을 True Tone·Night Shift 켬/끔 네 조합으로 반복한다. 감마 앱(f.lux 등)은 끈다. | 조합별 RGB 비율이 부스트 전후 같은지, 가능 headroom 변화 |
| T9 | 장시간·열(B7) | k = 2.0 전체 화면 흰색을 정한 시간 동안 유지하며 "limited brightness" 아이콘 시점과 headroom 변화를 기록한다. 배터리·전원 각각. 앱은 개입하지 않는다. | 제한이 걸리는 시간, headroom이 내려가는 모양 |

## 4. 사용자가 정할 설계 선택지 (장단점만)

### 4.1 EDR을 요청하는 방법
| 선택지 | 장점 | 단점 |
|---|---|---|
| (가) `CAMetalLayer` EDR + `rgba16Float` | WWDC21·22와 공개 사례가 쓰는 경로. 자료가 많다. | Metal 장치·drawable 관리가 필요하다. 부동소수 버퍼 대역폭(B7-2). 같은 이름의 `CALayer` 속성은 deprecated라 앞으로의 방향이 불분명하다(B1-9). |
| (나) 일반 `CALayer` + `preferredDynamicRange` + headroom 태그 `CGColor` 배경 | Metal 없이 Core Animation만으로 된다. 헤더가 권하는 새 경로다. `contentsHeadroom`과 짝이 맞는다. | 자료가 적다. 단색 레이어가 곱하기로 다른 창과 섞이는지 모른다(T2). |
| (다) 둘 다 두고 `probe()`에서 고르기 | 한쪽이 막혀도 대체가 있다. | 코드·테스트가 늘어난다. |

### 4.2 합성 방식
| 선택지 | 장점 | 단점 |
|---|---|---|
| 곱하기(`compositingFilter`) | 계산상 RGB 비율 유지(B5-1). 공개 사례가 쓰는 방식. | 공식 근거 없음(B2-10). 합성 색 공간을 모른다(T3). |
| 반투명 덧칠(source-over) | 공식 동작이다. | 검정이 뜨고 대비·채도가 바뀐다(B2-11). P4·NFR-2와 맞지 않는다. |

### 4.3 요청 headroom과 k의 관계
| 선택지 | 장점 | 단점 |
|---|---|---|
| `contentsHeadroom` = k로 요청을 맞춤 | 백라이트가 필요한 만큼만 오른다. 검정·전력·열에 유리(B5-9, B7-7). | 동작을 모른다(T1). |
| 요청을 정하지 않음 | 단순하다. | 16이 요청될 수 있어 백라이트가 과하게 오를 수 있다(B1-16, 추론). |

### 4.4 k가 가능 headroom보다 클 때 (범위 밖 처리)
| 선택지 | 장점 | 단점 |
|---|---|---|
| k를 현재 가능 headroom으로 낮춤 | 채널 잘림이 없다(NFR-2). OS 제한을 따라간다(P2). | 사용자가 정한 밝기보다 어두워진다. 값을 어디서 읽을지가 남는다: NSScreen은 0-4에서 1.2로만 읽혔고, 다른 후보(SkyLight headroom 함수 등)는 비공개다(brightness-chain §4). 값이 멈추면(B6-2) 따라가지 못한다. |
| k를 유지 | 사용자가 정한 값 그대로. | 잘림으로 색조가 바뀐다(B5-3). |
| 부스트를 끄고 상태 표시 | 가장 안전하다. | 사용자 경험이 끊긴다. |

### 4.5 P6 확인에 쓸 SDR nit를 어디서 얻을지
- 상한 식은 정해졌다: 슬라이더 nit × k ≤ 1000(brightness-chain §3). 남은 것은 슬라이더 nit의 출처다.

| 선택지 | 장점 | 단점 |
|---|---|---|
| `DisplayNitsKey` 읽기 | macOS가 SDR 흰색에 쓰는 값 그대로다(brightness-chain §1 단계 2). 슬라이더 위치가 바뀌어도 맞다. | CoreBrightness 비공개 경로라 SystemBridge에 격리해야 한다. 앱에서 아직 시험하지 않았다(brightness-chain §4). OS 업데이트에 약하다. |
| 상수 500(N100) | 단순하다. 비공개 의존이 없다. 슬라이더가 1.0보다 낮으면 실제보다 큰 nit를 가정하므로 상한 쪽으로는 안전하다. | `MaxNits`가 500이 아닌 기기나 OS 변경을 반영하지 못한다(NFR-4 범위 밖 기기). 슬라이더가 낮을 때 부스트 여유를 덜 쓴다. |
| 측정(0-3 카메라) | 실제 휘도다. | 실시간 값이 아니다. 측정값은 DCP 배율만큼(최대 약 2.2%) 논리 nit보다 높게 나올 수 있고, 이 차이를 어떻게 셀지는 아직 정하지 않았다(brightness-chain §3). |

### 4.6 창 구성
| 선택지 | 장점 | 단점 |
|---|---|---|
| DTS 조합(B3-1) | macOS 26에서 DTS가 확인했다. 전체 화면 앱 위까지 덮는다. | 레벨이 높아 시스템 UI 대부분을 덮는다. accessory 정책이어야 한다(FR-5와 맞음). |
| 낮은 레벨(`.statusBar` 등) | 덜 침습적이다. | 전체 화면 앱에서 빠진다(B3-1). |

### 4.7 캡처 대응(M6)
| 선택지 | 장점 | 단점 |
|---|---|---|
| `sharingType = .none` | 일부 경로에서 빠진다는 보고가 있다(B4-6). | 경로·버전마다 다르다(B4-3~B4-8). 시스템 서비스 참여 제한 경고가 있다(B4-1). |
| 설정하지 않고 한계로 적기 | 단순하다. | M6을 통과하지 못한다. |
| 캡처할 때만 해제 | 이론상 깔끔하다. | 스크린샷 알림이 없다(B4-12). |

### 4.8 시스템 이벤트 대응
| 선택지 | 장점 | 단점 |
|---|---|---|
| 이벤트마다 창·레이어를 새로 만듦 | 상태가 꼬일 여지가 적다. | 깜박임, 지연. |
| 유지하고 값만 다시 확인 | 부드럽다. | 값이 멈추는 경우(B6-2) 대응이 어렵다. |
| 주기적 감시(xdr-boost식) | 놓친 이벤트를 메운다. | 대기 중 CPU를 쓴다(NFR-6 "이벤트 기반"과 충돌할 수 있음). |

### 4.9 테스트로 확인할 항목 후보
- 자동 테스트 후보: k와 상한 계산(4.4, 4.5), headroom 변화 알림 처리 순서, `reset()`이 어떤 상태에서도 안전한지(P5).
- 수동 시험 후보: 3.3의 T1–T9.

## 5. 찾지 못한 것

| 항목 | 쓴 검색어 | 비고 |
|---|---|---|
| headroom이 오르는 조건(창 크기·투명도·가려짐) 공식 설명 | "EDR overlay window headroom brightness transparent full screen", "wantsExtendedDynamicRangeContent" | iOS 문서만 "EDR 콘텐츠 표시 여부"를 언급(B1-13) |
| `compositingFilter`가 다른 프로세스 창에 적용되는지 공식 설명 | "compositingFilter multiplyBlendMode blend with windows behind transparent NSWindow macOS" 외 | 공개 사례 README만 있음 |
| WindowServer의 EDR 합성 색 공간 | 위 검색, "EDR mode banding SDR content macOS XDR backlight" | 없음 |
| 커서가 오버레이에 곱해지는지 | "macOS window level above mouse cursor hardware cursor overlay", "XDR brightness boost app mouse cursor not brighter" | 없음 |
| 잠금 화면·로그인 창 위 오버레이 | 커서 검색과 함께 | 구 문서의 레벨 설명만 있음(B3-5) |
| `NSWindow.SharingType.none` Apple 문서 원문 | "NSWindow.SharingType.none developer.apple.com" 외 | [막힘], 2차 보고만(B4-8) |
| macOS 27에서 `sharingType`·SCK 동작 | "macOS 26 Tahoe sharingType none screenshot window excluded ScreenCaptureKit" | 26.6.2 보고까지만(B4-6) |
| SDR 1/h 축소에 따른 계조 손실 | "EDR mode banding …" | 없음 |
| Night Shift와 EDR의 관계 | WWDC21 확인 | 언급 없음. 0-4는 `BLRComp`를 Night Shift 보정으로 봤다(brightness-chain §1 단계 3) |
| BetterDisplay 위키·릴리스 노트 원본, MaxBrightness README 원본, Apple 샘플 "Funky Overlay Window" | 원본 주소 | [막힘] |
| WWDC24 10177 "Use HDR for dynamic image experiences in your app" | B1-10 문서의 링크 | 열지 않았다. `preferredDynamicRange` 배경 설명이 있을 수 있다 |
| NSScreen EDR 값이 1.2로 읽힌 이유 | — | 0-4 남은 질문(brightness-chain §5). 공개 자료는 찾지 않았다 |

## 6. 출처

Apple 공식
- macOS 27.2 SDK 헤더: QuartzCore(CAMetalLayer.h, CALayer.h, CAEDRMetadata.h), AppKit(NSScreen.h, NSWindow.h, NSView.h, NSPanel.h, NSVisualEffectView.h, NSWorkspace.h, NSApplication.h), CoreGraphics(CGColor.h, CGColorSpace.h, CGWindowLevel.h, CGWindow.h, CGDisplayConfiguration.h, CoreGraphics.apinotes), CoreImage(CIFilterBuiltins.h), ScreenCaptureKit(SCStream.h, SCScreenshotManager.h) [SDK, 2026-11-19]
- WWDC21 "Explore HDR rendering with EDR": https://developer.apple.com/videos/play/wwdc2021/10161/ [열람]
- WWDC22 "Display EDR content with Core Image, Metal, and SwiftUI": https://developer.apple.com/videos/play/wwdc2022-10114 [열람]
- "Displaying HDR content in a Metal layer": https://developer.apple.com/tutorials/data/documentation/metal/displaying-hdr-content-in-a-metal-layer.md [열람]
- "Enhancing high dynamic range image rendering": https://developer.apple.com/documentation/coregraphics/adopting-advancements-in-hdr-image-rendering.md [열람]
- `CAMetalLayer.pixelFormat`: https://developer.apple.com/documentation/quartzcore/cametallayer/pixelformat.md [열람]
- `CALayer.contentsHeadroom`: https://developer.apple.com/documentation/quartzcore/calayer/contentsheadroom.md [열람]
- `CALayer.compositingFilter`: https://developer.apple.com/documentation/quartzcore/calayer/compositingfilter.md [열람]
- `NSView.compositingFilter`: https://developer.apple.com/documentation/appkit/nsview/compositingfilter.md [열람]
- `NSVisualEffectView.BlendingMode.behindWindow`: https://developer.apple.com/documentation/appkit/nsvisualeffectview/blendingmode-swift.enum/behindwindow.md [열람]
- `NSWindow.CollectionBehavior`: https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct.md [열람]
- `NSWindow.Level`: https://developer.apple.com/documentation/appkit/nswindow/level-swift.struct.md [열람]
- "Window Layers and Levels"(구 문서, 2009-11-27): https://developer.apple.com/library/mac/documentation/Cocoa/Conceptual/WinPanel/Concepts/WindowLevel.html [열람]
- `NSWindow.SharingType.none`: https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none [막힘]
- `UIScreen.currentEDRHeadroom`: https://developer.apple.com/documentation/uikit/uiscreen/currentedrheadroom.md [열람]
- Apple 지원 "If the brightness is limited on your MacBook Pro with Liquid Retina XDR display or Apple Pro Display XDR"(2025-12-19): https://support.apple.com/en-us/101865 [열람]
- Apple 지원 "Take a screenshot on Mac"(2026-09-14): https://support.apple.com/en-is/102646 [열람]
- Mac 사용 설명서 "Take screenshots or screen recordings on Mac"(macOS 27): https://support.apple.com/en-is/guide/mac-help/mh26782 [열람]
- Apple 샘플 "Funky Overlay Window"(BrightXDR README가 언급): https://developer.apple.com/library/archive/samplecode/FunkyOverlayWindow/Introduction/Intro.html [막힘]

Apple Developer Forums
- 856834 CAMetalLayer EDR와 preferredDynamicRange(DTS, 2026-11): https://developer.apple.com/forums/thread/856834 [열람]
- 826308 전체 화면 위 오버레이(DTS, 2026-05, macOS 26): https://developer.apple.com/forums/thread/826308 [열람]
- 760234 sharing state와 화면 녹화(DTS, 2024-07): https://developer.apple.com/forums/thread/760234 [열람]
- 792152 macOS 15.4+ SCK와 sharingNone(DTS, 2025-07): https://developer.apple.com/forums/thread/792152 [열람]
- 808016 SCK 샘플과 sharingNone(DTS, 2025-11): https://developer.apple.com/forums/thread/808016 [열람 2026-11-18, 11-19 사이트 오류]
- 815971 SCK HDR 캡처(2026-02): https://developer.apple.com/forums/thread/815971 [열람]
- 810008 잠자기 뒤 EDR 값(DTS, 2025-12, macOS 26.2): https://www.developer.apple.com/forums/thread/810008 [열람]
- 819331 CGSetDisplayTransferByTable과 EDR 모드(2026-03, macOS 26.3.1·26.4 RC): https://developer.apple.com/forums/thread/819331 [열람]
- 713706 사용자 CIFilter compositingFilter(2022-09, macOS 12.5.1): https://developer.apple.com/forums/thread/713706 [열람]
- 682834 EDR and display brightness(비공식 답, macOS 11.3): https://developer.apple.com/forums/thread/682834 [열람]

다른 앱의 README·제품 문서
- xdr-boost(MIT): https://github.com/levelsio/xdr-boost [열람]
- BrightXDR(GPL-3.0, README만): https://github.com/starkdmi/brightxdr [열람]
- BrightIntosh(GPL-3.0, README만): https://github.com/niklasr22/BrightIntosh [열람]
- MaxBrightness README: https://github.com/byterwanderer/MaxBrightness [막힘]
- BetterDisplay 기능 목록 위키(2026-09-09 수정): https://github.com/waydabber/BetterDisplay/wiki/List-of-free-and-Pro-features [열람]
- BetterDisplay 위키 "XDR and HDR brightness upscaling": https://github.com/waydabber/BetterDisplay/wiki/XDR-and-HDR-brightness-upscaling [막힘]
- BetterDisplay v2.2.1 릴리스: https://github.com/waydabber/BetterDisplay/releases/tag/v2.2.1 [막힘]
- Vivid App Store 페이지(버전 기록): https://apps.apple.com/us/app/id6443470555 [열람]
- DisplayBuddy "DisplayBuddy vs Vivid"(경쟁사 페이지, 2026-04-05, 신뢰도 낮음): https://displaybuddy.app/displaybuddy-vs-vivid [열람]

기사·글
- dev.to "How I made a window invisible to screen sharing on macOS…"(2026-11-03, macOS 26.6.2): https://dev.to/gianlucabave/how-i-made-a-window-invisible-to-screen-sharing-on-macos-and-checked-that-it-really-is-png [열람]
- Product Hunt(JobPath) "How apps hide windows from screen capture — and what broke in macOS 15"(2026-04경): https://www.producthunt.com/p/jobpath/how-apps-hide-windows-from-screen-capture-and-what-broke-in-macos-15 [열람]
- Kopya "How apps hide a window from screen capture"(2026-09-22): https://kopya.ai/en/guides/how-screen-capture-exclusion-works [열람]
- Tauri #14200: https://github.com/tauri-apps/tauri/issues/14200 [열람]
- michelf.ca "Brighter than White — EDR on Macs"(2020-12-05): https://michelf.ca/blog/2020/brighter-than-white-edr-on-macs/ [열람]
- Digital Trends "This app can double the brightness of your MacBook Pro"(2022-07-15): https://digitaltrends.com/computing/vivid-app-doubles-brightness-of-macbook-pro [열람]
- iMore "Vivid is a new app that doubles your Mac's display brightness system-wide"(2022-04-05): https://www.imore.com/vivid-new-app-doubles-your-macs-display-brightness-system-wide [열람]

0-4 결과
- `docs/research/brightness-chain.md` §1 단계 2–9, §2 ③④, §3, §4, §5
