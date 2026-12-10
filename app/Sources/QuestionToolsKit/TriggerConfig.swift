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

public enum MouseGestureType: String, CaseIterable, Codable, Identifiable, Sendable {
    case circle = "circle"
    case star = "star"
    case triangle = "triangle"
    case zShape = "z_shape"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .circle: return "画圆 ○"
        case .star: return "画五角星 ☆"
        case .triangle: return "画三角形 △"
        case .zShape: return "画 Z 字"
        }
    }

    public var shortTip: String {
        switch self {
        case .circle: return "顺/逆时针画一圈（在网页上圈哪道题就解哪道）"
        case .star: return "一笔画五角星，辨识度极高、几乎零误触"
        case .triangle: return "一笔画封闭三角形，快捷利落"
        case .zShape: return "右 → 左下 → 右，触控板滑动超顺手"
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
    /// 全局总开关（暂停/恢复全部触发）
    public var enabled: Bool
    /// 同位置连点触发独立开关
    public var clickEnabled: Bool
    public var button: TriggerMouseButton
    public var requiredClicks: Int
    public var maxDistancePx: Double
    public var maxIntervalMs: Int
    public var cooldownMs: Int
    /// 免按键鼠标轨迹手势独立开关（不按左右键，直接移动绘制）
    public var gestureEnabled: Bool
    public var enabledGestures: Set<MouseGestureType>
    public var gestureMinSizePx: Double
    public var gestureMaxDurationMs: Int
    public var ignoreOwnApp: Bool

    public init(
        enabled: Bool = true,
        clickEnabled: Bool = true,
        button: TriggerMouseButton = .left,
        requiredClicks: Int = 3,
        maxDistancePx: Double = 18.0,
        maxIntervalMs: Int = 550,
        cooldownMs: Int = 1200,
        gestureEnabled: Bool = true,
        enabledGestures: Set<MouseGestureType> = [.circle, .star],
        gestureMinSizePx: Double = 60.0,
        gestureMaxDurationMs: Int = 2200,
        ignoreOwnApp: Bool = true
    ) {
        self.enabled = enabled
        self.clickEnabled = clickEnabled
        self.button = button
        self.requiredClicks = max(2, min(6, requiredClicks))
        self.maxDistancePx = max(2.0, min(120.0, maxDistancePx))
        self.maxIntervalMs = max(150, min(2000, maxIntervalMs))
        self.cooldownMs = max(200, min(5000, cooldownMs))
        self.gestureEnabled = gestureEnabled
        self.enabledGestures = enabledGestures
        self.gestureMinSizePx = max(35.0, min(240.0, gestureMinSizePx))
        self.gestureMaxDurationMs = max(800, min(5000, gestureMaxDurationMs))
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
        guard config.enabled, config.clickEnabled, button == config.button else {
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
