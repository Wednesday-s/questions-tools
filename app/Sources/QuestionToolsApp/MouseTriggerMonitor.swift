import AppKit
import Foundation
import QuestionToolsKit

struct TriggerEventContext: Sendable {
    let clickLocation: CGPoint
    let frontmostPID: pid_t?
    let frontmostAppName: String?
    let frontmostBundleID: String?
    let triggeredAt: Date
}

@MainActor
final class MouseTriggerMonitor {
    private var globalMonitor: Any?
    private var detector: MultiClickDetector
    private var onTrigger: ((TriggerEventContext) -> Void)?

    var config: TriggerConfig {
        didSet {
            detector.config = config
            detector.reset()
        }
    }

    init(config: TriggerConfig = TriggerConfig()) {
        self.config = config
        self.detector = MultiClickDetector(config: config)
    }

    func start(onTrigger: @escaping (TriggerEventContext) -> Void) {
        stop()
        self.onTrigger = onTrigger

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        // 仅监听其他应用的全局鼠标点击，绝不拦截 QuestionTools 自身窗口内的任何点击事件
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleEvent(event)
            }
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        detector.reset()
    }

    private func handleEvent(_ event: NSEvent) {
        guard let button = mapMouseButton(event.type) else { return }

        let frontApp = NSWorkspace.shared.frontmostApplication
        if config.ignoreOwnApp,
           let ownBundle = Bundle.main.bundleIdentifier,
           frontApp?.bundleIdentifier == ownBundle
        {
            return
        }

        let screenLocation = NSEvent.mouseLocation
        let triggered = detector.registerClick(
            button: button,
            at: screenLocation,
            timestamp: event.timestamp
        )

        if triggered {
            let context = TriggerEventContext(
                clickLocation: screenLocation,
                frontmostPID: frontApp?.processIdentifier,
                frontmostAppName: frontApp?.localizedName,
                frontmostBundleID: frontApp?.bundleIdentifier,
                triggeredAt: Date()
            )
            onTrigger?(context)
        }
    }

    private func mapMouseButton(_ type: NSEvent.EventType) -> TriggerMouseButton? {
        switch type {
        case .leftMouseDown:
            return .left
        case .rightMouseDown:
            return .right
        case .otherMouseDown:
            return .other
        default:
            return nil
        }
    }
}
