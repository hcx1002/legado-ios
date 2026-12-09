import CryptoKit
import Foundation

public enum QueryTTFError: Error, LocalizedError, Equatable {
    case invalidHeader
    case missingTable(String)
    case outOfBounds

    public var errorDescription: String? {
        switch self {
        case .invalidHeader: "TTF 字体文件头无效"
        case .missingTable(let tag): "TTF 字体缺少必要表：\(tag)"
        case .outOfBounds: "TTF 字体数据越界"
        }
    }
}

/// Pure Swift port of Android Legado `QueryTTF.java` for TTF font anti-scraping deobfuscation.
public final class QueryTTF: Sendable {
    public let unicodeToGlyphId: [Int: Int]
    public let unicodeToGlyph: [Int: String]
    public let glyphToUnicode: [String: Int]

    public init(data: Data) throws {
        var reader = BigEndianReader(data: data)
        guard data.count >= 12 else { throw QueryTTFError.invalidHeader }
        _ = try reader.readUInt32() // sfntVersion
        let numTables = Int(try reader.readUInt16())
        _ = try reader.readUInt16() // searchRange
        _ = try reader.readUInt16() // entrySelector
        _ = try reader.readUInt16() // rangeShift

        var tables: [String: (offset: Int, length: Int)] = [:]
        for _ in 0..<numTables {
            let tagBytes = try reader.readBytes(4)
            let tag = String(decoding: tagBytes, as: UTF8.self)
            _ = try reader.readUInt32() // checkSum
            let offset = Int(try reader.readUInt32())
            let length = Int(try reader.readUInt32())
            tables[tag] = (offset, length)
        }

        guard let headDir = tables["head"] else { throw QueryTTFError.missingTable("head") }
        guard let maxpDir = tables["maxp"] else { throw QueryTTFError.missingTable("maxp") }
        guard let locaDir = tables["loca"] else { throw QueryTTFError.missingTable("loca") }
        guard let cmapDir = tables["cmap"] else { throw QueryTTFError.missingTable("cmap") }
        guard let glyfDir = tables["glyf"] else { throw QueryTTFError.missingTable("glyf") }

        // 1. head -> indexToLocFormat (at byte offset 50 in head table)
        var headReader = BigEndianReader(data: data, offset: headDir.offset + 50)
        let indexToLocFormat = try headReader.readInt16()

        // 2. maxp -> numGlyphs (at offset 4), maxContours (at offset 8 if version >= 0x00010000)
        var maxpReader = BigEndianReader(data: data, offset: maxpDir.offset)
        let maxpVersion = try maxpReader.readUInt32()
        let numGlyphs = Int(try maxpReader.readUInt16())
        let maxContours: Int
        if maxpVersion >= 0x00010000, maxpDir.length >= 10 {
            _ = try maxpReader.readUInt16() // maxPoints
            maxContours = Int(try maxpReader.readUInt16())
        } else {
            maxContours = Int(Int16.max)
        }

        // 3. loca -> glyph offsets
        var locaOffsets: [Int] = []
        locaOffsets.reserveCapacity(numGlyphs + 1)
        var locaReader = BigEndianReader(data: data, offset: locaDir.offset)
        if indexToLocFormat == 0 {
            let count = min(numGlyphs + 1, locaDir.length / 2)
            for _ in 0..<count {
                locaOffsets.append(Int(try locaReader.readUInt16()) * 2)
            }
        } else {
            let count = min(numGlyphs + 1, locaDir.length / 4)
            for _ in 0..<count {
                locaOffsets.append(Int(try locaReader.readUInt32()))
            }
        }

        // 4. cmap -> unicodeToGlyphId
        let uToG = try Self.parseCmap(data: data, tableOffset: cmapDir.offset)

        // 5. glyf -> glyph contour signatures
        let glyfStrings = Self.parseGlyf(
            data: data,
            tableOffset: glyfDir.offset,
            tableLength: glyfDir.length,
            loca: locaOffsets,
            numGlyphs: numGlyphs,
            maxContours: maxContours
        )

        var uToGlyph: [Int: String] = [:]
        var gToUnicode: [String: Int] = [:]
        for (unicode, gid) in uToG {
            guard gid >= 0, gid < glyfStrings.count, let signature = glyfStrings[gid] else { continue }
            uToGlyph[unicode] = signature
            gToUnicode[signature] = unicode
        }

        self.unicodeToGlyphId = uToG
        self.unicodeToGlyph = uToGlyph
        self.glyphToUnicode = gToUnicode
    }

    public func getGlyfIdByUnicode(_ unicode: Int) -> Int {
        unicodeToGlyphId[unicode] ?? 0
    }

    public func getGlyfByUnicode(_ unicode: Int) -> String? {
        unicodeToGlyph[unicode]
    }

    public func getUnicodeByGlyf(_ glyph: String?) -> Int {
        guard let glyph else { return 0 }
        return glyphToUnicode[glyph] ?? 0
    }

    public func isBlankUnicode(_ unicode: Int) -> Bool {
        switch unicode {
        case 0x0009, 0x0020, 0x00A0, 0x2002, 0x2003, 0x2007, 0x200A,
             0x200B, 0x200C, 0x200D, 0x202F, 0x205F:
            return true
        default:
            return false
        }
    }

    /// Port of Android `JsExtensions.replaceFont(text, errorQueryTTF, correctQueryTTF, filter)`.
    public static func replaceFont(
        text: String,
        errorFont: QueryTTF?,
        correctFont: QueryTTF?,
        filter: Bool = false
    ) -> String {
        guard let errorFont, let correctFont else { return text }
        var output = ""
        output.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            let oldCode = Int(scalar.value)
            if errorFont.isBlankUnicode(oldCode) {
                output.unicodeScalars.append(scalar)
                continue
            }
            var glyf = errorFont.getGlyfByUnicode(oldCode)
            if errorFont.getGlyfIdByUnicode(oldCode) == 0 {
                glyf = nil
            }
            if filter && glyf == nil {
                continue
            }
            let mapped = correctFont.getUnicodeByGlyf(glyf)
            if mapped != 0, let mappedScalar = UnicodeScalar(mapped) {
                output.unicodeScalars.append(mappedScalar)
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    // MARK: - Table Parsers

    private static func parseCmap(data: Data, tableOffset: Int) throws -> [Int: Int] {
        var reader = BigEndianReader(data: data, offset: tableOffset)
        _ = try reader.readUInt16() // version
        let numTables = Int(try reader.readUInt16())
        var subtableOffsets: [Int] = []
        subtableOffsets.reserveCapacity(numTables)
        for _ in 0..<numTables {
            _ = try reader.readUInt16() // platformID
            _ = try reader.readUInt16() // encodingID
            let subOffset = Int(try reader.readUInt32())
            if !subtableOffsets.contains(subOffset) {
                subtableOffsets.append(subOffset)
            }
        }

        var map: [Int: Int] = [:]
        for subOffset in subtableOffsets {
            let start = tableOffset + subOffset
            guard start + 4 <= data.count else { continue }
            var sub = BigEndianReader(data: data, offset: start)
            let format = Int(try sub.readUInt16())
            switch format {
            case 4:
                let length = Int(try sub.readUInt16())
                _ = try sub.readUInt16() // language
                let segCountX2 = Int(try sub.readUInt16())
                let segCount = segCountX2 / 2
                _ = try sub.readUInt16() // searchRange
                _ = try sub.readUInt16() // entrySelector
                _ = try sub.readUInt16() // rangeShift
                guard segCount > 0 else { continue }
                let endCodes = try (0..<segCount).map { _ in Int(try sub.readUInt16()) }
                _ = try sub.readUInt16() // reservedPad
                let startCodes = try (0..<segCount).map { _ in Int(try sub.readUInt16()) }
                let idDeltas = try (0..<segCount).map { _ in Int(try sub.readInt16()) }
                let idRangeOffsets = try (0..<segCount).map { _ in Int(try sub.readUInt16()) }
                let glyphIdCount = max(0, (length - 16 - (segCount * 8)) / 2)
                let glyphIdArray = try (0..<glyphIdCount).map { _ in Int(try sub.readUInt16()) }

                for seg in 0..<segCount {
                    let s = startCodes[seg]
                    let e = endCodes[seg]
                    guard s <= e, s != 0xFFFF else { continue }
                    let delta = idDeltas[seg]
                    let rangeOff = idRangeOffsets[seg]
                    for unicode in s...e {
                        let gid: Int
                        if rangeOff == 0 {
                            gid = (unicode + delta) & 0xFFFF
                        } else {
                            let idx = (rangeOff / 2) + (unicode - s) + seg - segCount
                            if idx >= 0, idx < glyphIdArray.count {
                                let raw = glyphIdArray[idx]
                                gid = raw == 0 ? 0 : (raw + delta) & 0xFFFF
                            } else {
                                gid = 0
                            }
                        }
                        if gid != 0 { map[unicode] = gid }
                    }
                }

            case 6:
                _ = try sub.readUInt16() // length
                _ = try sub.readUInt16() // language
                let firstCode = Int(try sub.readUInt16())
                let entryCount = Int(try sub.readUInt16())
                for i in 0..<entryCount {
                    let gid = Int(try sub.readUInt16())
                    if gid != 0 { map[firstCode + i] = gid }
                }

            case 12:
                _ = try sub.readUInt16() // reserved
                _ = try sub.readUInt32() // length
                _ = try sub.readUInt32() // language
                let numGroups = Int(try sub.readUInt32())
                for _ in 0..<numGroups {
                    let startChar = Int(try sub.readUInt32())
                    let endChar = Int(try sub.readUInt32())
                    let startGlyph = Int(try sub.readUInt32())
                    guard startChar <= endChar, endChar - startChar < 200_000 else { continue }
                    for offset in 0...(endChar - startChar) {
                        let gid = startGlyph + offset
                        if gid != 0 { map[startChar + offset] = gid }
                    }
                }

            default:
                continue
            }
        }
        return map
    }

    private static func parseGlyf(
        data: Data,
        tableOffset: Int,
        tableLength: Int,
        loca: [Int],
        numGlyphs: Int,
        maxContours: Int
    ) -> [String?] {
        var result = Array<String?>(repeating: nil, count: numGlyphs)
        let tableEnd = min(data.count, tableOffset + tableLength)

        for index in 0..<numGlyphs {
            guard index + 1 < loca.count else { break }
            let startRel = loca[index]
            let endRel = loca[index + 1]
            guard endRel > startRel else { continue }
            let offset = tableOffset + startRel
            guard offset + 10 <= tableEnd else { continue }

            do {
                var reader = BigEndianReader(data: data, offset: offset, limit: min(tableEnd, tableOffset + endRel))
                let numberOfContours = Int(try reader.readInt16())
                guard numberOfContours <= maxContours, numberOfContours != 0 else { continue }
                _ = try reader.readInt16() // xMin
                _ = try reader.readInt16() // yMin
                _ = try reader.readInt16() // xMax
                _ = try reader.readInt16() // yMax

                if numberOfContours > 0 {
                    var lastPoint = 0
                    for _ in 0..<numberOfContours {
                        lastPoint = Int(try reader.readUInt16())
                    }
                    let instructionLength = Int(try reader.readUInt16())
                    try reader.skip(instructionLength)
                    let pointCount = lastPoint + 1
                    guard pointCount > 0, pointCount < 50_000 else { continue }

                    var flags: [UInt8] = []
                    flags.reserveCapacity(pointCount)
                    while flags.count < pointCount {
                        let flag = try reader.readUInt8()
                        flags.append(flag)
                        if (flag & 0x08) != 0 {
                            let repeatCount = Int(try reader.readUInt8())
                            for _ in 0..<repeatCount where flags.count < pointCount {
                                flags.append(flag)
                            }
                        }
                    }

                    var xCoords = Array(repeating: 0, count: pointCount)
                    for i in 0..<pointCount {
                        switch flags[i] & 0x12 {
                        case 0x02: xCoords[i] = -Int(try reader.readUInt8())
                        case 0x12: xCoords[i] = Int(try reader.readUInt8())
                        case 0x10: xCoords[i] = 0
                        default: xCoords[i] = Int(try reader.readInt16())
                        }
                    }

                    var yCoords = Array(repeating: 0, count: pointCount)
                    for i in 0..<pointCount {
                        switch flags[i] & 0x24 {
                        case 0x04: yCoords[i] = -Int(try reader.readUInt8())
                        case 0x24: yCoords[i] = Int(try reader.readUInt8())
                        case 0x20: yCoords[i] = 0
                        default: yCoords[i] = Int(try reader.readInt16())
                        }
                    }

                    var parts: [String] = []
                    parts.reserveCapacity(pointCount)
                    for i in 0..<pointCount {
                        parts.append("\(xCoords[i]),\(yCoords[i])")
                    }
                    result[index] = parts.joined(separator: "|")
                } else {
                    var components: [String] = []
                    while true {
                        let flags = Int(try reader.readUInt16())
                        let glyphIndex = Int(try reader.readUInt16())
                        let arg1: Int
                        let arg2: Int
                        switch flags & 0b11 {
                        case 0b00:
                            arg1 = Int(try reader.readUInt8())
                            arg2 = Int(try reader.readUInt8())
                        case 0b10:
                            arg1 = Int(try reader.readInt8())
                            arg2 = Int(try reader.readInt8())
                        case 0b01:
                            arg1 = Int(try reader.readUInt16())
                            arg2 = Int(try reader.readUInt16())
                        default:
                            arg1 = Int(try reader.readInt16())
                            arg2 = Int(try reader.readInt16())
                        }
                        var xScale: Float = 1.0
                        var scale01: Float = 0.0
                        var scale10: Float = 0.0
                        var yScale: Float = 1.0
                        switch flags & 0b11001000 {
                        case 0b00001000:
                            let s = Float(try reader.readUInt16()) / 16384.0
                            xScale = s
                            yScale = s
                        case 0b01000000:
                            xScale = Float(try reader.readUInt16()) / 16384.0
                            yScale = Float(try reader.readUInt16()) / 16384.0
                        case 0b10000000:
                            xScale = Float(try reader.readUInt16()) / 16384.0
                            scale01 = Float(try reader.readUInt16()) / 16384.0
                            scale10 = Float(try reader.readUInt16()) / 16384.0
                            yScale = Float(try reader.readUInt16()) / 16384.0
                        default:
                            break
                        }
                        components.append("{flags:\(flags),glyphIndex:\(glyphIndex),arg1:\(arg1),arg2:\(arg2),xScale:\(xScale),scale01:\(scale01),scale10:\(scale10),yScale:\(yScale)}")
                        if (flags & 0x20) == 0 { break }
                    }
                    result[index] = "[" + components.joined(separator: ",") + "]"
                }
            } catch {
                continue
            }
        }
        return result
    }
}

private struct BigEndianReader {
    private let data: Data
    private var offset: Int
    private let limit: Int

    init(data: Data, offset: Int = 0, limit: Int? = nil) {
        self.data = data
        self.offset = offset
        self.limit = min(data.count, limit ?? data.count)
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, offset + count <= limit else { throw QueryTTFError.outOfBounds }
        offset += count
    }

    mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= limit else { throw QueryTTFError.outOfBounds }
        let slice = data[offset..<(offset + count)]
        offset += count
        return slice
    }

    mutating func readUInt8() throws -> UInt8 {
        guard offset + 1 <= limit else { throw QueryTTFError.outOfBounds }
        let value = data[offset]
        offset += 1
        return value
    }

    mutating func readInt8() throws -> Int8 {
        Int8(bitPattern: try readUInt8())
    }

    mutating func readUInt16() throws -> UInt16 {
        guard offset + 2 <= limit else { throw QueryTTFError.outOfBounds }
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1])
        offset += 2
        return (b0 << 8) | b1
    }

    mutating func readInt16() throws -> Int16 {
        Int16(bitPattern: try readUInt16())
    }

    mutating func readUInt32() throws -> UInt32 {
        guard offset + 4 <= limit else { throw QueryTTFError.outOfBounds }
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        offset += 4
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
    }
}

public final class QueryTTFCache: @unchecked Sendable {
    public static let shared = QueryTTFCache()
    private let lock = NSLock()
    private var storage: [String: QueryTTF] = [:]
    private var order: [String] = []
    private let maxEntries = 24

    public func get(_ key: String) -> QueryTTF? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func put(_ key: String, font: QueryTTF) {
        lock.lock()
        defer { lock.unlock() }
        if storage[key] == nil {
            order.append(key)
            if order.count > maxEntries, let oldest = order.first {
                order.removeFirst()
                storage.removeValue(forKey: oldest)
            }
        }
        storage[key] = font
    }

    public static func hashKey(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
