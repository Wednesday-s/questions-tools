import CoreGraphics
import Foundation

public struct MouseGestureMatch: Equatable, Sendable {
    public let gesture: MouseGestureType
    public let center: CGPoint
    public let bounds: CGRect

    public init(gesture: MouseGestureType, center: CGPoint, bounds: CGRect) {
        self.gesture = gesture
        self.center = center
        self.bounds = bounds
    }
}

/// 纯算法无按键鼠标轨迹手势识别器：
/// 在不按下鼠标任何按键的情况下，通过滚动轨迹窗口 + RDP 折线简化 + 曲率闭合分析，
/// 精准识别「画圆 ○ / 画五角星 ☆ / 画三角形 △ / 画 Z 字」，并自动忽略绘制前的正常移动路径。
public struct MouseGestureDetector: Sendable {
    private struct TimedPoint: Sendable {
        let point: CGPoint
        let timestamp: TimeInterval
    }

    public var config: TriggerConfig
    /// `false` = macOS 屏幕坐标系（Y 向上增长）；`true` = SwiftUI / 网页坐标系（Y 向下增长）
    public var yGrowsDown: Bool

    private var samples: [TimedPoint] = []
    private var lastTriggeredTimestamp: TimeInterval?

    public init(config: TriggerConfig = TriggerConfig(), yGrowsDown: Bool = false) {
        self.config = config
        self.yGrowsDown = yGrowsDown
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    /// 喂入一个未按下任何按键时的鼠标移动采样点；识别成功返回对应手势与中心坐标。
    public mutating func registerMove(
        at point: CGPoint,
        timestamp: TimeInterval
    ) -> MouseGestureMatch? {
        guard config.enabled, config.gestureEnabled, !config.enabledGestures.isEmpty else {
            return nil
        }

        let cooldownSec = Double(config.cooldownMs) / 1000.0
        if let lastTrig = lastTriggeredTimestamp, (timestamp - lastTrig) < cooldownSec {
            return nil
        }

        // 若停顿超过 0.50 秒，清空旧轨迹重新开始，避免无关历史轨迹干扰
        if let last = samples.last {
            let dt = timestamp - last.timestamp
            if dt < 0 || dt > 0.50 {
                samples.removeAll(keepingCapacity: true)
            } else if Self.distance(last.point, point) < 5.0 {
                return nil
            }
        }

        samples.append(TimedPoint(point: point, timestamp: timestamp))

        let windowSec = max(1.2, Double(config.gestureMaxDurationMs) / 1000.0 + 0.6)
        let cutoff = timestamp - windowSec
        if let firstValid = samples.firstIndex(where: { $0.timestamp >= cutoff }), firstValid > 0 {
            samples.removeFirst(firstValid)
        }
        if samples.count > 180 {
            samples.removeFirst(samples.count - 180)
        }

        guard samples.count >= 8 else { return nil }

        // 按辨识复杂度从高到低依次检测：五角星 → 三角形 → Z字 → 画圆
        if config.enabledGestures.contains(.star), let match = detectStar() {
            lastTriggeredTimestamp = timestamp
            reset()
            return match
        }
        if config.enabledGestures.contains(.triangle), let match = detectTriangle() {
            lastTriggeredTimestamp = timestamp
            reset()
            return match
        }
        if config.enabledGestures.contains(.zShape), let match = detectZShape() {
            lastTriggeredTimestamp = timestamp
            reset()
            return match
        }
        if config.enabledGestures.contains(.circle), let match = detectCircle() {
            lastTriggeredTimestamp = timestamp
            reset()
            return match
        }
        return nil
    }

    // MARK: - 1. 一笔画五角星 ☆

    private func detectStar() -> MouseGestureMatch? {
        guard samples.count >= 15 else { return nil }
        let maxDur = max(2.2, Double(config.gestureMaxDurationMs) / 1000.0 * 1.25)
        let pts = samples.map(\.point)
        let boundsAll = Self.boundingRect(pts)
        let diagAll = hypot(Double(boundsAll.width), Double(boundsAll.height))
        guard diagAll >= config.gestureMinSizePx else { return nil }

        // 尝试不同容差简化尾部折线，兼容快画与慢画
        for factor in [0.075, 0.105, 0.135] {
            let eps = max(10.0, diagAll * factor)
            let simplifiedIndices = Self.rdpIndices(pts, epsilon: eps)
            guard simplifiedIndices.count >= 6 else { continue }

            // 检查末尾 6 个顶点（5 条边），若略微过冲也检查倒数 7→6 个顶点
            let candidateOffsets = simplifiedIndices.count >= 7 ? [0, 1] : [0]
            for trimEnd in candidateOffsets {
                let endIdxInSimp = simplifiedIndices.count - 1 - trimEnd
                let startIdxInSimp = endIdxInSimp - 5
                guard startIdxInSimp >= 0 else { continue }

                let vIndices = Array(simplifiedIndices[startIdxInSimp...endIdxInSimp])
                let startSampleIdx = vIndices[0]
                let endSampleIdx = vIndices[5]
                let dur = samples[endSampleIdx].timestamp - samples[startSampleIdx].timestamp
                guard dur <= maxDur else { continue }

                let verts = vIndices.map { pts[$0] }
                let rect = Self.boundingRect(Array(pts[startSampleIdx...endSampleIdx]))
                let minSize = config.gestureMinSizePx
                guard Double(rect.width) >= minSize * 0.85,
                      Double(rect.height) >= minSize * 0.85,
                      Double(max(rect.width, rect.height)) <= 900.0
                else { continue }

                let diag = hypot(Double(rect.width), Double(rect.height))
                // 5 条边的长度均衡性
                var segLens: [Double] = []
                for i in 0..<5 {
                    segLens.append(Self.distance(verts[i], verts[i + 1]))
                }
                let avgLen = segLens.reduce(0, +) / 5.0
                guard avgLen >= minSize * 0.65,
                      (segLens.min() ?? 0) >= avgLen * 0.36,
                      (segLens.max() ?? 0) <= avgLen * 1.85
                else { continue }

                // 闭合性：终点靠近起点
                let closeDist = Self.distance(verts[0], verts[5])
                guard closeDist <= max(44.0, diag * 0.46) else { continue }

                // 4 个内部折角必须方向一致（全顺或全逆）且为五角星特征锐角（理想 144°，允许 108°~170°）
                var turns: [Double] = []
                for i in 0..<4 {
                    let t = Self.signedTurnAngle(verts[i], verts[i + 1], verts[i + 2])
                    turns.append(t)
                }
                let allPositive = turns.allSatisfy { $0 > 0 }
                let allNegative = turns.allSatisfy { $0 < 0 }
                guard allPositive || allNegative else { continue }

                let minRad = 108.0 * .pi / 180.0
                let maxRad = 172.0 * .pi / 180.0
                guard turns.allSatisfy({ abs($0) >= minRad && abs($0) <= maxRad }) else { continue }

                // 五角星核心特征：非相邻边必须存在内部自交（普通五边形/圆/螺旋为 0 交点）
                var intersections = 0
                for i in 0..<3 {
                    for j in (i + 2)..<5 {
                        if i == 0 && j == 4 { continue } // 首尾相接不算交叉
                        if Self.segmentsProperlyIntersect(verts[i], verts[i + 1], verts[j], verts[j + 1]) {
                            intersections += 1
                        }
                    }
                }
                guard intersections >= 2 else { continue }

                return MouseGestureMatch(
                    gesture: .star,
                    center: CGPoint(x: rect.midX, y: rect.midY),
                    bounds: rect
                )
            }
        }
        return nil
    }

    // MARK: - 2. 一笔画三角形 △

    private func detectTriangle() -> MouseGestureMatch? {
        guard samples.count >= 10 else { return nil }
        let maxDur = Double(config.gestureMaxDurationMs) / 1000.0
        let pts = samples.map(\.point)
        let boundsAll = Self.boundingRect(pts)
        let diagAll = hypot(Double(boundsAll.width), Double(boundsAll.height))
        guard diagAll >= config.gestureMinSizePx else { return nil }

        for factor in [0.08, 0.115] {
            let eps = max(10.0, diagAll * factor)
            let simplifiedIndices = Self.rdpIndices(pts, epsilon: eps)
            guard simplifiedIndices.count >= 4 else { continue }

            let vIndices = Array(simplifiedIndices.suffix(4))
            let startSampleIdx = vIndices[0]
            let endSampleIdx = vIndices[3]
            let dur = samples[endSampleIdx].timestamp - samples[startSampleIdx].timestamp
            guard dur <= maxDur else { continue }

            let verts = vIndices.map { pts[$0] }
            let subPts = Array(pts[startSampleIdx...endSampleIdx])
            let rect = Self.boundingRect(subPts)
            let minSize = config.gestureMinSizePx
            guard Double(rect.width) >= minSize * 0.85,
                  Double(rect.height) >= minSize * 0.85,
                  Double(max(rect.width, rect.height)) <= 850.0
            else { continue }

            let diag = hypot(Double(rect.width), Double(rect.height))
            let segs = [
                Self.distance(verts[0], verts[1]),
                Self.distance(verts[1], verts[2]),
                Self.distance(verts[2], verts[3])
            ]
            let avgLen = segs.reduce(0, +) / 3.0
            guard avgLen >= minSize * 0.65,
                  (segs.min() ?? 0) >= avgLen * 0.35,
                  (segs.max() ?? 0) <= avgLen * 1.90
            else { continue }

            // 严格闭合且非自交（避免五角星画到第 3 笔交叉时被提前误判为三角形）
            guard Self.distance(verts[0], verts[3]) <= max(30.0, diag * 0.28) else { continue }
            guard !Self.segmentsProperlyIntersect(verts[0], verts[1], verts[2], verts[3]) else { continue }

            // 三个转角同向且在三角形合理范围（理想 120°，允许 85°~138°，与五角星 144° 锐角清晰区分）
            let t1 = Self.signedTurnAngle(verts[0], verts[1], verts[2])
            let t2 = Self.signedTurnAngle(verts[1], verts[2], verts[3])
            let t3 = Self.signedTurnAngle(verts[2], verts[3], verts[1])
            let sameSign = (t1 > 0 && t2 > 0 && t3 > 0) || (t1 < 0 && t2 < 0 && t3 < 0)
            guard sameSign else { continue }

            let minTurn = 85.0 * .pi / 180.0
            let maxTurn = 138.0 * .pi / 180.0
            guard abs(t1) >= minTurn && abs(t1) <= maxTurn,
                  abs(t2) >= minTurn && abs(t2) <= maxTurn,
                  abs(t3) >= 75.0 * .pi / 180.0 && abs(t3) <= 160.0 * .pi / 180.0
            else { continue }

            // 边直度校验：防止手画圆被误判成三角形（圆弧偏离弦线的最大垂距明显更大）
            let maxEdgeDev = max(
                Self.maxDeviation(pts, from: vIndices[0], to: vIndices[1]),
                max(
                    Self.maxDeviation(pts, from: vIndices[1], to: vIndices[2]),
                    Self.maxDeviation(pts, from: vIndices[2], to: vIndices[3])
                )
            )
            guard maxEdgeDev <= diag * 0.135 else { continue }

            return MouseGestureMatch(
                gesture: .triangle,
                center: CGPoint(x: rect.midX, y: rect.midY),
                bounds: rect
            )
        }
        return nil
    }

    // MARK: - 3. 一笔画 Z 字

    private func detectZShape() -> MouseGestureMatch? {
        guard samples.count >= 9 else { return nil }
        let maxDur = Double(config.gestureMaxDurationMs) / 1000.0
        let pts = samples.map(\.point)
        let boundsAll = Self.boundingRect(pts)
        let diagAll = hypot(Double(boundsAll.width), Double(boundsAll.height))
        guard diagAll >= config.gestureMinSizePx else { return nil }

        let eps = max(10.0, diagAll * 0.09)
        let simplifiedIndices = Self.rdpIndices(pts, epsilon: eps)
        guard simplifiedIndices.count >= 4 else { return nil }

        let vIndices = Array(simplifiedIndices.suffix(4))
        let startSampleIdx = vIndices[0]
        let endSampleIdx = vIndices[3]
        let dur = samples[endSampleIdx].timestamp - samples[startSampleIdx].timestamp
        guard dur <= maxDur else { return nil }

        let verts = vIndices.map { pts[$0] }
        let subPts = Array(pts[startSampleIdx...endSampleIdx])
        let rect = Self.boundingRect(subPts)
        let minSize = config.gestureMinSizePx
        guard Double(rect.width) >= minSize * 0.85,
              Double(rect.height) >= minSize * 0.75,
              Double(max(rect.width, rect.height)) <= 850.0
        else { return nil }

        let diag = hypot(Double(rect.width), Double(rect.height))
        // 非闭合图形
        guard Self.distance(verts[0], verts[3]) >= diag * 0.50 else { return nil }

        // 统一归一化到 Y 向下方向（屏幕自顶向下阅读方向）来判定 Z 方向
        let ySign: Double = yGrowsDown ? 1.0 : -1.0
        let dx1 = Double(verts[1].x - verts[0].x)
        let dy1 = Double(verts[1].y - verts[0].y) * ySign
        let dx2 = Double(verts[2].x - verts[1].x)
        let dy2 = Double(verts[2].y - verts[1].y) * ySign
        let dx3 = Double(verts[3].x - verts[2].x)
        let dy3 = Double(verts[3].y - verts[2].y) * ySign

        let l1 = hypot(dx1, dy1)
        let l2 = hypot(dx2, dy2)
        let l3 = hypot(dx3, dy3)
        guard l1 >= minSize * 0.60, l2 >= minSize * 0.70, l3 >= minSize * 0.60 else { return nil }

        // 笔顺：第 1 笔向右，第 2 笔向左下，第 3 笔向右
        guard dx1 > 0, abs(dy1) <= dx1 * 0.58 else { return nil }
        guard dx2 < 0, dy2 > 0, abs(dx2) >= minSize * 0.40, dy2 >= minSize * 0.45 else { return nil }
        guard dx3 > 0, abs(dy3) <= dx3 * 0.58 else { return nil }

        // 两个折角方向相反且锐利
        let t1 = Self.signedTurnAngle(verts[0], verts[1], verts[2])
        let t2 = Self.signedTurnAngle(verts[1], verts[2], verts[3])
        guard t1 * t2 < 0 else { return nil }
        let minTurn = 100.0 * .pi / 180.0
        let maxTurn = 172.0 * .pi / 180.0
        guard abs(t1) >= minTurn && abs(t1) <= maxTurn,
              abs(t2) >= minTurn && abs(t2) <= maxTurn
        else { return nil }

        return MouseGestureMatch(
            gesture: .zShape,
            center: CGPoint(x: rect.midX, y: rect.midY),
            bounds: rect
        )
    }

    // MARK: - 4. 画圆 ○（顺时针或逆时针）

    private func detectCircle() -> MouseGestureMatch? {
        guard samples.count >= 12 else { return nil }

        // 轻度抽稀（间距 >= 9px）消除触控板微锯齿，使转角累计更平滑稳定
        var decimated: [TimedPoint] = [samples[0]]
        for item in samples.dropFirst() {
            if Self.distance(decimated.last!.point, item.point) >= 9.0 {
                decimated.append(item)
            }
        }
        if decimated.last?.timestamp != samples.last?.timestamp, let last = samples.last {
            decimated.append(last)
        }
        guard decimated.count >= 10 else { return nil }

        let maxDur = Double(config.gestureMaxDurationMs) / 1000.0
        let endIdx = decimated.count - 1
        var cumulativeSigned = 0.0
        var posTurn = 0.0
        var negTurn = 0.0
        var maxSingleTurn = 0.0

        // 从尾部向前累计有向转角，天然忽略画圆前的接近直线
        for i in stride(from: endIdx - 2, through: 0, by: -1) {
            let dur = decimated[endIdx].timestamp - decimated[i].timestamp
            if dur > maxDur { break }

            let turn = Self.signedTurnAngle(decimated[i].point, decimated[i + 1].point, decimated[i + 2].point)
            cumulativeSigned += turn
            if turn >= 0 {
                posTurn += turn
            } else {
                negTurn += -turn
            }
            maxSingleTurn = max(maxSingleTurn, abs(turn))

            let absCum = abs(cumulativeSigned)
            if absCum > 7.4 { break }

            // 当累计转角接近完整一圈（295°~415°）时校验圆形度与闭合性
            if absCum >= 5.15 && (endIdx - i) >= 8 {
                let totalAbs = posTurn + negTurn
                guard totalAbs > 0, max(posTurn, negTurn) / totalAbs >= 0.80 else { continue }
                // 防止急折尖角多边形/五角星被误认作圆
                guard maxSingleTurn <= 115.0 * .pi / 180.0 else { continue }

                let slice = Array(decimated[i...endIdx].map(\.point))
                let rect = Self.boundingRect(slice)
                let w = Double(rect.width)
                let h = Double(rect.height)
                let minSize = config.gestureMinSizePx
                guard w >= minSize, h >= minSize, max(w, h) <= 820.0 else { continue }
                guard min(w, h) / max(w, h) >= 0.50 else { continue }

                let closeDist = Self.distance(slice.first!, slice.last!)
                guard closeDist <= max(36.0, max(w, h) * 0.48) else { continue }

                // 计算质心与半径离散度（圆形度）
                let cx = slice.reduce(0.0) { $0 + Double($1.x) } / Double(slice.count)
                let cy = slice.reduce(0.0) { $0 + Double($1.y) } / Double(slice.count)
                let center = CGPoint(x: cx, y: cy)
                let radii = slice.map { Self.distance($0, center) }
                let meanR = radii.reduce(0, +) / Double(radii.count)
                guard meanR >= minSize * 0.34 else { continue }

                let variance = radii.reduce(0.0) { $0 + ($1 - meanR) * ($1 - meanR) } / Double(radii.count)
                let stdRatio = sqrt(variance) / meanR
                guard stdRatio <= 0.31 else { continue }

                // 路径长度与理论周长比值合理（排除原地乱涂）
                var pathLen = 0.0
                for k in 0..<(slice.count - 1) {
                    pathLen += Self.distance(slice[k], slice[k + 1])
                }
                let expectedCirc = 2.0 * .pi * meanR
                guard pathLen >= expectedCirc * 0.72 && pathLen <= expectedCirc * 1.65 else { continue }

                return MouseGestureMatch(
                    gesture: .circle,
                    center: CGPoint(x: rect.midX, y: rect.midY),
                    bounds: rect
                )
            }
        }
        return nil
    }

    // MARK: - 几何辅助工具

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(b.x - a.x), Double(b.y - a.y))
    }

    private static func boundingRect(_ pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func signedTurnAngle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
        let v1x = Double(b.x - a.x)
        let v1y = Double(b.y - a.y)
        let v2x = Double(c.x - b.x)
        let v2y = Double(c.y - b.y)
        let cross = v1x * v2y - v1y * v2x
        let dot = v1x * v2x + v1y * v2y
        return atan2(cross, dot)
    }

    private static func perpendicularDistance(_ p: CGPoint, lineStart a: CGPoint, lineEnd b: CGPoint) -> Double {
        let dx = Double(b.x - a.x)
        let dy = Double(b.y - a.y)
        let denom = hypot(dx, dy)
        if denom < 1e-6 {
            return distance(p, a)
        }
        let num = abs(dy * Double(p.x) - dx * Double(p.y) + Double(b.x) * Double(a.y) - Double(b.y) * Double(a.x))
        return num / denom
    }

    private static func maxDeviation(_ pts: [CGPoint], from start: Int, to end: Int) -> Double {
        guard end - start >= 2 else { return 0 }
        let a = pts[start]
        let b = pts[end]
        var best = 0.0
        for i in (start + 1)..<end {
            best = max(best, perpendicularDistance(pts[i], lineStart: a, lineEnd: b))
        }
        return best
    }

    private static func rdpIndices(_ pts: [CGPoint], epsilon: Double) -> [Int] {
        guard pts.count >= 2 else { return Array(pts.indices) }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true

        var stack: [(Int, Int)] = [(0, pts.count - 1)]
        while let (start, end) = stack.popLast() {
            guard end - start >= 2 else { continue }
            var maxDist = 0.0
            var split = start
            for i in (start + 1)..<end {
                let d = perpendicularDistance(pts[i], lineStart: pts[start], lineEnd: pts[end])
                if d > maxDist {
                    maxDist = d
                    split = i
                }
            }
            if maxDist > epsilon {
                keep[split] = true
                stack.append((start, split))
                stack.append((split, end))
            }
        }
        return keep.enumerated().compactMap { $0.element ? $0.offset : nil }
    }

    private static func segmentsProperlyIntersect(_ a1: CGPoint, _ a2: CGPoint, _ b1: CGPoint, _ b2: CGPoint) -> Bool {
        func cross(_ o: CGPoint, _ p: CGPoint, _ q: CGPoint) -> Double {
            Double(p.x - o.x) * Double(q.y - o.y) - Double(p.y - o.y) * Double(q.x - o.x)
        }
        let d1 = cross(a1, a2, b1)
        let d2 = cross(a1, a2, b2)
        let d3 = cross(b1, b2, a1)
        let d4 = cross(b1, b2, a2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0))
            && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}
