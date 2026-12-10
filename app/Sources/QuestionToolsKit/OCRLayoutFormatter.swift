import CoreGraphics
import Foundation
import QuestionToolsCore

/// 表示单条 Vision OCR 识别出的文本块（坐标系与 Vision 一致：左下角为原点，范围 0...1）。
public struct OCRTextBlock: Equatable, Sendable {
    public let text: String
    public let boundingBox: CGRect
    public let confidence: Float

    public init(text: String, boundingBox: CGRect, confidence: Float = 1.0) {
        self.text = text
        self.boundingBox = boundingBox
        self.confidence = confidence
    }
}

/// 将离散的 OCR 文本框按自然阅读顺序（从上到下分行、同行从左到右拼接）还原，并调用 Rust 核心清洗。
public enum OCRLayoutFormatter {
    public static func format(_ blocks: [OCRTextBlock]) -> String {
        let nonEmpty = blocks.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else { return "" }

        // Vision 坐标系 y 越大越靠上，先按中心 y 降序粗排
        let sortedByY = nonEmpty.sorted { lhs, rhs in
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.001 {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        var rows: [[OCRTextBlock]] = []
        for block in sortedByY {
            if var lastRow = rows.last, belongsToSameLine(block: block, row: lastRow) {
                lastRow.append(block)
                rows[rows.count - 1] = lastRow
            } else {
                rows.append([block])
            }
        }

        let orderedLines: [String] = rows.map { row in
            row
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .joined(separator: " ")
        }

        let joined = orderedLines.joined(separator: "\n")
        return normalizeOcrText(rawText: joined)
    }

    private static func belongsToSameLine(block: OCRTextBlock, row: [OCRTextBlock]) -> Bool {
        guard !row.isEmpty else { return false }
        let avgMidY = row.reduce(0.0) { $0 + $1.boundingBox.midY } / Double(row.count)
        let avgHeight = row.reduce(0.0) { $0 + $1.boundingBox.height } / Double(row.count)
        let tolerance = max(avgHeight * 0.55, block.boundingBox.height * 0.55, 0.012)
        return abs(block.boundingBox.midY - avgMidY) <= tolerance
    }
}
