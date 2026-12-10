import AppKit
import SwiftUI

enum DockBadgeStyle {
    case idle
    case loading
    case answer(String, isShortAnswer: Bool)
    case error(String)
}

@MainActor
enum DockIconRenderer {
    static func render(_ style: DockBadgeStyle) {
        let size = NSSize(width: 256, height: 256)
        let image = NSImage(size: size)
        image.lockFocus()

        let rect = NSRect(origin: .zero, size: size)
        let insetRect = rect.insetBy(dx: 14, dy: 14)
        let cornerRadius: CGFloat = 52
        let bgPath = NSBezierPath(roundedRect: insetRect, xRadius: cornerRadius, yRadius: cornerRadius)

        let gradientColors: [NSColor]
        let displayText: String
        let subtitle: String?

        switch style {
        case .idle:
            gradientColors = [
                NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.34, alpha: 1.0),
                NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.22, alpha: 1.0)
            ]
            displayText = "Q"
            subtitle = "就绪"
        case .loading:
            gradientColors = [
                NSColor(calibratedRed: 0.90, green: 0.56, blue: 0.12, alpha: 1.0),
                NSColor(calibratedRed: 0.76, green: 0.40, blue: 0.06, alpha: 1.0)
            ]
            displayText = "…"
            subtitle = "识别中"
        case let .answer(label, isShortAnswer):
            if isShortAnswer {
                gradientColors = [
                    NSColor(calibratedRed: 0.36, green: 0.26, blue: 0.78, alpha: 1.0),
                    NSColor(calibratedRed: 0.24, green: 0.16, blue: 0.58, alpha: 1.0)
                ]
            } else {
                gradientColors = [
                    NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.38, alpha: 1.0),
                    NSColor(calibratedRed: 0.06, green: 0.46, blue: 0.28, alpha: 1.0)
                ]
            }
            displayText = label.isEmpty ? "?" : label
            subtitle = nil
        case let .error(label):
            gradientColors = [
                NSColor(calibratedRed: 0.82, green: 0.20, blue: 0.22, alpha: 1.0),
                NSColor(calibratedRed: 0.62, green: 0.12, blue: 0.15, alpha: 1.0)
            ]
            displayText = label.isEmpty ? "!" : label
            subtitle = "异常"
        }

        if let gradient = NSGradient(colors: gradientColors) {
            gradient.draw(in: bgPath, angle: -90)
        }

        NSColor.white.withAlphaComponent(0.18).setStroke()
        bgPath.lineWidth = 4
        bgPath.stroke()

        let fontSize: CGFloat
        switch displayText.count {
        case 1:
            fontSize = subtitle == nil ? 148 : 112
        case 2:
            fontSize = 108
        case 3:
            fontSize = 84
        default:
            fontSize = 64
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]

        let attrText = NSAttributedString(string: displayText, attributes: textAttributes)
        let textSize = attrText.size()
        let verticalOffset: CGFloat = subtitle == nil ? 0 : 18
        let textRect = NSRect(
            x: insetRect.minX + 12,
            y: (size.height - textSize.height) / 2 + verticalOffset,
            width: insetRect.width - 24,
            height: textSize.height
        )
        attrText.draw(in: textRect)

        if let subtitle {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 30, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.88),
                .paragraphStyle: paragraph
            ]
            let subStr = NSAttributedString(string: subtitle, attributes: subAttrs)
            let subSize = subStr.size()
            let subRect = NSRect(
                x: insetRect.minX + 12,
                y: insetRect.minY + 24,
                width: insetRect.width - 24,
                height: subSize.height
            )
            subStr.draw(in: subRect)
        }

        image.unlockFocus()

        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        imageView.image = image
        NSApp.dockTile.contentView = imageView
        NSApp.dockTile.display()
    }
}
