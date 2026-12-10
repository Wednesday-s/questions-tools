import Foundation
import QuestionToolsCore

/// 实现 Rust `BridgeDelegate` 回调接口：
/// - 将 Chrome 插件的识别生命周期同步到 macOS Dock / 菜单栏与历史列表
/// - 在 Chrome 遇到图片 / Canvas / PDF 回退 OCR 时，直接在后台线程调用 Apple Vision 执行离线 OCR
final class LocalBridgeAdapter: BridgeDelegate {
    private let ocrService: VisionOCRService
    private weak var appState: AppState?

    init(appState: AppState, ocrService: VisionOCRService = VisionOCRService()) {
        self.appState = appState
        self.ocrService = ocrService
    }

    func onBridgeSolvingStarted(sourceLabel: String, modeLabel: String) {
        Task { @MainActor [weak appState] in
            appState?.handleBridgeSolvingStarted(sourceLabel: sourceLabel, modeLabel: modeLabel)
        }
    }

    func onBridgeRecordSolved(record: QuestionRecord, modeLabel: String) {
        Task { @MainActor [weak appState] in
            appState?.handleBridgeRecordSolved(record: record, modeLabel: modeLabel)
        }
    }

    func onBridgeError(message: String) {
        Task { @MainActor [weak appState] in
            appState?.handleBridgeError(message: message)
        }
    }

    func onChromeHeartbeat(pageTitle: String, pageUrl: String) {
        Task { @MainActor [weak appState] in
            appState?.handleChromeHeartbeat(pageTitle: pageTitle, pageUrl: pageUrl)
        }
    }

    func recognizePngOcr(pngBytes: Data) throws -> String {
        do {
            let result = try ocrService.recognizeTextSync(fromPNGData: pngBytes)
            guard !result.cleanedText.isEmpty else {
                throw CoreError.InvalidInput(message: "Chrome 截图 OCR 未识别出有效文字")
            }
            return result.cleanedText
        } catch let coreErr as CoreError {
            throw coreErr
        } catch {
            throw CoreError.ParseError(message: "Apple Vision OCR 处理 Chrome 截图失败：\(error.localizedDescription)")
        }
    }
}
