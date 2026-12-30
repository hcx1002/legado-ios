import Foundation

public struct ExploreKindStyle: Codable, Hashable, Sendable {
    public var layout_flexGrow: Double?
    public var layout_flexBasisPercent: Double?
    public var layout_wrapBefore: Bool?
    public var layout_justifySelf: String?

    public init(
        layout_flexGrow: Double? = nil,
        layout_flexBasisPercent: Double? = nil,
        layout_wrapBefore: Bool? = nil,
        layout_justifySelf: String? = nil
    ) {
        self.layout_flexGrow = layout_flexGrow
        self.layout_flexBasisPercent = layout_flexBasisPercent
        self.layout_wrapBefore = layout_wrapBefore
        self.layout_justifySelf = layout_justifySelf
    }
}

public struct ExploreKind: Codable, Hashable, Identifiable, Sendable {
    public var title: String
    public var url: String?
    public var type: String
    public var action: String?
    public var chars: [String?]?
    public var defaultValue: String?
    public var viewName: String?
    public var style: ExploreKindStyle?

    public var id: String { "\(normalizedType)\u{0}\(title)\u{0}\(url ?? "")\u{0}\(action ?? "")" }

    public var normalizedType: String {
        let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "url" : trimmed
    }

    public var isInteractiveControl: Bool {
        switch normalizedType {
        case "text", "button", "toggle", "select":
            return true
        default:
            return false
        }
    }

    public var nonEmptyChars: [String] {
        var seen = Set<String>()
        return (chars ?? []).compactMap { value in
            guard let value, !value.isEmpty, seen.insert(value).inserted else { return nil }
            return value
        }
    }

    public var displayTitle: String {
        if let raw = viewName?.trimmingCharacters(in: .whitespacesAndNewlines),
           raw.count >= 2, raw.first == "'", raw.last == "'" {
            return String(raw.dropFirst().dropLast())
        }
        return title
    }

    public var navigableURL: String? {
        guard normalizedType == "url",
              let value = url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    public var isPureJavaScriptURL: Bool {
        guard let raw = navigableURL else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        return (trimmed.hasPrefix("{{") && trimmed.hasSuffix("}}"))
            || lower.hasPrefix("@js:")
            || (lower.hasPrefix("<js>") && lower.hasSuffix("</js>"))
    }

    public var isBrowserAction: Bool {
        guard isPureJavaScriptURL, let raw = navigableURL else { return false }
        return raw.contains("startBrowser") || raw.contains("openUrl")
    }

    /// Account/bookshelf/login utility entries embedded in explore lists
    /// (e.g. "个人中心", "登录...", `/get_book_shelf`). These remain manually
    /// tappable in the category bar, but should not steal initial focus or stay
    /// pinned across filter changes when real discovery categories exist.
    public var isUtilityAction: Bool {
        if isBrowserAction { return true }
        let normalizedTitle = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let utilityTitleTokens = [
            "个人中心", "我的书架", "登录", "注册", "用户后台",
            "更新书源", "使用教程", "打赏", "历史阅读", "签到"
        ]
        if utilityTitleTokens.contains(where: { normalizedTitle.contains($0) }) {
            return true
        }
        if let rawURL = navigableURL?.lowercased() {
            let utilityURLTokens = ["/get_book_shelf", "/bookshelf", "/fqhistory", "/login"]
            if utilityURLTokens.contains(where: { rawURL.contains($0) }) {
                return true
            }
        }
        return false
    }

    enum CodingKeys: String, CodingKey {
        case title, url, type, action, chars, viewName, style
        case defaultValue = "default"
    }

    public init(
        title: String,
        url: String? = nil,
        type: String = "url",
        action: String? = nil,
        chars: [String?]? = nil,
        defaultValue: String? = nil,
        viewName: String? = nil,
        style: ExploreKindStyle? = nil
    ) {
        self.title = title
        self.url = url
        self.type = type
        self.action = action
        self.chars = chars
        self.defaultValue = defaultValue
        self.viewName = viewName
        self.style = style
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = values.lossyString(forKey: .title) ?? ""
        url = values.lossyString(forKey: .url)
        type = values.lossyString(forKey: .type) ?? "url"
        action = values.lossyString(forKey: .action)
        defaultValue = values.lossyString(forKey: .defaultValue)
        viewName = values.lossyString(forKey: .viewName)
        style = try? values.decodeIfPresent(ExploreKindStyle.self, forKey: .style)
        if let decoded = try? values.decodeIfPresent([JSONValue].self, forKey: .chars) {
            chars = decoded.map { value in
                if case .null = value { return nil }
                return value.stringValue
            }
        } else if let scalar = values.lossyString(forKey: .chars) {
            chars = [scalar]
        } else {
            chars = nil
        }
    }
}

private extension KeyedDecodingContainer where Key == ExploreKind.CodingKeys {
    func lossyString(forKey key: Key) -> String? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else { return nil }
        if let value = try? decode(String.self, forKey: key) { return value }
        if let value = try? decode(Bool.self, forKey: key) { return String(value) }
        if let value = try? decode(Int64.self, forKey: key) { return String(value) }
        if let value = try? decode(Double.self, forKey: key) {
            return value.rounded() == value ? String(format: "%.0f", value) : String(value)
        }
        return nil
    }
}

public struct ExploreKindsReport: Sendable {
    public var kinds: [ExploreKind]
    public var diagnostics: [RuleDiagnostic]

    public init(kinds: [ExploreKind] = [], diagnostics: [RuleDiagnostic] = []) {
        self.kinds = kinds
        self.diagnostics = diagnostics
    }
}
