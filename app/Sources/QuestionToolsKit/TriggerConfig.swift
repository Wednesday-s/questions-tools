import CoreGraphics
import Foundation

public enum TriggerMouseButton: String, CaseIterable, Codable, Identifiable, Sendable {
    case left
    case right
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .left: return "鼠标左键"
        case .right: return "鼠标右键"
        case .other: return "鼠标中键"
        }
    }
}

public enum CaptureMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case activeWindow
    case fullScreen
    case customRegion

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .activeWindow: return "当前活跃窗口"
        case .fullScreen: return "当前屏幕全屏"
        case .customRegion: return "自定义框选区域"
        }
    }
}

public struct TriggerConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var button: TriggerMouseButton
    public var requiredClicks: Int
    public var maxDistancePx: Double
    public var maxIntervalMs: Int
    public var cooldownMs: Int
    public var ignoreOwnApp: Bool

    public init(
        enabled: Bool = true,
        button: TriggerMouseButton = .left,
        requiredClicks: Int = 3,
        maxDistancePx: Double = 18.0,
        maxIntervalMs: Int = 550,
        cooldownMs: Int = 1200,
        ignoreOwnApp: Bool = true
    ) {
        self.enabled = enabled
        self.button = button
        self.requiredClicks = max(2, min(6, requiredClicks))
        self.maxDistancePx = max(2.0, min(120.0, maxDistancePx))
        self.maxIntervalMs = max(150, min(2000, maxIntervalMs))
        self.cooldownMs = max(200, min(5000, cooldownMs))
        self.ignoreOwnApp = ignoreOwnApp
    }
}

/// 纯函数式状态机：判定同一位置在限定时间窗口内是否连续点击 N 次。
public struct MultiClickDetector: Sendable {
    public var config: TriggerConfig

    private var anchorPoint: CGPoint?
    private var lastClickTimestamp: TimeInterval?
    private var clickCount: Int = 0
    private var lastTriggeredTimestamp: TimeInterval?

    public init(config: TriggerConfig = TriggerConfig()) {
        self.config = config
    }

    public mutating func reset() {
        anchorPoint = nil
        lastClickTimestamp = nil
        clickCount = 0
    }

    /// 注册一次鼠标点击事件；当满足同一位置连续点击 N 次且不在冷却期内时返回 `true`。
    public mutating func registerClick(
        button: TriggerMouseButton,
        at point: CGPoint,
        timestamp: TimeInterval
    ) -> Bool {
        guard config.enabled, button == config.button else {
            return false
        }

        let cooldownSeconds = Double(config.cooldownMs) / 1000.0
        if let lastTriggered = lastTriggeredTimestamp,
           (timestamp - lastTriggered) < cooldownSeconds
        {
            return false
        }

        let maxIntervalSeconds = Double(config.maxIntervalMs) / 1000.0

        if let anchor = anchorPoint,
           let lastTime = lastClickTimestamp
        {
            let elapsed = timestamp - lastTime
            let distance = hypot(Double(point.x - anchor.x), Double(point.y - anchor.y))

            if elapsed >= 0 && elapsed <= maxIntervalSeconds && distance <= config.maxDistancePx {
                clickCount += 1
                lastClickTimestamp = timestamp
            } else {
                anchorPoint = point
                lastClickTimestamp = timestamp
                clickCount = 1
            }
        } else {
            anchorPoint = point
            lastClickTimestamp = timestamp
            clickCount = 1
        }

        if clickCount >= config.requiredClicks {
            lastTriggeredTimestamp = timestamp
            reset()
            return true
        }

        return false
    }
}
