import QuestionToolsKit
import SwiftUI

// MARK: - Tab 2: 多 AI 模型与失败自动降级

struct AiModelsTabView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBanner

                ForEach($state.aiProfiles) { $profile in
                    let index = state.aiProfiles.firstIndex(where: { $0.id == profile.id }) ?? 0
                    AiModelProfileCard(
                        profile: $profile,
                        priorityIndex: index,
                        totalCount: state.aiProfiles.count,
                        isTesting: state.testingProfileIds.contains(profile.id),
                        feedback: state.profileTestFeedback[profile.id],
                        onMoveUp: {
                            state.moveAiProfile(id: profile.id, offset: -1)
                        },
                        onMoveDown: {
                            state.moveAiProfile(id: profile.id, offset: 1)
                        },
                        onTest: {
                            state.testAiProfileConnection(id: profile.id)
                        },
                        onDelete: {
                            state.deleteAiProfile(id: profile.id)
                        },
                        onToggleEnabled: {
                            state.persistConfig(showToast: false)
                        }
                    )
                }
            }
            .padding(20)
        }
    }

    private var headerBanner: some View {
        GroupBox("多模型容灾降级链（OpenAI 兼容接口）") {
            VStack(alignment: .leading, spacing: 10) {
                Text("调用时将按下方顺序依次尝试：#1 主力模型失败（超时、限流、欠费或接口报错）后，自动无缝降级到 #2、#3 等下一个已启用模型，并在历史记录中标注实际生效的模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text("新增模型：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("+ DeepSeek Chat") {
                        state.addAiProfilePreset(
                            name: "DeepSeek Chat",
                            baseUrl: "https://api.deepseek.com",
                            model: "deepseek-chat"
                        )
                    }
                    Button("+ DeepSeek R1") {
                        state.addAiProfilePreset(
                            name: "DeepSeek R1",
                            baseUrl: "https://api.deepseek.com",
                            model: "deepseek-reasoner"
                        )
                    }
                    Button("+ OpenAI GPT-4o mini") {
                        state.addAiProfilePreset(
                            name: "OpenAI 备用",
                            baseUrl: "https://api.openai.com",
                            model: "gpt-4o-mini"
                        )
                    }
                    Button("+ Ollama 本地") {
                        state.addAiProfilePreset(
                            name: "Ollama 本地兜底",
                            baseUrl: "http://127.0.0.1:11434",
                            model: "qwen2.5:7b"
                        )
                    }
                    Button("+ 自定义") {
                        state.addAiProfilePreset(
                            name: "自定义模型 \(state.aiProfiles.count + 1)",
                            baseUrl: "https://api.openai.com",
                            model: ""
                        )
                    }

                    Spacer()

                    Button("保存全部配置") {
                        state.persistConfig(showToast: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.small)

                if let toast = state.configSavedToast {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

private struct AiModelProfileCard: View {
    @Binding var profile: EditableAiModelProfile
    let priorityIndex: Int
    let totalCount: Int
    let isTesting: Bool
    let feedback: ModelConnectionFeedback?
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onTest: () -> Void
    let onDelete: () -> Void
    let onToggleEnabled: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(priorityIndex == 0 ? "#1 主力" : "#\(priorityIndex + 1) 降级备选")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (priorityIndex == 0 ? Color.accentColor : Color.secondary).opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(priorityIndex == 0 ? Color.accentColor : Color.secondary)

                    TextField("模型备注名（例如 DeepSeek 主力）", text: $profile.name)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)

                    Toggle("启用", isOn: $profile.enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: profile.enabled) { _, _ in
                            onToggleEnabled()
                        }

                    Spacer()

                    Button {
                        onMoveUp()
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(priorityIndex == 0)
                    .help("提高优先级")

                    Button {
                        onMoveDown()
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(priorityIndex >= totalCount - 1)
                    .help("降低优先级")

                    Button(isTesting ? "测试中…" : "测试连通性") {
                        onTest()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isTesting)

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(totalCount <= 1)
                    .help("删除此模型（至少保留 1 个）")
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Base URL").frame(width: 84, alignment: .trailing).font(.caption)
                        TextField("https://api.deepseek.com", text: $profile.baseUrl)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("模型名称").frame(width: 84, alignment: .trailing).font(.caption)
                        TextField("deepseek-chat", text: $profile.model)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("API Key").frame(width: 84, alignment: .trailing).font(.caption)
                        SecureField(
                            profile.isLocalEndpoint
                                ? "本地服务可留空（或按需填写 Key）"
                                : "sk-...（独立加密存储于 macOS Keychain）",
                            text: $profile.apiKey
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("超时(秒)").frame(width: 84, alignment: .trailing).font(.caption)
                        HStack {
                            Stepper("\(profile.timeoutSecs) 秒", value: $profile.timeoutSecs, in: 5...120, step: 5)
                            Text("超时后自动触发下一个备选模型降级")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    GridRow {
                        Text("自定义提示词").frame(width: 84, alignment: .trailing).font(.caption)
                        TextField("留空则使用内置结构化答题 Prompt", text: $profile.systemPrompt)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .opacity(profile.enabled ? 1.0 : 0.55)

                if let feedback {
                    Label(
                        feedback.message,
                        systemImage: feedback.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(feedback.ok ? .green : .red)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Tab 3: Chrome 插件协同

struct ChromeBridgeTabView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Chrome 浏览器插件协同（DOM 优先 · 多题点哪道解哪道 · OCR 回退）") {
                    VStack(alignment: .leading, spacing: 12) {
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

                        Divider()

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
                            .buttonStyle(.borderedProminent)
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
                    }
                    .padding(.vertical, 6)
                }

                GroupBox("安装与使用说明") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. 点击上方「导出并打开 Chrome 插件目录」按钮；")
                        Text("2. 在 Chrome 地址栏打开 chrome://extensions/ 并开启右上角「开发者模式」；")
                        Text("3. 点击「加载已解压的扩展程序」，选中刚打开的 chrome-extension 文件夹；")
                        Text("4. 点击上方「复制 Token」，在 Chrome 扩展弹窗粘贴并点击「保存并连接」即可。")
                        Divider()
                        Text("• 多题页面：在目标题目上或题旁连点 3 次即可精准「点哪道解哪道」；")
                            .foregroundStyle(.secondary)
                        Text("• 实时右键菜单：识别完成后右击网页任意位置可直接查看答案、题目与解析摘要。")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .padding(.vertical, 4)
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Tab 4: 触发与菜单栏展示

struct TriggerAndDisplayTabView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                displayAndCacheSection
                notchEffectSection
                triggerAndCaptureSection
            }
            .padding(20)
        }
        .onAppear {
            state.refreshNotchGeometryStatus()
        }
    }

    private var notchEffectSection: some View {
        GroupBox("MacBook 刘海屏周围微光动效（不抢焦点 · 点击穿透）") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Toggle("启用刘海屏周围微光与简答微展", isOn: $state.notchEffectEnabled)
                    Spacer()
                    Text(state.notchStatusSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Text("结果自动淡出：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $state.notchAutoFadeSeconds) {
                        Text("常驻").tag(0.0)
                        Text("3 秒").tag(3.0)
                        Text("5 秒").tag(5.0)
                        Text("8 秒").tag(8.0)
                        Text("15 秒").tag(15.0)
                        Text("30 秒").tag(30.0)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                    .disabled(!state.notchEffectEnabled)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("• 识别中：紧贴物理刘海左-底-右 U 型外缘呈现平滑往返翠绿流光跑马灯。")
                    Text("• 单选 / 多选：刘海正下方从左到右均分 4 段（1=A、2=B、3=C、4=D），选哪个区域就绿亮哪段。")
                    Text("• 判断 / 简答：判断均分 2 段，正确 = 亮左边、错误 = 亮右边；简答题在刘海下方微展黑色灵动岛核心词。")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    private var displayAndCacheSection: some View {
        GroupBox("顶部菜单栏静默展示（纯菜单栏模式 · 隐藏 Dock 图标）") {
            VStack(alignment: .leading, spacing: 12) {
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

                HStack(spacing: 12) {
                    Text("自定义菜单栏图标：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Group {
                        if let icon = state.customMenuBarIcon {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        } else {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 28, height: 22)
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))

                    Button("选择图片（JPG / PNG）…") { state.chooseCustomMenuBarIcon() }
                    if state.customMenuBarIconPath != nil {
                        Button("恢复默认图标") { state.resetCustomMenuBarIcon() }
                    }
                    if let err = state.customMenuBarIconError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Spacer()
                }
                .controlSize(.small)

                Text("设置后待机/暂停时菜单栏显示你的图片（建议使用正方形、透明背景的 PNG）；识别中与出结果时仍按上方显示风格展示答案。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Text("高亮主题颜色：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        ForEach(HighlightColorPreset.all) { preset in
                            Button {
                                state.highlightAccentHex = preset.hex
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(preset.swiftUIColor)
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.8)
                                        )
                                    if state.highlightAccentHex.caseInsensitiveCompare(preset.hex) == .orderedSame {
                                        Circle()
                                            .strokeBorder(Color.accentColor, lineWidth: 2.0)
                                            .frame(width: 24, height: 24)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help("\(preset.name) (\(preset.hex))")
                        }
                    }

                    ColorPicker(
                        "自定义",
                        selection: Binding(
                            get: { state.highlightAccentColor },
                            set: { state.highlightAccentColor = $0 }
                        ),
                        supportsOpacity: false
                    )
                    .font(.caption)
                    .fixedSize()

                    Text(state.highlightAccentHex)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Spacer()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("• 趣味手势：待机握拳 ✊；1~4 根手指对应 A~D / 对错（1=对，2=错）；多选并排多个手势。")
                    Text("• 圆形扇区：单个圆顺时针均分 4 区（1=右上、2=右下、3=左下、4=左上），选哪个就点亮哪个（如多选 AD 则 1、4 两区亮起）；判断 正确=满圆、错误=半圆。")
                    Text("• 极简数字：待机显示 0；单选/多选显示 1~4 组合（如 124）；判断 1=对、2=错。")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("实时预览（点击直接观察屏幕顶部菜单栏变化）：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button("待机") { state.applyDisplay(style: .idle, menuBarText: "0") }
                        Button("识别中(转圈)") { state.applyDisplay(style: .loading, menuBarText: "") }
                        Button("单选 A(1)") { state.applyDisplay(style: .answer(label: "1", kind: .singleChoice), menuBarText: "1") }
                        Button("单选 B(2)") { state.applyDisplay(style: .answer(label: "2", kind: .singleChoice), menuBarText: "2") }
                        Button("单选 C(3)") { state.applyDisplay(style: .answer(label: "3", kind: .singleChoice), menuBarText: "3") }
                        Button("单选 D(4)") { state.applyDisplay(style: .answer(label: "4", kind: .singleChoice), menuBarText: "4") }
                    }
                    .controlSize(.small)

                    HStack(spacing: 8) {
                        Button("多选 AD(14)") { state.applyDisplay(style: .answer(label: "14", kind: .multipleChoice), menuBarText: "14") }
                        Button("多选 ABD(124)") { state.applyDisplay(style: .answer(label: "124", kind: .multipleChoice), menuBarText: "124") }
                        Button("多选 全选(1234)") { state.applyDisplay(style: .answer(label: "1234", kind: .multipleChoice), menuBarText: "1234") }
                        Button("判断 正确(满圆)") { state.applyDisplay(style: .answer(label: "1", kind: .trueFalse), menuBarText: "1") }
                        Button("判断 错误(半圆)") { state.applyDisplay(style: .answer(label: "2", kind: .trueFalse), menuBarText: "2") }
                        Button("简答题") { state.applyDisplay(style: .answer(label: "三次握手", kind: .shortAnswer), menuBarText: "三次握手") }
                    }
                    .controlSize(.small)
                }

                Divider()

                Toggle("开启同题去重缓存（同一题目秒出结果，不重复消耗 AI Token）", isOn: $state.enableCache)
                    .onChange(of: state.enableCache) { _, _ in
                        state.persistConfig(showToast: false)
                    }
            }
            .padding(.vertical, 6)
        }
    }

    private var triggerAndCaptureSection: some View {
        GroupBox("多类型触发规则与屏幕采集（可同时启用多种触发方式）") {
            VStack(alignment: .leading, spacing: 14) {
                // 触发方式 1：免按键鼠标轨迹手势
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Toggle("免按键鼠标轨迹手势（左右键都不按下，直接移动鼠标/触控板绘制触发）", isOn: $state.triggerConfig.gestureEnabled)
                            .font(.subheadline.weight(.semibold))
                            .onChange(of: state.triggerConfig.gestureEnabled) { _, _ in
                                state.applyRuntimeTriggerConfigAndPersist()
                            }
                        Spacer()
                    }

                    HStack(spacing: 12) {
                        Text("启用的手势：")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(MouseGestureType.allCases) { gesture in
                            Toggle(gesture.displayName, isOn: Binding(
                                get: { state.triggerConfig.enabledGestures.contains(gesture) },
                                set: { enabled in
                                    if enabled {
                                        state.triggerConfig.enabledGestures.insert(gesture)
                                    } else {
                                        state.triggerConfig.enabledGestures.remove(gesture)
                                    }
                                    state.applyRuntimeTriggerConfigAndPersist()
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .help(gesture.shortTip)
                        }
                    }
                    .disabled(!state.triggerConfig.gestureEnabled)

                    HStack(spacing: 16) {
                        Stepper(
                            "最小图形尺寸：\(Int(state.triggerConfig.gestureMinSizePx)) px",
                            value: $state.triggerConfig.gestureMinSizePx,
                            in: 40...160,
                            step: 10
                        )
                        .onChange(of: state.triggerConfig.gestureMinSizePx) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }

                        Stepper(
                            "最长绘制时长：\(String(format: "%.1f", Double(state.triggerConfig.gestureMaxDurationMs) / 1000.0)) 秒",
                            value: $state.triggerConfig.gestureMaxDurationMs,
                            in: 1000...4000,
                            step: 200
                        )
                        .onChange(of: state.triggerConfig.gestureMaxDurationMs) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }
                    }
                    .font(.caption)
                    .disabled(!state.triggerConfig.gestureEnabled)

                    Text("提示：零点击副作用，不会误选网页选项。在 Chrome 多题页中用鼠标免按键画圆圈住某道题，会自动以手势中心精准锁定该题！")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    GesturePracticePadView(
                        config: state.triggerConfig,
                        accentColor: state.highlightAccentColor
                    )
                }

                Divider()

                // 触发方式 2：同位置连点
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("同位置连点触发（可与上方手势同时开启）", isOn: $state.triggerConfig.clickEnabled)
                        .font(.subheadline.weight(.semibold))
                        .onChange(of: state.triggerConfig.clickEnabled) { _, _ in
                            state.applyRuntimeTriggerConfigAndPersist()
                        }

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
                    .disabled(!state.triggerConfig.clickEnabled)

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
                    .disabled(!state.triggerConfig.clickEnabled)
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
}

/// 内置免按键手势试画练习板：鼠标移入区域内不按任何按键，直接画圆 / 五角星 / 三角形 / Z字即可实时验证识别手感。
private struct GesturePracticePadView: View {
    let config: TriggerConfig
    let accentColor: Color

    @State private var detector = MouseGestureDetector(config: TriggerConfig(), yGrowsDown: true)
    @State private var trailPoints: [CGPoint] = []
    @State private var lastMatchedLabel: String?
    @State private var isHovering: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            isHovering ? accentColor.opacity(0.65) : Color.secondary.opacity(0.25),
                            style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                        )
                )

            Canvas { context, _ in
                guard trailPoints.count >= 2 else { return }
                var path = Path()
                path.move(to: trailPoints[0])
                for pt in trailPoints.dropFirst() {
                    path.addLine(to: pt)
                }
                context.stroke(
                    path,
                    with: .color(accentColor.opacity(0.8)),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
                )
            }

            VStack(spacing: 4) {
                if let matched = lastMatchedLabel {
                    Label("识别成功：\(matched)", systemImage: "checkmark.seal.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(accentColor)
                } else {
                    Text("免按键手势试画区：将鼠标移入此处（不要按鼠标键），直接画圆 ○ / 五角星 ☆ / 三角形 △ / Z字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .allowsHitTesting(false)
        }
        .frame(height: 120)
        .onAppear {
            syncDetectorConfig()
        }
        .onChange(of: config) { _, _ in
            syncDetectorConfig()
        }
        .onContinuousHover { phase in
            switch phase {
            case let .active(location):
                isHovering = true
                // 仅在无按键按下时采样
                if NSEvent.pressedMouseButtons != 0 {
                    detector.reset()
                    trailPoints.removeAll()
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                trailPoints.append(location)
                if trailPoints.count > 90 {
                    trailPoints.removeFirst(trailPoints.count - 90)
                }
                if let match = detector.registerMove(at: location, timestamp: now) {
                    lastMatchedLabel = match.gesture.displayName
                    trailPoints.removeAll()
                    let labelSnapshot = match.gesture.displayName
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        if lastMatchedLabel == labelSnapshot {
                            lastMatchedLabel = nil
                        }
                    }
                }
            case .ended:
                isHovering = false
                detector.reset()
                trailPoints.removeAll()
            }
        }
    }

    private func syncDetectorConfig() {
        var practiceCfg = config
        practiceCfg.enabled = true
        practiceCfg.gestureEnabled = true
        practiceCfg.cooldownMs = 500
        if practiceCfg.enabledGestures.isEmpty {
            practiceCfg.enabledGestures = Set(MouseGestureType.allCases)
        }
        detector.config = practiceCfg
        detector.reset()
    }
}

// MARK: - Tab 5: 系统权限

struct PermissionsTabView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("macOS 系统权限状态") {
                    VStack(spacing: 12) {
                        permissionRow(
                            title: "辅助功能（Accessibility）",
                            subtitle: "用于监听任意应用窗口内的全局同位置连点触发",
                            granted: permissions.hasAccessibilityPermission,
                            action: { permissions.requestAccessibilityPermission() }
                        )
                        Divider()
                        permissionRow(
                            title: "屏幕录制（Screen Recording）",
                            subtitle: "用于在非 Chrome 应用或 PDF/Canvas 场景下静默截屏并进行本地离线 Apple Vision OCR",
                            granted: permissions.hasScreenRecordingPermission,
                            action: { permissions.requestScreenRecordingPermission() }
                        )
                    }
                    .padding(.vertical, 6)
                }

                HStack {
                    Button("重新检测权限状态") {
                        permissions.refresh()
                    }
                    .controlSize(.small)

                    if permissions.allPermissionsGranted {
                        Label("所有必需权限均已就绪", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
            }
            .padding(20)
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
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}
