import Foundation
import ZIPFoundation

public enum LocalArchiveClassification: Sendable, Equatable {
    case comicArchive(imageCount: Int)
    case bookArchive(entryPaths: [String])
    case unsupported
}

public struct ComicArchiveBook: Sendable {
    public static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "avif"
    ]
    public static let bookExtensions: Set<String> = ["txt", "epub", "pdf"]
    public static let entryURLScheme = "legado-zip"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func classify(url: URL) throws -> LocalArchiveClassification {
        let archive = try Archive(url: url, accessMode: .read)
        var imageCount = 0
        var bookEntries: [String] = []
        for entry in archive where entry.type == .file {
            guard !shouldIgnore(path: entry.path) else { continue }
            let ext = URL(fileURLWithPath: entry.path).pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                imageCount += 1
            } else if bookExtensions.contains(ext) {
                bookEntries.append(entry.path)
            }
        }
        bookEntries.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        let archiveExt = url.pathExtension.lowercased()
        if archiveExt == "cbz" {
            return imageCount > 0 ? .comicArchive(imageCount: imageCount) : .unsupported
        }
        if !bookEntries.isEmpty, imageCount == 0 {
            return .bookArchive(entryPaths: bookEntries)
        }
        if imageCount > 0 {
            return .comicArchive(imageCount: imageCount)
        }
        if !bookEntries.isEmpty {
            return .bookArchive(entryPaths: bookEntries)
        }
        return .unsupported
    }

    public static func extractInnerBooks(from zipURL: URL, into directory: URL) throws -> [URL] {
        let classification = try classify(url: zipURL)
        guard case .bookArchive(let entryPaths) = classification, !entryPaths.isEmpty else {
            return []
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archive = try Archive(url: zipURL, accessMode: .read)
        var extracted: [URL] = []
        for path in entryPaths {
            guard let entry = archive[path] else { continue }
            let rawName = URL(fileURLWithPath: path).lastPathComponent
            let safeName = rawName.isEmpty ? UUID().uuidString : rawName
            var destination = directory.appendingPathComponent(safeName)
            var counter = 2
            let stem = destination.deletingPathExtension().lastPathComponent
            let ext = destination.pathExtension
            while FileManager.default.fileExists(atPath: destination.path) {
                destination = directory.appendingPathComponent("\(stem) (\(counter)).\(ext)")
                counter += 1
            }
            _ = try archive.extract(entry, to: destination)
            extracted.append(destination)
        }
        return extracted
    }

    public func report(url: URL, originalName: String) throws -> LocalBookImportReport {
        let groups = try groupedImageEntries()
        guard !groups.isEmpty else { throw LocalBookError.emptyFile }
        let name = URL(fileURLWithPath: originalName).deletingPathExtension().lastPathComponent
        let totalImages = groups.reduce(0) { $0 + $1.entries.count }

        var book = Book(bookUrl: url.absoluteString, name: name, origin: "local")
        book.originName = originalName
        book.type = 2 // Comic / Image book
        book.canUpdate = false
        book.intro = "本地压缩包漫画（共 \(groups.count) 话，\(totalImages) 页）"
        book.wordCount = "\(totalImages) 页"

        let chapters = buildChapters(groups: groups, bookURL: book.bookUrl, fallbackTitle: name)
        book.totalChapterNum = chapters.count
        book.latestChapterTitle = chapters.last?.title
        return .init(book: book, chapters: chapters)
    }

    public func chapters(book: Book) throws -> [BookChapter] {
        let groups = try groupedImageEntries()
        guard !groups.isEmpty else { throw LocalBookError.emptyFile }
        return buildChapters(groups: groups, bookURL: book.bookUrl, fallbackTitle: book.name)
    }

    public func content(chapter: BookChapter) throws -> ChapterContentReport {
        let groups = try groupedImageEntries()
        guard !groups.isEmpty else { throw LocalBookError.emptyFile }
        let groupIndex = min(max(chapter.index, 0), groups.count - 1)
        let entries = groups[groupIndex].entries
        let lines = entries.map { entryPath -> String in
            let encoded = Self.encodeEntryAddress(entryPath)
            return "<img src=\"\(encoded)\">"
        }
        return .init(title: chapter.title, content: lines.joined(separator: "\n"), pagesVisited: 1)
    }

    public func loadImageData(entryPath: String) throws -> Data {
        let archive = try Archive(url: url, accessMode: .read)
        guard let entry = archive[entryPath] else {
            throw LocalBookError.missingFile
        }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        _ = try archive.extract(entry) { chunk in
            data.append(chunk)
        }
        return data
    }

    public func coverThumbnail() throws -> Data? {
        let groups = try groupedImageEntries()
        guard let firstPath = groups.first?.entries.first else { return nil }
        return try loadImageData(entryPath: firstPath)
    }

    public static func encodeEntryAddress(_ entryPath: String) -> String {
        let encoded = Data(entryPath.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(entryURLScheme)://entry/\(encoded)"
    }

    public static func decodeEntryPath(from address: String) -> String? {
        let prefix = "\(entryURLScheme)://entry/"
        guard address.hasPrefix(prefix) else { return nil }
        var base64 = String(address.dropFirst(prefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private struct EntryGroup {
        let folderName: String
        let entries: [String]
    }

    private func groupedImageEntries() throws -> [EntryGroup] {
        let archive = try Archive(url: url, accessMode: .read)
        var byFolder: [String: [String]] = [:]
        for entry in archive where entry.type == .file {
            guard !Self.shouldIgnore(path: entry.path) else { continue }
            let ext = URL(fileURLWithPath: entry.path).pathExtension.lowercased()
            guard Self.imageExtensions.contains(ext) else { continue }
            let components = entry.path.split(separator: "/").map(String.init)
            let folder: String
            if components.count >= 2 {
                folder = components.dropLast().joined(separator: "/")
            } else {
                folder = ""
            }
            byFolder[folder, default: []].append(entry.path)
        }
        let sortedFolders = byFolder.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return sortedFolders.compactMap { folder in
            guard let items = byFolder[folder], !items.isEmpty else { return nil }
            let sortedItems = items.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return EntryGroup(folderName: folder, entries: sortedItems)
        }
    }

    private func buildChapters(groups: [EntryGroup], bookURL: String, fallbackTitle: String) -> [BookChapter] {
        groups.enumerated().map { idx, group in
            let title: String
            if group.folderName.isEmpty {
                title = groups.count == 1 ? fallbackTitle : "第 \(idx + 1) 话"
            } else {
                title = group.folderName.split(separator: "/").last.map(String.init) ?? group.folderName
            }
            var chapter = BookChapter(
                url: "comic-zip://chapter/\(idx)",
                title: title,
                bookUrl: bookURL,
                index: idx
            )
            chapter.tag = "\(group.entries.count) 页"
            return chapter
        }
    }

    private static func shouldIgnore(path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        for component in components {
            if component == "__MACOSX" || component.hasPrefix(".") {
                return true
            }
        }
        return false
    }
}
