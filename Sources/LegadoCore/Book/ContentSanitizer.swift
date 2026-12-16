import Foundation
import SwiftSoup

public struct MetadataTextSanitizer: Sendable {
    public init() {}

    public func clean(_ value: String?) -> String? {
        guard var value else { return nil }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        do {
            value = replacingBlockTagsWithNewlines(value)
            let document = try SwiftSoup.parseBodyFragment(value)
            try document.select("script,style,noscript").remove()
            value = try document.body()?.text(trimAndNormaliseWhitespace: false) ?? document.text()
        } catch {
            value = value.replacingOccurrences(
                of: #"<[^>]+>"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            value = (try? Parser.unescapeEntities(value, false)) ?? value
        }

        value = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
        let output = value.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let result = output.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private func replacingBlockTagsWithNewlines(_ value: String) -> String {
        value.replacingOccurrences(
            of: #"(?i)<\s*br\s*/?\s*>|<\s*/?\s*(?:p|div|li|ul|ol|section|article|blockquote|h[1-6])\b[^>]*>"#,
            with: "\n",
            options: .regularExpression
        )
    }
}

/// A '>' inside a quoted attribute is data, not the end of the image tag.
/// Keep the original ranges so text processing never rewrites image URLs.
enum ChapterImageMarkup {
    private static let startExpression = try? NSRegularExpression(pattern: #"(?i)<(?:img|mip-img)(?=[\s/>])"#)

    static func ranges(in content: String) -> [Range<String.Index>] {
        let starts = startExpression?.matches(in: content, range: NSRange(content.startIndex..., in: content)) ?? []
        var ranges: [Range<String.Index>] = []
        for match in starts {
            guard let opening = Range(match.range, in: content),
                  ranges.last.map({ $0.upperBound <= opening.lowerBound }) ?? true else { continue }
            var index = opening.upperBound
            var quote: Character?
            var jsonDepth = 0
            var jsonString = false
            var jsonBackslashQuotes = false
            var escaped = false
            while index < content.endIndex {
                let char = content[index]
                if jsonDepth > 0 {
                    if jsonBackslashQuotes {
                        if char == "\\" {
                            let next = content.index(after: index)
                            if next < content.endIndex, content[next] == "\"" {
                                jsonString.toggle()
                                index = content.index(after: next)
                                continue
                            } else if jsonString, next < content.endIndex, content[next] == "\\" {
                                let third = content.index(after: next)
                                if third < content.endIndex, content[third] == "\"" {
                                    index = content.index(after: third)
                                    continue
                                }
                            }
                        } else if !jsonString && char == "{" {
                            jsonDepth += 1
                        } else if !jsonString && char == "}" {
                            jsonDepth -= 1
                            if jsonDepth == 0 { jsonBackslashQuotes = false }
                        } else if !jsonString, let current = quote, char == current {
                            // Unescaped closing attribute quote: stop JSON mode so malformed options never swallow the chapter.
                            jsonDepth = 0
                            jsonBackslashQuotes = false
                            quote = nil
                        }
                    } else {
                        if escaped { escaped = false }
                        else if jsonString && char == "\\" { escaped = true }
                        else if char == "\"" { jsonString.toggle() }
                        else if !jsonString && char == "{" { jsonDepth += 1 }
                        else if !jsonString && char == "}" { jsonDepth -= 1 }
                    }
                } else if char == "{", quote != nil,
                          content[opening.upperBound..<index].last(where: { !$0.isWhitespace }) == "," {
                    let afterBrace = content[content.index(after: index)...].drop(while: { $0.isWhitespace })
                    if afterBrace.hasPrefix("&quot;") {
                        // HTML-entity-encoded JSON has no raw attribute-closing quotes; normal quote tracking handles it safely.
                    } else if afterBrace.hasPrefix("\\\"") {
                        jsonDepth = 1
                        jsonString = false
                        jsonBackslashQuotes = true
                        escaped = false
                    } else {
                        // Older sources concatenate raw JSON directly inside a quoted
                        // src. Treat its quotes and > characters as JSON data.
                        jsonDepth = 1
                        jsonString = false
                        jsonBackslashQuotes = false
                        escaped = false
                    }
                } else if let current = quote {
                    if char == current { quote = nil }
                } else if char == "\"" || char == "'" { quote = char }
                else if char == ">" {
                    ranges.append(opening.lowerBound..<content.index(after: index))
                    break
                }
                index = content.index(after: index)
            }
        }
        return ranges
    }

    static func mapText(in content: String, transform: (String, Bool) -> String) -> String {
        let ranges = ranges(in: content)
        guard !ranges.isEmpty else { return transform(content, true) }
        let parser = ChapterImageParser()
        var output = ""
        var start = content.startIndex
        for range in ranges {
            let rawBefore = String(content[start..<range.lowerBound])
            let text = transform(rawBefore, start == content.startIndex)
            let tag = String(content[range])
            let isInline = parser.imageSource(in: tag)
                .map { ChapterImageParser.parseAddress($0).style?.uppercased() == "TEXT" } ?? false
            if !text.isEmpty {
                if !output.isEmpty, !output.hasSuffix("\n") {
                    let prevEndedInline = !rawBefore.hasPrefix("\n")
                    if !prevEndedInline { output.append("\n") }
                }
                output.append(text)
            }
            if !output.isEmpty, !output.hasSuffix("\n") {
                if !isInline || rawBefore.hasSuffix("\n") {
                    output.append("\n")
                }
            }
            output.append(tag)
            start = range.upperBound
        }
        let rawAfter = String(content[start...])
        let text = transform(rawAfter, start == content.startIndex)
        if !text.isEmpty {
            if !output.isEmpty, !output.hasSuffix("\n") {
                output.append("\n")
            }
            output.append(text)
        }
        return output
    }
}

struct ChapterHTMLFormatter {
    private static let commentTagExpression = try? NSRegularExpression(pattern: #"(?is)<comment\b([^>]*?)(?:/?>|>\s*</comment>)"#)
    private static let attributeExpression = try? NSRegularExpression(pattern: #"(?is)\b([a-zA-Z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#)

    func format(_ html: String, baseURL: URL) -> String {
        let normalizedHTML = replacingInlineCommentTags(in: html, baseURL: baseURL)
        var protected = normalizedHTML
        var images: [(marker: String, image: String)] = []
        let token = UUID().uuidString
        let parser = ChapterImageParser()
        for (index, range) in ChapterImageMarkup.ranges(in: normalizedHTML).enumerated().reversed() {
            let src = parser.imageSource(in: String(normalizedHTML[range])) ?? ""
            // Trailing delimiter prevents marker _1 from matching the prefix of _10, _11, etc.
            let marker = "LEGADO_IMAGE_\(token)_\(index)_END"
            let url = LegadoURLBuilder.resolve(src, against: baseURL)
            let isInline = !src.isEmpty && ChapterImageParser.parseAddress(url).style?.uppercased() == "TEXT"
            images.append((marker, src.isEmpty ? "" : ChapterImageParser.markup(for: url)))
            protected.replaceSubrange(range, with: isInline ? marker : "\n\(marker)\n")
        }
        var result = MetadataTextSanitizer().clean(protected) ?? ""
        for (marker, image) in images { result = result.replacingOccurrences(of: marker, with: image) }
        return result
    }

    /// Converts iOS/source-native `<comment count="12" onPress="..."/>` or `<comment ident="..." count="12"/>`
    /// paragraph-comment tags into inline `style="TEXT"` interactive SVG image markup so they survive HTML
    /// sanitization and render inline at the end of each paragraph.
    private func replacingInlineCommentTags(in html: String, baseURL: URL) -> String {
        guard html.range(of: "<comment", options: .caseInsensitive) != nil,
              let regex = Self.commentTagExpression else { return html }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        guard !matches.isEmpty else { return html }
        var output = html
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: output),
                  let attrRange = Range(match.range(at: 1), in: output) else { continue }
            let attrs = parseAttributes(String(output[attrRange]))
            let rawCount = (attrs["count"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let onPress = (attrs["onpress"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ident = (attrs["ident"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let clickJS: String
            if !onPress.isEmpty {
                clickJS = onPress
            } else if !ident.isEmpty {
                let resolved = LegadoURLBuilder.resolve(ident, against: baseURL)
                let escapedURL = (try? String(data: JSONEncoder().encode(resolved), encoding: .utf8)) ?? "\"\""
                clickJS = "java.showReadingBrowser(\(escapedURL),\"段评\")"
            } else {
                continue
            }
            guard !rawCount.isEmpty, rawCount != "0" else { continue }
            let displayCount: String
            if let num = Int(rawCount), num > 99 {
                displayCount = "99+"
            } else {
                displayCount = rawCount
            }
            let svg = Self.makeCommentBadgeSVG(count: displayCount)
            let encodedSVG = Data(svg.utf8).base64EncodedString()
            let options: [String: String] = ["click": clickJS, "style": "TEXT"]
            guard let optionsData = try? JSONSerialization.data(withJSONObject: options, options: [.sortedKeys]),
                  let optionsJSON = String(data: optionsData, encoding: .utf8) else { continue }
            let address = "data:image/svg+xml;base64,\(encodedSVG),\(optionsJSON)"
            output.replaceSubrange(fullRange, with: ChapterImageParser.markup(for: address))
        }
        return output
    }

    private func parseAttributes(_ raw: String) -> [String: String] {
        guard let regex = Self.attributeExpression else { return [:] }
        var result: [String: String] = [:]
        for match in regex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
            guard let keyRange = Range(match.range(at: 1), in: raw) else { continue }
            let key = raw[keyRange].lowercased()
            let valueRange = (2...4).compactMap { Range(match.range(at: $0), in: raw) }.first
            if let valueRange {
                let rawValue = String(raw[valueRange])
                result[key] = (try? Parser.unescapeEntities(rawValue, true)) ?? rawValue
            }
        }
        return result
    }

    private static func makeCommentBadgeSVG(count: String) -> String {
        let escaped = count
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let bodyWidth = max(34, 16 + count.count * 12)
        let width = bodyWidth + 12
        let right = width - 2
        let innerRight = right - 9
        let textX = (10 + right) / 2
        let bubblePath = "M 19 2 L \(innerRight) 2 Q \(right) 2 \(right) 11 L \(right) 25 Q \(right) 34 \(innerRight) 34 L 19 34 Q 10 34 10 25 L 10 23 L 3 18 L 10 13 L 10 11 Q 10 2 19 2 Z"
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"36\" viewBox=\"0 0 \(width) 36\"><path d=\"\(bubblePath)\" fill=\"rgba(142,142,147,0.12)\" stroke=\"#8E8E93\" stroke-opacity=\"0.72\" stroke-width=\"2.2\"/><text x=\"\(textX)\" y=\"18\" font-size=\"19\" font-weight=\"600\" fill=\"#8E8E93\" text-anchor=\"middle\" dominant-baseline=\"central\">\(escaped)</text></svg>"
    }
}

public struct ContentProcessingReport: Sendable {
    public var title: String
    public var content: String
    public var effectiveRuleIDs: [Int64]
    public var removedDuplicateTitle: Bool
    public var diagnostics: [RuleDiagnostic]

    public init(
        title: String,
        content: String,
        effectiveRuleIDs: [Int64] = [],
        removedDuplicateTitle: Bool = false,
        diagnostics: [RuleDiagnostic] = []
    ) {
        self.title = title
        self.content = content
        self.effectiveRuleIDs = effectiveRuleIDs
        self.removedDuplicateTitle = removedDuplicateTitle
        self.diagnostics = diagnostics
    }
}

public struct ContentSanitizer: Sendable {
    private let regex: RegexEvaluator

    public init(regex: RegexEvaluator = .init()) {
        self.regex = regex
    }

    public func process(
        book: Book,
        chapter: BookChapter,
        content: String,
        rules: [ReplaceRule],
        removeDuplicateTitle: Bool = true,
        resegment: Bool = true,
        chineseConvertMode: ChineseConvertMode = .off
    ) -> ContentProcessingReport {
        let ordered = rules.filter(\.isEnabled).sorted { $0.sortOrder == $1.sortOrder ? $0.id < $1.id : $0.sortOrder < $1.sortOrder }
        var title = chapter.title
        var body = content
        var effective: [Int64] = []
        var diagnostics: [RuleDiagnostic] = []

        for rule in ordered where rule.scopeTitle && applies(rule, to: book) {
            let result = apply(rule, to: title, book: book, chapter: chapter)
            diagnostics += result.diagnostics
            if result.value != title, !result.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = result.value
                effective.append(rule.id)
            }
        }

        var removed = false
        if removeDuplicateTitle {
            let lines = body.components(separatedBy: .newlines)
            if let firstIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                let normalizedLine = normalize(lines[firstIndex])
                let normalizedTitles = [chapter.title, title, book.name + chapter.title].map(normalize).filter { !$0.isEmpty }
                if normalizedTitles.contains(normalizedLine) {
                    var updated = lines
                    updated.remove(at: firstIndex)
                    body = updated.joined(separator: "\n")
                    removed = true
                }
            }
            if !removed, let end = duplicateTitlePrefixEnd(in: body, bookName: book.name, titles: [chapter.title, title]) {
                body = String(body[end...])
                removed = true
            }
        }

        if resegment {
            body = ChapterImageMarkup.mapText(in: body) { text, isFirstText in
                // Images are paragraph boundaries, not dialogue. Processing
                // only text also keeps the stable split seed free of random
                // protection tokens and preserves signed URLs byte-for-byte.
                let processed = book.readConfig?.reSegment == true
                    ? ChapterResegmenter().process(text, chapterName: isFirstText ? chapter.title : "") : text
                return processed.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "　"))) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
            }
        }

        for rule in ordered where rule.scopeContent && applies(rule, to: book) {
            let result = apply(rule, to: body, book: book, chapter: chapter)
            diagnostics += result.diagnostics
            if result.value != body {
                body = result.value
                effective.append(rule.id)
            }
        }

        if chineseConvertMode != .off {
            title = ChineseConverter.convert(title, mode: chineseConvertMode)
            body = ChapterImageMarkup.mapText(in: body) { text, _ in
                ChineseConverter.convert(text, mode: chineseConvertMode)
            }
        }

        var seen = Set<Int64>()
        effective = effective.filter { seen.insert($0).inserted }
        return .init(
            title: title,
            content: body,
            effectiveRuleIDs: effective,
            removedDuplicateTitle: removed,
            diagnostics: diagnostics
        )
    }

    private func applies(_ rule: ReplaceRule, to book: Book) -> Bool {
        if let excluded = rule.excludeScope, !excluded.isEmpty,
           (!book.name.isEmpty && excluded.contains(book.name)) || (!book.origin.isEmpty && excluded.contains(book.origin)) { return false }
        guard let scope = rule.scope, !scope.isEmpty else { return true }
        return (!book.name.isEmpty && scope.contains(book.name)) || (!book.origin.isEmpty && scope.contains(book.origin))
    }

    private func apply(_ rule: ReplaceRule, to input: String, book: Book, chapter: BookChapter) -> (value: String, diagnostics: [RuleDiagnostic]) {
        guard !rule.pattern.isEmpty else { return (input, []) }
        do {
            if rule.isRegex {
                if rule.replacement.hasPrefix("@js:") {
                    let evaluate = JavaScriptRuleEvaluator().replacementEvaluator(
                        script: String(rule.replacement.dropFirst(4)), book: book, chapter: chapter)
                    return (try regex.replacingStrict(pattern: rule.pattern, in: input,
                        timeoutMilliseconds: rule.timeoutMillisecond, replacement: evaluate), [])
                }
                return (try regex.replacingStrict(pattern: rule.pattern, in: input, with: rule.replacement, timeoutMilliseconds: rule.timeoutMillisecond), [])
            }
            return (input.replacingOccurrences(of: rule.pattern, with: rule.replacement), [])
        } catch let error as RuleEngineError {
            return (input, [error.diagnostic])
        } catch {
            return (input, [.init(
                severity: .error,
                code: "replace.failed",
                message: "净化规则“\(rule.name)”执行失败：\(error.localizedDescription)",
                rule: rule.pattern
            )])
        }
    }

    private func normalize(_ value: String) -> String {
        value.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.punctuationCharacters.contains($0)
        }.map(String.init).joined().lowercased()
    }

    private func duplicateTitlePrefixEnd(in content: String, bookName: String, titles: [String]) -> String.Index? {
        let bookPattern = bookName.isEmpty ? "" : "|" + NSRegularExpression.escapedPattern(for: bookName)
        for title in titles where !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let titlePattern = title.components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: #"\s*"#)
            guard let expression = try? NSRegularExpression(pattern: "^(?:\\s|\\p{P}\(bookPattern))*\(titlePattern)\\s*"),
                  let match = expression.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
                  let range = Range(match.range, in: content) else { continue }
            return range.upperBound
        }
        return nil
    }
}
