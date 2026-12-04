import AppIntegration
import AppKit
import SwiftUI

/// 설정 창 "진단" 탭: 앱이 쓰는 비공개 기능이 이 macOS에 남아 있는지 보여 준다. (NFR-5 S1, #101)
/// 확인은 SystemBridge의 `PrivateAPIDiagnostics`가 하고, 이 화면은 `DiagnosticsModel`이 든 결과를 그린다.
/// 탭이 보일 때마다 다시 확인한다. 맨 위에 한 줄 결론, 아래에 영향별(부스트 / 부드러움·HDR·자동 밝기 / OSD 모양) 항목 줄이 있다.
/// 화면 밝기는 바꾸지 않는다.
struct DiagnosticsSettingsView: View {
    let diagnostics: DiagnosticsModel

    /// "파일로 저장"의 마지막 결과. 새 확인이 끝나면 지운다.
    @State private var saveResult: Result<URL, any Error>?
    /// "복사했습니다"를 잠깐 보이는 동안만 true
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            if let report = diagnostics.report {
                ForEach(DiagnosticImpact.allCases, id: \.self) { impact in
                    SettingsSectionTitle(title: MenuTexts.diagnosticsImpactTitle(impact))
                        .padding(.top, 8)
                    SettingsBox(spacing: 0, padding: 0) {
                        let items = report.items.filter { $0.impact == impact }
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            if index > 0 { Divider() }
                            itemRow(item)
                        }
                    }
                }
            }

            buttons
                .padding(.top, 8)
            if let saveResult {
                saveResultRow(saveResult)
            }

            SettingsNote(text: MenuTexts.diagnosticsNote)
                .padding(.top, 4)
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
        .onAppear { diagnostics.refresh() }
        .onChange(of: diagnostics.report) {
            saveResult = nil
            copied = false
        }
    }

    // MARK: - 맨 위

    /// 결론 한 줄과 그 아래 "macOS … · 기종 · 시각 확인". 결과가 아직 없으면 "확인 중…"
    @ViewBuilder
    private var header: some View {
        if let report = diagnostics.report {
            VStack(alignment: .leading, spacing: 2) {
                Label(MenuTexts.diagnosticsConclusion(report.conclusion), systemImage: Self.conclusionSymbol(report.conclusion))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Self.conclusionColor(report.conclusion))
                Text(MenuTexts.diagnosticsSubtitle(report))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(MenuTexts.diagnosticsChecking)
                    .font(.system(size: 15, weight: .semibold))
            }
        }
    }

    /// 모두 있음은 보통 색, 부스트 없음은 빨강, 그 밖은 주황
    private static func conclusionColor(_ conclusion: DiagnosticConclusion) -> Color {
        switch conclusion {
        case .allPresent: .primary
        case .boostMissing: .red
        case .boostOKButMissing: .orange
        }
    }

    private static func conclusionSymbol(_ conclusion: DiagnosticConclusion) -> String {
        switch conclusion {
        case .allPresent: "checkmark.circle.fill"
        case .boostMissing: "xmark.circle.fill"
        case .boostOKButMissing: "exclamationmark.triangle.fill"
        }
    }

    // MARK: - 항목 줄

    /// 왼쪽에 이름(고정폭 글꼴), 오른쪽에 결과. 있음은 초록 체크, 그 밖은 기호 + 문구
    private func itemRow(_ item: DiagnosticItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.name)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
            Spacer(minLength: 8)
            resultView(item)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func resultView(_ item: DiagnosticItem) -> some View {
        let color = Self.problemColor(item.impact)
        HStack(spacing: 4) {
            if case .ok(let detail) = item.result {
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("있음")
            } else {
                Text(MenuTexts.diagnosticsResult(item.result))
                    .font(.system(size: 11))
                    .foregroundStyle(color)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: Self.problemSymbol(item.result))
                    .foregroundStyle(color)
            }
        }
    }

    /// 부스트 항목의 문제는 빨강, 그 밖은 주황. 맨 위 결론의 색과 같은 기준이다.
    private static func problemColor(_ impact: DiagnosticImpact) -> Color {
        impact == .boost ? .red : .orange
    }

    private static func problemSymbol(_ result: DiagnosticResult) -> String {
        switch result {
        case .ok: "checkmark.circle.fill"
        case .missing: "xmark.circle.fill"
        case .mismatch: "exclamationmark.triangle.fill"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    // MARK: - 버튼

    private var buttons: some View {
        HStack(spacing: 8) {
            Button(action: diagnostics.refresh) {
                HStack(spacing: 6) {
                    if diagnostics.isRunning { ProgressView().controlSize(.small) }
                    Text(MenuTexts.diagnosticsRefresh)
                }
            }
            .disabled(diagnostics.isRunning)

            Button(MenuTexts.diagnosticsCopy, action: copy)
                .disabled(diagnostics.report == nil)
            Button(MenuTexts.diagnosticsSave) { saveResult = diagnostics.saveToFile() }
                .disabled(diagnostics.report == nil)

            if copied {
                Text(MenuTexts.diagnosticsCopied)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func copy() {
        diagnostics.copyText()
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// 저장하면 경로와 "Finder에서 보기", 실패하면 이유
    @ViewBuilder
    private func saveResultRow(_ result: Result<URL, any Error>) -> some View {
        switch result {
        case .success(let url):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text((url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(MenuTexts.diagnosticsRevealInFinder) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .controlSize(.small)
            }
        case .failure(let error):
            Text(MenuTexts.diagnosticsSaveFailed(error.localizedDescription))
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
