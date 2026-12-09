import Foundation
import Testing
import ZIPFoundation
@testable import LegadoCore

private final class MockPhase3UIBridge: JavaScriptUIBridging, @unchecked Sendable {
    var verificationResponse: String = "ABCD"
    var requestedVerificationURL: String?
    var refreshedLoginSourceID: String?
    var refreshedContentSourceID: String?
    var refreshedTocSourceID: String?

    func showToast(_ message: String, long: Bool) {}
    func refreshExplore(sourceID: String) {}
    func startBrowser(url: String, title: String, awaitResult: Bool, sourceID: String) -> JavaScriptBrowserResult {
        JavaScriptBrowserResult(url: url, body: "ok", statusCode: 200, headers: [:])
    }

    func requestVerificationCode(imageURL: String, sourceID: String, headers: [String: String]) -> String {
        requestedVerificationURL = imageURL
        return verificationResponse
    }

    func refreshLoginView(sourceID: String) {
        refreshedLoginSourceID = sourceID
    }

    func refreshBookContent(sourceID: String) {
        refreshedContentSourceID = sourceID
    }

    func refreshBookToc(sourceID: String) {
        refreshedTocSourceID = sourceID
    }
}

@Suite(.serialized)
struct Phase3FeaturesTests {
    // MARK: - TTF Font Anti-Scraping (`QueryTTF` + JS `java.queryBase64TTF` / `java.replaceFont`)

    @Test func queryTTFParsesSyntheticFontAndDeobfuscatesText() throws {
        // Build two minimal valid TrueType fonts with identical glyph outlines mapped to different codepoints:
        // Base font:   'A' (0x41) -> outline1, 'B' (0x42) -> outline2
        // Error font:  'X' (0x58) -> outline1, 'Y' (0x59) -> outline2
        let outline1: [(Int16, Int16)] = [(10, 20), (30, 40), (50, 10)]
        let outline2: [(Int16, Int16)] = [(100, 10), (120, 80), (60, 90)]

        let baseFontData = Self.makeMinimalTTF(mappings: [
            (unicode: 0x0041, points: outline1),
            (unicode: 0x0042, points: outline2)
        ])
        let errorFontData = Self.makeMinimalTTF(mappings: [
            (unicode: 0x0058, points: outline1),
            (unicode: 0x0059, points: outline2)
        ])

        let baseTTF = try QueryTTF(data: baseFontData)
        let errorTTF = try QueryTTF(data: errorFontData)

        #expect(baseTTF.getGlyfIdByUnicode(0x41) == 1)
        #expect(baseTTF.getGlyfIdByUnicode(0x42) == 2)
        #expect(baseTTF.getGlyfByUnicode(0x41) != nil)
        #expect(baseTTF.getGlyfByUnicode(0x41) == errorTTF.getGlyfByUnicode(0x58))
        #expect(baseTTF.getGlyfByUnicode(0x42) == errorTTF.getGlyfByUnicode(0x59))

        let deobfuscated = QueryTTF.replaceFont(text: "XY-YX", errorFont: errorTTF, correctFont: baseTTF)
        #expect(deobfuscated == "AB-BA")

        // Also test via JavaScriptRuleEvaluator: java.queryBase64TTF + java.replaceFont
        let errorB64 = errorFontData.base64EncodedString()
        let baseB64 = baseFontData.base64EncodedString()
        let js = """
        var errFont = java.queryBase64TTF("\(errorB64)");
        var baseFont = java.queryBase64TTF("\(baseB64)");
        var direct = java.replaceFont("XY!", errFont, baseFont);
        var gid = baseFont.getGlyfIdByUnicode(0x41);
        direct + "|" + gid;
        """
        let evaluated = try JavaScriptRuleEvaluator().evaluate(script: js, result: .null, executionContext: .init())
        #expect(evaluated.value.stringValue == "AB!|1")
    }

    // MARK: - High-Value `java.*` JS Extensions

    @Test func jsExtensionsToNumChapterAndHtmlFormat() throws {
        #expect(JavaScriptExtensionsSupport.toNumChapter("第十二章 风云初起") == "第12章 风云初起")
        #expect(JavaScriptExtensionsSupport.toNumChapter("第一百零五章 归来") == "第105章 归来")
        #expect(JavaScriptExtensionsSupport.toNumChapter("第二千三百四十五回 终局") == "第2345回 终局")
        #expect(JavaScriptExtensionsSupport.toNumChapter("序章") == "序章")

        let js = """
        var c = java.toNumChapter("第三百零八章 决战");
        var h = java.htmlFormat("<p>第一段&nbsp;内容</p><p>第二段</p>");
        c + "||" + h;
        """
        let out = try JavaScriptRuleEvaluator().evaluate(script: js, result: .null, executionContext: .init()).value.stringValue
        #expect(out.hasPrefix("第308章 决战||"))
        #expect(out.contains("第一段"))
        #expect(out.contains("第二段"))
    }

    @Test func jsExtensionsCacheFileAndZipExtraction() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phase3-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipURL = tempDir.appendingPathComponent("sample.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        let payload = Data("Hello Legado ZIP 正文".utf8)
        try archive.addEntry(with: "chapters/ch1.txt", type: .file, uncompressedSize: Int64(payload.count), provider: { position, size in
            let start = Int(position)
            return payload.subdata(in: start..<(start + size))
        })

        let zipData = try Data(contentsOf: zipURL)
        let extracted = JavaScriptExtensionsSupport.extractZipEntry(data: zipData, entryPath: "chapters/ch1.txt")
        #expect(extracted == payload)

        // Seed cacheFile & read back via java.getZipStringContent + java.readTxtFile
        let cachedURL = JavaScriptExtensionsSupport.writeCachedFileData(zipData, forKey: "phase3-test-zip")
        #expect(cachedURL != nil)
        let pathEscaped = cachedURL!.path.replacingOccurrences(of: "\\", with: "\\\\")
        let js = """
        java.getZipStringContent("\(pathEscaped)", "chapters/ch1.txt");
        """
        let result = try JavaScriptRuleEvaluator().evaluate(script: js, result: .null, executionContext: .init()).value.stringValue
        #expect(result == "Hello Legado ZIP 正文")
    }

    @Test func jsExtensionsVerificationCodeAndRefreshHooks() throws {
        let previous = JavaScriptUIBridgeRegistry.shared.bridge()
        let mock = MockPhase3UIBridge()
        mock.verificationResponse = "9527"
        JavaScriptUIBridgeRegistry.shared.register(mock)
        defer {
            if let previous { JavaScriptUIBridgeRegistry.shared.register(previous) }
        }

        let source = BookSource(bookSourceUrl: "https://hook.example.com", bookSourceName: "钩子源")
        let js = """
        var code = java.getVerificationCode("https://hook.example.com/captcha.png");
        java.reLoginView();
        java.refreshContent();
        java.refreshBookToc();
        code;
        """
        let result = try JavaScriptRuleEvaluator().evaluate(
            script: js,
            result: .null,
            executionContext: .init(source: source)
        )
        #expect(result.value.stringValue == "9527")
        #expect(mock.requestedVerificationURL == "https://hook.example.com/captcha.png")
        #expect(mock.refreshedLoginSourceID == "https://hook.example.com")
        #expect(mock.refreshedContentSourceID == "https://hook.example.com")
        #expect(mock.refreshedTocSourceID == "https://hook.example.com")
    }

    // MARK: - `payAction` & `callBackJs` (`SourceActionService`)

    @Test func sourceActionServiceExecutesPayActionAndCallBack() async throws {
        var source = BookSource(bookSourceUrl: "https://pay.example.com", bookSourceName: "付费测试源")
        source.eventListener = true
        var contentRule = ContentRule()
        contentRule.payAction = "@js: 'https://pay.example.com/unlock?cid=' + chapter.index"
        contentRule.callBackJs = "@js: source.setVariable('lastEvent:' + event); true"
        source.ruleContent = contentRule

        let book = Book(bookUrl: "https://pay.example.com/b/1", name: "测试书", author: "作者", origin: source.bookSourceUrl)
        let chapter = BookChapter(url: "https://pay.example.com/b/1/c/7", title: "第七章", bookUrl: book.bookUrl, index: 7)

        let service = SourceActionService()
        let outcome = try await service.executePayAction(book: book, chapter: chapter, source: source)
        #expect(outcome == .openURL(URL(string: "https://pay.example.com/unlock?cid=7")!))

        // Truthy script outcome
        source.ruleContent?.payAction = "@js: true"
        let okOutcome = try await service.executePayAction(book: book, chapter: chapter, source: source)
        #expect(okOutcome == .succeeded)

        // Callback event
        let fired = await service.fireCallBack(event: SourceCallBackEvent.startRead, source: source, book: book, chapter: chapter)
        #expect(fired == true)
        let storedVar = BookSourceRuntimeStore.shared.get(sourceID: source.bookSourceUrl, key: "__sourceVariable")
        #expect(storedVar == "lastEvent:startRead")
    }

    // MARK: - Dynamic Explore Controls (`SEARCH-006`)

    @Test func exploreKindParsesInteractiveControlsAndExecutesAction() async throws {
        var source = BookSource(bookSourceUrl: "https://explore-ctrl.example.com", bookSourceName: "动态发现源")
        source.exploreUrl = """
        [
          {"title": "频道", "type": "select", "chars": ["男频", "女频"], "default": "男频", "action": "infoMap['频道'] = infoMap['频道'] + '_ok'"},
          {"title": "排序", "type": "toggle", "chars": ["↑", "↓"], "default": "↑", "viewName": "'热度'"},
          {"title": "搜索词", "type": "text"},
          {"title": "筛选", "type": "button", "action": "infoMap['clicked'] = '1'"},
          {"title": "玄幻", "url": "/xuanhuan?page={{page}}", "type": "url"}
        ]
        """

        let service = BookExploreService()
        let report = await service.kinds(for: source)
        #expect(report.kinds.count == 5)
        let controls = report.kinds.filter(\.isInteractiveControl)
        let navigable = report.kinds.filter { $0.navigableURL != nil }
        #expect(controls.count == 4)
        #expect(navigable.count == 1)
        #expect(controls[1].displayTitle == "热度")

        let updated = try await service.executeControlAction(
            source: source,
            kind: controls[0],
            infoMap: ["频道": "女频"]
        )
        #expect(updated["频道"] == "女频_ok")
    }

    // MARK: - Minimal Synthetic TrueType Font Builder

    private static func makeMinimalTTF(mappings: [(unicode: UInt16, points: [(Int16, Int16)])]) -> Data {
        func u16(_ v: UInt16) -> Data {
            var be = v.bigEndian
            return Data(bytes: &be, count: 2)
        }
        func i16(_ v: Int16) -> Data {
            var be = v.bigEndian
            return Data(bytes: &be, count: 2)
        }
        func u32(_ v: UInt32) -> Data {
            var be = v.bigEndian
            return Data(bytes: &be, count: 4)
        }

        let sorted = mappings.sorted { $0.unicode < $1.unicode }
        let numGlyphs = UInt16(sorted.count + 1) // glyph 0 = .notdef

        // 1. head table (54 bytes, indexToLocFormat = 1 for 32-bit loca offsets)
        var head = Data(repeating: 0, count: 54)
        head[50] = 0
        head[51] = 1

        // 2. maxp table (version 1.0, 32 bytes)
        var maxp = Data()
        maxp.append(u32(0x00010000))
        maxp.append(u16(numGlyphs))
        maxp.append(u16(64)) // maxPoints
        maxp.append(u16(8))  // maxContours
        maxp.append(Data(repeating: 0, count: 22))

        // 3. glyf + loca tables
        var glyf = Data()
        var locaOffsets: [UInt32] = [0] // glyph 0 empty
        locaOffsets.append(0) // end of glyph 0 == start of glyph 1

        for entry in sorted {
            var glyph = Data()
            glyph.append(i16(1)) // numberOfContours = 1
            glyph.append(i16(0)); glyph.append(i16(0)); glyph.append(i16(200)); glyph.append(i16(200))
            glyph.append(u16(UInt16(entry.points.count - 1))) // endPtsOfContours[0]
            glyph.append(u16(0)) // instructionLength = 0
            // flags: all 0x01 (onCurve, 16-bit delta x & y)
            for _ in entry.points { glyph.append(0x01) }
            // xCoordinates (delta)
            var prevX: Int16 = 0
            for (x, _) in entry.points {
                glyph.append(i16(x - prevX))
                prevX = x
            }
            // yCoordinates (delta)
            var prevY: Int16 = 0
            for (_, y) in entry.points {
                glyph.append(i16(y - prevY))
                prevY = y
            }
            while glyph.count % 4 != 0 { glyph.append(0) }
            glyf.append(glyph)
            locaOffsets.append(UInt32(glyf.count))
        }

        var loca = Data()
        for off in locaOffsets { loca.append(u32(off)) }

        // 4. cmap table (format 4, platformID 3, encodingID 1)
        let segCount = UInt16(sorted.count + 1)
        var subtable = Data()
        let length = UInt16(16 + Int(segCount) * 8)
        subtable.append(u16(4)) // format
        subtable.append(u16(length))
        subtable.append(u16(0)) // language
        subtable.append(u16(segCount * 2)) // segCountX2
        subtable.append(u16(2)) // searchRange
        subtable.append(u16(0)) // entrySelector
        subtable.append(u16(0)) // rangeShift
        // endCodes
        for item in sorted { subtable.append(u16(item.unicode)) }
        subtable.append(u16(0xFFFF))
        subtable.append(u16(0)) // reservedPad
        // startCodes
        for item in sorted { subtable.append(u16(item.unicode)) }
        subtable.append(u16(0xFFFF))
        // idDelta: (unicode + delta) mod 65536 = glyphId
        for (idx, item) in sorted.enumerated() {
            let gid = Int(idx + 1)
            let delta = Int16(truncatingIfNeeded: gid - Int(item.unicode))
            subtable.append(i16(delta))
        }
        subtable.append(i16(1))
        // idRangeOffset = 0 for all segments
        for _ in 0..<Int(segCount) { subtable.append(u16(0)) }

        var cmap = Data()
        cmap.append(u16(0)) // version
        cmap.append(u16(1)) // numTables
        cmap.append(u16(3)) // platformID = Windows
        cmap.append(u16(1)) // encodingID = Unicode BMP
        cmap.append(u32(12)) // offset to subtable
        cmap.append(subtable)

        // Assemble sfnt header + table directory
        let tableList: [(String, Data)] = [
            ("cmap", cmap),
            ("glyf", glyf),
            ("head", head),
            ("loca", loca),
            ("maxp", maxp)
        ]

        var font = Data()
        font.append(u32(0x00010000)) // sfntVersion
        font.append(u16(UInt16(tableList.count)))
        font.append(u16(64)); font.append(u16(2)); font.append(u16(16))

        var currentOffset = 12 + tableList.count * 16
        var paddedTables: [Data] = []
        for (tag, rawTable) in tableList {
            var padded = rawTable
            while padded.count % 4 != 0 { padded.append(0) }
            font.append(Data(tag.utf8))
            font.append(u32(0)) // checkSum
            font.append(u32(UInt32(currentOffset)))
            font.append(u32(UInt32(rawTable.count)))
            currentOffset += padded.count
            paddedTables.append(padded)
        }
        for table in paddedTables { font.append(table) }
        return font
    }
}
