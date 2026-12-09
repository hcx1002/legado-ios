import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public struct PDFBook: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func report(url: URL, originalName: String) throws -> LocalBookImportReport {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw LocalBookError.emptyFile
        }
        let attrs = document.documentAttributes ?? [:]
        let rawTitle = (attrs[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = URL(fileURLWithPath: originalName).deletingPathExtension().lastPathComponent
        let title = (rawTitle?.isEmpty == false ? rawTitle! : fallbackName)
        let author = (attrs[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subject = (attrs[PDFDocumentAttribute.subjectAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var book = Book(bookUrl: url.absoluteString, name: title, author: author, origin: "local")
        book.originName = originalName
        book.canUpdate = false
        book.intro = subject?.isEmpty == false ? subject : "PDF 文档（共 \(document.pageCount) 页）"
        book.wordCount = "\(document.pageCount) 页"

        let chapters = Self.extractChapters(document: document, bookURL: book.bookUrl)
        book.totalChapterNum = chapters.count
        book.latestChapterTitle = chapters.last?.title
        return .init(book: book, chapters: chapters)
    }

    public func chapters(book: Book) throws -> [BookChapter] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw LocalBookError.emptyFile
        }
        return Self.extractChapters(document: document, bookURL: book.bookUrl)
    }

    public func content(chapter: BookChapter) throws -> ChapterContentReport {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw LocalBookError.emptyFile
        }
        let totalPages = document.pageCount
        let startPage = min(max(Int(chapter.start ?? Int64(chapter.index)), 0), totalPages - 1)
        let rawEnd = chapter.end.map(Int.init) ?? (startPage + 1)
        let endPage = min(max(rawEnd, startPage + 1), totalPages)
        var sections: [String] = []
        for pageIndex in startPage..<endPage {
            if let text = document.page(at: pageIndex)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                sections.append(text)
            }
        }
        let body = sections.joined(separator: "\n\n")
        return .init(title: chapter.title, content: body, pagesVisited: endPage - startPage)
    }

    public func coverThumbnail(maxDimension: CGFloat = 320) -> Data? {
        guard let document = PDFDocument(url: url),
              let page = document.page(at: 0) else { return nil }
        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width > 0, mediaBox.height > 0 else { return nil }
        let scale = min(maxDimension / max(mediaBox.width, mediaBox.height), 2.0)
        let width = max(1, Int((mediaBox.width * scale).rounded()))
        let height = max(1, Int((mediaBox.height * scale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        guard let image = ctx.makeImage() else { return nil }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }

    private static func extractChapters(document: PDFDocument, bookURL: String) -> [BookChapter] {
        let totalPages = document.pageCount
        if let root = document.outlineRoot, root.numberOfChildren > 0 {
            var outlineEntries: [(title: String, pageIndex: Int)] = []
            collectOutline(node: root, document: document, depth: 0, into: &outlineEntries)
            if !outlineEntries.isEmpty {
                var chapters: [BookChapter] = []
                for (idx, item) in outlineEntries.enumerated() {
                    let nextStart: Int
                    if idx + 1 < outlineEntries.count {
                        nextStart = max(item.pageIndex + 1, outlineEntries[idx + 1].pageIndex)
                    } else {
                        nextStart = totalPages
                    }
                    var chapter = BookChapter(
                        url: "pdf://page/\(item.pageIndex)#\(idx)",
                        title: item.title,
                        bookUrl: bookURL,
                        index: idx
                    )
                    chapter.start = Int64(item.pageIndex)
                    chapter.end = Int64(min(nextStart, totalPages))
                    chapters.append(chapter)
                }
                return chapters
            }
        }
        return (0..<totalPages).map { pageIndex in
            var chapter = BookChapter(
                url: "pdf://page/\(pageIndex)",
                title: "第 \(pageIndex + 1) 页",
                bookUrl: bookURL,
                index: pageIndex
            )
            chapter.start = Int64(pageIndex)
            chapter.end = Int64(pageIndex + 1)
            return chapter
        }
    }

    private static func collectOutline(
        node: PDFOutline,
        document: PDFDocument,
        depth: Int,
        into list: inout [(title: String, pageIndex: Int)]
    ) {
        guard depth < 6 else { return }
        for idx in 0..<node.numberOfChildren {
            guard let child = node.child(at: idx) else { continue }
            if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
               !label.isEmpty,
               let page = child.destination?.page {
                let pageIndex = document.index(for: page)
                if pageIndex >= 0, pageIndex < document.pageCount {
                    let prefix = depth > 0 ? String(repeating: "  ", count: min(depth, 3)) : ""
                    list.append((prefix + label, pageIndex))
                }
            }
            if child.numberOfChildren > 0 {
                collectOutline(node: child, document: document, depth: depth + 1, into: &list)
            }
        }
    }
}
