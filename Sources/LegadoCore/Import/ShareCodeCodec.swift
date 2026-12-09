import Foundation

public enum ShareCodeType: String, CaseIterable, Codable, Equatable, Sendable {
    case bookSource = "sy"
    case rssSource = "dy"
    case dictRule = "zd"
    case replaceRule = "jh"
    case txtTocRule = "ml"
    case httpTTS = "ld"

    public var displayName: String {
        switch self {
        case .bookSource: "书源"
        case .rssSource: "RSS 源"
        case .dictRule: "词典规则"
        case .replaceRule: "净化规则"
        case .txtTocRule: "TXT 目录规则"
        case .httpTTS: "在线朗读"
        }
    }

    public var deepLinkKind: String {
        switch self {
        case .bookSource: "bookSource"
        case .rssSource: "rssSource"
        case .dictRule: "dictRule"
        case .replaceRule: "replaceRule"
        case .txtTocRule: "textTocRule"
        case .httpTTS: "httpTTS"
        }
    }
}

public struct ShareCodePayload: Equatable, Sendable {
    public let url: String
    public let type: ShareCodeType?
    public let rawType: String
    public let customWord: String
    public let expiresAtMillis: Int64?
    public let isExpired: Bool

    public init(
        url: String,
        type: ShareCodeType?,
        rawType: String,
        customWord: String = "",
        expiresAtMillis: Int64? = nil,
        isExpired: Bool = false
    ) {
        self.url = url
        self.type = type
        self.rawType = rawType
        self.customWord = customWord
        self.expiresAtMillis = expiresAtMillis
        self.isExpired = isExpired
    }
}

/// Compatible with Android Legado Sigma (`StringUtils.toShibboleth` / `unShibboleth`).
public enum ShareCodeCodec {
    private static let mappings: [(key: String, replacements: [String])] = [
        ("https://", ["#L:"]),
        ("json", ["串", "穿", "船", "传", "🚢"]),
        ("zip", ["压", "亚", "呀", "牙", "🦆"]),
        ("com", ["🛜1", "🌐1", "🌏1"]),
        ("net", ["🛜3", "🌐3", "🌏3"]),
        ("org", ["🛜7", "🌐7", "🌏7"]),
        ("xyz", ["🛜8", "🌐8", "🌏8"]),
        ("cn", ["🛜2", "🌐2", "🌏2"]),
        ("me", ["🛜9", "🌐9", "🌏9"]),
        (".", ["电", "店", "垫", "殿", "。"]),
        ("%", ["白", "百", "拜", "摆", "💯"]),
        ("/", ["杠", "刚", "钢", "岗", "🎹"]),
        ("4", ["四", "是", "时", "丝", "🕓"]),
        ("5", ["五", "武", "误", "勿", "🕔"]),
        ("6", ["六", "刘", "留", "陆", "🕕"]),
        ("0", ["零", "另", "玲", "灵", "⏰"])
    ]

    private static let reverseMappings: [(replacement: String, original: String)] = {
        mappings.flatMap { entry in
            entry.replacements.map { ($0, entry.key) }
        }
        .sorted { $0.replacement.count > $1.replacement.count }
    }()

    public static func containsShareCode(_ text: String) -> Bool {
        text.contains("#L:")
    }

    public static func encode(
        url: String,
        type: ShareCodeType,
        expiryDays: Int = 0,
        customWord: String = "Sigma",
        now: Date = Date()
    ) -> String {
        let nowMs = Int64(now.timeIntervalSince1970 * 1_000)
        var seed = UInt64(bitPattern: nowMs)
        var encoded = ""
        var index = url.startIndex

        while index < url.endIndex {
            var matched: (key: String, replacements: [String])?
            for entry in mappings {
                if url[index...].hasPrefix(entry.key) {
                    matched = entry
                    break
                }
            }
            if let matched {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let pick = Int((seed >> 33) % UInt64(matched.replacements.count))
                encoded.append(matched.replacements[pick])
                index = url.index(index, offsetBy: matched.key.count)
            } else {
                encoded.append(url[index])
                index = url.index(after: index)
            }
        }

        let expiresAt: Int64 = expiryDays < 1
            ? 0
            : nowMs + Int64(expiryDays) * 24 * 60 * 60 * 1_000
        let expiryPrefix = String(String(expiresAt).prefix(7))
        return "复制口令到阅读导入\(encoded)！\(type.rawValue)©\(expiryPrefix)¥\(customWord)^"
    }

    public static func decode(_ text: String, now: Date = Date()) -> ShareCodePayload? {
        guard let startRange = text.range(of: "#L:") else { return nil }
        let bodyStart = startRange.lowerBound
        let bangRange = text.range(of: "！", range: bodyStart..<text.endIndex)
        let encodedURL = String(bangRange.map { text[bodyStart..<$0.lowerBound] } ?? text[bodyStart...])

        var rawType = ""
        var customWord = ""
        var expiresAtMillis: Int64?
        var isExpired = false

        if let bangRange {
            let afterBang = bangRange.upperBound
            if let copyRange = text.range(of: "©", range: afterBang..<text.endIndex) {
                rawType = String(text[afterBang..<copyRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let afterCopy = copyRange.upperBound
                if let yenRange = text.range(of: "¥", range: afterCopy..<text.endIndex) {
                    let expiryText = String(text[afterCopy..<yenRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let prefixNumber = Int64(expiryText), prefixNumber > 0 {
                        let millis = prefixNumber * 1_000_000
                        expiresAtMillis = millis
                        let nowMs = Int64(now.timeIntervalSince1970 * 1_000)
                        isExpired = millis < nowMs
                    }
                    let afterYen = yenRange.upperBound
                    if let caretRange = text.range(of: "^", range: afterYen..<text.endIndex) {
                        customWord = String(text[afterYen..<caretRange.lowerBound])
                    }
                }
            }
        }

        var decodedURL = encodedURL
        for pair in reverseMappings {
            decodedURL = decodedURL.replacingOccurrences(of: pair.replacement, with: pair.original)
        }
        decodedURL = decodedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: decodedURL),
              let scheme = parsed.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              parsed.host?.isEmpty == false else {
            return nil
        }

        return ShareCodePayload(
            url: decodedURL,
            type: ShareCodeType(rawValue: rawType),
            rawType: rawType,
            customWord: customWord,
            expiresAtMillis: expiresAtMillis,
            isExpired: isExpired
        )
    }
}

public enum DetectedRuleKind: String, Equatable, Sendable {
    case bookSource
    case rssSource
    case replaceRule
    case theme
    case dictRule
    case txtTocRule
    case httpTTS
}

public enum RuleAutoDetector {
    public static func detect(data: Data) -> DetectedRuleKind? {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let cleaned = data.starts(with: bom) ? Data(data.dropFirst(3)) : data
        guard let object = try? JSONSerialization.jsonObject(with: cleaned) else { return nil }
        let sample: [String: Any]?
        if let dict = object as? [String: Any] {
            sample = dict
        } else if let array = object as? [[String: Any]] {
            sample = array.first
        } else {
            sample = nil
        }
        guard let sample else { return nil }
        if sample["bookSourceUrl"] != nil { return .bookSource }
        if sample["sourceUrl"] != nil { return .rssSource }
        if sample["pattern"] != nil { return .replaceRule }
        if sample["themeName"] != nil { return .theme }
        if sample["showRule"] != nil { return .dictRule }
        if sample["name"] != nil && sample["rule"] != nil { return .txtTocRule }
        if sample["name"] != nil && sample["url"] != nil { return .httpTTS }
        return nil
    }
}

public struct TxtTocRuleImporter: Sendable {
    public init() {}

    public func decode(_ data: Data) throws -> [TxtTocRule] {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let cleaned = data.starts(with: bom) ? Data(data.dropFirst(3)) : data
        guard !cleaned.isEmpty else { throw BookSourceImportError.emptyDocument }
        let decoder = JSONDecoder()
        let items: [TxtTocRule]
        if let array = try? decoder.decode([TxtTocRule].self, from: cleaned) {
            items = array
        } else {
            items = [try decoder.decode(TxtTocRule.self, from: cleaned)]
        }
        return items.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func merge(_ incoming: [TxtTocRule], into existing: [TxtTocRule]) -> [TxtTocRule] {
        var result = existing
        var byID = Dictionary(uniqueKeysWithValues: result.enumerated().map { ($1.id, $0) })
        for item in incoming {
            if let idx = byID[item.id] {
                result[idx] = item
            } else {
                byID[item.id] = result.count
                result.append(item)
            }
        }
        return result.sorted { $0.serialNumber < $1.serialNumber }
    }
}

public struct HttpTTSImporter: Sendable {
    public init() {}

    public func decode(_ data: Data) throws -> [HttpTTS] {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let cleaned = data.starts(with: bom) ? Data(data.dropFirst(3)) : data
        guard !cleaned.isEmpty else { throw BookSourceImportError.emptyDocument }
        let decoder = JSONDecoder()
        let items: [HttpTTS]
        if let array = try? decoder.decode([HttpTTS].self, from: cleaned) {
            items = array
        } else {
            items = [try decoder.decode(HttpTTS.self, from: cleaned)]
        }
        return items.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func merge(_ incoming: [HttpTTS], into existing: [HttpTTS]) -> [HttpTTS] {
        var result = existing
        var byID = Dictionary(uniqueKeysWithValues: result.enumerated().map { ($1.id, $0) })
        for item in incoming {
            if let idx = byID[item.id] {
                result[idx] = item
            } else {
                byID[item.id] = result.count
                result.append(item)
            }
        }
        return result.sorted { $0.name < $1.name }
    }
}
