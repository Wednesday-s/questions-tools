import AppKit
import Combine
import Foundation
import QuestionToolsCore
import QuestionToolsKit

enum AppTab: String, CaseIterable, Identifiable {
    case history = "解析与历史"
    case settings = "配置与权限"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .history: return "books.vertical"
        case .settings: return "slider.horizontal.3"
        }
    }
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
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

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

    private static let displayModeDefaultsKey = "qt.menuBarDisplayMode"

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

    // 持久化配置（由 Rust ConfigStore 读写）
    @Published var aiConfig: AiModelConfig = defaultAppConfig().ai
    @Published var apiKey: String = ""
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

    // 连通性测试反馈
    @Published private(set) var isTestingConnection: Bool = false
    @Published private(set) var connectionTestFeedback: String?
    @Published private(set) var connectionTestSucceeded: Bool?
    @Published private(set) var configSavedToast: String?

    let permissions = PermissionsManager()

    private let engine: QuestionEngine?
    private let triggerMonitor = MouseTriggerMonitor()
    private let captureService = ScreenCaptureService()
    private let ocrService = VisionOCRService()
    private let regionSelector = RegionSelectorController()

    private var statusItem: NSStatusItem?
    private var bridgeStatusTimer: Timer?
    private var spinnerTimer: Timer?
    private var spinnerStep: Int = 0
    private var lastDisplayedStyle: MenuBarBadgeStyle = .idle
    private var lastDisplayedText: String = "0"
    private var isBootstrapping: Bool = true
    private var hasStartedServices: Bool = false
    private var lastSavedApiKey: String = ""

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
        isBootstrapping = false
        reloadHistory()
    }

    /// 延后到 `applicationDidFinishLaunching` 之后启动事件监听、本地桥接与异步 Keychain 读取，
    /// 避免启动阶段阻塞主线程或弹出 Keychain 授权框导致界面看似卡死。
    func startServicesIfNeeded() {
        guard !hasStartedServices else { return }
        hasStartedServices = true

        startTriggerMonitoring()
        syncBridgeLifecycle()
        startBridgeStatusRefreshTimer()
        loadApiKeyAsync()
    }

    private func loadApiKeyAsync() {
        Task {
            let loadedKey = await Task.detached(priority: .userInitiated) {
                KeychainStore.loadApiKey()
            }.value
            if !loadedKey.isEmpty && self.apiKey.isEmpty {
                self.lastSavedApiKey = loadedKey
                self.apiKey = loadedKey
                self.engine?.setRuntimeApiKey(apiKey: loadedKey)
            }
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

    func persistConfig(showToast: Bool = true, restartBridge: Bool = false) {
        guard !isBootstrapping else { return }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        engine?.setRuntimeApiKey(apiKey: trimmedKey)
        if trimmedKey != lastSavedApiKey {
            lastSavedApiKey = trimmedKey
            let keyToSave = trimmedKey
            Task.detached(priority: .utility) {
                _ = KeychainStore.saveApiKey(keyToSave)
            }
        }
        triggerMonitor.config = triggerConfig

        guard let engine else { return }
        let safePort = localBridgePort >= 1024 ? localBridgePort : 17653
        let appConfig = AppConfig(
            ai: aiConfig,
            triggerEnabled: triggerConfig.enabled,
            triggerButton: triggerConfig.button.rawValue,
            triggerClicks: UInt32(triggerConfig.requiredClicks),
            triggerMaxDistancePx: triggerConfig.maxDistancePx,
            triggerMaxIntervalMs: UInt32(triggerConfig.maxIntervalMs),
            triggerCooldownMs: UInt32(triggerConfig.cooldownMs),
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
                configSavedToast = "配置已保存（API Key 已存入系统 Keychain）"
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
        engine.setRuntimeApiKey(apiKey: apiKey)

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

    /// 将内置在 `.app/Contents/Resources/chrome-extension` 中的 Chrome 扩展导出到普通可访问目录并在 Finder 打开，
    /// 便于用户在 Chrome 的「加载已解压的扩展程序」文件选择器中直接选中（macOS 文件选择器默认无法浏览 .app 内部）。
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

    func applyPreset(baseUrl: String, model: String) {
        aiConfig.baseUrl = baseUrl
        aiConfig.model = model
        persistConfig(showToast: false)
    }

    func testAiConnection() {
        guard let engine, !isTestingConnection else { return }
        persistConfig(showToast: false)
        isTestingConnection = true
        connectionTestFeedback = "正在测试连接…"
        connectionTestSucceeded = nil

        let cfgSnapshot = aiConfig
        let keySnapshot = apiKey

        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try engine.testAiConnection(aiConfig: cfgSnapshot, apiKey: keySnapshot)
                }.value
                self.connectionTestSucceeded = result.ok
                self.connectionTestFeedback = "\(result.message) · 模型回复：\(result.modelReply)"
            } catch {
                self.connectionTestSucceeded = false
                self.connectionTestFeedback = error.localizedDescription
            }
            self.isTestingConnection = false
        }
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

    func toggleMenuBarDisplayMode() {
        menuBarDisplayMode = (menuBarDisplayMode == .gesture) ? .numeric : .gesture
    }

    func applyDisplay(style: MenuBarBadgeStyle, menuBarText: String) {
        stopSpinnerAnimation()
        let trimmed = menuBarText.trimmingCharacters(in: .whitespacesAndNewlines)
        lastDisplayedStyle = style
        lastDisplayedText = trimmed
        currentMenuBarText = trimmed

        guard let button = statusItem?.button else { return }

        switch style {
        case .idle:
            if menuBarDisplayMode == .gesture {
                button.title = ""
                button.imagePosition = .imageOnly
                button.image = MenuBarIconRenderer.handGestureImage(forDigits: [0])
            } else {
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

        case let .answer(label, isShortAnswer):
            let displayCode = trimmed.isEmpty ? label : trimmed
            if !isShortAnswer,
               menuBarDisplayMode == .gesture,
               let digits = Self.parseGestureDigits(displayCode)
            {
                button.title = ""
                button.imagePosition = .imageOnly
                button.image = MenuBarIconRenderer.handGestureImage(forDigits: digits)
            } else {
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

    private static func parseGestureDigits(_ text: String) -> [Int]? {
        guard !text.isEmpty else { return nil }
        var digits: [Int] = []
        for ch in text {
            guard let n = ch.wholeNumberValue, (1...5).contains(n) else {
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
        let isShort = record.questionType == .shortAnswer
        let kind: MenuBarAnswerFormatter.Kind
        switch record.questionType {
        case .singleChoice: kind = .singleChoice
        case .multipleChoice: kind = .multipleChoice
        case .trueFalse: kind = .trueFalse
        case .shortAnswer: kind = .shortAnswer
        case .unknown: kind = .unknown
        }
        let compactLabel = MenuBarAnswerFormatter.formatStealthLabel(
            kind: kind,
            dockLabel: record.dockLabel,
            menuBarLabel: record.menuBarLabel
        )
        applyDisplay(
            style: .answer(compactLabel, isShortAnswer: isShort),
            menuBarText: compactLabel
        )
    }

    private func loadPersistedConfigOnly() {
        guard let engine else { return }
        let cfg = engine.getConfig()
        aiConfig = cfg.ai
        triggerConfig = TriggerConfig(
            enabled: cfg.triggerEnabled,
            button: TriggerMouseButton(rawValue: cfg.triggerButton) ?? .left,
            requiredClicks: Int(cfg.triggerClicks),
            maxDistancePx: cfg.triggerMaxDistancePx,
            maxIntervalMs: Int(cfg.triggerMaxIntervalMs),
            cooldownMs: Int(cfg.triggerCooldownMs),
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

    /// T2.4 双端防冲突协同：
    /// 若当前前台为 Chrome 且插件在线，给予 350ms 优先窗口让 Chrome 插件走「DOM 优先 + 截图回退」；
    /// 若插件已接管则跳过系统截屏；若为插件无法注入的受限页（如 file:// PDF / chrome://），350ms 后由 macOS 自动兜底截屏 OCR。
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
        let label = "\(triggerConfig.button.displayName)连点 \(triggerConfig.requiredClicks) 次 @ \(appLabel)"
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

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedKey.isEmpty {
            let msg = "OCR 已完成，但尚未填写 AI API Key。请前往「配置与权限」填写 DeepSeek/OpenAI Key。"
            lastErrorMessage = msg
            engine.notifySolvingError(message: msg)
            applyDisplay(style: .error("!"), menuBarText: "!")
            return
        }

        isRecognizing = true
        lastErrorMessage = nil
        engine.notifySolvingStarted(mode: "macos_sync")
        applyDisplay(style: .loading, menuBarText: "…")

        let request = SolveQuestionRequest(
            rawOcrText: ocrText,
            sourceApp: sourceApp,
            apiKey: trimmedKey,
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
