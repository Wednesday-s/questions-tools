import CoreGraphics
import QuestionToolsKit
import XCTest

final class TriggerAndOCRTests: XCTestCase {
    func testTripleLeftClickSameSpotTriggers() {
        var detector = MultiClickDetector(config: TriggerConfig(
            enabled: true,
            button: .left,
            requiredClicks: 3,
            maxDistancePx: 18,
            maxIntervalMs: 550,
            cooldownMs: 1000
        ))

        let p1 = CGPoint(x: 400, y: 300)
        let p2 = CGPoint(x: 405, y: 304)
        let p3 = CGPoint(x: 398, y: 296)

        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 1.00))
        XCTAssertFalse(detector.registerClick(button: .left, at: p2, timestamp: 1.20))
        XCTAssertTrue(detector.registerClick(button: .left, at: p3, timestamp: 1.40))

        // 冷却期内再次连点不应触发
        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 1.60))
        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 1.80))
        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 2.00))

        // 冷却期结束后可重新触发
        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 2.50))
        XCTAssertFalse(detector.registerClick(button: .left, at: p1, timestamp: 2.70))
        XCTAssertTrue(detector.registerClick(button: .left, at: p1, timestamp: 2.90))
    }

    func testClicksTooFarApartResetCount() {
        var detector = MultiClickDetector(config: TriggerConfig(
            enabled: true,
            button: .left,
            requiredClicks: 3,
            maxDistancePx: 15,
            maxIntervalMs: 550,
            cooldownMs: 1000
        ))

        XCTAssertFalse(detector.registerClick(button: .left, at: CGPoint(x: 100, y: 100), timestamp: 1.0))
        XCTAssertFalse(detector.registerClick(button: .left, at: CGPoint(x: 105, y: 100), timestamp: 1.1))
        // 偏移 50px，重置计数为 1
        XCTAssertFalse(detector.registerClick(button: .left, at: CGPoint(x: 150, y: 100), timestamp: 1.2))
        XCTAssertFalse(detector.registerClick(button: .left, at: CGPoint(x: 152, y: 102), timestamp: 1.3))
        XCTAssertTrue(detector.registerClick(button: .left, at: CGPoint(x: 149, y: 101), timestamp: 1.4))
    }

    func testClicksTooSlowResetCount() {
        var detector = MultiClickDetector(config: TriggerConfig(
            enabled: true,
            button: .left,
            requiredClicks: 3,
            maxDistancePx: 18,
            maxIntervalMs: 400,
            cooldownMs: 1000
        ))

        let pt = CGPoint(x: 200, y: 200)
        XCTAssertFalse(detector.registerClick(button: .left, at: pt, timestamp: 1.0))
        XCTAssertFalse(detector.registerClick(button: .left, at: pt, timestamp: 1.2))
        // 超过 400ms 间隔，重置计数
        XCTAssertFalse(detector.registerClick(button: .left, at: pt, timestamp: 1.8))
    }

    func testWrongButtonAndDisabledConfigIgnored() {
        var detector = MultiClickDetector(config: TriggerConfig(enabled: true, button: .right, requiredClicks: 2))
        let pt = CGPoint(x: 50, y: 50)
        XCTAssertFalse(detector.registerClick(button: .left, at: pt, timestamp: 1.0))
        XCTAssertFalse(detector.registerClick(button: .left, at: pt, timestamp: 1.1))
        XCTAssertFalse(detector.registerClick(button: .right, at: pt, timestamp: 1.2))
        XCTAssertTrue(detector.registerClick(button: .right, at: pt, timestamp: 1.3))

        detector.config.enabled = false
        XCTAssertFalse(detector.registerClick(button: .right, at: pt, timestamp: 3.0))
        XCTAssertFalse(detector.registerClick(button: .right, at: pt, timestamp: 3.1))
    }

    func testOCRLayoutFormatterOrdersTopToBottomAndLeftToRight() {
        // Vision 坐标系：y 越大越靠上
        let blocks = [
            OCRTextBlock(text: "B. 选项二", boundingBox: CGRect(x: 0.52, y: 0.40, width: 0.30, height: 0.04)),
            OCRTextBlock(text: "A. 选项一", boundingBox: CGRect(x: 0.10, y: 0.41, width: 0.30, height: 0.04)),
            OCRTextBlock(text: "1. 以下哪项正确？", boundingBox: CGRect(x: 0.10, y: 0.75, width: 0.60, height: 0.05)),
            OCRTextBlock(text: "C. 选项三", boundingBox: CGRect(x: 0.10, y: 0.25, width: 0.30, height: 0.04))
        ]

        let formatted = OCRLayoutFormatter.format(blocks)
        XCTAssertEqual(
            formatted,
            "1. 以下哪项正确？\nA. 选项一 B. 选项二\nC. 选项三"
        )
    }

    func testMenuBarAnswerFormatterStealthDigits() {
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .singleChoice, dockLabel: "A", menuBarLabel: "答案: A"),
            "1"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .singleChoice, dockLabel: "B", menuBarLabel: "答案: B"),
            "2"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .singleChoice, dockLabel: "D", menuBarLabel: "答案: D"),
            "4"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .multipleChoice, dockLabel: "ABD", menuBarLabel: "答案: ABD"),
            "124"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .multipleChoice, dockLabel: "DCBA", menuBarLabel: "答案: ABCD"),
            "1234"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .trueFalse, dockLabel: "✓", menuBarLabel: "答案: 正确 ✓"),
            "1"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .trueFalse, dockLabel: "✗", menuBarLabel: "答案: 错误 ✗"),
            "2"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .trueFalse, dockLabel: "t", menuBarLabel: "t"),
            "1"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .trueFalse, dockLabel: "f", menuBarLabel: "f"),
            "2"
        )
        XCTAssertEqual(
            MenuBarAnswerFormatter.formatStealthLabel(kind: .shortAnswer, dockLabel: "三次握手", menuBarLabel: "简: TCP 三次握手"),
            "三次握手"
        )
    }
}
