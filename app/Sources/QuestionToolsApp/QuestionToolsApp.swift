import SwiftUI

@main
struct QuestionToolsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // 主窗口由 AppDelegate 统一托管，确保隐藏 Dock 图标（LSUIElement）模式下关闭窗口仅隐藏至顶部菜单栏
        Settings {
            EmptyView()
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            switch state.selectedTab {
            case .history:
                HistoryReviewView(state: state)
            case .aiModels:
                AiModelsTabView(state: state)
            case .chromeBridge:
                ChromeBridgeTabView(state: state)
            case .triggerAndDisplay:
                TriggerAndDisplayTabView(state: state)
            case .permissions:
                PermissionsTabView(permissions: permissions)
            }
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $state.selectedTab) {
                ForEach(AppTab.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)

            if !permissions.allPermissionsGranted && state.selectedTab != .permissions {
                Button {
                    state.selectedTab = .permissions
                } label: {
                    Label("待授权限", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer()

            Toggle(isOn: Binding(
                get: { state.triggerConfig.enabled },
                set: { newVal in
                    state.triggerConfig.enabled = newVal
                    state.applyRuntimeTriggerConfigAndPersist()
                }
            )) {
                Text(state.triggerConfig.enabled ? "监听中" : "已暂停")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Button(state.isRecognizing ? "识别中…" : "立即识别") {
                state.triggerManualCaptureAndSolve(forceRefresh: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(state.isRecognizing)

            if !state.lastRecognizedText.isEmpty {
                Button("强制重算") {
                    state.reSolveLatestQuestion()
                }
                .controlSize(.small)
                .disabled(state.isRecognizing)
                .help("跳过缓存重新调用 AI 解析最近一次识别到的题目")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
