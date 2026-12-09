import Foundation
import Testing
@testable import LegadoCore

struct ShareCodeAndDeepLinkTests {
    @Test func shareCodeRoundTripsForAllRuleTypes() throws {
        let sampleURL = "https://example.com/rules/book_4560.json"
        for type in ShareCodeType.allCases {
            let encoded = ShareCodeCodec.encode(url: sampleURL, type: type, expiryDays: 7, now: Date(timeIntervalSince1970: 1_700_000_000))
            #expect(ShareCodeCodec.containsShareCode(encoded))
            #expect(encoded.contains("！\(type.rawValue)©"))
            #expect(encoded.hasSuffix("¥Sigma^"))

            let decoded = try #require(ShareCodeCodec.decode(encoded, now: Date(timeIntervalSince1970: 1_700_000_000)))
            #expect(decoded.url == sampleURL)
            #expect(decoded.type == type)
            #expect(decoded.customWord == "Sigma")
            #expect(!decoded.isExpired)
        }
    }

    @Test func shareCodeDecodesAndroidSigmaGeneratedPayload() throws {
        // Simulates an Android StringUtils.toShibboleth output with mixed emoji/Chinese mappings
        let androidToken = "复制口令到阅读导入#L:raw电github电🌐1杠user杠repo杠main杠sources电🚢！sy©1799999¥Sigma^"
        let decoded = try #require(ShareCodeCodec.decode(androidToken, now: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(decoded.url == "https://raw.github.com/user/repo/main/sources.json")
        #expect(decoded.type == .bookSource)
        #expect(decoded.customWord == "Sigma")
    }

    @Test func shareCodeParsesThroughRuleImportInputAndChecksTypeBoundary() throws {
        let url = "https://example.com/sources.json"
        let bookCode = ShareCodeCodec.encode(url: url, type: .bookSource)
        let parsed = try RuleImportInput.parse(bookCode, kind: "bookSource")
        #expect(parsed == .remote(URL(string: url)!, withoutUserAgent: false))

        let rssCode = ShareCodeCodec.encode(url: url, type: .rssSource)
        #expect(throws: BookSourceImportError.self) {
            _ = try RuleImportInput.parse(rssCode, kind: "bookSource")
        }
    }

    @Test func deepLinkRouterResolvesAllAndroidImportPaths() throws {
        let cases: [(String, LegadoDeepLinkRoute)] = [
            ("legado://import/bookSource?src=https://a.test/s.json", .bookSource(src: "https://a.test/s.json")),
            ("yuedu://import/rssSource?src=https://a.test/r.json", .rssSource(src: "https://a.test/r.json")),
            ("legado://import/replaceRule?src=https://a.test/p.json", .replaceRule(src: "https://a.test/p.json")),
            ("legado://import/textTocRule?src=https://a.test/t.json", .txtTocRule(src: "https://a.test/t.json")),
            ("legado://import/httpTTS?src=https://a.test/h.json", .httpTTS(src: "https://a.test/h.json")),
            ("legado://import/dictRule?src=https://a.test/d.json", .dictRule(src: "https://a.test/d.json")),
            ("legado://import/theme?src=https://a.test/th.json", .theme(src: "https://a.test/th.json")),
            ("legado://import/readConfig?src=https://a.test/rc.zip", .readConfig(src: "https://a.test/rc.zip")),
            ("legado://import/addToBookshelf?src=https://a.test/book/1", .addToBookshelf(src: "https://a.test/book/1")),
            ("legado://import/auto?src=https://a.test/auto.json", .auto(src: "https://a.test/auto.json")),
            ("legado://booksource/importonline?src=https://a.test/s.json", .bookSource(src: "https://a.test/s.json")),
            ("legado://rsssource/importonline?src=https://a.test/r.json", .rssSource(src: "https://a.test/r.json")),
            ("legado://replace/importonline?src=https://a.test/p.json", .replaceRule(src: "https://a.test/p.json"))
        ]
        for (raw, expected) in cases {
            let url = try #require(URL(string: raw))
            #expect(RuleImportInput.parseDeepLink(url) == expected)
        }

        let ignored = [
            "legado://",
            "yuedu://",
            "legado://open",
            "legado://import/bookSource",
            "legado://import/bookSource?src=",
            "legado://import/bookSource?src=%20%20",
            "https://example.com/books",
            "sidestore://open"
        ]
        for raw in ignored {
            let url = try #require(URL(string: raw))
            #expect(RuleImportInput.parseDeepLink(url) == nil)
        }
    }

    @Test func ruleAutoDetectorAndImportersHandleTxtTocAndHttpTTS() throws {
        let tocData = Data(#"[{"id":1,"name":"章回","rule":"^第.+章","enable":true}]"#.utf8)
        #expect(RuleAutoDetector.detect(data: tocData) == .txtTocRule)
        let tocRules = try TxtTocRuleImporter().decode(tocData)
        #expect(tocRules.count == 1)
        #expect(tocRules[0].name == "章回")

        let ttsData = Data(#"[{"id":2,"name":"微软朗读","url":"https://tts.test/api"}]"#.utf8)
        #expect(RuleAutoDetector.detect(data: ttsData) == .httpTTS)
        let ttsItems = try HttpTTSImporter().decode(ttsData)
        #expect(ttsItems.count == 1)
        #expect(ttsItems[0].name == "微软朗读")

        #expect(RuleAutoDetector.detect(data: Data(#"[{"bookSourceUrl":"https://s.test"}]"#.utf8)) == .bookSource)
        #expect(RuleAutoDetector.detect(data: Data(#"[{"sourceUrl":"https://r.test"}]"#.utf8)) == .rssSource)
        #expect(RuleAutoDetector.detect(data: Data(#"[{"pattern":"ad"}]"#.utf8)) == .replaceRule)
    }
}
