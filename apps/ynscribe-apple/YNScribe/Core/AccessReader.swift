//
//  AccessReader.swift
//  YN Scribe
//
//  Reads the tables of an Access database (.accdb, or a Jet 4 .mdb), a port
//  of the parts of mdb-reader that the web version uses to import NAVFIT98A
//  databases. It reads rows the same way, in the same order, with the same
//  values, so both apps import a database identically. Page layouts follow
//  mdbtools' HACKING notes.
//

import Foundation

struct AccessReadError: Error {
    var message: String
}

/// A cell as mdb-reader returns it.
enum AccessCell: Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case text(String)
    /// A Date/Time, as a JavaScript time value (milliseconds since 1970, UTC).
    case date(Double)
    /// Binary, OLE and other values YN Scribe never reads.
    case other
}

typealias AccessRecord = [String: AccessCell]

final class AccessReader {
    private static let pageSize = 4096

    private let bytes: [UInt8]
    private var header: [UInt8]
    /// Per-page RC4 key (Jet 4 encoded databases), or nil.
    private var pageKey: [UInt8]?
    private var sysObjects: [(name: String?, type: Int?, page: Int, flags: Int)] = []

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= Self.pageSize, bytes[0] == 0 else {
            throw AccessReadError(message: "Wrong page type. Expected 0 but received \(bytes.first.map(String.init) ?? "nothing").")
        }
        let version = bytes[0x14]
        switch version {
        case 0x00:
            throw AccessReadError(message: "Access 97 (Jet 3) databases are not supported")
        case 0x01:
            if Array(bytes[4..<(4 + 15)]) == Array("MSISAM Database".utf8) {
                throw AccessReadError(message: "MSISAM databases are not supported")
            }
        case 0x02...0x06:
            break
        default:
            throw AccessReadError(message: "Unsupported version '\(version)'")
        }
        header = Array(bytes[0..<Self.pageSize])
        // Bytes 0x18…0x97 of page 0 are RC4-encoded with a fixed key.
        let decoded = rc4(key: [0xC7, 0xDA, 0x39, 0x6B], Array(header[0x18..<(0x18 + 128)]))
        header.replaceSubrange(0x18..<(0x18 + 128), with: decoded)
        let key = Array(header[0x3E..<0x42])
        if key.contains(where: { $0 != 0 }) {
            guard version == 0x01 else {
                throw AccessReadError(message: "the database is encrypted with a password")
            }
            pageKey = key
        }

        let catalog = try AccessTable(reader: self, name: "MSysObjects", firstPage: 2)
        sysObjects = try catalog.records(only: ["Id", "Name", "Type", "Flags"]).map { row in
            let id = row["Id"].flatMap(Self.integer) ?? 0
            let type = row["Type"].flatMap(Self.integer).map { $0 & 0x7F }
            let flags = row["Flags"].flatMap(Self.integer) ?? 0
            let name: String? = if case .text(let s)? = row["Name"] { s } else { nil }
            return (name, type.flatMap { [0, 1, 2, 3, 4, 5, 6, 7, 8, 0x0B].contains($0) ? $0 : nil }, id & 0x00FF_FFFF, flags)
        }
    }

    private static func integer(_ cell: AccessCell) -> Int? {
        if case .number(let d) = cell, d.isFinite, abs(d) < 9e15 { return Int(d) }
        return nil
    }

    /// Names of the user (non-system) tables.
    var tableNames: [String] {
        sysObjects.filter { $0.type == 1 && ($0.flags & 0x8000_0002) == 0 }
            .compactMap(\.name)
    }

    /// Every row of a table, in the order they are stored.
    func records(of table: String) throws -> [AccessRecord] {
        guard let object = sysObjects.first(where: { $0.type == 1 && $0.name == table }) else {
            throw AccessReadError(message: "Could not find table with name \(table)")
        }
        return try AccessTable(reader: self, name: table, firstPage: object.page).records(only: nil)
    }

    // MARK: Pages

    func page(_ n: Int) throws -> [UInt8] {
        if n == 0 { return header }
        let offset = n * Self.pageSize
        guard n > 0, offset <= bytes.count else { throw AccessReadError(message: "Page \(n) does not exist") }
        let page = Array(bytes[offset..<min(offset + Self.pageSize, bytes.count)])
        guard let pageKey else { return page }
        var k = pageKey
        for i in 0..<4 { k[i] ^= UInt8((n >> (8 * i)) & 0xFF) }
        return rc4(key: k, page)
    }

    /// A row named by a page-and-row pointer (long values, usage maps). Like mdb-reader, the offsets keep their flag bits.
    func row(at pointer: Int) throws -> [UInt8] {
        let pageNumber = pointer >> 8, row = pointer & 0xFF
        let p = try page(pageNumber)
        let start = try u16(p, 14 + row * 2)
        let next = try row == 0 ? Self.pageSize : u16(p, 12 + row * 2)
        return slice(p, start, next)
    }
}

// MARK: - Tables

private struct AccessColumn {
    enum Kind { case boolean, byte, integer, long, currency, float, double, dateTime, binary, text, ole, memo, repID, numeric, complex, bigInt, dateTimeExtended }

    var name: String
    var kind: Kind
    var index: Int
    var variableIndex: Int
    var size: Int
    var fixedIndex: Int
    var fixedLength: Bool
    var scale: Int
}

private struct AccessTable {
    let reader: AccessReader
    let name: String
    let firstPage: Int
    let definition: [UInt8]
    let variableColumnCount: Int
    let columns: [AccessColumn]
    let dataPages: [Int]

    init(reader: AccessReader, name: String, firstPage: Int) throws {
        self.reader = reader
        self.name = name
        self.firstPage = firstPage
        var def: [UInt8] = []
        var visited = Set<Int>()
        var next = firstPage
        while next > 0 {
            guard visited.insert(next).inserted else {
                throw AccessReadError(message: "Cyclic table definition for table \"\(name)\": repeated page \(next)")
            }
            let p = try reader.page(next)
            guard p.first == 2 else { throw AccessReadError(message: "Wrong page type. Expected 2 but received \(p.first ?? 0).") }
            def += def.isEmpty ? p : Array(p.dropFirst(8))
            next = try u32(p, 4)
        }
        guard !def.isEmpty else { throw AccessReadError(message: "Could not find table definition page") }
        definition = def

        let columnCount = try u16(def, 45)
        variableColumnCount = try u16(def, 43)
        let realIndexCount = Int(Int32(bitPattern: UInt32(try u32(def, 51))))
        dataPages = try mapPages(try reader.row(at: try u32(def, 55)), reader: reader)

        var cols: [AccessColumn] = []
        var pos = 63 + realIndexCount * 12
        var namePos = pos + columnCount * 25
        for _ in 0..<columnCount {
            let kind: AccessColumn.Kind
            switch try byte(def, pos) {
            case 0x01: kind = .boolean
            case 0x02: kind = .byte
            case 0x03: kind = .integer
            case 0x04: kind = .long
            case 0x05: kind = .currency
            case 0x06: kind = .float
            case 0x07: kind = .double
            case 0x08: kind = .dateTime
            case 0x09: kind = .binary
            case 0x0A: kind = .text
            case 0x0B: kind = .ole
            case 0x0C: kind = .memo
            case 0x0F: kind = .repID
            case 0x10: kind = .numeric
            case 0x12: kind = .complex
            case 0x13: kind = .bigInt
            case 0x14: kind = .dateTimeExtended
            default: throw AccessReadError(message: "Unsupported column type")
            }
            let nameLength = try u16(def, namePos)
            namePos += 2
            let columnName = uncompressText(slice(def, namePos, namePos + nameLength))
            namePos += nameLength
            cols.append(AccessColumn(
                name: columnName,
                kind: kind,
                index: try byte(def, pos + 5),
                variableIndex: try byte(def, pos + 7),
                size: try kind == .boolean ? 0 : u16(def, pos + 23),
                fixedIndex: try u16(def, pos + 21),
                fixedLength: try (byte(def, pos + 15) & 0x01) != 0,
                scale: try kind == .numeric ? byte(def, pos + 12) : 0))
            pos += 25
        }
        columns = cols
    }

    /// Rows of the table. `only` limits the columns read, which (as in mdb-reader) also changes how fixed columns are counted.
    func records(only: Set<String>?) throws -> [AccessRecord] {
        let wanted = columns.filter { only?.contains($0.name) ?? true }
        let sorted = wanted.enumerated().sorted { $0.element.index != $1.element.index ? $0.element.index < $1.element.index : $0.offset < $1.offset }.map(\.element)
        let lastColumnIndex = max(wanted.map(\.index).max() ?? 0, 0)
        var out: [AccessRecord] = []
        for pageNumber in dataPages {
            let p = try reader.page(pageNumber)
            guard p.first == 1 else { throw AccessReadError(message: "Wrong page type. Expected 1 but received \(p.first ?? 0).") }
            guard try u32(p, 4) == firstPage else { throw AccessReadError(message: "Data page \(pageNumber) does not belong to table \(name)") }
            let count = try u16(p, 12)
            for record in 0..<count {
                var start = try u16(p, 14 + record * 2)
                if start & 0x4000 != 0 { continue } // deleted
                start &= 0x1FFF
                let nextStart = try record == 0 ? 4096 : u16(p, 12 + record * 2) & 0x1FFF
                out.append(try readRecord(p, start: start, end: nextStart - 1, columns: sorted, lastColumnIndex: lastColumnIndex))
            }
        }
        return out
    }

    private func readRecord(_ p: [UInt8], start: Int, end: Int, columns: [AccessColumn], lastColumnIndex: Int) throws -> AccessRecord {
        let rowColumnCount = try u16(p, start)
        let bitmaskSize = (rowColumnCount + 7) / 8
        var rowVariableCount = 0
        var offsets: [Int] = []
        if variableColumnCount > 0 {
            rowVariableCount = try u16(p, end - bitmaskSize - 1)
            for i in 0..<(rowVariableCount + 1) { offsets.append(try u16(p, end - bitmaskSize - 3 - i * 2)) }
        }
        let rowFixedCount = rowColumnCount - rowVariableCount
        let maskStart = end - bitmaskSize + 1
        let mask = slice(p, maskStart, maskStart + (lastColumnIndex + 1 + 7) / 8)
        func present(_ index: Int) -> Bool {
            let b = index / 8
            return b < mask.count && mask[b] & (1 << (index % 8)) != 0
        }

        var fixedFound = 0
        var values: AccessRecord = [:]
        for column in columns {
            var isNull = !present(column.index)
            var from = 0, size = 0
            if column.fixedLength && fixedFound < rowFixedCount {
                from = start + column.fixedIndex + 2
                size = column.size
                fixedFound += 1
            } else if !column.fixedLength && column.variableIndex < rowVariableCount {
                from = start + offsets[column.variableIndex]
                size = offsets[column.variableIndex + 1] - offsets[column.variableIndex]
            } else {
                isNull = true
            }
            if column.kind == .boolean {
                values[column.name] = .bool(!isNull)
            } else if isNull {
                values[column.name] = .null
            } else {
                values[column.name] = try value(slice(p, from, from + size), column)
            }
        }
        return values
    }

    private func value(_ b: [UInt8], _ column: AccessColumn) throws -> AccessCell {
        switch column.kind {
        case .boolean: return .bool(true)
        case .byte: return .number(Double(try byte(b, 0)))
        case .integer: return .number(Double(Int16(truncatingIfNeeded: try u16(b, 0))))
        case .long: return .number(Double(Int32(bitPattern: UInt32(try u32(b, 0)))))
        case .float:
            return .number(Double(Float(bitPattern: UInt32(try u32(b, 0)))))
        case .double: return .number(try double(b, 0))
        case .dateTime:
            let td = try double(b, 0)
            return .date(JS.round((td - 25569) * 86_400_000))
        case .currency: return .text(try currencyText(b))
        case .numeric: return .text(try numericText(b, scale: column.scale))
        case .text: return .text(uncompressText(b))
        case .memo: return .text(uncompressText(try memoBytes(b)))
        case .binary, .ole, .repID, .complex, .bigInt, .dateTimeExtended: return .other
        }
    }

    /// A memo's text: in the row, in one long-value row, or in a chain of them.
    private func memoBytes(_ b: [UInt8]) throws -> [UInt8] {
        let length = try byte(b, 0) | byte(b, 1) << 8 | byte(b, 2) << 16
        switch try byte(b, 3) {
        case 0x80:
            return slice(b, 12, 12 + length)
        case 0x40:
            return slice(try reader.row(at: try u32(b, 4)), 0, length)
        case 0x00:
            var pointer = try u32(b, 4)
            var visited = Set<Int>()
            var data: [UInt8] = []
            while data.count < length {
                guard visited.insert(pointer).inserted else { throw AccessReadError(message: "Cyclic Memo long-value chain at page-row \(pointer)") }
                let row = try reader.row(at: pointer)
                guard row.count > 4 else { throw AccessReadError(message: "Invalid Memo long-value row: no payload") }
                if data.count + row.count - 4 > length { break }
                data += row[4...]
                pointer = try u32(row, 0)
                if pointer == 0 { break }
            }
            return Array(data.prefix(length))
        case let type:
            throw AccessReadError(message: "Unknown memo type \(type)")
        }
    }
}

// MARK: - Usage maps

private func mapPages(_ row: [UInt8], reader: AccessReader) throws -> [Int] {
    func bitmapPages(_ bitmap: ArraySlice<UInt8>, from start: Int) -> [Int] {
        var pages: [Int] = []
        for (i, b) in bitmap.enumerated() where b != 0 {
            for bit in 0..<8 where b & (1 << bit) != 0 { pages.append(start + i * 8 + bit) }
        }
        return pages
    }
    switch row.first {
    case 0x00:
        return bitmapPages(row.dropFirst(5), from: try u32(row, 1))
    case 0x01:
        let bitmapLength = (4096 - 4) * 8
        var pages: [Int] = []
        for k in 0..<((row.count - 1) / 4) {
            let page = try u32(row, 1 + k * 4)
            if page == 0 { continue }
            let p = try reader.page(page)
            guard p.first == 5 else { throw AccessReadError(message: "Wrong page type. Expected 5 but received \(p.first ?? 0).") }
            pages += bitmapPages(p.dropFirst(4), from: k * bitmapLength)
        }
        return pages
    default:
        throw AccessReadError(message: "Unknown usage map type")
    }
}

// MARK: - Values

/// Access text: UCS-2, or "compressed" (FF FE, then runs of one-byte characters and UCS-2 switched by 00 bytes).
private func uncompressText(_ b: [UInt8]) -> String {
    guard b.count > 2, b[0] == 0xFF, b[1] == 0xFE else { return ucs2(b[...]) }
    var compressed = true
    var units: [UInt16] = []
    var i = 2
    while i < b.count {
        if b[i] == 0 {
            compressed.toggle()
            i += 1
        } else if compressed {
            units.append(UInt16(b[i]))
            i += 1
        } else if b.count - i >= 2 {
            units.append(UInt16(b[i]) | UInt16(b[i + 1]) << 8)
            i += 2
        } else {
            break
        }
    }
    return String(decoding: units, as: UTF16.self)
}

private func ucs2(_ b: ArraySlice<UInt8>) -> String {
    var units: [UInt16] = []
    units.reserveCapacity(b.count / 2)
    var i = b.startIndex
    while i + 1 < b.endIndex {
        units.append(UInt16(b[i]) | UInt16(b[i + 1]) << 8)
        i += 2
    }
    return String(decoding: units, as: UTF16.self)
}

/// Decimal digits (least significant first) of a little-endian unsigned integer.
private func decimalDigits(_ bytesLE: [UInt8], precision: Int) -> [Int] {
    var product = [Int](repeating: 0, count: precision)
    for byte in bytesLE.reversed() {
        // product = product * 256 + byte, keeping `precision` digits.
        var carry = Int(byte)
        for i in 0..<precision {
            let v = product[i] * 256 + carry
            product[i] = v % 10
            carry = v / 10
        }
    }
    return product
}

/// mdbtools' (and mdb-reader's) text for a scaled decimal.
private func decimalText(_ digits: [Int], scale: Int, negative: Bool) -> String {
    var value = negative ? "-" : ""
    var top = digits.count
    while top > 0 && top - 1 > scale && digits[top - 1] == 0 { top -= 1 }
    if top == 0 {
        value += "0"
    } else {
        for i in stride(from: top, to: 0, by: -1) {
            if i == scale { value += "." }
            value += String(digits[i - 1])
        }
    }
    return value
}

private func currencyText(_ b: [UInt8]) throws -> String {
    var bytes = Array(b.prefix(8))
    guard bytes.count == 8 else { throw AccessReadError(message: "Currency value is too short") }
    var negative = false
    if bytes[7] & 0x80 != 0 {
        negative = true
        for i in 0..<8 { bytes[i] = ~bytes[i] }
        for i in 0..<8 {
            bytes[i] &+= 1
            if bytes[i] != 0 { break }
        }
    }
    return decimalText(decimalDigits(bytes, precision: 20), scale: 4, negative: negative)
}

private func numericText(_ b: [UInt8], scale: Int) throws -> String {
    guard b.count >= 17 else { throw AccessReadError(message: "Numeric value is too short") }
    // Bytes 1–16: four little-endian 32-bit words, most significant word first.
    var le: [UInt8] = []
    for word in (0..<4).reversed() { le += b[(1 + word * 4)..<(5 + word * 4)] }
    return decimalText(decimalDigits(le, precision: 40), scale: scale, negative: b[0] & 0x80 != 0)
}

// MARK: - Bytes

/// Like Node's `buffer.slice(start, end)`: clamped, empty when backwards.
private func slice(_ b: [UInt8], _ start: Int, _ end: Int) -> [UInt8] {
    let s = min(max(start, 0), b.count), e = min(max(end, 0), b.count)
    return e > s ? Array(b[s..<e]) : []
}

private func byte(_ b: [UInt8], _ o: Int) throws -> Int {
    guard o >= 0, o < b.count else { throw AccessReadError(message: "The value of \"offset\" is out of range.") }
    return Int(b[o])
}

private func u16(_ b: [UInt8], _ o: Int) throws -> Int {
    guard o >= 0, o + 2 <= b.count else { throw AccessReadError(message: "The value of \"offset\" is out of range.") }
    return Int(b[o]) | Int(b[o + 1]) << 8
}

private func u32(_ b: [UInt8], _ o: Int) throws -> Int {
    guard o >= 0, o + 4 <= b.count else { throw AccessReadError(message: "The value of \"offset\" is out of range.") }
    return Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24
}

private func double(_ b: [UInt8], _ o: Int) throws -> Double {
    guard o >= 0, o + 8 <= b.count else { throw AccessReadError(message: "The value of \"offset\" is out of range.") }
    var bits: UInt64 = 0
    for i in 0..<8 { bits |= UInt64(b[o + i]) << (8 * UInt64(i)) }
    return Double(bitPattern: bits)
}

private func rc4(key: [UInt8], _ data: [UInt8]) -> [UInt8] {
    var s = [UInt8](0...255)
    var j = 0
    for i in 0..<256 {
        j = (j + Int(s[i]) + Int(key[i % key.count])) & 0xFF
        s.swapAt(i, j)
    }
    var out = data
    var i = 0
    j = 0
    for k in 0..<out.count {
        i = (i + 1) & 0xFF
        j = (j + Int(s[i])) & 0xFF
        s.swapAt(i, j)
        out[k] ^= s[(Int(s[i]) + Int(s[j])) & 0xFF]
    }
    return out
}
