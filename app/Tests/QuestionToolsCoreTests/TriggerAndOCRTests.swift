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

    func testGestureDetectorRecognizesCircleWithLeadingApproach() {
        var detector = MouseGestureDetector(
            config: TriggerConfig(
                enabled: true,
                clickEnabled: false,
                cooldownMs: 1000,
                gestureEnabled: true,
                enabledGestures: [.circle, .star],
                gestureMinSizePx: 50,
                gestureMaxDurationMs: 2200
            ),
            yGrowsDown: true
        )

        var t = 1.0
        // 前置正常直线接近轨迹（不应破坏画圆识别）
        for i in 0..<8 {
            let p = CGPoint(x: 40 + Double(i) * 18, y: 300)
            XCTAssertNil(detector.registerMove(at: p, timestamp: t))
            t += 0.02
        }

        // 顺时针画一个半径 60px 的圆（中心 240, 300）
        let cx = 240.0, cy = 300.0, r = 60.0
        var matched: MouseGestureMatch?
        for step in 0...32 {
            let angle = Double(step) * (2.0 * .pi / 30.0)
            let p = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
            if let m = detector.registerMove(at: p, timestamp: t) {
                matched = m
                break
            }
            t += 0.025
        }
        XCTAssertEqual(matched?.gesture, .circle)
        XCTAssertLessThan(hypot(Double((matched?.center.x ?? 0) - cx), Double((matched?.center.y ?? 0) - cy)), 25.0)
    }

    func testGestureDetectorRecognizesFivePointStarWithLeadingApproach() {
        var detector = MouseGestureDetector(
            config: TriggerConfig(
                enabled: true,
                clickEnabled: false,
                cooldownMs: 1000,
                gestureEnabled: true,
                enabledGestures: [.circle, .star],
                gestureMinSizePx: 55,
                gestureMaxDurationMs: 2500
            ),
            yGrowsDown: true
        )

        var t = 1.0
        // 前置无关移动
        for i in 0..<6 {
            XCTAssertNil(detector.registerMove(at: CGPoint(x: 20 + Double(i) * 20, y: 40), timestamp: t))
            t += 0.02
        }

        // 一笔画经典五角星（5 顶点按步长 2 连接：0 -> 2 -> 4 -> 1 -> 3 -> 0）
        let cx = 300.0, cy = 260.0, r = 80.0
        let outer: [CGPoint] = (0..<5).map { i in
            let a = -.pi / 2.0 + Double(i) * (2.0 * .pi / 5.0)
            return CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
        }
        let order = [0, 2, 4, 1, 3, 0]
        var matched: MouseGestureMatch?
        for seg in 0..<5 {
            let a = outer[order[seg]]
            let b = outer[order[seg + 1]]
            for s in 0...8 {
                let f = Double(s) / 8.0
                let p = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
                if let m = detector.registerMove(at: p, timestamp: t) {
                    matched = m
                    break
                }
                t += 0.025
            }
            if matched != nil { break }
        }
        XCTAssertEqual(matched?.gesture, .star)
    }

    func testGestureDetectorRecognizesTriangleAndZShapeAndIgnoresStraightMoves() {
        var detector = MouseGestureDetector(
            config: TriggerConfig(
                enabled: true,
                clickEnabled: false,
                cooldownMs: 500,
                gestureEnabled: true,
                enabledGestures: [.circle, .star, .triangle, .zShape],
                gestureMinSizePx: 50,
                gestureMaxDurationMs: 2200
            ),
            yGrowsDown: true
        )

        // 1. 普通直线阅读移动：绝不能误触
        var t = 1.0
        for i in 0..<30 {
            let p = CGPoint(x: 50 + Double(i) * 14, y: 120 + sin(Double(i) * 0.2) * 8)
            XCTAssertNil(detector.registerMove(at: p, timestamp: t))
            t += 0.02
        }

        // 2. 画 Z 字（右 → 左下 → 右）
        t += 0.8
        let zVerts = [
            CGPoint(x: 100, y: 100),
            CGPoint(x: 220, y: 100),
            CGPoint(x: 100, y: 210),
            CGPoint(x: 225, y: 210)
        ]
        var zMatch: MouseGestureMatch?
        for seg in 0..<3 {
            let a = zVerts[seg], b = zVerts[seg + 1]
            for s in 0...8 {
                let f = Double(s) / 8.0
                let p = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
                if let m = detector.registerMove(at: p, timestamp: t) {
                    zMatch = m
                    break
                }
                t += 0.02
            }
            if zMatch != nil { break }
        }
        XCTAssertEqual(zMatch?.gesture, .zShape)

        // 3. 画三角形 △
        t += 1.0
        let triVerts = [
            CGPoint(x: 200, y: 100),
            CGPoint(x: 290, y: 240),
            CGPoint(x: 110, y: 240),
            CGPoint(x: 202, y: 104)
        ]
        var triMatch: MouseGestureMatch?
        for seg in 0..<3 {
            let a = triVerts[seg], b = triVerts[seg + 1]
            for s in 0...8 {
                let f = Double(s) / 8.0
                let p = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
                if let m = detector.registerMove(at: p, timestamp: t) {
                    triMatch = m
                    break
                }
                t += 0.02
            }
            if triMatch != nil { break }
        }
        XCTAssertEqual(triMatch?.gesture, .triangle)
    }
}
