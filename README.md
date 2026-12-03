# AlwaysBrightDisplay

MacBook Pro의 HDR 밝기를 활용해, 감마 조작 없이 일반(SDR) 화면의 최대 밝기를 넓혀 주는 macOS 앱입니다.

개발 중입니다.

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
