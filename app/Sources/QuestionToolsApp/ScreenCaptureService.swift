import AppKit
import CoreGraphics
import Foundation
import QuestionToolsKit
import ScreenCaptureKit

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplayAvailable
    case noCustomRegionConfigured
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得「屏幕录制」权限，请在系统设置中授权 QuestionTools 后重试。"
        case .noDisplayAvailable:
            return "未检测到可采集的显示器。"
        case .noCustomRegionConfigured:
            return "尚未框选自定义采集区域，请先点击「框选识别区域」。"
        case let .captureFailed(reason):
            return "屏幕采集失败：\(reason)"
        }
    }
}

struct CapturedScreenFrame {
    let image: CGImage
    let sourceDescription: String
    let captureDurationMs: Int
}

@MainActor
final class ScreenCaptureService {
    func capture(
        mode: CaptureMode,
        triggerContext: TriggerEventContext?,
        customRegionQuartz: CGRect?
    ) async throws -> CapturedScreenFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        let startedAt = CFAbsoluteTimeGetCurrent()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let quartzClickPoint = triggerContext.map { Self.appKitToQuartzPoint($0.clickLocation) }

        switch mode {
        case .activeWindow:
            if let targetWindow = pickTargetWindow(
                from: content.windows,
                preferredPID: triggerContext?.frontmostPID,
                quartzClickPoint: quartzClickPoint
            ) {
                let scale = Self.backingScale(forQuartzRect: targetWindow.frame)
                let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
                let config = SCStreamConfiguration()
                config.width = max(1, Int(targetWindow.frame.width * scale))
                config.height = max(1, Int(targetWindow.frame.height * scale))
                config.showsCursor = false
                config.scalesToFit = true

                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                let elapsed = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
                let owner = targetWindow.owningApplication?.applicationName ?? "活跃窗口"
                let title = (targetWindow.title?.isEmpty == false) ? " · \(targetWindow.title!)" : ""
                return CapturedScreenFrame(
                    image: image,
                    sourceDescription: "窗口：\(owner)\(title)",
                    captureDurationMs: elapsed
                )
            }
            // 未命中可用窗口时优雅降级为当前显示器全屏
            return try await captureDisplay(
                from: content,
                quartzPoint: quartzClickPoint,
                cropRectQuartz: nil,
                startedAt: startedAt,
                labelPrefix: "屏幕（窗口回退）"
            )

        case .fullScreen:
            return try await captureDisplay(
                from: content,
                quartzPoint: quartzClickPoint,
                cropRectQuartz: nil,
                startedAt: startedAt,
                labelPrefix: "全屏"
            )

        case .customRegion:
            guard let region = customRegionQuartz, region.width >= 20, region.height >= 20 else {
                throw ScreenCaptureError.noCustomRegionConfigured
            }
            let center = CGPoint(x: region.midX, y: region.midY)
            return try await captureDisplay(
                from: content,
                quartzPoint: center,
                cropRectQuartz: region,
                startedAt: startedAt,
                labelPrefix: "框选区域"
            )
        }
    }

    private func captureDisplay(
        from content: SCShareableContent,
        quartzPoint: CGPoint?,
        cropRectQuartz: CGRect?,
        startedAt: CFAbsoluteTime,
        labelPrefix: String
    ) async throws -> CapturedScreenFrame {
        guard let display = pickDisplay(from: content.displays, containing: quartzPoint) else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let scale = Self.backingScale(forQuartzRect: display.frame)
        let config = SCStreamConfiguration()
        config.showsCursor = false

        if let crop = cropRectQuartz {
            let localRect = CGRect(
                x: max(0, crop.minX - display.frame.minX),
                y: max(0, crop.minY - display.frame.minY),
                width: min(crop.width, display.frame.width),
                height: min(crop.height, display.frame.height)
            )
            config.sourceRect = localRect
            config.width = max(1, Int(localRect.width * scale))
            config.height = max(1, Int(localRect.height * scale))
        } else {
            config.width = max(1, Int(display.frame.width * scale))
            config.height = max(1, Int(display.frame.height * scale))
        }

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        return CapturedScreenFrame(
            image: image,
            sourceDescription: "\(labelPrefix) (\(image.width)×\(image.height))",
            captureDurationMs: elapsed
        )
    }

    private func pickTargetWindow(
        from windows: [SCWindow],
        preferredPID: pid_t?,
        quartzClickPoint: CGPoint?
    ) -> SCWindow? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let candidates = windows.filter { win in
            guard win.isOnScreen,
                  win.windowLayer == 0,
                  win.frame.width >= 120,
                  win.frame.height >= 120
            else {
                return false
            }
            if let pid = win.owningApplication?.processID, pid == ownPID {
                return false
            }
            return true
        }

        // 1. 优先命中当前最前应用 + 包含连点坐标的窗口
        if let preferredPID, preferredPID != ownPID {
            let appWindows = candidates.filter { $0.owningApplication?.processID == preferredPID }
            if let pt = quartzClickPoint,
               let hit = appWindows.first(where: { $0.frame.contains(pt) })
            {
                return hit
            }
            if let largest = appWindows.max(by: { area($0.frame) < area($1.frame) }) {
                return largest
            }
        }

        // 2. 其次命中点击坐标下方的正常窗口
        if let pt = quartzClickPoint,
           let hit = candidates.first(where: { $0.frame.contains(pt) })
        {
            return hit
        }

        // 3. 回退到屏幕中第一个可见的正常应用窗口
        return candidates.first
    }

    private func pickDisplay(from displays: [SCDisplay], containing quartzPoint: CGPoint?) -> SCDisplay? {
        if let pt = quartzPoint,
           let matched = displays.first(where: { $0.frame.contains(pt) })
        {
            return matched
        }
        return displays.first
    }

    private func area(_ rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }

    private static var primaryScreenHeight: CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.main?.frame.height ?? 0
    }

    static func appKitToQuartzPoint(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: pt.x, y: primaryScreenHeight - pt.y)
    }

    static func appKitToQuartzRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private static func backingScale(forQuartzRect quartzRect: CGRect) -> CGFloat {
        let center = CGPoint(x: quartzRect.midX, y: primaryScreenHeight - quartzRect.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return screen.backingScaleFactor
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }
}
