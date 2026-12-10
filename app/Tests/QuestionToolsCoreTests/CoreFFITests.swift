import Foundation
import QuestionToolsCore
import XCTest

private final class TestBridgeDelegate: BridgeDelegate {
    var heartbeatTitles: [String] = []

    func onBridgeSolvingStarted(sourceLabel: String, modeLabel: String) {}
    func onBridgeRecordSolved(record: QuestionRecord, modeLabel: String) {}
    func onBridgeError(message: String) {}
    func onChromeHeartbeat(pageTitle: String, pageUrl: String) {
        heartbeatTitles.append(pageTitle)
    }
    func recognizePngOcr(pngBytes: Data) throws -> String {
        return "OCR OK (\(pngBytes.count) bytes)"
    }
}

final class CoreFFITests: XCTestCase {
    func testCoreHealthCheckRoundTrip() {
        let health = coreHealthCheck()
        XCTAssertEqual(health.status, "ok")
        XCTAssertEqual(health.version, "0.1.0")
        XCTAssertFalse(health.message.isEmpty)
    }

    func testNormalizeOcrTextChineseRoundTrip() {
        let raw = "  1. 题目测试  \r\n\r\n\r\n  A.   选项一 \n  B. 选项二  "
        let normalized = normalizeOcrText(rawText: raw)
        XCTAssertEqual(normalized, "1. 题目测试\n\nA. 选项一\nB. 选项二")
    }

    func testQuestionEngineConfigAndHashViaFFI() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qt-ffi-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let engine = try QuestionEngine(dataDir: tmpDir.path)
        var cfg = engine.getConfig()
        XCTAssertEqual(cfg.ai.baseUrl, "https://api.deepseek.com")
        XCTAssertEqual(cfg.triggerClicks, 3)
        XCTAssertFalse(cfg.localBridgeToken.isEmpty)

        cfg.ai.model = "deepseek-reasoner"
        cfg.triggerClicks = 4
        try engine.saveConfig(config: cfg)

        let reloaded = try QuestionEngine(dataDir: tmpDir.path)
        XCTAssertEqual(reloaded.getConfig().ai.model, "deepseek-reasoner")
        XCTAssertEqual(reloaded.getConfig().triggerClicks, 4)

        let h1 = hashQuestionText(rawText: "1. 什么是闭包？\nA. 捕获环境的函数")
        let h2 = hashQuestionText(rawText: "1、什么是闭包?\n  A: 捕获环境的函数 ")
        XCTAssertEqual(h1, h2)

        let history = try reloaded.listHistory(limit: 20, offset: 0, searchQuery: nil, favoritesOnly: false)
        XCTAssertTrue(history.isEmpty)
    }

    func testLocalBridgeStartsAndRespondsFromSwiftFFI() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qt-bridge-ffi-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let engine = try QuestionEngine(dataDir: tmpDir.path)
        var cfg = engine.getConfig()
        cfg.localBridgePort = 0 // OS 分配临时空闲端口
        try engine.saveConfig(config: cfg)

        let delegate = TestBridgeDelegate()
        let status = try engine.startLocalBridge(delegate: delegate)
        defer { engine.stopLocalBridge() }

        XCTAssertTrue(status.running)
        XCTAssertGreaterThan(status.port, 0)

        let url = URL(string: "http://127.0.0.1:\(status.port)/health")!
        var req = URLRequest(url: url)
        req.setValue(status.token, forHTTPHeaderField: "X-QT-Token")

        let exp = expectation(description: "Bridge /health responds")
        var receivedAuthValid = false
        URLSession.shared.dataTask(with: req) { data, response, error in
            XCTAssertNil(error)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let valid = obj["auth_valid"] as? Bool
            {
                receivedAuthValid = valid
            }
            exp.fulfill()
        }.resume()

        wait(for: [exp], timeout: 5.0)
        XCTAssertTrue(receivedAuthValid)
    }
}
