import AppKit
import Combine
import Foundation
import QuestionToolsCore
import QuestionToolsKit
import SwiftUI
import UniformTypeIdentifiers

extension NSColor {
    static func fromHex(_ hex: String, fallback: NSColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 1.0)) -> NSColor {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    func toHexString() -> String {
        let rgb = usingColorSpace(.sRGB) ?? self
        let r = Int(round(max(0, min(1, rgb.redComponent)) * 255.0))
        let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255.0))
        let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255.0))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

struct HighlightColorPreset: Identifiable, Equatable {
    let name: String
    let hex: String

    var id: String { hex }
    var nsColor: NSColor { NSColor.fromHex(hex) }
    var swiftUIColor: Color { Color(nsColor: nsColor) }

    static let all: [HighlightColorPreset] = [
        HighlightColorPreset(name: "翠绿", hex: "#29CC6B"),
        HighlightColorPreset(name: "冰蓝", hex: "#38BDF8"),
        HighlightColorPreset(name: "灵动紫", hex: "#A855F7"),
        HighlightColorPreset(name: "琥珀橙", hex: "#F59E0B"),
        HighlightColorPreset(name: "玫红", hex: "#F43F5E"),
        HighlightColorPreset(name: "极简白", hex: "#F8FAFC")
    ]
}

enum AppTab: String, CaseIterable, Identifiable {
    case history = "解析与历史"
    case aiModels = "AI 模型"
    case chromeBridge = "Chrome 插件"
    case triggerAndDisplay = "触发与展示"
    case permissions = "系统权限"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .history: return "books.vertical"
        case .aiModels: return "cpu"
        case .chromeBridge: return "puzzlepiece.extension"
        case .triggerAndDisplay: return "slider.horizontal.3"
        case .permissions: return "checkmark.shield"
        }
    }
}

struct EditableAiModelProfile: Identifiable, Equatable {
    var id: String
    var name: String
    var enabled: Bool
    var baseUrl: String
    var model: String
    var systemPrompt: String
    var timeoutSecs: UInt32
    var temperature: Float
    var apiKey: String

    init(profile: AiModelProfile, apiKey: String = "") {
        self.id = profile.id
        self.name = profile.name
        self.enabled = profile.enabled
        self.baseUrl = profile.baseUrl
        self.model = profile.model
        self.systemPrompt = profile.systemPrompt
        self.timeoutSecs = profile.timeoutSecs
        self.temperature = profile.temperature
        self.apiKey = apiKey
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        enabled: Bool = true,
        baseUrl: String,
        model: String,
        systemPrompt: String = "",
        timeoutSecs: UInt32 = 30,
        temperature: Float = 0.1,
        apiKey: String = ""
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.baseUrl = baseUrl
        self.model = model
        self.systemPrompt = systemPrompt
        self.timeoutSecs = timeoutSecs
        self.temperature = temperature
        self.apiKey = apiKey
    }

    func toCoreProfile() -> AiModelProfile {
        AiModelProfile(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名模型" : name,
            enabled: enabled,
            baseUrl: baseUrl,
            model: model,
            systemPrompt: systemPrompt,
            timeoutSecs: timeoutSecs,
            temperature: temperature
        )
    }

    func toAiModelConfig() -> AiModelConfig {
        AiModelConfig(
            baseUrl: baseUrl,
            model: model,
            systemPrompt: systemPrompt,
            timeoutSecs: timeoutSecs,
            temperature: temperature
        )
    }

    var isLocalEndpoint: Bool {
        let lower = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http://127.0.0.1")
            || lower.hasPrefix("http://localhost")
            || lower.hasPrefix("http://[::1]")
    }
}

struct ModelConnectionFeedback: Equatable {
    let ok: Bool
    let message: String
}

extension QuestionType {
    var displayName: String {
        switch self {
        case .singleChoice: return "单选题"
        case .multipleChoice: return "多选题"
        case .trueFalse: return "判断题"
        case .shortAnswer: return "简答题"
        case .unknown: return "未识别题型"
        }
    }

    var formatterKind: MenuBarAnswerFormatter.Kind {
        switch self {
        case .singleChoice: return .singleChoice
        case .multipleChoice: return .multipleChoice
        case .trueFalse: return .trueFalse
        case .shortAnswer: return .shortAnswer
        case .unknown: return .unknown
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    private static let displayModeDefaultsKey = "qt.menuBarDisplayMode"
    private static let notchEnabledDefaultsKey = "qt.notchEffectEnabled"
    private static let notchAutoFadeDefaultsKey = "qt.notchAutoFadeSeconds"
    private static let highlightAccentHexDefaultsKey = "qt.highlightAccentHex"
    private static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "com.google.Chrome.dev",
        "org.chromium.Chromium",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser"
    ]

    @Published var selectedTab: AppTab = .history
    @Published private(set) var health: CoreHealth
    @Published private(set) var currentMenuBarText: String = ""
    @Published private(set) var isRecognizing: Bool = false
    @Published var menuBarDisplayMode: MenuBarDisplayMode = {
        if let raw = UserDefaults.standard.string(forKey: "qt.menuBarDisplayMode"),
           let mode = MenuBarDisplayMode(rawValue: raw)
        {
            return mode
        }
        return .gesture
    }() {
        didSet {
            UserDefaults.standard.set(menuBarDisplayMode.rawValue, forKey: Self.displayModeDefaultsKey)
            if !isBootstrapping {
                applyDisplay(style: lastDisplayedStyle, menuBarText: lastDisplayedText)
            }
        }
    }

    @Published var notchEffectEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "qt.notchEffectEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "qt.notchEffectEnabled")
    }() {
        didSet {
            UserDefaults.standard.set(notchEffectEnabled, forKey: Self.notchEnabledDefaultsKey)
            notchOverlay.isEnabled = notchEffectEnabled
            if !isBootstrapping {
                syncNotchOverlay(for: lastDisplayedStyle, text: lastDisplayedText)
            }
        }
    }

    /// 刘海微光自动淡出时长（秒）；0 表示常驻直到下次触发或手动恢复待机
    @Published var notchAutoFadeSeconds: Double = {
        if UserDefaults.standard.object(forKey: "qt.notchAutoFadeSeconds") == nil {
            return 8.0
        }
        return UserDefaults.standard.double(forKey: "qt.notchAutoFadeSeconds")
    }() {
        didSet {
            UserDefaults.standard.set(notchAutoFadeSeconds, forKey: Self.notchAutoFadeDefaultsKey)
            notchOverlay.autoFadeSeconds = notchAutoFadeSeconds
            if !isBootstrapping && notchEffectEnabled {
                syncNotchOverlay(for: lastDisplayedStyle, text: lastDisplayedText)
            }
        }
    }

    @Published private(set) var notchStatusSummary: String = ""

    /// 用户自定义高亮色（HEX），同时作用于顶部菜单栏圆形扇区与 MacBook 刘海屏微光动效
    @Published var highlightAccentHex: String = {
        let saved = UserDefaults.standard.string(forKey: "qt.highlightAccentHex") ?? ""
        return saved.isEmpty ? "#29CC6B" : saved
    }() {
        didSet {
            UserDefaults.standard.set(highlightAccentHex, forKey: Self.highlightAccentHexDefaultsKey)
            let color = highlightAccentNSColor
            notchOverlay.accentColor = color
            if !isBootstrapping {
                applyDisplay(style: lastDisplayedStyle, menuBarText: lastDisplayedText)
            }
        }
    }

    var highlightAccentNSColor: NSColor {
        NSColor.fromHex(highlightAccentHex)
    }

    var highlightAccentColor: Color {
        get { Color(nsColor: highlightAccentNSColor) }
        set {
            let hex = NSColor(newValue).toHexString()
            if hex != highlightAccentHex {
                highlightAccentHex = hex
            }
        }
    }

    // MARK: - 自定义菜单栏图标（JPG / PNG）

    private static let customIconPathDefaultsKey = "qt.customMenuBarIconPath"

    /// 已导入到 Application Support 的自定义图标路径；为空表示使用内置风格图标
    @Published private(set) var customMenuBarIconPath: String? = {
        guard let path = UserDefaults.standard.string(forKey: "qt.customMenuBarIconPath"),
              FileManager.default.fileExists(atPath: path)
        else { return nil }
        return path
    }()

    @Published private(set) var customMenuBarIconError: String?

    private var cachedCustomMenuBarIcon: NSImage?

    /// 缩放到菜单栏尺寸（高 18pt，宽度按比例且不超过 36pt）的自定义图标
    var customMenuBarIcon: NSImage? {
        if let cachedCustomMenuBarIcon { return cachedCustomMenuBarIcon }
        guard let path = customMenuBarIconPath,
              let source = NSImage(contentsOfFile: path),
              source.size.width > 0, source.size.height > 0
        else { return nil }
        let targetHeight: CGFloat = 18
        let ratio = source.size.width / source.size.height
        let targetSize = NSSize(width: min(36, max(10, targetHeight * ratio)), height: targetHeight)
        let resized = NSImage(size: targetSize, flipped: false) { rect in
            let fitScale = min(rect.width / source.size.width, rect.height / source.size.height)
            let drawSize = NSSize(width: source.size.width * fitScale, height: source.size.height * fitScale)
            let drawRect = NSRect(
                x: (rect.width - drawSize.width) / 2,
                y: (rect.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        resized.isTemplate = false
        cachedCustomMenuBarIcon = resized
        return resized
    }

    /// 弹出文件选择器，导入 JPG / PNG 作为菜单栏图标
    func chooseCustomMenuBarIcon() {
        let panel = NSOpenPanel()
        panel.title = "选择菜单栏图标图片（JPG / PNG）"
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importCustomMenuBarIcon(from: url)
    }

    func importCustomMenuBarIcon(from url: URL) {
        customMenuBarIconError = nil
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg"].contains(ext) else {
            customMenuBarIconError = "仅支持 JPG / PNG 格式图片"
            return
        }
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
            customMenuBarIconError = "无法读取该图片，请换一张试试"
            return
        }
        do {
            let fm = FileManager.default
            let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("QuestionTools", isDirectory: true)
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            // 清理旧图标
            if let old = customMenuBarIconPath { try? fm.removeItem(atPath: old) }
            let dest = base.appendingPathComponent("custom-menubar-icon-\(Int(Date().timeIntervalSince1970)).\(ext)")
            try fm.copyItem(at: url, to: dest)
            UserDefaults.standard.set(dest.path, forKey: Self.customIconPathDefaultsKey)
            cachedCustomMenuBarIcon = nil
            customMenuBarIconPath = dest.path
            applyDisplay(style: lastDisplayedStyle, menuBarText: lastDisplayedText)
        } catch {
            customMenuBarIconError = "导入图标失败：\(error.localizedDescription)"
        }
    }

    func resetCustomMenuBarIcon() {
        if let old = customMenuBarIconPath { try? FileManager.default.removeItem(atPath: old) }
        UserDefaults.standard.removeObject(forKey: Self.customIconPathDefaultsKey)
        cachedCustomMenuBarIcon = nil
        customMenuBarIconPath = nil
        customMenuBarIconError = nil
        applyDisplay(style: lastDisplayedStyle, menuBarText: lastDisplayedText)
    }

    // 多 AI 模型持久化配置（按顺序执行，前一个失败时自动降级到下一个已启用模型）
    @Published var aiProfiles: [EditableAiModelProfile] = []
    @Published var triggerConfig: TriggerConfig = TriggerConfig()
    @Published var captureMode: CaptureMode = .activeWindow
    @Published var enableCache: Bool = true
    @Published private(set) var customRegionQuartz: CGRect?

    // Phase 2：Chrome 插件本地桥接状态
    @Published var localBridgeEnabled: Bool = true
    @Published var localBridgePort: UInt16 = 17653
    @Published private(set) var localBridgeToken: String = ""
    @Published private(set) var bridgeRunning: Bool = false
    @Published private(set) var chromeConnected: Bool = false
    @Published private(set) var lastChromePageTitle: String = ""
    @Published private(set) var bridgeStatusMessage: String?

    // 实时识别与历史状态
    @Published private(set) var latestRecord: QuestionRecord?
    @Published private(set) var historyRecords: [QuestionRecord] = []
    @Published var selectedRecordId: Int64?
    @Published var historySearchQuery: String = "" {
        didSet { reloadHistory() }
    }
    @Published var favoritesOnly: Bool = false {
        didSet { reloadHistory() }
    }

    @Published private(set) var lastTriggerSummary: String = "尚未触发"
    @Published private(set) var lastCaptureSummary: String = "—"
    @Published private(set) var lastRecognizedText: String = ""
    @Published private(set) var lastSourceApp: String?
    @Published private(set) var lastErrorMessage: String?

    // 多模型连通性测试与保存反馈
    @Published private(set) var testingProfileIds: Set<String> = []
    @Published private(set) var profileTestFeedback: [String: ModelConnectionFeedback] = [:]
    @Published private(set) var configSavedToast: String?

    let permissions = PermissionsManager()

    private let engine: QuestionEngine?
    private let triggerMonitor = MouseTriggerMonitor()
    private let captureService = ScreenCaptureService()
    private let ocrService = VisionOCRService()
    private let regionSelector = RegionSelectorController()
    private let notchOverlay = NotchOverlayController()

    private var statusItem: NSStatusItem?
    private var bridgeStatusTimer: Timer?
    private var spinnerTimer: Timer?
    private var spinnerStep: Int = 0
    private var lastDisplayedStyle: MenuBarBadgeStyle = .idle
    private var lastDisplayedText: String = "0"
    private var isBootstrapping: Bool = true
    private var hasStartedServices: Bool = false
    private var lastSavedApiKeys: [String: String] = [:]

    private init() {
        self.health = coreHealthCheck()
        let dataDir = Self.resolveAppDataDirectory()
        do {
            self.engine = try QuestionEngine(dataDir: dataDir.path)
        } catch {
            self.engine = nil
            self.lastErrorMessage = "初始化 Rust 核心引擎失败：\(error.localizedDescription)"
        }

        loadPersistedConfigOnly()
        notchOverlay.isEnabled = notchEffectEnabled
        notchOverlay.autoFadeSeconds = notchAutoFadeSeconds
        notchOverlay.accentColor = highlightAccentNSColor
        notchStatusSummary = notchOverlay.refreshGeometryOnly().statusSummary
        isBootstrapping = false
        reloadHistory()
    }

    func startServicesIfNeeded() {
        guard !hasStartedServices else { return }
        hasStartedServices = true

        startTriggerMonitoring()
        syncBridgeLifecycle()
        startBridgeStatusRefreshTimer()
        loadApiKeysAsync()
    }

    private func loadApiKeysAsync() {
        let profileIds = aiProfiles.map(\.id)
        Task {
            let loadedMap: [String: String] = await Task.detached(priority: .userInitiated) {
                var result: [String: String] = [:]
                for id in profileIds {
                    let val = KeychainStore.loadApiKey(forProfileId: id)
                    if !val.isEmpty {
                        result[id] = val
                    }
                }
                return result
            }.value

            for idx in self.aiProfiles.indices {
                let id = self.aiProfiles[idx].id
                if let key = loadedMap[id], !key.isEmpty, self.aiProfiles[idx].apiKey.isEmpty {
                    self.aiProfiles[idx].apiKey = key
                    self.lastSavedApiKeys[id] = key
                }
            }
            self.syncRuntimeApiKeysToEngine()
        }
    }

    func attachStatusItem(_ item: NSStatusItem) {
        self.statusItem = item
        if let button = item.button {
            button.imagePosition = .noImage
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .medium)
        }
        if let latest = latestRecord {
            applyRecordDisplay(latest)
        } else {
            applyIdleOrPausedDisplay()
        }
    }

    func clearMenuBarDisplay() {
        applyIdleOrPausedDisplay()
    }

    private func applyIdleOrPausedDisplay() {
        if triggerConfig.enabled {
            applyDisplay(style: .idle, menuBarText: "0")
        } else {
            applyDisplay(style: .paused, menuBarText: "-")
        }
    }

    func shutdown() {
        stopSpinnerAnimation()
        notchOverlay.hide(animated: false)
        bridgeStatusTimer?.invalidate()
        bridgeStatusTimer = nil
        engine?.stopLocalBridge()
        permissions.stopAutoRefresh()
        triggerMonitor.stop()
    }

    func toggleTriggerEnabled() {
        triggerConfig.enabled.toggle()
        applyRuntimeTriggerConfigAndPersist()
    }

    func applyRuntimeTriggerConfigAndPersist() {
        triggerMonitor.config = triggerConfig
        if !triggerConfig.enabled && !isRecognizing {
            applyDisplay(style: .paused, menuBarText: "-")
        } else if triggerConfig.enabled && !isRecognizing && latestRecord == nil {
            applyDisplay(style: .idle, menuBarText: "0")
        }
        persistConfig(showToast: false)
    }

    // MARK: - 多 AI 模型管理

    func addAiProfilePreset(name: String, baseUrl: String, model: String) {
        let indexLabel = aiProfiles.count + 1
        let finalName = name.isEmpty ? "备选模型 \(indexLabel)" : name
        let profile = EditableAiModelProfile(
            name: finalName,
            enabled: true,
            baseUrl: baseUrl,
            model: model,
            systemPrompt: "",
            timeoutSecs: 30,
            temperature: 0.1,
            apiKey: ""
        )
        aiProfiles.append(profile)
        persistConfig(showToast: false)
    }

    func moveAiProfile(id: String, offset: Int) {
        guard let idx = aiProfiles.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard target >= 0 && target < aiProfiles.count else { return }
        aiProfiles.swapAt(idx, target)
        persistConfig(showToast: false)
    }

    func deleteAiProfile(id: String) {
        guard aiProfiles.count > 1 else { return }
        aiProfiles.removeAll { $0.id == id }
        profileTestFeedback.removeValue(forKey: id)
        lastSavedApiKeys.removeValue(forKey: id)
        Task.detached(priority: .utility) {
            _ = KeychainStore.deleteApiKey(forProfileId: id)
        }
        persistConfig(showToast: false)
    }

    func testAiProfileConnection(id: String) {
        guard let engine,
              let profile = aiProfiles.first(where: { $0.id == id }),
              !testingProfileIds.contains(id)
        else { return }

        persistConfig(showToast: false)
        testingProfileIds.insert(id)
        profileTestFeedback[id] = ModelConnectionFeedback(ok: true, message: "正在测试连接…")

        let cfgSnapshot = profile.toAiModelConfig()
        let keySnapshot = profile.apiKey

        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try engine.testAiConnection(aiConfig: cfgSnapshot, apiKey: keySnapshot)
                }.value
                self.profileTestFeedback[id] = ModelConnectionFeedback(
                    ok: result.ok,
                    message: "\(result.message) · 回复：\(result.modelReply)"
                )
            } catch {
                self.profileTestFeedback[id] = ModelConnectionFeedback(
                    ok: false,
                    message: error.localizedDescription
                )
            }
            self.testingProfileIds.remove(id)
        }
    }

    private func syncRuntimeApiKeysToEngine() {
        guard let engine else { return }
        var map: [String: String] = [:]
        for profile in aiProfiles {
            map[profile.id] = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        engine.setRuntimeApiKeys(apiKeys: map)
        if let primary = aiProfiles.first(where: { $0.enabled }) ?? aiProfiles.first {
            engine.setRuntimeApiKey(apiKey: primary.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func persistConfig(showToast: Bool = true, restartBridge: Bool = false) {
        guard !isBootstrapping else { return }

        if aiProfiles.isEmpty {
            aiProfiles = [
                EditableAiModelProfile(
                    id: "default",
                    name: "主力模型（DeepSeek）",
                    enabled: true,
                    baseUrl: "https://api.deepseek.com",
                    model: "deepseek-chat"
                )
            ]
        }

        syncRuntimeApiKeysToEngine()

        // 仅将有变更的 API Key 异步写入各自独立的 macOS Keychain 条目
        var keysToSave: [(id: String, key: String)] = []
        for profile in aiProfiles {
            let trimmed = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if lastSavedApiKeys[profile.id] != trimmed {
                lastSavedApiKeys[profile.id] = trimmed
                keysToSave.append((profile.id, trimmed))
            }
        }
        if !keysToSave.isEmpty {
            Task.detached(priority: .utility) {
                for entry in keysToSave {
                    _ = KeychainStore.saveApiKey(entry.key, forProfileId: entry.id)
                }
            }
        }

        triggerMonitor.config = triggerConfig

        guard let engine else { return }
        let safePort = localBridgePort >= 1024 ? localBridgePort : 17653
        let coreProfiles = aiProfiles.map { $0.toCoreProfile() }
        let primaryAi = (aiProfiles.first(where: { $0.enabled }) ?? aiProfiles.first)?.toAiModelConfig()
            ?? defaultAppConfig().ai

        let appConfig = AppConfig(
            ai: primaryAi,
            aiProfiles: coreProfiles,
            triggerEnabled: triggerConfig.enabled,
            clickTriggerEnabled: triggerConfig.clickEnabled,
            triggerButton: triggerConfig.button.rawValue,
            triggerClicks: UInt32(triggerConfig.requiredClicks),
            triggerMaxDistancePx: triggerConfig.maxDistancePx,
            triggerMaxIntervalMs: UInt32(triggerConfig.maxIntervalMs),
            triggerCooldownMs: UInt32(triggerConfig.cooldownMs),
            gestureTriggerEnabled: triggerConfig.gestureEnabled,
            gestureTypes: MouseGestureType.allCases
                .filter { triggerConfig.enabledGestures.contains($0) }
                .map(\.rawValue),
            gestureMinSizePx: triggerConfig.gestureMinSizePx,
            gestureMaxDurationMs: UInt32(triggerConfig.gestureMaxDurationMs),
            captureMode: captureMode.rawValue,
            enableCache: enableCache,
            customRegionX: customRegionQuartz.map { Double($0.origin.x) },
            customRegionY: customRegionQuartz.map { Double($0.origin.y) },
            customRegionW: customRegionQuartz.map { Double($0.size.width) },
            customRegionH: customRegionQuartz.map { Double($0.size.height) },
            localBridgeEnabled: localBridgeEnabled,
            localBridgePort: safePort,
            localBridgeToken: localBridgeToken
        )

        do {
            try engine.saveConfig(config: appConfig)
            if restartBridge {
                syncBridgeLifecycle()
            }
            if showToast {
                configSavedToast = "配置已保存（各模型 API Key 已加密存入 macOS Keychain）"
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if self.configSavedToast?.hasPrefix("配置已保存") == true {
                        self.configSavedToast = nil
                    }
                }
            }
        } catch {
            lastErrorMessage = "保存配置失败：\(error.localizedDescription)"
        }
    }

    func syncBridgeLifecycle() {
        guard let engine else { return }
        syncRuntimeApiKeysToEngine()

        if localBridgeEnabled {
            let adapter = LocalBridgeAdapter(appState: self, ocrService: ocrService)
            do {
                let status = try engine.startLocalBridge(delegate: adapter)
                applyBridgeStatus(status)
                bridgeStatusMessage = "本地服务已监听 127.0.0.1:\(status.port)"
            } catch {
                bridgeRunning = false
                bridgeStatusMessage = error.localizedDescription
            }
        } else {
            engine.stopLocalBridge()
            let status = engine.getBridgeStatus()
            applyBridgeStatus(status)
            bridgeStatusMessage = "本地桥接服务已关闭"
        }
    }

    func regenerateBridgeToken() {
        guard let engine else { return }
        do {
            let newToken = try engine.regenerateBridgeToken()
            localBridgeToken = newToken
            bridgeStatusMessage = "已重置本地 Token，请重新粘贴到 Chrome 插件"
        } catch {
            bridgeStatusMessage = "重置 Token 失败：\(error.localizedDescription)"
        }
    }

    func copyBridgeTokenToPasteboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(localBridgeToken, forType: .string)
        bridgeStatusMessage = "已复制本地 Token，可直接粘贴到 Chrome 插件"
    }

    func exportAndRevealChromeExtension() {
        let fm = FileManager.default
        let bundledDir = Bundle.main.resourceURL?.appendingPathComponent("chrome-extension", isDirectory: true)
        let devFallbackDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("extension", isDirectory: true)

        let sourceDir: URL?
        if let bundledDir, fm.fileExists(atPath: bundledDir.path) {
            sourceDir = bundledDir
        } else if fm.fileExists(atPath: devFallbackDir.path) {
            sourceDir = devFallbackDir
        } else {
            sourceDir = nil
        }

        guard let sourceDir else {
            bridgeStatusMessage = "未找到内置 Chrome 插件资源，请使用安装包中的「Chrome插件」目录。"
            return
        }

        let targetDir = Self.resolveAppDataDirectory()
            .appendingPathComponent("chrome-extension", isDirectory: true)

        do {
            try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: targetDir.path) {
                try fm.removeItem(at: targetDir)
            }
            try fm.copyItem(at: sourceDir, to: targetDir)

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(targetDir.path, forType: .string)
            NSWorkspace.shared.activateFileViewerSelecting([targetDir])
            bridgeStatusMessage = "已导出并在 Finder 打开插件目录（路径已复制）：\(targetDir.path)"
        } catch {
            bridgeStatusMessage = "导出 Chrome 插件目录失败：\(error.localizedDescription)"
        }
    }

    func refreshBridgeStatus() {
        guard let engine else { return }
        applyBridgeStatus(engine.getBridgeStatus())
    }

    func handleBridgeSolvingStarted(sourceLabel: String, modeLabel: String) {
        isRecognizing = true
        lastErrorMessage = nil
        lastSourceApp = sourceLabel
        lastTriggerSummary = "\(modeLabel) (\(Self.timeFormatter.string(from: Date())))"
        lastCaptureSummary = sourceLabel
        applyDisplay(style: .loading, menuBarText: "…")
    }

    func handleBridgeRecordSolved(record: QuestionRecord, modeLabel: String) {
        isRecognizing = false
        lastErrorMessage = nil
        latestRecord = record
        lastRecognizedText = record.recognizedQuestion
        lastCaptureSummary = "\(modeLabel) · \(record.sourceApp ?? "Chrome")"
        selectedRecordId = record.id
        applyRecordDisplay(record)
        reloadHistory()
        refreshBridgeStatus()
    }

    func handleBridgeError(message: String) {
        isRecognizing = false
        lastErrorMessage = message
        applyDisplay(style: .error("!"), menuBarText: "!")
        refreshBridgeStatus()
    }

    func handleChromeHeartbeat(pageTitle: String, pageUrl: String) {
        if !pageTitle.isEmpty {
            lastChromePageTitle = pageTitle
        } else if !pageUrl.isEmpty {
            lastChromePageTitle = pageUrl
        }
        refreshBridgeStatus()
    }

    func startRegionSelection() {
        regionSelector.beginSelection { [weak self] rect in
            guard let self else { return }
            if let rect {
                self.customRegionQuartz = rect
                self.captureMode = .customRegion
                self.lastErrorMessage = nil
                self.persistConfig(showToast: false)
            }
        }
    }

    func triggerManualCaptureAndSolve(forceRefresh: Bool = false) {
        Task {
            await runFullPipeline(triggerContext: nil, triggerLabel: "手动触发识别", forceRefresh: forceRefresh)
        }
    }

    func reSolveLatestQuestion() {
        guard !lastRecognizedText.isEmpty, !isRecognizing else { return }
        Task {
            await solveRecognizedText(
                ocrText: lastRecognizedText,
                sourceApp: lastSourceApp,
                forceRefresh: true
            )
        }
    }

    func reloadHistory() {
        guard let engine else { return }
        let query = historySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let items = try engine.listHistory(
                limit: 200,
                offset: 0,
                searchQuery: query.isEmpty ? nil : query,
                favoritesOnly: favoritesOnly
            )
            historyRecords = items
            if selectedRecordId == nil || !items.contains(where: { $0.id == selectedRecordId }) {
                selectedRecordId = items.first?.id
            }
        } catch {
            lastErrorMessage = "读取历史记录失败：\(error.localizedDescription)"
        }
    }

    func toggleFavorite(record: QuestionRecord) {
        guard let engine else { return }
        let newValue = !record.isFavorite
        do {
            try engine.setFavorite(id: record.id, isFavorite: newValue)
            if latestRecord?.id == record.id {
                latestRecord = QuestionRecord(
                    id: record.id,
                    questionHash: record.questionHash,
                    questionType: record.questionType,
                    recognizedQuestion: record.recognizedQuestion,
                    extractedQuestion: record.extractedQuestion,
                    dockLabel: record.dockLabel,
                    menuBarLabel: record.menuBarLabel,
                    explanation: record.explanation,
                    modelUsed: record.modelUsed,
                    sourceApp: record.sourceApp,
                    fromCache: record.fromCache,
                    isFavorite: newValue,
                    createdAtEpochMs: record.createdAtEpochMs
                )
            }
            reloadHistory()
        } catch {
            lastErrorMessage = "更新收藏状态失败：\(error.localizedDescription)"
        }
    }

    func deleteRecord(_ record: QuestionRecord) {
        guard let engine else { return }
        do {
            try engine.deleteHistoryItem(id: record.id)
            reloadHistory()
        } catch {
            lastErrorMessage = "删除记录失败：\(error.localizedDescription)"
        }
    }

    func clearHistory(keepFavorites: Bool) {
        guard let engine else { return }
        do {
            _ = try engine.clearHistory(keepFavorites: keepFavorites)
            reloadHistory()
        } catch {
            lastErrorMessage = "清空历史失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 顶部菜单栏显示渲染

    func setMenuBarDisplayMode(_ mode: MenuBarDisplayMode) {
        menuBarDisplayMode = mode
    }

    func toggleNotchEffectEnabled() {
        notchEffectEnabled.toggle()
    }

    func refreshNotchGeometryStatus() {
        notchStatusSummary = notchOverlay.refreshGeometryOnly().statusSummary
    }

    func applyDisplay(style: MenuBarBadgeStyle, menuBarText: String) {
        stopSpinnerAnimation()
        let trimmed = menuBarText.trimmingCharacters(in: .whitespacesAndNewlines)
        lastDisplayedStyle = style
        lastDisplayedText = trimmed
        currentMenuBarText = trimmed
        syncNotchOverlay(for: style, text: trimmed)

        guard let button = statusItem?.button else { return }
        button.appearsDisabled = false

        switch style {
        case .idle where customMenuBarIcon != nil:
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = customMenuBarIcon
            button.appearsDisabled = false
            button.toolTip = "QuestionTools · 监听中（点击打开设置）"

        case .paused where customMenuBarIcon != nil:
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = customMenuBarIcon
            button.appearsDisabled = true
            button.toolTip = "QuestionTools · 已暂停监听（点击打开设置）"

        case .idle:
            switch menuBarDisplayMode {
            case .gesture:
                button.title = ""
                button.imagePosition = .imageOnly
                button.image = MenuBarIconRenderer.handGestureImage(forDigits: [0])
            case .circle:
                button.title = ""
                button.imagePosition = .imageOnly
                button.image = MenuBarIconRenderer.circleSectorImage(litSectors: [], totalSectors: 4)
            case .numeric:
                button.image = nil
                button.imagePosition = .noImage
                button.title = trimmed.isEmpty ? "0" : trimmed
            }
            button.toolTip = "QuestionTools · 连点监听中（点击打开管理菜单）"

        case .paused:
            button.image = nil
            button.imagePosition = .noImage
            button.title = trimmed.isEmpty ? "-" : trimmed
            button.toolTip = "QuestionTools · 已暂停连点监听（点击恢复或管理）"

        case .loading:
            button.title = ""
            button.imagePosition = .imageOnly
            spinnerStep = 0
            button.image = MenuBarIconRenderer.spinnerFrame(at: 0)
            button.toolTip = "QuestionTools · 正在识别题目…"
            startSpinnerAnimation()

        case let .answer(label, kind):
            let displayCode = trimmed.isEmpty ? label : trimmed
            switch menuBarDisplayMode {
            case .gesture:
                if kind != .shortAnswer, let digits = Self.parseDigits(displayCode, maxDigit: 5) {
                    button.title = ""
                    button.imagePosition = .imageOnly
                    button.image = MenuBarIconRenderer.handGestureImage(forDigits: digits)
                } else {
                    button.image = nil
                    button.imagePosition = .noImage
                    button.title = displayCode.isEmpty ? "0" : displayCode
                }

            case .circle:
                let accent = highlightAccentNSColor
                if kind == .trueFalse {
                    // 判断题：正确 = 高亮满圆，错误 = 高亮半圆（2 等分亮半圆）
                    if displayCode == "1" {
                        button.title = ""
                        button.imagePosition = .imageOnly
                        button.image = MenuBarIconRenderer.circleSectorImage(
                            litSectors: [1, 2],
                            totalSectors: 2,
                            isSolidFull: true,
                            accentColor: accent
                        )
                    } else if displayCode == "2" {
                        button.title = ""
                        button.imagePosition = .imageOnly
                        button.image = MenuBarIconRenderer.circleSectorImage(
                            litSectors: [1],
                            totalSectors: 2,
                            isSolidFull: false,
                            accentColor: accent
                        )
                    } else {
                        button.image = nil
                        button.imagePosition = .noImage
                        button.title = displayCode
                    }
                } else if kind != .shortAnswer, let digits = Self.parseDigits(displayCode, maxDigit: 6) {
                    // 单选 / 多选：一个圆按选项均分（常规 4 等分，含 E/F 时自动 5/6 等分），选哪个区域就高亮哪个
                    let totalSectors = max(4, digits.max() ?? 4)
                    button.title = ""
                    button.imagePosition = .imageOnly
                    button.image = MenuBarIconRenderer.circleSectorImage(
                        litSectors: digits,
                        totalSectors: totalSectors,
                        isSolidFull: false,
                        accentColor: accent
                    )
                } else {
                    button.image = nil
                    button.imagePosition = .noImage
                    button.title = displayCode.isEmpty ? "0" : displayCode
                }

            case .numeric:
                button.image = nil
                button.imagePosition = .noImage
                button.title = displayCode.isEmpty ? "0" : displayCode
            }
            button.toolTip = "QuestionTools · \(latestRecord?.menuBarLabel ?? displayCode)（点击查看完整解析）"

        case .error:
            button.image = nil
            button.imagePosition = .noImage
            button.title = trimmed.isEmpty ? "!" : trimmed
            button.toolTip = "QuestionTools · \(lastErrorMessage ?? trimmed)"
        }
    }

    private func syncNotchOverlay(for style: MenuBarBadgeStyle, text: String) {
        guard notchEffectEnabled else {
            notchOverlay.hide(animated: false)
            return
        }
        switch style {
        case .idle, .paused:
            notchOverlay.hide(animated: true)

        case .loading:
            notchOverlay.show(.loading)

        case let .answer(label, kind):
            let code = text.isEmpty ? label : text
            if kind == .shortAnswer {
                notchOverlay.show(.shortAnswer(text: code.isEmpty ? "简" : code))
            } else if kind == .trueFalse {
                if code == "1" {
                    notchOverlay.show(.segments(litSectors: [1], totalSectors: 2, isSolidFull: false))
                } else if code == "2" {
                    notchOverlay.show(.segments(litSectors: [2], totalSectors: 2, isSolidFull: false))
                } else {
                    notchOverlay.hide(animated: true)
                }
            } else if let digits = Self.parseDigits(code, maxDigit: 6) {
                let total = max(4, digits.max() ?? 4)
                notchOverlay.show(.segments(litSectors: digits, totalSectors: total, isSolidFull: false))
            } else {
                notchOverlay.show(.shortAnswer(text: code))
            }

        case .error:
            notchOverlay.show(.error)
        }
    }

    private static func parseDigits(_ text: String, maxDigit: Int) -> [Int]? {
        guard !text.isEmpty else { return nil }
        var digits: [Int] = []
        for ch in text {
            guard let n = ch.wholeNumberValue, (1...maxDigit).contains(n) else {
                return nil
            }
            digits.append(n)
        }
        return digits.isEmpty ? nil : digits
    }

    private func startSpinnerAnimation() {
        stopSpinnerAnimation()
        let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let button = self.statusItem?.button else { return }
                self.spinnerStep = (self.spinnerStep + 1) % MenuBarIconRenderer.spinnerFrameCount
                button.image = MenuBarIconRenderer.spinnerFrame(at: self.spinnerStep)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinnerTimer = timer
    }

    private func stopSpinnerAnimation() {
        spinnerTimer?.invalidate()
        spinnerTimer = nil
    }

    private func applyBridgeStatus(_ status: BridgeStatus) {
        if bridgeRunning != status.running {
            bridgeRunning = status.running
        }
        if localBridgePort != status.port {
            localBridgePort = status.port
        }
        if localBridgeToken != status.token {
            localBridgeToken = status.token
        }
        if chromeConnected != status.chromeConnected {
            chromeConnected = status.chromeConnected
        }
    }

    private func startBridgeStatusRefreshTimer() {
        bridgeStatusTimer?.invalidate()
        bridgeStatusTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshBridgeStatus()
            }
        }
    }

    private func applyRecordDisplay(_ record: QuestionRecord) {
        let kind = record.questionType.formatterKind
        let compactLabel = MenuBarAnswerFormatter.formatStealthLabel(
            kind: kind,
            dockLabel: record.dockLabel,
            menuBarLabel: record.menuBarLabel
        )
        applyDisplay(
            style: .answer(label: compactLabel, kind: kind),
            menuBarText: compactLabel
        )
    }

    private func loadPersistedConfigOnly() {
        guard let engine else { return }
        let cfg = engine.getConfig()
        if cfg.aiProfiles.isEmpty {
            aiProfiles = [
                EditableAiModelProfile(
                    id: "default",
                    name: "主力模型",
                    enabled: true,
                    baseUrl: cfg.ai.baseUrl,
                    model: cfg.ai.model,
                    systemPrompt: cfg.ai.systemPrompt,
                    timeoutSecs: cfg.ai.timeoutSecs,
                    temperature: cfg.ai.temperature
                )
            ]
        } else {
            aiProfiles = cfg.aiProfiles.map { EditableAiModelProfile(profile: $0) }
        }

        let parsedGestures = Set(cfg.gestureTypes.compactMap { MouseGestureType(rawValue: $0) })
        triggerConfig = TriggerConfig(
            enabled: cfg.triggerEnabled,
            clickEnabled: cfg.clickTriggerEnabled,
            button: TriggerMouseButton(rawValue: cfg.triggerButton) ?? .left,
            requiredClicks: Int(cfg.triggerClicks),
            maxDistancePx: cfg.triggerMaxDistancePx,
            maxIntervalMs: Int(cfg.triggerMaxIntervalMs),
            cooldownMs: Int(cfg.triggerCooldownMs),
            gestureEnabled: cfg.gestureTriggerEnabled,
            enabledGestures: parsedGestures.isEmpty ? [.circle, .star] : parsedGestures,
            gestureMinSizePx: cfg.gestureMinSizePx,
            gestureMaxDurationMs: Int(cfg.gestureMaxDurationMs),
            ignoreOwnApp: true
        )
        captureMode = CaptureMode(rawValue: cfg.captureMode) ?? .activeWindow
        enableCache = cfg.enableCache
        localBridgeEnabled = cfg.localBridgeEnabled
        localBridgePort = cfg.localBridgePort
        localBridgeToken = cfg.localBridgeToken

        if let x = cfg.customRegionX,
           let y = cfg.customRegionY,
           let w = cfg.customRegionW,
           let h = cfg.customRegionH,
           w >= 20, h >= 20
        {
            customRegionQuartz = CGRect(x: x, y: y, width: w, height: h)
        }
    }

    private func startTriggerMonitoring() {
        triggerMonitor.config = triggerConfig
        triggerMonitor.start { [weak self] context in
            guard let self else { return }
            Task { @MainActor in
                await self.handleGlobalTriggerWithChromeCoordination(context)
            }
        }
    }

    private func handleGlobalTriggerWithChromeCoordination(_ context: TriggerEventContext) async {
        if let bundleID = context.frontmostBundleID,
           Self.chromiumBundleIDs.contains(bundleID),
           let engine,
           localBridgeEnabled,
           bridgeRunning,
           engine.isChromeExtensionActive(maxAgeSecs: 35)
        {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if isRecognizing || engine.hasRecentChromeTrigger(windowMs: 1400) {
                return
            }
        }

        let appLabel = context.frontmostAppName ?? "活跃应用"
        let label = "\(context.triggerKind.displayLabel) @ \(appLabel)"
        await runFullPipeline(triggerContext: context, triggerLabel: label, forceRefresh: false)
    }

    private func runFullPipeline(
        triggerContext: TriggerEventContext?,
        triggerLabel: String,
        forceRefresh: Bool
    ) async {
        guard !isRecognizing else { return }

        isRecognizing = true
        lastErrorMessage = nil
        lastTriggerSummary = "\(triggerLabel) (\(Self.timeFormatter.string(from: Date())))"
        lastSourceApp = triggerContext?.frontmostAppName
        engine?.notifySolvingStarted(mode: "macos_sync")
        applyDisplay(style: .loading, menuBarText: "…")

        do {
            let frame = try await captureService.capture(
                mode: captureMode,
                triggerContext: triggerContext,
                customRegionQuartz: customRegionQuartz
            )
            let ocr = try await ocrService.recognizeText(from: frame.image)

            lastCaptureSummary = "\(frame.sourceDescription) · 截屏 \(frame.captureDurationMs)ms / OCR \(ocr.durationMs)ms"
            lastRecognizedText = ocr.cleanedText

            if ocr.cleanedText.isEmpty {
                isRecognizing = false
                let msg = "当前画面未识别出有效文字，请确认窗口内容清晰或重新框选区域。"
                lastErrorMessage = msg
                engine?.notifySolvingError(message: msg)
                applyDisplay(style: .error("?"), menuBarText: "?")
                return
            }

            isRecognizing = false
            await solveRecognizedText(
                ocrText: ocr.cleanedText,
                sourceApp: triggerContext?.frontmostAppName ?? frame.sourceDescription,
                forceRefresh: forceRefresh
            )
        } catch {
            isRecognizing = false
            lastErrorMessage = error.localizedDescription
            engine?.notifySolvingError(message: error.localizedDescription)
            applyDisplay(style: .error("!"), menuBarText: "!")
        }
    }

    private func solveRecognizedText(
        ocrText: String,
        sourceApp: String?,
        forceRefresh: Bool
    ) async {
        guard let engine else {
            lastErrorMessage = "Rust 核心引擎不可用"
            applyDisplay(style: .error("!"), menuBarText: "!")
            return
        }

        let enabledProfiles = aiProfiles.filter(\.enabled)
        if enabledProfiles.isEmpty {
            let msg = "当前没有已启用的 AI 模型。请前往「AI 模型」页面至少启用一个模型。"
            lastErrorMessage = msg
            engine.notifySolvingError(message: msg)
            applyDisplay(style: .error("!"), menuBarText: "!")
            return
        }

        let hasAnyCallableModel = enabledProfiles.contains {
            !$0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.isLocalEndpoint
        }
        if !hasAnyCallableModel {
            let msg = "OCR 已完成，但已启用的 AI 模型均未填写 API Key。请前往「AI 模型」页面填写 API Key。"
            lastErrorMessage = msg
            engine.notifySolvingError(message: msg)
            applyDisplay(style: .error("!"), menuBarText: "!")
            return
        }

        syncRuntimeApiKeysToEngine()
        let primaryKey = enabledProfiles.first?.apiKey.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        isRecognizing = true
        lastErrorMessage = nil
        engine.notifySolvingStarted(mode: "macos_sync")
        applyDisplay(style: .loading, menuBarText: "…")

        let request = SolveQuestionRequest(
            rawOcrText: ocrText,
            sourceApp: sourceApp,
            apiKey: primaryKey,
            forceRefresh: forceRefresh
        )

        do {
            let record = try await Task.detached(priority: .userInitiated) {
                try engine.solveQuestion(request: request)
            }.value
            isRecognizing = false
            latestRecord = record
            lastRecognizedText = record.recognizedQuestion
            selectedRecordId = record.id
            applyRecordDisplay(record)
            reloadHistory()
        } catch {
            isRecognizing = false
            lastErrorMessage = error.localizedDescription
            engine.notifySolvingError(message: error.localizedDescription)
            applyDisplay(style: .error("!"), menuBarText: "!")
        }
    }

    private static func resolveAppDataDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".question-tools")
        return base.appendingPathComponent("QuestionTools", isDirectory: true)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
