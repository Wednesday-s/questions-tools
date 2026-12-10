import AppKit
import QuestionToolsKit

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case gesture
    case circle
    case numeric

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gesture: return "趣味手势"
        case .circle: return "圆形扇区"
        case .numeric: return "极简数字"
        }
    }

    var menuTitle: String {
        switch self {
        case .gesture: return "趣味手势（✊ 1~4指）"
        case .circle: return "圆形扇区（单圆均分绿亮）"
        case .numeric: return "极简数字（0 / 1234）"
        }
    }
}

enum MenuBarBadgeStyle: Equatable {
    case idle
    case paused
    case loading
    case answer(label: String, kind: MenuBarAnswerFormatter.Kind)
    case error(String)
}

@MainActor
enum MenuBarIconRenderer {
    static let spinnerFrameCount = 12

    private static let cachedSpinnerFrames: [NSImage] = (0..<spinnerFrameCount).map { step in
        makeSpinnerFrame(step: step, totalSteps: spinnerFrameCount)
    }

    static func spinnerFrame(at step: Int) -> NSImage {
        let idx = ((step % spinnerFrameCount) + spinnerFrameCount) % spinnerFrameCount
        return cachedSpinnerFrames[idx]
    }

    /// 单个圆形按选项均分点亮（从 12 点钟方向顺时针编号 1、2、3、4…）：
    /// - 空数组（待机）：极简单色空心圆环 + 极淡十字分隔线（isTemplate = true）
    /// - 单选 / 多选（如 [1]、[2]、[1, 4]、[1, 2, 4]）：仅点亮对应扇区为用户选定高亮色，未选中扇区保持暗态
    /// - 判断题：正确 = 满圆（isSolidFull = true），错误 = 半圆（litSectors = [1], totalSectors = 2）
    static func circleSectorImage(
        litSectors: [Int],
        totalSectors: Int = 4,
        isSolidFull: Bool = false,
        accentColor: NSColor = NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.42, alpha: 1.0)
    ) -> NSImage {
        let size = NSSize(width: 17, height: 17)
        let center = NSPoint(x: size.width / 2.0, y: size.height / 2.0)
        let radius: CGFloat = 6.9
        let sectors = max(2, totalSectors)

        // 待机（无点亮扇区）：使用原生单色模板图，完美自适应浅/深色菜单栏
        if litSectors.isEmpty && !isSolidFull {
            let image = NSImage(size: size, flipped: false) { _ in
                let ringRect = NSRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2.0,
                    height: radius * 2.0
                )
                let ring = NSBezierPath(ovalIn: ringRect)
                ring.lineWidth = 1.3
                NSColor.black.withAlphaComponent(0.9).setStroke()
                ring.stroke()

                // 极淡四分十字线，直观提示四扇区位置
                drawSectorDividers(
                    center: center,
                    radius: radius,
                    totalSectors: sectors,
                    color: NSColor.black.withAlphaComponent(0.28),
                    lineWidth: 0.75
                )
                return true
            }
            image.isTemplate = true
            return image
        }

        // 有高亮扇区时关闭 isTemplate 以保留用户选定颜色，同时使用中性灰外环兼容浅/深色菜单栏
        let litFill = accentColor.usingColorSpace(.sRGB) ?? accentColor
        let unlitFill = NSColor(calibratedWhite: 0.56, alpha: 0.20)
        let ringStroke = NSColor(calibratedWhite: 0.64, alpha: 0.88)
        let dividerStroke = NSColor(calibratedWhite: 0.52, alpha: 0.65)

        let image = NSImage(size: size, flipped: false) { _ in
            let circleRect = NSRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2.0,
                height: radius * 2.0
            )

            if isSolidFull {
                litFill.setFill()
                NSBezierPath(ovalIn: circleRect).fill()
                let border = NSBezierPath(ovalIn: circleRect)
                border.lineWidth = 0.9
                litFill.blended(withFraction: 0.25, of: .black)?.withAlphaComponent(0.9).setStroke()
                border.stroke()
                return true
            }

            // 1. 柔和未选中底圆
            unlitFill.setFill()
            NSBezierPath(ovalIn: circleRect).fill()

            // 2. 点亮对应编号的扇区（1 = 12点→3点，2 = 3点→6点，3 = 6点→9点，4 = 9点→12点）
            let stepAngle = 360.0 / Double(sectors)
            let litSet = Set(litSectors.filter { $0 >= 1 && $0 <= sectors })
            litFill.setFill()

            for sector in litSet {
                let startAngle = 90.0 - Double(sector - 1) * stepAngle
                let endAngle = startAngle - stepAngle
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(
                    withCenter: center,
                    radius: radius,
                    startAngle: CGFloat(startAngle),
                    endAngle: CGFloat(endAngle),
                    clockwise: true
                )
                wedge.close()
                wedge.fill()
            }

            // 3. 均分分隔线，让 1/2/3/4 象限边界清晰分明
            drawSectorDividers(
                center: center,
                radius: radius,
                totalSectors: sectors,
                color: dividerStroke,
                lineWidth: 0.85
            )

            // 4. 外圆环轮廓
            let ring = NSBezierPath(ovalIn: circleRect)
            ring.lineWidth = 1.25
            ringStroke.setStroke()
            ring.stroke()

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawSectorDividers(
        center: NSPoint,
        radius: CGFloat,
        totalSectors: Int,
        color: NSColor,
        lineWidth: CGFloat
    ) {
        let stepAngle = 360.0 / Double(totalSectors)
        let lines = NSBezierPath()
        lines.lineWidth = lineWidth
        for idx in 0..<totalSectors {
            let rad = (90.0 - Double(idx) * stepAngle) * Double.pi / 180.0
            let edge = NSPoint(
                x: center.x + CGFloat(cos(rad)) * radius,
                y: center.y + CGFloat(sin(rad)) * radius
            )
            lines.move(to: center)
            lines.line(to: edge)
        }
        color.setStroke()
        lines.stroke()
    }

    /// 将数字序列（0=握拳待机，1~5=对应手指数，多选如 [1,2,4]=并排多手势）
    /// 绘制为高清晰度单色模板矢量图（isTemplate = true，自动适配浅/深色菜单栏）。
    static func handGestureImage(forDigits digits: [Int]) -> NSImage {
        let safeDigits = digits.isEmpty ? [0] : digits
        let tileWidth: CGFloat = 16.0
        let tileHeight: CGFloat = 18.0
        let spacing: CGFloat = 4.5
        let totalWidth = CGFloat(safeDigits.count) * tileWidth + CGFloat(max(0, safeDigits.count - 1)) * spacing

        let image = NSImage(size: NSSize(width: totalWidth, height: tileHeight), flipped: false) { _ in
            for (index, digit) in safeDigits.enumerated() {
                let originX = CGFloat(index) * (tileWidth + spacing)
                drawSingleHand(count: digit, in: NSRect(x: originX, y: 0, width: tileWidth, height: tileHeight))

                if index < safeDigits.count - 1 {
                    let dotX = originX + tileWidth + spacing / 2.0 - 0.85
                    let dotRect = NSRect(x: dotX, y: 3.2, width: 1.7, height: 1.7)
                    NSColor.black.withAlphaComponent(0.38).setFill()
                    NSBezierPath(ovalIn: dotRect).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawSingleHand(count: Int, in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let transform = NSAffineTransform()
        transform.translateX(by: rect.minX, yBy: rect.minY)
        transform.concat()

        switch count {
        case 0:
            drawFist()
        case 1:
            drawOneFinger()
        case 2:
            drawTwoFingers()
        case 3:
            drawThreeFingers()
        case 4:
            drawFourFingers()
        default:
            drawFiveFingers()
        }
    }

    private static func drawFist() {
        let fistRect = NSRect(x: 3.4, y: 3.2, width: 9.2, height: 8.6)
        let fistPath = NSBezierPath(roundedRect: fistRect, xRadius: 3.0, yRadius: 3.0)
        NSColor.black.setFill()
        fistPath.fill()

        NSGraphicsContext.current?.compositingOperation = .destinationOut
        let cuts = NSBezierPath()
        cuts.lineWidth = 0.85
        cuts.lineCapStyle = .round
        for x in [5.7, 8.0, 10.3] as [CGFloat] {
            cuts.move(to: NSPoint(x: x, y: 11.9))
            cuts.line(to: NSPoint(x: x, y: 8.8))
        }
        cuts.move(to: NSPoint(x: 4.5, y: 7.5))
        cuts.line(to: NSPoint(x: 10.2, y: 7.5))
        NSColor.black.setStroke()
        cuts.stroke()
    }

    private static func drawOneFinger() {
        drawPalm(x: 4.0, width: 8.0)
        drawFingerCapsule(centerX: 7.6, baseY: 7.4, tipY: 16.5, width: 2.35, tiltDegrees: 0)
        drawFoldedThumbCut(startX: 5.1, endX: 9.8, y: 6.3)
    }

    private static func drawTwoFingers() {
        drawPalm(x: 3.8, width: 8.4)
        drawFingerCapsule(centerX: 6.3, baseY: 7.4, tipY: 16.3, width: 2.15, tiltDegrees: 11)
        drawFingerCapsule(centerX: 9.7, baseY: 7.4, tipY: 16.3, width: 2.15, tiltDegrees: -11)
        drawFoldedThumbCut(startX: 5.0, endX: 9.8, y: 6.1)
    }

    private static func drawThreeFingers() {
        drawPalm(x: 3.2, width: 9.6)
        drawFingerCapsule(centerX: 4.9, baseY: 7.3, tipY: 15.6, width: 1.95, tiltDegrees: 5)
        drawFingerCapsule(centerX: 8.0, baseY: 7.3, tipY: 16.5, width: 1.95, tiltDegrees: 0)
        drawFingerCapsule(centerX: 11.1, baseY: 7.3, tipY: 15.6, width: 1.95, tiltDegrees: -5)
        drawFoldedThumbCut(startX: 4.6, endX: 9.6, y: 6.0)
    }

    private static func drawFourFingers() {
        drawPalm(x: 2.6, width: 10.8)
        drawFingerCapsule(centerX: 3.7, baseY: 7.3, tipY: 15.1, width: 1.72, tiltDegrees: 2)
        drawFingerCapsule(centerX: 6.55, baseY: 7.3, tipY: 16.4, width: 1.72, tiltDegrees: 0)
        drawFingerCapsule(centerX: 9.45, baseY: 7.3, tipY: 16.0, width: 1.72, tiltDegrees: 0)
        drawFingerCapsule(centerX: 12.3, baseY: 7.3, tipY: 14.5, width: 1.72, tiltDegrees: -2)
        drawFoldedThumbCut(startX: 4.1, endX: 9.2, y: 5.9)
    }

    private static func drawFiveFingers() {
        drawPalm(x: 3.6, width: 10.2)
        drawFingerCapsule(centerX: 1.8, baseY: 5.2, tipY: 10.8, width: 1.75, tiltDegrees: 34)
        drawFingerCapsule(centerX: 4.7, baseY: 7.3, tipY: 15.1, width: 1.65, tiltDegrees: 2)
        drawFingerCapsule(centerX: 7.3, baseY: 7.3, tipY: 16.4, width: 1.65, tiltDegrees: 0)
        drawFingerCapsule(centerX: 9.9, baseY: 7.3, tipY: 16.0, width: 1.65, tiltDegrees: 0)
        drawFingerCapsule(centerX: 12.5, baseY: 7.3, tipY: 14.4, width: 1.65, tiltDegrees: -2)
    }

    private static func drawPalm(x: CGFloat, width: CGFloat) {
        let palm = NSBezierPath(
            roundedRect: NSRect(x: x, y: 1.9, width: width, height: 6.5),
            xRadius: 2.6,
            yRadius: 2.6
        )
        NSColor.black.setFill()
        palm.fill()
    }

    private static func drawFingerCapsule(
        centerX: CGFloat,
        baseY: CGFloat,
        tipY: CGFloat,
        width: CGFloat,
        tiltDegrees: CGFloat
    ) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let t = NSAffineTransform()
        t.translateX(by: centerX, yBy: baseY)
        t.rotate(byDegrees: tiltDegrees)
        t.concat()

        let height = max(2.0, tipY - baseY)
        let rect = NSRect(x: -width / 2.0, y: -0.6, width: width, height: height + 0.6)
        let path = NSBezierPath(roundedRect: rect, xRadius: width / 2.0, yRadius: width / 2.0)
        NSColor.black.setFill()
        path.fill()
    }

    private static func drawFoldedThumbCut(startX: CGFloat, endX: CGFloat, y: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSGraphicsContext.current?.compositingOperation = .destinationOut
        let cut = NSBezierPath()
        cut.lineWidth = 0.85
        cut.lineCapStyle = .round
        cut.move(to: NSPoint(x: startX, y: y))
        cut.line(to: NSPoint(x: endX, y: y))
        NSColor.black.setStroke()
        cut.stroke()
    }

    private static func makeSpinnerFrame(step: Int, totalSteps: Int) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 5.0

            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360, clockwise: false)
            track.lineWidth = 1.6
            NSColor.black.withAlphaComponent(0.22).setStroke()
            track.stroke()

            let startAngle = 90.0 - (Double(step) / Double(totalSteps)) * 360.0
            let endAngle = startAngle - 250.0
            let arc = NSBezierPath()
            arc.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: CGFloat(startAngle),
                endAngle: CGFloat(endAngle),
                clockwise: true
            )
            arc.lineWidth = 1.65
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
