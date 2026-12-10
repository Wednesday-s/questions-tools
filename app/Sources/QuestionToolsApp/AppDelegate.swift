import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStandardMainMenu()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusMenu.delegate = self
        item.menu = statusMenu
        self.statusItem = item

        AppState.shared.startServicesIfNeeded()
        AppState.shared.attachStatusItem(item)
        AppState.shared.permissions.startAutoRefresh()

        DispatchQueue.main.async { [weak self] in
            self?.bringMainWindowToFront(switchTab: nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.shutdown()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppState.shared.permissions.refresh()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bringMainWindowToFront(switchTab: nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = AppState.shared

        let statusText = state.triggerConfig.enabled ? "连点监听中" : "已暂停监听"
        let chromeSuffix = state.chromeConnected ? " · Chrome 插件在线" : ""
        let appHeader = NSMenuItem(
            title: "QuestionTools · \(statusText)\(chromeSuffix)",
            action: nil,
            keyEquivalent: ""
        )
        appHeader.isEnabled = false
        menu.addItem(appHeader)

        if let record = state.latestRecord {
            menu.addItem(NSMenuItem.separator())
            let header = NSMenuItem(
                title: "最新结论：\(record.menuBarLabel)（\(record.questionType.displayName)\(record.fromCache ? " · 缓存" : "")）",
                action: #selector(openHistory),
                keyEquivalent: ""
            )
            header.target = self
            menu.addItem(header)

            let qText = (record.extractedQuestion.isEmpty ? record.recognizedQuestion : record.extractedQuestion)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !qText.isEmpty {
                let qPreview = NSMenuItem(
                    title: "题目：\(String(qText.prefix(34)))\(qText.count > 34 ? "…" : "")",
                    action: #selector(openHistory),
                    keyEquivalent: ""
                )
                qPreview.target = self
                menu.addItem(qPreview)
            }

            let snippet = record.explanation
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !snippet.isEmpty {
                let preview = NSMenuItem(
                    title: "解析：\(String(snippet.prefix(34)))\(snippet.count > 34 ? "…" : "")",
                    action: #selector(openHistory),
                    keyEquivalent: ""
                )
                preview.target = self
                menu.addItem(preview)
            }

            let idleSymbol: String
            switch state.menuBarDisplayMode {
            case .gesture: idleSymbol = "✊"
            case .circle: idleSymbol = "○"
            case .numeric: idleSymbol = "0"
            }
            let clearBadgeItem = NSMenuItem(title: "恢复待机显示（\(idleSymbol)）", action: #selector(clearMenuBarAnswer), keyEquivalent: "")
            clearBadgeItem.target = self
            menu.addItem(clearBadgeItem)
        } else if let err = state.lastErrorMessage {
            menu.addItem(NSMenuItem.separator())
            let errItem = NSMenuItem(title: "状态异常：\(String(err.prefix(38)))", action: #selector(openAiModels), keyEquivalent: "")
            errItem.target = self
            menu.addItem(errItem)
        }

        menu.addItem(NSMenuItem.separator())

        let isWindowVisible = mainWindow?.isVisible == true
        let openHistoryItem = NSMenuItem(title: "解析与历史", action: #selector(openHistory), keyEquivalent: "o")
        let aiModelsItem = NSMenuItem(title: "AI 模型与降级配置…", action: #selector(openAiModels), keyEquivalent: ",")
        let chromeItem = NSMenuItem(title: "Chrome 插件协同…", action: #selector(openChromeBridge), keyEquivalent: "")
        let triggerItem = NSMenuItem(title: "触发与菜单栏展示…", action: #selector(openTriggerAndDisplay), keyEquivalent: "")
        let permissionsItem = NSMenuItem(title: "系统权限状态…", action: #selector(openPermissions), keyEquivalent: "")
        let hideWindowItem = NSMenuItem(title: "隐藏主窗口", action: #selector(hideMainWindow), keyEquivalent: "")

        let triggerNowItem = NSMenuItem(title: "立即识别当前窗口", action: #selector(triggerManualSolve), keyEquivalent: "r")
        let reSolveItem = NSMenuItem(title: "重新解析上一题（跳过缓存）", action: #selector(reSolveLatest), keyEquivalent: "")
        reSolveItem.isEnabled = !state.lastRecognizedText.isEmpty && !state.isRecognizing

        let pauseTitle = state.triggerConfig.enabled ? "暂停连点监听" : "恢复连点监听"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "p")

        // 菜单栏显示风格子菜单（三风格一键秒切）
        let styleParent = NSMenuItem(title: "菜单栏显示风格（\(state.menuBarDisplayMode.displayName)）", action: nil, keyEquivalent: "")
        let styleSubmenu = NSMenu()
        for mode in MenuBarDisplayMode.allCases {
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(selectDisplayMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (mode == state.menuBarDisplayMode) ? .on : .off
            styleSubmenu.addItem(item)
        }
        styleParent.submenu = styleSubmenu

        let notchToggleTitle = state.notchEffectEnabled ? "刘海屏微光效果：已开启" : "刘海屏微光效果：已关闭"
        let notchToggleItem = NSMenuItem(title: notchToggleTitle, action: #selector(toggleNotchEffect), keyEquivalent: "")

        let exportExtItem = NSMenuItem(title: "导出并打开 Chrome 插件目录", action: #selector(exportChromeExtension), keyEquivalent: "")
        let quitItem = NSMenuItem(title: "退出 QuestionTools", action: #selector(quitApp), keyEquivalent: "q")

        [
            openHistoryItem, aiModelsItem, chromeItem, triggerItem, permissionsItem,
            hideWindowItem, triggerNowItem, reSolveItem, pauseItem, notchToggleItem, exportExtItem, quitItem
        ].forEach { $0.target = self }

        menu.addItem(openHistoryItem)
        menu.addItem(aiModelsItem)
        menu.addItem(chromeItem)
        menu.addItem(triggerItem)
        menu.addItem(permissionsItem)
        if isWindowVisible {
            menu.addItem(hideWindowItem)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(triggerNowItem)
        menu.addItem(reSolveItem)
        menu.addItem(pauseItem)
        menu.addItem(styleParent)
        menu.addItem(notchToggleItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(exportExtItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(quitItem)
    }

    private func ensureMainWindow() -> NSWindow {
        if let existing = mainWindow {
            return existing
        }

        let rootView = MainWindowView(state: AppState.shared, permissions: AppState.shared.permissions)
            .frame(minWidth: 860, minHeight: 600)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "QuestionTools"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 980, height: 680))
        window.minSize = NSSize(width: 860, height: 600)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self

        self.mainWindow = window
        return window
    }

    private func bringMainWindowToFront(switchTab: AppTab?) {
        if let switchTab {
            AppState.shared.selectedTab = switchTab
        }
        let window = ensureMainWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func setupStandardMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "QuestionTools")
        appMenu.addItem(withTitle: "退出 QuestionTools", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openHistory() {
        bringMainWindowToFront(switchTab: .history)
    }

    @objc private func openAiModels() {
        bringMainWindowToFront(switchTab: .aiModels)
    }

    @objc private func openChromeBridge() {
        bringMainWindowToFront(switchTab: .chromeBridge)
    }

    @objc private func openTriggerAndDisplay() {
        bringMainWindowToFront(switchTab: .triggerAndDisplay)
    }

    @objc private func openPermissions() {
        bringMainWindowToFront(switchTab: .permissions)
    }

    @objc private func hideMainWindow() {
        mainWindow?.orderOut(nil)
    }

    @objc private func clearMenuBarAnswer() {
        AppState.shared.clearMenuBarDisplay()
    }

    @objc private func triggerManualSolve() {
        AppState.shared.triggerManualCaptureAndSolve(forceRefresh: false)
    }

    @objc private func reSolveLatest() {
        AppState.shared.reSolveLatestQuestion()
    }

    @objc private func togglePause() {
        AppState.shared.toggleTriggerEnabled()
    }

    @objc private func selectDisplayMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = MenuBarDisplayMode(rawValue: raw)
        else { return }
        AppState.shared.setMenuBarDisplayMode(mode)
    }

    @objc private func toggleNotchEffect() {
        AppState.shared.toggleNotchEffectEnabled()
    }

    @objc private func exportChromeExtension() {
        AppState.shared.exportAndRevealChromeExtension()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
