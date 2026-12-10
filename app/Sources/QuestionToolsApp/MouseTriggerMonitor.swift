import AppKit
import Foundation
import QuestionToolsKit

enum TriggerKind: Sendable {
    case multiClick(button: TriggerMouseButton, clicks: Int)
    case gesture(MouseGestureType)

    var displayLabel: String {
        switch self {
        case let .multiClick(button, clicks):
            return "\(button.displayName)连点 \(clicks) 次"
        case let .gesture(gesture):
            return "免按键手势「\(gesture.displayName)」"
        }
    }
}

struct TriggerEventContext: Sendable {
    let clickLocation: CGPoint
    let triggerKind: TriggerKind
    let frontmostPID: pid_t?
    let frontmostAppName: String?
    let frontmostBundleID: String?
    let triggeredAt: Date
}

@MainActor
final class MouseTriggerMonitor {
    private var globalMonitor: Any?
    private var clickDetector: MultiClickDetector
    private var gestureDetector: MouseGestureDetector
    private var onTrigger: ((TriggerEventContext) -> Void)?
    private var isMonitoringMouseMoved: Bool = false

    var config: TriggerConfig {
        didSet {
            clickDetector.config = config
            clickDetector.reset()
            gestureDetector.config = config
            gestureDetector.reset()

            let needsMouseMoved = shouldMonitorMouseMoved()
            if globalMonitor != nil && needsMouseMoved != isMonitoringMouseMoved {
                installGlobalMonitor()
            }
        }
    }

    init(config: TriggerConfig = TriggerConfig()) {
        self.config = config
        self.clickDetector = MultiClickDetector(config: config)
        self.gestureDetector = MouseGestureDetector(config: config, yGrowsDown: false)
    }

    func start(onTrigger: @escaping (TriggerEventContext) -> Void) {
        self.onTrigger = onTrigger
        installGlobalMonitor()
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        isMonitoringMouseMoved = false
        clickDetector.reset()
        gestureDetector.reset()
    }

    private func shouldMonitorMouseMoved() -> Bool {
        config.enabled && config.gestureEnabled && !config.enabledGestures.isEmpty
    }

    private func installGlobalMonitor() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }

        let monitorMoves = shouldMonitorMouseMoved()
        isMonitoringMouseMoved = monitorMoves

        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if monitorMoves {
            mask.insert(.mouseMoved)
        }

        // 仅监听其他应用的全局鼠标事件，绝不拦截 QuestionTools 自身窗口内的任何鼠标交互
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleEvent(event)
            }
        }
    }

    private func handleEvent(_ event: NSEvent) {
        let frontApp = NSWorkspace.shared.frontmostApplication
        if config.ignoreOwnApp,
           let ownBundle = Bundle.main.bundleIdentifier,
           frontApp?.bundleIdentifier == ownBundle
        {
            return
        }

        let screenLocation = NSEvent.mouseLocation

        if event.type == .mouseMoved {
            // 仅在左右中键全部松开（无任何按键按下）时识别免按键轨迹手势
            if NSEvent.pressedMouseButtons != 0 {
                gestureDetector.reset()
                return
            }
            if let match = gestureDetector.registerMove(at: screenLocation, timestamp: event.timestamp) {
                let context = TriggerEventContext(
                    clickLocation: match.center,
                    triggerKind: .gesture(match.gesture),
                    frontmostPID: frontApp?.processIdentifier,
                    frontmostAppName: frontApp?.localizedName,
                    frontmostBundleID: frontApp?.bundleIdentifier,
                    triggeredAt: Date()
                )
                onTrigger?(context)
            }
            return
        }

        // 有按键按下时重置免按键轨迹，防止普通点击与画图混淆
        gestureDetector.reset()

        guard let button = mapMouseButton(event.type) else { return }
        let triggered = clickDetector.registerClick(
            button: button,
            at: screenLocation,
            timestamp: event.timestamp
        )

        if triggered {
            let context = TriggerEventContext(
                clickLocation: screenLocation,
                triggerKind: .multiClick(button: button, clicks: config.requiredClicks),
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
