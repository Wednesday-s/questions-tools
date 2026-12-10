import CoreGraphics
import Foundation
import QuestionToolsKit
import Vision

enum VisionOCRError: LocalizedError {
    case recognitionFailed(String)
    case emptyResult

    var errorDescription: String? {
        switch self {
        case let .recognitionFailed(reason):
            return "Vision OCR 识别失败：\(reason)"
        case .emptyResult:
            return "Vision OCR 未从截图中识别出有效文字"
        }
    }
}

struct OCRRecognitionResult: Sendable {
    let cleanedText: String
    let blockCount: Int
    let durationMs: Int
}

final class VisionOCRService: Sendable {
    func recognizeText(from cgImage: CGImage) async throws -> OCRRecognitionResult {
        try await Task.detached(priority: .userInitiated) {
            try Self.performRecognition(using: VNImageRequestHandler(cgImage: cgImage, options: [:]))
        }.value
    }

    /// 供本地 Chrome 桥接服务在后台工作线程同步执行截图 OCR 回退（Canvas / PDF / 图片题）。
    func recognizeTextSync(fromPNGData data: Data) throws -> OCRRecognitionResult {
        let handler = VNImageRequestHandler(data: data, options: [:])
        return try Self.performRecognition(using: handler)
    }

    private static func performRecognition(using handler: VNImageRequestHandler) throws -> OCRRecognitionResult {
        let startedAt = CFAbsoluteTimeGetCurrent()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.automaticallyDetectsLanguage = true

        do {
            try handler.perform([request])
        } catch {
            throw VisionOCRError.recognitionFailed(error.localizedDescription)
        }

        let observations = request.results ?? []
        let blocks: [OCRTextBlock] = observations.compactMap { obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            return OCRTextBlock(
                text: candidate.string,
                boundingBox: obs.boundingBox,
                confidence: candidate.confidence
            )
        }

        let cleaned = OCRLayoutFormatter.format(blocks)
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        return OCRRecognitionResult(
            cleanedText: cleaned,
            blockCount: blocks.count,
            durationMs: elapsed
        )
    }
}
