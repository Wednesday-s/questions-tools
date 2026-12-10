import AppKit
import QuartzCore

enum NotchVisualState: Equatable {
    case hidden
    case loading
    case segments(litSectors: [Int], totalSectors: Int, isSolidFull: Bool)
    case shortAnswer(text: String)
    case error
}

struct NotchGeometryInfo: Equatable {
    let hasPhysicalNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    var statusSummary: String {
        if hasPhysicalNotch {
            return "已检测到 MacBook 物理刘海（\(Int(notchWidth)) × \(Int(notchHeight)) pt）"
        }
        return "当前屏幕无物理刘海，自动启用顶部居中微光条"
    }
}

@MainActor
final class NotchOverlayController {
    private let sidePadding: CGFloat = 16.0
    private let bottomPadding: CGFloat = 34.0

    private var panel: NSPanel?
    private var canvasView: NotchCanvasView?
    private var autoFadeWorkItem: DispatchWorkItem?
    private var currentState: NotchVisualState = .hidden
    private var screenObserver: NSObjectProtocol?

    private(set) var geometryInfo: NotchGeometryInfo = NotchGeometryInfo(
        hasPhysicalNotch: false,
        notchWidth: 186,
        notchHeight: 32
    )

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                hide(animated: false)
            }
        }
    }

    /// 自动淡出秒数；0 表示常驻直到下次触发或手动恢复待机
    var autoFadeSeconds: Double = 8.0

    /// 用户自定义高亮色（同时用于识别中 U 型流光、底部 4 分段亮灯与简答微光条）
    var accentColor: NSColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 1.0) {
        didSet {
            canvasView?.accentColor = accentColor
            if currentState != .hidden, isEnabled {
                canvasView?.apply(state: currentState)
            }
        }
    }

    init() {
        refreshGeometryOnly()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.relayoutForCurrentScreen()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    @discardableResult
    func refreshGeometryOnly() -> NotchGeometryInfo {
        let layout = computeScreenLayout()
        geometryInfo = layout.info
        return layout.info
    }

    func show(_ state: NotchVisualState) {
        autoFadeWorkItem?.cancel()
        autoFadeWorkItem = nil

        guard isEnabled else {
            hide(animated: false)
            return
        }

        currentState = state
        guard state != .hidden else {
            hide(animated: true)
            return
        }

        let layout = computeScreenLayout()
        geometryInfo = layout.info
        let (panel, view) = ensurePanel(layout: layout)
        panel.setFrame(layout.panelFrame, display: false)
        view.frame = NSRect(origin: .zero, size: layout.panelFrame.size)
        view.accentColor = accentColor
        view.updateLayout(
            notchWidth: layout.info.notchWidth,
            notchHeight: layout.info.notchHeight,
            sidePadding: sidePadding,
            hasPhysicalNotch: layout.info.hasPhysicalNotch
        )
        view.apply(state: state)

        if !panel.isVisible || panel.alphaValue < 0.99 {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.orderFrontRegardless()
        }

        // 识别中持续流光；出结果或错误时按用户配置自动淡出（0 = 常驻）
        switch state {
        case .loading, .hidden:
            break
        case .segments, .shortAnswer:
            if autoFadeSeconds > 0 {
                scheduleAutoFade(after: autoFadeSeconds)
            }
        case .error:
            scheduleAutoFade(after: max(2.5, min(autoFadeSeconds > 0 ? autoFadeSeconds : 4.0, 5.0)))
        }
    }

    func hide(animated: Bool = true) {
        autoFadeWorkItem?.cancel()
        autoFadeWorkItem = nil
        currentState = .hidden

        guard let panel else { return }
        canvasView?.stopAnimations()

        if !animated || !panel.isVisible {
            panel.alphaValue = 0.0
            panel.orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                if self?.currentState == .hidden {
                    panel?.orderOut(nil)
                }
            }
        })
    }

    private func scheduleAutoFade(after seconds: Double) {
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.hide(animated: true)
            }
        }
        autoFadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func relayoutForCurrentScreen() {
        let layout = computeScreenLayout()
        geometryInfo = layout.info
        guard let panel, let view = canvasView, currentState != .hidden else { return }
        panel.setFrame(layout.panelFrame, display: true)
        view.frame = NSRect(origin: .zero, size: layout.panelFrame.size)
        view.updateLayout(
            notchWidth: layout.info.notchWidth,
            notchHeight: layout.info.notchHeight,
            sidePadding: sidePadding,
            hasPhysicalNotch: layout.info.hasPhysicalNotch
        )
        view.apply(state: currentState)
    }

    private struct ScreenLayout {
        let info: NotchGeometryInfo
        let panelFrame: NSRect
    }

    private func computeScreenLayout() -> ScreenLayout {
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else {
            let info = NotchGeometryInfo(hasPhysicalNotch: false, notchWidth: 186, notchHeight: 8)
            return ScreenLayout(
                info: info,
                panelFrame: NSRect(x: 400, y: 800, width: 186 + sidePadding * 2, height: 8 + bottomPadding)
            )
        }

        let topInset = screen.safeAreaInsets.top
        let hasNotch = topInset > 0
        let notchWidth: CGFloat
        let notchOriginX: CGFloat
        let notchHeight: CGFloat

        if hasNotch {
            notchHeight = topInset
            if let leftArea = screen.auxiliaryTopLeftArea,
               let rightArea = screen.auxiliaryTopRightArea,
               rightArea.minX > leftArea.maxX + 40
            {
                notchWidth = rightArea.minX - leftArea.maxX
                notchOriginX = leftArea.maxX
            } else {
                notchWidth = 186.0
                notchOriginX = screen.frame.midX - notchWidth / 2.0
            }
        } else {
            notchWidth = 176.0
            notchHeight = 6.0
            notchOriginX = screen.frame.midX - notchWidth / 2.0
        }

        let panelWidth = notchWidth + sidePadding * 2.0
        let panelHeight = notchHeight + bottomPadding
        let panelFrame = NSRect(
            x: notchOriginX - sidePadding,
            y: screen.frame.maxY - panelHeight,
            width: panelWidth,
            height: panelHeight
        )
        let info = NotchGeometryInfo(
            hasPhysicalNotch: hasNotch,
            notchWidth: notchWidth,
            notchHeight: notchHeight
        )
        return ScreenLayout(info: info, panelFrame: panelFrame)
    }

    private func ensurePanel(layout: ScreenLayout) -> (NSPanel, NotchCanvasView) {
        if let panel, let canvasView {
            return (panel, canvasView)
        }

        let panel = NSPanel(
            contentRect: layout.panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // 置于菜单栏层级之上，确保紧贴刘海边缘绘制且全屏应用依然可见
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let view = NotchCanvasView(frame: NSRect(origin: .zero, size: layout.panelFrame.size))
        panel.contentView = view

        self.panel = panel
        self.canvasView = view
        return (panel, view)
    }
}

/// 基于 CoreAnimation 的纯 GPU 刘海屏动效视图：
/// 1. 识别中：贴合刘海 U 型物理外缘的 120Hz 平滑往返流光跑马灯
/// 2. 客观题：刘海正下方均分 4 段（或 5/6 段）微光灯；判断均分 2 段，正确=亮左边，错误=亮右边
/// 3. 简答题：从刘海自然延伸的纯黑圆角灵动岛微展核心词
private final class NotchCanvasView: NSView {
    private var notchWidth: CGFloat = 186
    private var notchHeight: CGFloat = 34
    private var sidePadding: CGFloat = 16
    private var hasPhysicalNotch: Bool = true
    var accentColor: NSColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 1.0)

    private let baseTrackLayer = CAShapeLayer()
    private let cometGlowLayer = CAShapeLayer()
    private let segmentsContainerLayer = CALayer()
    private let chinContainerLayer = CALayer()
    private let chinBgLayer = CAShapeLayer()
    private let chinAccentLayer = CAShapeLayer()
    private let chinLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        guard let root = layer else { return }

        baseTrackLayer.fillColor = NSColor.clear.cgColor
        baseTrackLayer.strokeColor = NSColor(calibratedWhite: 0.62, alpha: 0.28).cgColor
        baseTrackLayer.lineWidth = 2.0
        baseTrackLayer.lineCap = .round
        baseTrackLayer.isHidden = true
        root.addSublayer(baseTrackLayer)

        cometGlowLayer.fillColor = NSColor.clear.cgColor
        cometGlowLayer.strokeColor = NSColor(calibratedRed: 0.18, green: 0.86, blue: 0.56, alpha: 1.0).cgColor
        cometGlowLayer.lineWidth = 3.0
        cometGlowLayer.lineCap = .round
        cometGlowLayer.shadowColor = NSColor(calibratedRed: 0.16, green: 0.84, blue: 0.50, alpha: 1.0).cgColor
        cometGlowLayer.shadowRadius = 6.5
        cometGlowLayer.shadowOpacity = 0.92
        cometGlowLayer.shadowOffset = .zero
        cometGlowLayer.isHidden = true
        root.addSublayer(cometGlowLayer)

        segmentsContainerLayer.isHidden = true
        root.addSublayer(segmentsContainerLayer)

        chinBgLayer.fillColor = NSColor.black.cgColor
        chinBgLayer.strokeColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        chinBgLayer.lineWidth = 0.75
        chinContainerLayer.addSublayer(chinBgLayer)

        chinAccentLayer.fillColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 0.95).cgColor
        chinAccentLayer.shadowColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 1.0).cgColor
        chinAccentLayer.shadowRadius = 4.0
        chinAccentLayer.shadowOpacity = 0.8
        chinAccentLayer.shadowOffset = .zero
        chinContainerLayer.addSublayer(chinAccentLayer)

        chinContainerLayer.isHidden = true
        root.addSublayer(chinContainerLayer)

        chinLabel.alignment = .center
        chinLabel.font = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
        chinLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        chinLabel.backgroundColor = .clear
        chinLabel.isBezeled = false
        chinLabel.isEditable = false
        chinLabel.isSelectable = false
        chinLabel.lineBreakMode = .byTruncatingTail
        chinLabel.isHidden = true
        addSubview(chinLabel)
    }

    func updateLayout(
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        sidePadding: CGFloat,
        hasPhysicalNotch: Bool
    ) {
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.sidePadding = sidePadding
        self.hasPhysicalNotch = hasPhysicalNotch
    }

    func stopAnimations() {
        cometGlowLayer.removeAllAnimations()
        baseTrackLayer.removeAllAnimations()
    }

    func apply(state: NotchVisualState) {
        stopAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        baseTrackLayer.isHidden = true
        cometGlowLayer.isHidden = true
        segmentsContainerLayer.isHidden = true
        segmentsContainerLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        chinContainerLayer.isHidden = true
        chinLabel.isHidden = true

        switch state {
        case .hidden:
            break

        case .loading:
            let uPath = makeNotchUPath()
            let glowCg = (accentColor.usingColorSpace(.sRGB) ?? accentColor).cgColor
            baseTrackLayer.path = uPath
            baseTrackLayer.strokeColor = NSColor(calibratedWhite: 0.65, alpha: 0.24).cgColor
            baseTrackLayer.isHidden = false

            cometGlowLayer.path = uPath
            cometGlowLayer.strokeColor = glowCg
            cometGlowLayer.shadowColor = glowCg
            cometGlowLayer.strokeStart = 0.0
            cometGlowLayer.strokeEnd = 0.30
            cometGlowLayer.isHidden = false
            CATransaction.commit()

            startCometAnimation()
            return

        case let .segments(litSectors, totalSectors, isSolidFull):
            renderSegmentLights(
                litSectors: litSectors,
                totalSectors: totalSectors,
                isSolidFull: isSolidFull
            )
            segmentsContainerLayer.isHidden = false

        case let .shortAnswer(text):
            renderShortAnswerChin(text: text)
            chinContainerLayer.isHidden = false
            chinLabel.isHidden = false

        case .error:
            let uPath = makeNotchUPath()
            cometGlowLayer.path = uPath
            cometGlowLayer.strokeStart = 0.18
            cometGlowLayer.strokeEnd = 0.82
            cometGlowLayer.strokeColor = NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.95).cgColor
            cometGlowLayer.shadowColor = NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0).cgColor
            cometGlowLayer.isHidden = false
        }

        CATransaction.commit()
    }

    /// 构建紧贴 MacBook 物理刘海左、底、右外轮廓的平滑 U 型路径（标准自底向上坐标系）
    private func makeNotchUPath() -> CGPath {
        let topY = bounds.height
        let notchLeft = sidePadding
        let notchRight = sidePadding + notchWidth
        let notchBottomY = bounds.height - notchHeight
        let outset: CGFloat = 2.0
        let cornerR: CGFloat = hasPhysicalNotch ? 11.0 : 4.5

        let path = CGMutablePath()
        let leftX = notchLeft - outset
        let rightX = notchRight + outset
        let bottomY = notchBottomY - outset

        if hasPhysicalNotch {
            path.move(to: CGPoint(x: leftX, y: topY))
            path.addLine(to: CGPoint(x: leftX, y: bottomY + cornerR))
            path.addArc(
                center: CGPoint(x: leftX + cornerR, y: bottomY + cornerR),
                radius: cornerR,
                startAngle: .pi,
                endAngle: .pi * 1.5,
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rightX - cornerR, y: bottomY))
            path.addArc(
                center: CGPoint(x: rightX - cornerR, y: bottomY + cornerR),
                radius: cornerR,
                startAngle: -.pi / 2.0,
                endAngle: 0,
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rightX, y: topY))
        } else {
            // 无刘海显示器：顶部居中精致平直微光轨
            path.move(to: CGPoint(x: notchLeft + 6, y: bottomY))
            path.addLine(to: CGPoint(x: notchRight - 6, y: bottomY))
        }
        return path
    }

    private func startCometAnimation() {
        let startAnim = CABasicAnimation(keyPath: "strokeStart")
        startAnim.fromValue = 0.0
        startAnim.toValue = 0.70

        let endAnim = CABasicAnimation(keyPath: "strokeEnd")
        endAnim.fromValue = 0.30
        endAnim.toValue = 1.0

        let group = CAAnimationGroup()
        group.animations = [startAnim, endAnim]
        group.duration = 1.05
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.isRemovedOnCompletion = false

        cometGlowLayer.add(group, forKey: "notchCometSweep")
    }

    private func renderSegmentLights(litSectors: [Int], totalSectors: Int, isSolidFull: Bool) {
        let notchLeft = sidePadding
        let notchRight = sidePadding + notchWidth
        let notchBottomY = bounds.height - notchHeight

        let horizontalInset: CGFloat = hasPhysicalNotch ? 11.0 : 8.0
        let barStartX = notchLeft + horizontalInset
        let barTotalWidth = max(40.0, (notchRight - horizontalInset) - barStartX)
        let barHeight: CGFloat = 3.5
        let barY = notchBottomY - barHeight - 2.0

        let litColor = (accentColor.usingColorSpace(.sRGB) ?? accentColor).cgColor
        let unlitColor = NSColor(calibratedWhite: 0.58, alpha: 0.24).cgColor

        if isSolidFull {
            let rect = CGRect(x: barStartX, y: barY, width: barTotalWidth, height: barHeight)
            let layer = makeSegmentLayer(rect: rect, fillColor: litColor, glowing: true)
            segmentsContainerLayer.addSublayer(layer)
            return
        }

        let count = max(2, totalSectors)
        let gap: CGFloat = count <= 4 ? 6.0 : 4.5
        let segWidth = (barTotalWidth - gap * CGFloat(count - 1)) / CGFloat(count)
        let litSet = Set(litSectors)

        for idx in 1...count {
            let x = barStartX + CGFloat(idx - 1) * (segWidth + gap)
            let rect = CGRect(x: x, y: barY, width: segWidth, height: barHeight)
            let isLit = litSet.contains(idx)
            let segLayer = makeSegmentLayer(
                rect: rect,
                fillColor: isLit ? litColor : unlitColor,
                glowing: isLit
            )
            segmentsContainerLayer.addSublayer(segLayer)
        }
    }

    private func makeSegmentLayer(rect: CGRect, fillColor: CGColor, glowing: Bool) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.path = CGPath(roundedRect: rect, cornerWidth: rect.height / 2.0, cornerHeight: rect.height / 2.0, transform: nil)
        shape.fillColor = fillColor
        if glowing {
            shape.shadowColor = fillColor
            shape.shadowRadius = 5.5
            shape.shadowOpacity = 0.92
            shape.shadowOffset = .zero
        }
        return shape
    }

    private func renderShortAnswerChin(text: String) {
        let notchBottomY = bounds.height - notchHeight
        let chinVisibleHeight: CGFloat = 24.0
        let overlapIntoNotch: CGFloat = hasPhysicalNotch ? 8.0 : 0.0
        let chinWidth = max(notchWidth, 160.0)
        let chinX = sidePadding + (notchWidth - chinWidth) / 2.0
        let chinY = notchBottomY - chinVisibleHeight

        let fullRect = CGRect(
            x: chinX,
            y: chinY,
            width: chinWidth,
            height: chinVisibleHeight + overlapIntoNotch
        )
        let path = CGMutablePath()
        let r: CGFloat = 10.5
        // 顶部平直无缝衔接刘海，底部左右大圆角
        path.move(to: CGPoint(x: fullRect.minX, y: fullRect.maxY))
        path.addLine(to: CGPoint(x: fullRect.minX, y: fullRect.minY + r))
        path.addArc(
            center: CGPoint(x: fullRect.minX + r, y: fullRect.minY + r),
            radius: r,
            startAngle: .pi,
            endAngle: .pi * 1.5,
            clockwise: false
        )
        path.addLine(to: CGPoint(x: fullRect.maxX - r, y: fullRect.minY))
        path.addArc(
            center: CGPoint(x: fullRect.maxX - r, y: fullRect.minY + r),
            radius: r,
            startAngle: -.pi / 2.0,
            endAngle: 0,
            clockwise: false
        )
        path.addLine(to: CGPoint(x: fullRect.maxX, y: fullRect.maxY))
        path.closeSubpath()

        chinBgLayer.path = path

        let accentWidth = chinWidth * 0.42
        let accentRect = CGRect(
            x: chinX + (chinWidth - accentWidth) / 2.0,
            y: chinY + 1.4,
            width: accentWidth,
            height: 2.0
        )
        let accentCg = (accentColor.usingColorSpace(.sRGB) ?? accentColor).cgColor
        chinAccentLayer.fillColor = accentCg
        chinAccentLayer.shadowColor = accentCg
        chinAccentLayer.path = CGPath(roundedRect: accentRect, cornerWidth: 1.0, cornerHeight: 1.0, transform: nil)

        chinLabel.stringValue = text
        chinLabel.frame = NSRect(
            x: chinX + 10.0,
            y: chinY + 4.5,
            width: chinWidth - 20.0,
            height: 17.0
        )
    }
}
