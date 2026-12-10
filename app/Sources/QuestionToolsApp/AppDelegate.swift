import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = AppState.shared

        if let record = state.latestRecord {
            let header = NSMenuItem(
                title: "最新结论：\(record.menuBarLabel)（\(record.questionType.displayName)\(record.fromCache ? " · 缓存" : "")）",
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)

            let snippet = String(record.explanation.replacingOccurrences(of: "\n", with: " ").prefix(42))
            if !snippet.isEmpty {
                let preview = NSMenuItem(title: "解析摘要：\(snippet)…", action: #selector(openHistory), keyEquivalent: "")
                preview.target = self
                menu.addItem(preview)
            }
            menu.addItem(NSMenuItem.separator())
        } else if let err = state.lastErrorMessage {
            let errItem = NSMenuItem(title: "状态：\(String(err.prefix(40)))", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
            menu.addItem(NSMenuItem.separator())
        }

        let openHistoryItem = NSMenuItem(title: "查看完整解析与历史", action: #selector(openHistory), keyEquivalent: "o")
        let triggerNowItem = NSMenuItem(title: "立即识别当前窗口", action: #selector(triggerManualSolve), keyEquivalent: "r")
        let reSolveItem = NSMenuItem(title: "重新解析上一题（跳过缓存）", action: #selector(reSolveLatest), keyEquivalent: "")
        reSolveItem.isEnabled = !state.lastRecognizedText.isEmpty && !state.isRecognizing

        let pauseTitle = state.triggerConfig.enabled ? "暂停连点监听" : "恢复连点监听"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "p")
        let settingsItem = NSMenuItem(title: "打开设置与权限…", action: #selector(openSettings), keyEquivalent: ",")
        let quitItem = NSMenuItem(title: "退出 QuestionTools", action: #selector(quitApp), keyEquivalent: "q")

        [openHistoryItem, triggerNowItem, reSolveItem, pauseItem, settingsItem, quitItem].forEach {
            $0.target = self
        }

        menu.addItem(openHistoryItem)
        menu.addItem(triggerNowItem)
        menu.addItem(reSolveItem)
        menu.addItem(pauseItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(quitItem)
    }

    private func bringMainWindowToFront(switchTab: AppTab?) {
        if let switchTab {
            AppState.shared.selectedTab = switchTab
        }
        NSApp.activate(ignoringOtherApps: true)
        let primaryWindows = NSApp.windows.filter { window in
            !(window is NSPanel)
                && window.level == .normal
                && window.canBecomeKey
                && window.className != "NSStatusBarWindow"
        }
        if let target = primaryWindows.first(where: { $0.isVisible }) ?? primaryWindows.first {
            target.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func openHistory() {
        bringMainWindowToFront(switchTab: .history)
    }

    @objc private func openSettings() {
        bringMainWindowToFront(switchTab: .settings)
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

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
