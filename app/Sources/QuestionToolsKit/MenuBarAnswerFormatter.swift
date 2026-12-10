import Foundation

/// 将题型与原始结论映射为顶部菜单栏极简隐蔽显示文本：
/// - 单选题：A/B/C/D/... → 1/2/3/4/...
/// - 多选题：ABD → 124（按升序组合）
/// - 判断题：对（✓/t/正确）→ 1；错（✗/f/错误）→ 2
/// - 简答题：去前缀后的极简核心词
public enum MenuBarAnswerFormatter {
    public enum Kind: String {
        case singleChoice
        case multipleChoice
        case trueFalse
        case shortAnswer
        case unknown
    }

    public static func formatStealthLabel(
        kind: Kind,
        dockLabel: String,
        menuBarLabel: String
    ) -> String {
        let rawDock = dockLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMenu = menuBarLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        switch kind {
        case .singleChoice:
            if let digits = mapChoiceLettersToDigits(rawDock), !digits.isEmpty {
                return String(digits.prefix(1))
            }
            if let digits = mapChoiceLettersToDigits(stripPrefixes(rawMenu)), !digits.isEmpty {
                return String(digits.prefix(1))
            }
            return rawDock.isEmpty ? "?" : rawDock

        case .multipleChoice:
            if let digits = mapChoiceLettersToDigits(rawDock), !digits.isEmpty {
                return digits
            }
            if let digits = mapChoiceLettersToDigits(stripPrefixes(rawMenu)), !digits.isEmpty {
                return digits
            }
            return rawDock.isEmpty ? "?" : rawDock

        case .trueFalse:
            if let tf = mapTrueFalseToDigit(rawDock) ?? mapTrueFalseToDigit(rawMenu) {
                return tf
            }
            return rawDock.isEmpty ? "?" : rawDock

        case .shortAnswer:
            let cleanedDock = stripPrefixes(rawDock)
            if !cleanedDock.isEmpty && cleanedDock != "简" {
                return String(cleanedDock.prefix(6))
            }
            let cleanedMenu = stripPrefixes(rawMenu)
            if !cleanedMenu.isEmpty {
                return String(cleanedMenu.prefix(8))
            }
            return "简"

        case .unknown:
            if let tf = mapTrueFalseToDigit(rawDock) {
                return tf
            }
            if let digits = mapChoiceLettersToDigits(rawDock), !digits.isEmpty {
                return digits
            }
            let fallback = stripPrefixes(rawDock.isEmpty ? rawMenu : rawDock)
            return fallback.isEmpty ? "?" : String(fallback.prefix(6))
        }
    }

    private static func mapChoiceLettersToDigits(_ text: String) -> String? {
        var digitSet = Set<Int>()
        for ch in text.uppercased() {
            switch ch {
            case "A": digitSet.insert(1)
            case "B": digitSet.insert(2)
            case "C": digitSet.insert(3)
            case "D": digitSet.insert(4)
            case "E": digitSet.insert(5)
            case "F": digitSet.insert(6)
            case "G": digitSet.insert(7)
            case "H": digitSet.insert(8)
            default: break
            }
        }
        guard !digitSet.isEmpty else { return nil }
        return digitSet.sorted().map(String.init).joined()
    }

    private static func mapTrueFalseToDigit(_ text: String) -> String? {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return nil }

        let trueTokens = ["✓", "√", "正确", "对", "true", "yes"]
        let falseTokens = ["✗", "×", "✕", "错误", "错", "false", "no"]

        for token in trueTokens where lower.contains(token) {
            return "1"
        }
        for token in falseTokens where lower.contains(token) {
            return "2"
        }
        if lower == "t" || lower == "y" || lower == "是" {
            return "1"
        }
        if lower == "f" || lower == "n" || lower == "否" {
            return "2"
        }
        return nil
    }

    private static func stripPrefixes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["答案:", "答案：", "简:", "简：", "参考答案:", "参考答案："]
        for prefix in prefixes where result.hasPrefix(prefix) {
            result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}
