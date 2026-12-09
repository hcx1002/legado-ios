import Foundation

public enum PayActionOutcome: Equatable, Sendable {
    case openURL(URL)
    case succeeded
    case message(String)
}

public enum SourceCallBackEvent {
    public static let startRead = "startRead"
    public static let endRead = "endRead"
    public static let saveRead = "saveRead"
    public static let addBookShelf = "addBookShelf"
    public static let delBookShelf = "delBookShelf"
    public static let clickCustomButton = "clickCustomButton"
}

public struct SourceActionService: Sendable {
    private let jsEvaluator: JavaScriptRuleEvaluator

    public init(jsEvaluator: JavaScriptRuleEvaluator = .init()) {
        self.jsEvaluator = jsEvaluator
    }

    public func executePayAction(
        book: Book,
        chapter: BookChapter,
        source: BookSource
    ) async throws -> PayActionOutcome {
        guard let rawAction = source.ruleContent?.payAction?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawAction.isEmpty else {
            throw BookSourceImportError.invalidDocument("当前书源未配置购买/解锁规则（payAction）")
        }

        if let directURL = URL(string: rawAction),
           let scheme = directURL.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           directURL.host?.isEmpty == false {
            return .openURL(directURL)
        }

        let script = stripJSWrapper(rawAction)
        let context = RuleExecutionContext(
            baseURL: chapter.url,
            source: source,
            book: book,
            chapter: chapter
        )
        let evalResult = try await RuleExecutionWorker.runRule {
            try jsEvaluator.evaluate(
                script: script,
                result: .null,
                executionContext: context
            )
        }
        let text = evalResult.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           url.host?.isEmpty == false {
            return .openURL(url)
        }
        if isTruthyResult(text) {
            return .succeeded
        }
        return .message(text.isEmpty ? "已执行解锁脚本，请刷新章节查看。" : text)
    }

    @discardableResult
    public func fireCallBack(
        event: String,
        source: BookSource?,
        book: Book,
        chapter: BookChapter? = nil,
        result: String? = nil
    ) async -> Bool {
        guard let source,
              source.eventListener,
              let rawJS = source.ruleContent?.callBackJs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawJS.isEmpty else {
            return false
        }
        let script = "var event = \(jsonStringLiteral(event));\n" + stripJSWrapper(rawJS)
        let context = RuleExecutionContext(
            baseURL: chapter?.url ?? book.bookUrl,
            source: source,
            book: book,
            chapter: chapter
        )
        do {
            let evalResult = try await RuleExecutionWorker.runRule {
                try jsEvaluator.evaluate(
                    script: script,
                    result: result.map(JSONValue.string) ?? .null,
                    executionContext: context
                )
            }
            return isTruthyResult(evalResult.value.stringValue)
        } catch {
            return false
        }
    }

    private func stripJSWrapper(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("@js:") {
            value = String(value.dropFirst(4))
        } else if value.lowercased().hasPrefix("<js>"), value.lowercased().hasSuffix("</js>") {
            value = String(value.dropFirst(4).dropLast(5))
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isTruthyResult(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !lower.isEmpty && lower != "false" && lower != "0" && lower != "null" && lower != "undefined"
    }

    private func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return str
    }
}
