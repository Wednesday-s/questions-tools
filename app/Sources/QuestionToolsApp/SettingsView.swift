import QuestionToolsKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                aiModelSection
                chromeBridgeSection
                triggerAndCaptureSection
                displayAndCacheSection
                permissionsSection
            }
            .padding(20)
        }
    }

    private var aiModelSection: some View {
        GroupBox("AI 模型配置（OpenAI 兼容接口 · T1.5 / T1.7）") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("快捷预设：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("DeepSeek Chat") {
                        state.applyPreset(baseUrl: "https://api.deepseek.com", model: "deepseek-chat")
                    }
                    Button("DeepSeek R1") {
                        state.applyPreset(baseUrl: "https://api.deepseek.com", model: "deepseek-reasoner")
                    }
                    Button("OpenAI GPT-4o mini") {
                        state.applyPreset(baseUrl: "https://api.openai.com", model: "gpt-4o-mini")
                    }
                    Button("Ollama 本地") {
                        state.applyPreset(baseUrl: "http://127.0.0.1:11434", model: "qwen2.5:7b")
                    }
                }
                .controlSize(.small)

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Base URL").frame(width: 90, alignment: .trailing)
                        TextField("https://api.deepseek.com", text: $state.aiConfig.baseUrl)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("模型名称").frame(width: 90, alignment: .trailing)
                        TextField("deepseek-chat", text: $state.aiConfig.model)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("API Key").frame(width: 90, alignment: .trailing)
                        SecureField("sk-...（安全存储于 macOS Keychain）", text: $state.apiKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("超时(秒)").frame(width: 90, alignment: .trailing)
                        HStack {
                            Stepper("\(state.aiConfig.timeoutSecs) 秒", value: $state.aiConfig.timeoutSecs, in: 5...120, step: 5)
                            Spacer()
                        }
                    }
                    GridRow {
                        Text("自定义提示词").frame(width: 90, alignment: .trailing)
                        TextField("留空则使用内置结构化答题 Prompt", text: $state.aiConfig.systemPrompt)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                HStack(spacing: 12) {
                    Button("保存配置") {
                        state.persistConfig(showToast: true)
                    }
                    .buttonStyle(.borderedProminent)

                    Button(state.isTestingConnection ? "测试中…" : "测试连通性") {
                        state.testAiConnection()
                    }
                    .disabled(state.isTestingConnection)

                    if let toast = state.configSavedToast {
                        Label(toast, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                if let feedback = state.connectionTestFeedback {
                    Label(
                        feedback,
                        systemImage: (state.connectionTestSucceeded == true) ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle((state.connectionTestSucceeded == true) ? .green : .red)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var chromeBridgeSection: some View {
        GroupBox("Chrome 浏览器插件协同（Phase 2 · DOM 优先 + OCR 回退）") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Toggle("启用本地桥接服务（仅监听 127.0.0.1）", isOn: $state.localBridgeEnabled)
                        .onChange(of: state.localBridgeEnabled) { _, _ in
                            state.persistConfig(showToast: false, restartBridge: true)
                        }

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.bridgeRunning ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(state.bridgeRunning ? "服务运行中 (:\(state.localBridgePort))" : "服务未运行")
                            .font(.caption.weight(.medium))
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.chromeConnected ? Color.blue : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(state.chromeConnected ? "Chrome 插件在线" : "等待插件连接")
                            .font(.caption.weight(.medium))
                    }
                }

                HStack(spacing: 10) {
                    Text("本地鉴权 Token：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(state.localBridgeToken.isEmpty ? "—" : state.localBridgeToken)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))

                    Button("复制 Token") {
                        state.copyBridgeTokenToPasteboard()
                    }
                    .controlSize(.small)

                    Button("重置") {
                        state.regenerateBridgeToken()
                    }
                    .controlSize(.small)

                    Button("导出并打开 Chrome 插件目录") {
                        state.exportAndRevealChromeExtension()
                    }
                    .controlSize(.small)
                }

                if let msg = state.bridgeStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if state.chromeConnected && !state.lastChromePageTitle.isEmpty {
                    Text("最近活跃标签页：\(state.lastChromePageTitle)")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }

                Text("安装方式：点击上方「导出并打开 Chrome 插件目录」→ 在 Chrome 打开 chrome://extensions → 开启「开发者模式」→ 点击「加载已解压的扩展程序」选中该文件夹 → 粘贴上方 Token 即可自动协同。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    private var triggerAndCaptureSection: some View {
        GroupBox("触发方式与屏幕采集（T1.2 / T1.3）") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    Picker("触发按键", selection: $state.triggerConfig.button) {
                        ForEach(TriggerMouseButton.allCases) { btn in
                            Text(btn.displayName).tag(btn)
                        }
                    }
                    .frame(maxWidth: 210)
                    .onChange(of: state.triggerConfig.button) { _, _ in
                        state.applyRuntimeTriggerConfigAndPersist()
                    }

                    Stepper("连点次数：\(state.triggerConfig.requiredClicks) 次", value: $state.triggerConfig.requiredClicks, in: 2...6)
                        .onChange(of: state.triggerConfig.requiredClicks) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }
                }

                HStack(spacing: 16) {
                    Stepper("位置容差：\(Int(state.triggerConfig.maxDistancePx)) px", value: $state.triggerConfig.maxDistancePx, in: 4...80, step: 2)
                        .onChange(of: state.triggerConfig.maxDistancePx) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }

                    Stepper("点击间隔：\(state.triggerConfig.maxIntervalMs) ms", value: $state.triggerConfig.maxIntervalMs, in: 200...1500, step: 50)
                        .onChange(of: state.triggerConfig.maxIntervalMs) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }
                }

                Divider()

                HStack(spacing: 12) {
                    Picker("默认采集范围", selection: $state.captureMode) {
                        ForEach(CaptureMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(maxWidth: 250)
                    .onChange(of: state.captureMode) { _, _ in
                        state.persistConfig(showToast: false)
                    }

                    Button("框选自定义区域") {
                        state.startRegionSelection()
                    }

                    if let rect = state.customRegionQuartz {
                        Text("(\(Int(rect.minX)), \(Int(rect.minY))) \(Int(rect.width))×\(Int(rect.height))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var displayAndCacheSection: some View {
        GroupBox("顶部菜单栏展示与本地缓存（纯菜单栏模式 · 无 Dock 图标）") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("开启同题去重缓存（同一题目秒出结果，不重复消耗 AI Token）", isOn: $state.enableCache)
                    .onChange(of: state.enableCache) { _, _ in
                        state.persistConfig(showToast: false)
                    }

                HStack(spacing: 12) {
                    Text("菜单栏显示风格：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $state.menuBarDisplayMode) {
                        ForEach(MenuBarDisplayMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                }

                Text("支持两种单色低调风格随时一键切换（隐藏 Dock 图标，识别中均为转圈动画）：「趣味手势」用握拳表示待机、1~4 根手指表示 A~D / 对错（多选并排多手势）；「极简数字」用 0 表示待机、1~4 数字组合表示答案。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                HStack(spacing: 8) {
                    Text("菜单栏预览：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("待机") { state.applyDisplay(style: .idle, menuBarText: "0") }
                    Button("识别中(转圈)") { state.applyDisplay(style: .loading, menuBarText: "") }
                    Button("A / 对 (1)") { state.applyDisplay(style: .answer("1", isShortAnswer: false), menuBarText: "1") }
                    Button("B / 错 (2)") { state.applyDisplay(style: .answer("2", isShortAnswer: false), menuBarText: "2") }
                    Button("C (3)") { state.applyDisplay(style: .answer("3", isShortAnswer: false), menuBarText: "3") }
                    Button("D (4)") { state.applyDisplay(style: .answer("4", isShortAnswer: false), menuBarText: "4") }
                    Button("多选 ABD (124)") { state.applyDisplay(style: .answer("124", isShortAnswer: false), menuBarText: "124") }
                    Button("简答题") { state.applyDisplay(style: .answer("三次握手", isShortAnswer: true), menuBarText: "三次握手") }
                }
                .controlSize(.small)
            }
            .padding(.vertical, 6)
        }
    }

    private var permissionsSection: some View {
        GroupBox("macOS 系统权限状态（T1.1）") {
            VStack(spacing: 10) {
                permissionRow(
                    title: "辅助功能（Accessibility）",
                    subtitle: "用于监听全局左键连点 3 次触发",
                    granted: permissions.hasAccessibilityPermission,
                    action: { permissions.requestAccessibilityPermission() }
                )
                Divider()
                permissionRow(
                    title: "屏幕录制（Screen Recording）",
                    subtitle: "用于静默截取当前窗口题目画面并进行离线 Vision OCR",
                    granted: permissions.hasScreenRecordingPermission,
                    action: { permissions.requestScreenRecordingPermission() }
                )
            }
            .padding(.vertical, 4)
        }
    }

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("已授权")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button("去授权", action: action)
            }
        }
    }
}
