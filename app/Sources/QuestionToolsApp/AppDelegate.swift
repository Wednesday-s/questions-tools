import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 彻底隐藏 Dock 图标，以纯顶部菜单栏应用方式运行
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
        // 关闭主窗口后继续常驻顶部菜单栏后台运行
        false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 点击关闭按钮（×）或 ⌘W 时仅隐藏窗口到菜单栏，保留状态以便随时秒开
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

            let idleLabel = state.menuBarDisplayMode == .gesture ? "✊" : "0"
            let clearBadgeItem = NSMenuItem(title: "恢复待机显示（\(idleLabel)）", action: #selector(clearMenuBarAnswer), keyEquivalent: "")
            clearBadgeItem.target = self
            menu.addItem(clearBadgeItem)
        } else if let err = state.lastErrorMessage {
            menu.addItem(NSMenuItem.separator())
            let errItem = NSMenuItem(title: "状态异常：\(String(err.prefix(38)))", action: #selector(openSettings), keyEquivalent: "")
            errItem.target = self
            menu.addItem(errItem)
        }

        menu.addItem(NSMenuItem.separator())

        let isWindowVisible = mainWindow?.isVisible == true
        let openHistoryItem = NSMenuItem(title: "查看完整解析与历史", action: #selector(openHistory), keyEquivalent: "o")
        let settingsItem = NSMenuItem(title: "打开配置与权限…", action: #selector(openSettings), keyEquivalent: ",")
        let hideWindowItem = NSMenuItem(title: "隐藏主窗口", action: #selector(hideMainWindow), keyEquivalent: "")

        let triggerNowItem = NSMenuItem(title: "立即识别当前窗口", action: #selector(triggerManualSolve), keyEquivalent: "r")
        let reSolveItem = NSMenuItem(title: "重新解析上一题（跳过缓存）", action: #selector(reSolveLatest), keyEquivalent: "")
        reSolveItem.isEnabled = !state.lastRecognizedText.isEmpty && !state.isRecognizing

        let pauseTitle = state.triggerConfig.enabled ? "暂停连点监听" : "恢复连点监听"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "p")
        let nextStyleTitle = state.menuBarDisplayMode == .gesture
            ? "切换为极简数字显示（0 / 1234）"
            : "切换为趣味手势显示（✊ / 1~4指）"
        let switchDisplayModeItem = NSMenuItem(title: nextStyleTitle, action: #selector(toggleDisplayMode), keyEquivalent: "")
        let exportExtItem = NSMenuItem(title: "导出并打开 Chrome 插件目录", action: #selector(exportChromeExtension), keyEquivalent: "")
        let quitItem = NSMenuItem(title: "退出 QuestionTools", action: #selector(quitApp), keyEquivalent: "q")

        [openHistoryItem, settingsItem, hideWindowItem, triggerNowItem, reSolveItem, pauseItem, switchDisplayModeItem, exportExtItem, quitItem].forEach {
            $0.target = self
        }

        menu.addItem(openHistoryItem)
        menu.addItem(settingsItem)
        if isWindowVisible {
            menu.addItem(hideWindowItem)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(triggerNowItem)
        menu.addItem(reSolveItem)
        menu.addItem(pauseItem)
        menu.addItem(switchDisplayModeItem)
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
            .frame(minWidth: 780, minHeight: 560)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "QuestionTools"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 920, height: 640))
        window.minSize = NSSize(width: 780, height: 560)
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

    /// 为 LSUIElement / .accessory 应用显式配置标准编辑与窗口快捷键菜单，
    /// 确保设置页输入框内 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⌘W / ⌘Q 全部原生可用。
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

    @objc private func openSettings() {
        bringMainWindowToFront(switchTab: .settings)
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

    @objc private func toggleDisplayMode() {
        AppState.shared.toggleMenuBarDisplayMode()
    }

    @objc private func exportChromeExtension() {
        AppState.shared.exportAndRevealChromeExtension()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
