import Foundation

public enum ChineseConvertMode: Int, CaseIterable, Codable, Identifiable, Sendable {
    case off = 0
    case traditionalToSimplified = 1
    case simplifiedToTraditional = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: "关闭"
        case .traditionalToSimplified: "繁转简"
        case .simplifiedToTraditional: "简转繁"
        }
    }
}

public enum ChineseConverter {
    private static let t2sTransform = StringTransform(rawValue: "Traditional-Simplified")
    private static let s2tTransform = StringTransform(rawValue: "Simplified-Traditional")

    public static func toSimplified(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        return text.applyingTransform(t2sTransform, reverse: false) ?? text
    }

    public static func toTraditional(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        return text.applyingTransform(s2tTransform, reverse: false) ?? text
    }

    public static func convert(_ text: String, mode: ChineseConvertMode) -> String {
        switch mode {
        case .off:
            return text
        case .traditionalToSimplified:
            return toSimplified(text)
        case .simplifiedToTraditional:
            return toTraditional(text)
        }
    }
}
