import AppKit
import Foundation

/// 全屏半透明框选器，允许用户拖拽选定固定题目识别区域（返回 Quartz 坐标系 CGRect）。
@MainActor
final class RegionSelectorController {
    private var overlayWindows: [NSWindow] = []
    private var completion: ((CGRect?) -> Void)?

    func beginSelection(completion: @escaping (CGRect?) -> Void) {
        cancel()
        self.completion = completion

        for screen in NSScreen.screens {
            let window = SelectionOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.ignoresMouseEvents = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] localRect in
                guard let self else { return }
                let globalAppKitRect = CGRect(
                    x: screen.frame.minX + localRect.minX,
                    y: screen.frame.minY + localRect.minY,
                    width: localRect.width,
                    height: localRect.height
                )
                let quartzRect = ScreenCaptureService.appKitToQuartzRect(globalAppKitRect)
                self.finish(with: quartzRect)
            }
            view.onCancel = { [weak self] in
                self?.finish(with: nil)
            }

            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            overlayWindows.append(window)
        }

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.push()
    }

    func cancel() {
        if !overlayWindows.isEmpty {
            NSCursor.pop()
        }
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows.removeAll()
        completion = nil
    }

    private func finish(with rect: CGRect?) {
        let cb = completion
        cancel()
        cb?(rect)
    }
}

private final class SelectionOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class RegionSelectionView: NSView {
    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onCancel?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        guard let rect = selectionRect, rect.width >= 24, rect.height >= 24 else {
            onCancel?()
            return
        }
        onFinish?(rect)
    }

    private var selectionRect: CGRect? {
        guard let s = startPoint, let c = currentPoint else { return nil }
        return CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        // 顶部提示文字
        let tip = "拖拽鼠标框选题目区域 · 按 ESC 取消"
        let tipAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let tipSize = tip.size(withAttributes: tipAttrs)
        let tipPill = NSRect(
            x: (bounds.width - tipSize.width) / 2 - 16,
            y: bounds.height - 84,
            width: tipSize.width + 32,
            height: tipSize.height + 16
        )
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: tipPill, xRadius: 10, yRadius: 10).fill()
        tip.draw(at: NSPoint(x: tipPill.minX + 16, y: tipPill.minY + 8), withAttributes: tipAttrs)

        if let rect = selectionRect {
            NSColor.clear.setFill()
            rect.fill(using: .copy)

            NSColor.systemBlue.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 2.0
            path.stroke()

            let dims = "\(Int(rect.width)) × \(Int(rect.height))"
            let dimAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let dimSize = dims.size(withAttributes: dimAttrs)
            let dimRect = NSRect(
                x: rect.minX,
                y: max(8, rect.minY - dimSize.height - 10),
                width: dimSize.width + 12,
                height: dimSize.height + 6
            )
            NSColor.systemBlue.setFill()
            NSBezierPath(roundedRect: dimRect, xRadius: 4, yRadius: 4).fill()
            dims.draw(at: NSPoint(x: dimRect.minX + 6, y: dimRect.minY + 3), withAttributes: dimAttrs)
        }
    }
}
