import Foundation

public struct DictLookupResult: Equatable, Sendable {
    public let ruleName: String
    public let word: String
    public let rawResult: String
    public let plainText: String
    public let finalURL: URL?

    public init(
        ruleName: String,
        word: String,
        rawResult: String,
        plainText: String,
        finalURL: URL? = nil
    ) {
        self.ruleName = ruleName
        self.word = word
        self.rawResult = rawResult
        self.plainText = plainText
        self.finalURL = finalURL
    }
}

public struct DictRuleImporter: Sendable {
    public init() {}

    public func decode(_ data: Data) throws -> [DictRule] {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let cleaned = data.starts(with: bom) ? Data(data.dropFirst(3)) : data
        guard !cleaned.isEmpty else { throw BookSourceImportError.emptyDocument }
        let decoder = JSONDecoder()
        let items: [DictRule]
        if let array = try? decoder.decode([DictRule].self, from: cleaned) {
            items = array
        } else {
            items = [try decoder.decode(DictRule.self, from: cleaned)]
        }
        return items.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.urlRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public func merge(_ incoming: [DictRule], into existing: [DictRule]) -> [DictRule] {
        var result = existing
        var indexByName = Dictionary(uniqueKeysWithValues: result.enumerated().map { ($1.name, $0) })
        for item in incoming {
            if let idx = indexByName[item.name] {
                result[idx] = item
            } else {
                indexByName[item.name] = result.count
                result.append(item)
            }
        }
        return result.sorted {
            $0.sortNumber == $1.sortNumber ? $0.name < $1.name : $0.sortNumber < $1.sortNumber
        }
    }
}

public struct DictRuleService: Sendable {
    private let transport: any HTTPTransport
    private let engine: RuleEngine
    private let urlBuilder: LegadoURLBuilder

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport.shared,
        engine: RuleEngine = .init(),
        urlBuilder: LegadoURLBuilder = .init()
    ) {
        self.transport = transport
        self.engine = engine
        self.urlBuilder = urlBuilder
    }

    public func lookup(word rawWord: String, rule: DictRule) async throws -> DictLookupResult {
        let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else {
            throw BookSourceImportError.invalidDocument("请输入要查询的词语")
        }
        let template = rule.urlRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else {
            throw BookSourceImportError.invalidDocument("词典规则缺少 URL 规则")
        }

        let prepared = try urlBuilder.prepare(template, context: URLTemplateContext(key: word, page: 1))
        var response = try await transport.data(for: prepared.urlRequest())
        response.requestedCharset = prepared.charset
        let body = response.decodedText

        let showRule = rule.showRule.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawOutput: String
        if showRule.isEmpty {
            rawOutput = body
        } else {
            let context = RuleExecutionContext(
                baseURL: response.finalURL.absoluteString,
                key: word,
                page: 1
            )
            let evaluated = await engine.evaluate(
                showRule,
                inText: body,
                baseURL: response.finalURL.absoluteString,
                context: context
            )
            let combined = evaluated.values.compactMap(\.stringValue).joined(separator: "\n")
            let joined = combined.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            if !joined.isEmpty {
                rawOutput = joined
            } else if let error = evaluated.diagnostics.first(where: { $0.severity == .error }) {
                throw BookSourceImportError.invalidDocument(error.message)
            } else {
                rawOutput = ""
            }
        }

        let cleaned = MetadataTextSanitizer().clean(rawOutput) ?? rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        return DictLookupResult(
            ruleName: rule.name,
            word: word,
            rawResult: rawOutput,
            plainText: cleaned,
            finalURL: response.finalURL
        )
    }
}
