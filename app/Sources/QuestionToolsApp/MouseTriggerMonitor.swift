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
    private var localMonitor: Any?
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

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleEvent(event, isLocal: false)
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleEvent(event, isLocal: true)
            }
            return event
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        detector.reset()
    }

    private func handleEvent(_ event: NSEvent, isLocal: Bool) {
        if isLocal && config.ignoreOwnApp {
            return
        }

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
