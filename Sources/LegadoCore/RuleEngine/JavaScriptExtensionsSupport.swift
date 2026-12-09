import CryptoKit
import Foundation
import ZIPFoundation

/// Helper utilities backing Android `JsExtensions.kt` methods in JavaScriptCore.
public enum JavaScriptExtensionsSupport {
    private static let titleNumExpression = try? NSRegularExpression(
        pattern: #"(.*?)(第\s*)([零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+)(\s*[章节篇回集话].*)"#
    )

    public static func toNumChapter(_ text: String) -> String {
        guard !text.isEmpty,
              let regex = titleNumExpression,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let prefixRange = Range(match.range(at: 1), in: text),
              let markerRange = Range(match.range(at: 2), in: text),
              let numeralRange = Range(match.range(at: 3), in: text),
              let suffixRange = Range(match.range(at: 4), in: text),
              let number = parseChineseNumber(String(text[numeralRange])) else {
            return text
        }
        return "\(text[prefixRange])\(text[markerRange])\(number)\(text[suffixRange])"
    }

    public static func parseChineseNumber(_ raw: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "壹": 1, "二": 2, "两": 2, "贰": 2,
            "三": 3, "叁": 3, "四": 4, "肆": 4, "五": 5, "伍": 5,
            "六": 6, "陆": 6, "七": 7, "柒": 7, "八": 8, "捌": 8, "九": 9, "玖": 9
        ]
        let units: [Character: Int] = [
            "十": 10, "拾": 10, "百": 100, "佰": 100, "千": 1_000, "仟": 1_000, "万": 10_000
        ]
        var total = 0
        var section = 0
        var pending = 0
        var sawAny = false

        for ch in raw {
            if let d = digits[ch] {
                pending = d
                sawAny = true
            } else if let unit = units[ch] {
                sawAny = true
                if unit == 10_000 {
                    section += pending
                    total += max(section, 1) * 10_000
                    section = 0
                    pending = 0
                } else {
                    let multiplier = pending == 0 && unit == 10 && section == 0 ? 1 : pending
                    section += multiplier * unit
                    pending = 0
                }
            } else if let ascii = ch.wholeNumberValue {
                pending = pending * 10 + ascii
                sawAny = true
            } else {
                return nil
            }
        }
        guard sawAny else { return nil }
        return total + section + pending
    }

    public static func htmlFormat(_ html: String) -> String {
        MetadataTextSanitizer().clean(html) ?? ""
    }

    // MARK: - Persistent Script / File Cache (`java.cacheFile`, `java.importScript`)

    public static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LegadoJSCache", isDirectory: true)
    }

    public static func cachedFileData(forKey key: String, saveTimeSeconds: Int) -> Data? {
        let dir = cacheDirectory
        let fileURL = dir.appendingPathComponent(hashedFileName(for: key))
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        if saveTimeSeconds > 0,
           let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let modDate = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modDate) > TimeInterval(saveTimeSeconds) {
            return nil
        }
        return try? Data(contentsOf: fileURL)
    }

    public static func writeCachedFileData(_ data: Data, forKey key: String) -> URL? {
        let dir = cacheDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent(hashedFileName(for: key))
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            return nil
        }
    }

    public static func readTextFile(at path: String, charset: String = "UTF-8") -> String {
        guard let url = resolveSandboxedFileURL(path),
              let data = try? Data(contentsOf: url) else { return "" }
        return decodeText(data, charset: charset)
    }

    public static func extractZipEntry(data zipData: Data, entryPath: String) -> Data? {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("legado-js-zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let zipURL = tempDir.appendingPathComponent("archive.zip")
            try zipData.write(to: zipURL, options: .atomic)
            let archive = try Archive(url: zipURL, accessMode: .read)
            let normalizedTarget = entryPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let entry = archive.first(where: { candidate in
                let candidatePath = candidate.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return candidatePath == normalizedTarget || candidatePath.hasSuffix("/" + normalizedTarget)
            }) else { return nil }
            var output = Data()
            _ = try archive.extract(entry) { chunk in
                output.append(chunk)
            }
            return output
        } catch {
            return nil
        }
    }

    public static func unzipToCacheDirectory(at zipPath: String) -> String {
        guard let sourceURL = resolveSandboxedFileURL(zipPath),
              let zipData = try? Data(contentsOf: sourceURL) else { return "" }
        let hash = hashedFileName(for: zipPath)
        let destDir = cacheDirectory.appendingPathComponent("unzipped/\(hash)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let tempZip = destDir.appendingPathComponent(".source.zip")
            try zipData.write(to: tempZip, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempZip) }
            let archive = try Archive(url: tempZip, accessMode: .read)
            for entry in archive where entry.type == .file {
                let cleanRel = entry.path.split(separator: "/").filter { $0 != ".." && $0 != "." }.joined(separator: "/")
                guard !cleanRel.isEmpty else { continue }
                let target = destDir.appendingPathComponent(cleanRel)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = try archive.extract(entry, to: target)
            }
            return destDir.path
        } catch {
            return ""
        }
    }

    public static func decodeText(_ data: Data, charset: String) -> String {
        let encoding = HTTPTextDecoder.encoding(named: charset) ?? .utf8
        return String(data: HTTPTextDecoder.removingBOM(data), encoding: encoding)
            ?? String(decoding: data, as: UTF8.self)
    }

    public static func decodeBase64FontData(_ input: String) -> Data? {
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = cleaned.range(of: "base64,", options: .caseInsensitive) {
            cleaned = String(cleaned[comma.upperBound...])
        }
        return Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters)
    }

    private static func hashedFileName(for key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func resolveSandboxedFileURL(_ rawPath: String) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: URL
        if trimmed.hasPrefix("/") {
            candidate = URL(fileURLWithPath: trimmed).standardizedFileURL
        } else {
            candidate = cacheDirectory.appendingPathComponent(trimmed).standardizedFileURL
        }
        let allowedRoots = [
            cacheDirectory.standardizedFileURL.path,
            FileManager.default.temporaryDirectory.standardizedFileURL.path
        ]
        guard allowedRoots.contains(where: { candidate.path.hasPrefix($0) }) else { return nil }
        return candidate
    }
}
