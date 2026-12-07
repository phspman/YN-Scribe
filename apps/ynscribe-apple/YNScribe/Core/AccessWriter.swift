//
//  AccessWriter.swift
//  YN Scribe
//
//  Writes rows into the tables of an Access 2007+ (.accdb) database that
//  already exists, such as an empty NAVFIT98A database. A port of
//  packages/core/src/accdbWriter.ts that writes the same bytes.
//
//  For each table it is given it:
//  - drops the rows the template has (their data and index pages go back to
//    the database's free pages);
//  - writes the new rows on fresh data pages, with long text (memo) on LVAL pages;
//  - rebuilds the table's index as leaf pages, plus a node page when one leaf
//    isn't enough;
//  - updates the table's usage maps, the database's free page map (page 1),
//    and the row count, autonumber and index pointers in the table definition.
//
//  Only the column types and indexes NAVFIT98A uses are supported; anything
//  else throws.
//

import Foundation

struct AccessWriteError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// A value to write. Dates are ISO text ("2026-01-31" or "2026-01-31T13:45:00"), read as wall-clock time.
enum AccessValue: Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case text(String)

    init(_ s: String?) { self = s.map { .text($0) } ?? .null }
    init(_ n: Int?) { self = n.map { .number(Double($0)) } ?? .null }
    init(_ b: Bool) { self = .bool(b) }

    var isNull: Bool { self == .null }

    /// `String(value)` in JavaScript.
    var jsString: String {
        switch self {
        case .null: "null"
        case .bool(let b): b ? "true" : "false"
        case .number(let d): JS.string(d)
        case .text(let s): s
        }
    }
}

/// A row to write: column names and values, in order.
struct AccessRow {
    var fields: [(name: String, value: AccessValue)] = []

    subscript(name: String) -> AccessValue {
        get { fields.first { $0.name == name }?.value ?? .null }
        set {
            if let i = fields.firstIndex(where: { $0.name == name }) { fields[i].value = newValue } else { fields.append((name, newValue)) }
        }
    }

    func has(_ name: String) -> Bool { fields.contains { $0.name == name } }
}

struct AccessColumnInfo {
    enum Kind { case text, memo, boolean, number, date, other }
    var name: String
    var kind: Kind
    /// Most characters a text column holds.
    var maxLength: Int?
}

enum AccessWriter {
    static let pageSize = 4096

    // Column types (Jet4).
    fileprivate static let tBool = 0x01, tByte = 0x02, tInt = 0x03, tLong = 0x04, tMoney = 0x05, tFloat = 0x06
    fileprivate static let tDouble = 0x07, tDateTime = 0x08, tText = 0x0A, tMemo = 0x0C, tNumeric = 0x10

    fileprivate static let fixedFlag = 0x01
    fileprivate static let compressedUnicode = 0x01
    fileprivate static let maxRowsPerPage = 255
    fileprivate static let dataPageHeader = 14
    fileprivate static let lvalRowMax = pageSize - dataPageHeader - 2
    /// Room for data in one row of a multi-page long value: the row also starts with the next row's pointer.
    fileprivate static let lvalChainPiece = lvalRowMax - 4
    /// Long values up to this many bytes stay in the row.
    fileprivate static let maxInlineLongValue = 64
    /// Access stores memo text longer than this uncompressed.
    fileprivate static let maxCompressedMemoChars = 1024
    fileprivate static let indexEntryStart = 0x1E0
    fileprivate static let indexMaskStart = 0x1B
    fileprivate static let usageMapRow = 69
    fileprivate static let inlineMapPages = (usageMapRow - 5) * 8
    fileprivate static let referenceMapPages = (pageSize - 4) * 8
    fileprivate static let maxReferenceMapPages = (usageMapRow - 1) / 4
    /// Keep a data page on the table's free-space map while it has room for at least this much more.
    fileprivate static let freeSpaceListed = 128
    /// "LVAL" where a data page names its table.
    fileprivate static let lvalMark = 0x4C41_564C

    /// The columns of a table in `template`, for fitting values before writing.
    static func columns(_ template: [UInt8], table: String) throws -> [AccessColumnInfo] {
        let file = try PageFile(template)
        guard let page = try tableDefinitionPages(file)[table] else { throw AccessWriteError(message: "The database has no table \(table).") }
        return try readTableDef(file, page, table).columns.map { c in
            let kind: AccessColumnInfo.Kind = switch c.type {
            case tText: .text
            case tMemo: .memo
            case tBool: .boolean
            case tDateTime: .date
            case tByte, tInt, tLong, tFloat, tDouble, tMoney, tNumeric: .number
            default: .other
            }
            return AccessColumnInfo(name: c.name, kind: kind, maxLength: c.type == tText ? c.size / 2 : nil)
        }
    }

    /// Replaces the rows of the named tables in `template` (in this order). Tables not named keep their rows.
    static func write(_ template: [UInt8], tables: [(name: String, rows: [AccessRow])]) throws -> [UInt8] {
        let file = try PageFile(template)
        let defPages = try tableDefinitionPages(file)
        var freed: [Int] = []
        var used: [Int] = []
        let longValues = LongValueWriter(file)

        for (name, rows) in tables {
            guard let tdefPage = defPages[name] else { throw AccessWriteError(message: "The database has no table \(name).") }
            var def = try readTableDef(file, tdefPage, name)

            // The template's rows go: their pages return to the database.
            freed += try usageMapPages(file, def.usedPagesMap)
            for ix in def.indexes { freed += try usageMapPages(file, ix.usageMap) }

            // Rows onto data pages.
            var dataPages: [(page: Int, free: Int)] = []
            var pointers: [Int] = []
            var pending: [[UInt8]] = []
            var pendingSize = 0
            var page = 0
            func flush() throws {
                guard !pending.isEmpty else { return }
                dataPages.append((page, try writeDataPage(file, page, owner: tdefPage, rows: pending)))
                pending = []
                pendingSize = 0
            }
            for values in rows {
                let row = try encodeRow(def, values, longValues)
                if pending.isEmpty || pending.count >= maxRowsPerPage || pendingSize + row.count + 2 > pageSize - dataPageHeader {
                    try flush()
                    page = file.allocate()
                }
                pending.append(row)
                pendingSize += row.count + 2
                pointers.append(rowPointer(page, pending.count - 1))
            }
            try flush()

            // Indexes.
            for ix in def.indexes {
                var entries: [IndexEntry] = []
                for (i, values) in rows.enumerated() { entries.append(IndexEntry(key: try indexKey(ix, values, name), pointer: pointers[i])) }
                let built = try buildIndex(file, def, entries, tdefPage)
                used += built.pages
                try writeUsageMap(file, ix.usageMap, built.pages, mapPages: &used)
                put32(&def.bytes, ix.offset + 38, built.root)
                put32(&def.bytes, ix.headerOffset + 4, rows.count)
            }

            used += dataPages.map(\.page)
            try writeUsageMap(file, def.usedPagesMap, dataPages.map(\.page), mapPages: &used)
            try writeUsageMap(file, def.freePagesMap, dataPages.filter { $0.free >= freeSpaceListed }.map(\.page), mapPages: &used)

            // Row count and autonumber.
            put32(&def.bytes, 16, rows.count)
            if let auto = def.columns.first(where: { $0.type == tLong && $0.flags & 0x04 != 0 }) {
                var highest = 0.0
                for r in rows { if case .number(let n) = r[auto.name] { highest = max(highest, n) } }
                put32(&def.bytes, 20, Int(JS.wrap(max(highest, 0), bits: 32)))
            }
            try writeTableDef(file, def)
        }

        // Free page map: pages freed above, less any reused; new pages are in use.
        for p in freed { try file.fill(p) }
        let globalMap = rowPointer(1, 0)
        var free = Set(try usageMapPages(file, globalMap).filter { $0 < file.firstNewPage })
        free.formUnion(freed)
        free.subtract(used)
        free.subtract(longValues.pages)
        try writeUsageMap(file, globalMap, Array(free), outOfRangeSet: true, mapPages: &used)
        return file.result()
    }
}

// MARK: - The file

private final class PageFile {
    var bytes: [UInt8]
    var count: Int
    /// Pages added past the template's end.
    let firstNewPage: Int

    init(_ template: [UInt8]) throws {
        let size = AccessWriter.pageSize
        guard template.count % size == 0, template.count >= size * 2 else {
            throw AccessWriteError(message: "Not an Access database: the size isn't a whole number of 4 KB pages.")
        }
        guard template[0] == 0x00, template[1] == 0x01 else {
            throw AccessWriteError(message: "Not an Access database: page 0 isn't a database definition page.")
        }
        guard template[0x14] >= 2 else { throw AccessWriteError(message: "Only Access 2007 or later (.accdb) databases can be written.") }
        bytes = template
        bytes.reserveCapacity(template.count * 2)
        count = template.count / size
        firstNewPage = count
    }

    /// Byte offset of page `n`, after checking it exists.
    func base(_ n: Int) throws -> Int {
        guard n > 0, n < count else { throw AccessWriteError(message: "Page \(n) is outside the database.") }
        return n * AccessWriter.pageSize
    }

    func page(_ n: Int) throws -> ArraySlice<UInt8> {
        let b = try base(n)
        return bytes[b..<(b + AccessWriter.pageSize)]
    }

    func fill(_ n: Int) throws {
        let b = try base(n)
        bytes.replaceSubrange(b..<(b + AccessWriter.pageSize), with: repeatElement(0, count: AccessWriter.pageSize))
    }

    func allocate() -> Int {
        bytes.append(contentsOf: repeatElement(0, count: AccessWriter.pageSize))
        count += 1
        return count - 1
    }

    func result() -> [UInt8] { Array(bytes[0..<(count * AccessWriter.pageSize)]) }
}

// MARK: - Table definitions

private struct WColumn {
    var name = ""
    var type: Int
    var number: Int
    var varIndex: Int
    var flags: Int
    var miscFlags: Int
    var fixedOffset: Int
    var size: Int
    var precision: Int
    var scale: Int
}

private struct RealIndex {
    /// Offset of its 52-byte definition in the table definition.
    var offset: Int
    /// Offset of its 12-byte header (entry count).
    var headerOffset: Int
    var columns: [(column: WColumn, ascending: Bool)]
    var usageMap: Int
    var firstPage: Int
}

private struct TableDef {
    var name: String
    var pages: [Int]
    var bytes: [UInt8]
    var maxColumns: Int
    var columns: [WColumn]
    var usedPagesMap: Int
    var freePagesMap: Int
    var indexes: [RealIndex]
}

private func u16<C: RandomAccessCollection>(_ b: C, _ o: Int) -> Int where C.Element == UInt8, C.Index == Int {
    let s = b.startIndex + o
    return Int(b[s]) | Int(b[s + 1]) << 8
}

private func u32<C: RandomAccessCollection>(_ b: C, _ o: Int) -> Int where C.Element == UInt8, C.Index == Int {
    let s = b.startIndex + o
    return Int(b[s]) | Int(b[s + 1]) << 8 | Int(b[s + 2]) << 16 | Int(b[s + 3]) << 24
}

private func put16(_ b: inout [UInt8], _ o: Int, _ v: Int) {
    b[o] = UInt8(truncatingIfNeeded: v)
    b[o + 1] = UInt8(truncatingIfNeeded: v >> 8)
}

private func put32(_ b: inout [UInt8], _ o: Int, _ v: Int) {
    for i in 0..<4 { b[o + i] = UInt8(truncatingIfNeeded: v >> (8 * i)) }
}

private func ucs2<C: RandomAccessCollection>(_ b: C, _ start: Int, _ length: Int) -> String where C.Element == UInt8, C.Index == Int {
    var units: [UInt16] = []
    var i = 0
    while i + 1 < length {
        units.append(UInt16(u16(b, start + i)))
        i += 2
    }
    return String(decoding: units, as: UTF16.self)
}

/// A row pointer as Access stores it: page in the upper three bytes, row in the low byte.
private func rowPointer(_ page: Int, _ row: Int) -> Int { ((page << 8) | row) & 0xFFFF_FFFF }

/// A user table's definition page, by name, through MSysObjects (table definition on page 2).
private func tableDefinitionPages(_ file: PageFile) throws -> [String: Int] {
    let catalog = try readTableDef(file, 2, "MSysObjects")
    guard let nameCol = catalog.columns.first(where: { $0.name == "Name" }),
          let idCol = catalog.columns.first(where: { $0.name == "Id" }),
          let typeCol = catalog.columns.first(where: { $0.name == "Type" }) else {
        throw AccessWriteError(message: "The database catalog (MSysObjects) is missing columns.")
    }
    var found: [String: Int] = [:]
    for page in try usageMapPages(file, catalog.usedPagesMap) {
        let p = try file.page(page)
        guard p.first == 0x01 else { continue }
        for row in dataRows(p) {
            let values = readRowValues(row, [nameCol, idCol, typeCol])
            if case .number(1)? = values["Type"], case .text(let name)? = values["Name"] {
                let id: Int = if case .number(let n)? = values["Id"] { n } else { 0 }
                found[name] = id & 0x00FF_FFFF
            }
        }
    }
    return found
}

private func readTableDef(_ file: PageFile, _ firstPage: Int, _ name: String) throws -> TableDef {
    var pages: [Int] = []
    var bytes: [UInt8] = []
    var n = firstPage
    while n != 0 {
        if pages.contains(n) { throw AccessWriteError(message: "The definition of \(name) loops.") }
        let p = try file.page(n)
        guard p.first == 0x02 else { throw AccessWriteError(message: "Page \(n) isn't a table definition for \(name).") }
        pages.append(n)
        bytes += pages.count == 1 ? p : p.dropFirst(8)
        n = u32(p, 4)
    }

    let maxColumns = u16(bytes, 41)
    let columnCount = u16(bytes, 45)
    let realIndexCount = u32(bytes, 51)
    var off = 63
    var headerOffsets: [Int] = []
    for _ in 0..<realIndexCount {
        headerOffsets.append(off)
        off += 12
    }
    var columns: [WColumn] = []
    for _ in 0..<columnCount {
        columns.append(WColumn(
            type: Int(bytes[off]), number: u16(bytes, off + 5), varIndex: u16(bytes, off + 7),
            flags: Int(bytes[off + 15]), miscFlags: Int(bytes[off + 16]), fixedOffset: u16(bytes, off + 21),
            size: u16(bytes, off + 23), precision: Int(bytes[off + 11]), scale: Int(bytes[off + 12])))
        off += 25
    }
    for i in columns.indices {
        let len = u16(bytes, off)
        columns[i].name = ucs2(bytes, off + 2, len)
        off += 2 + len
    }
    var indexes: [RealIndex] = []
    for i in 0..<realIndexCount {
        var cols: [(column: WColumn, ascending: Bool)] = []
        for k in 0..<10 {
            let num = u16(bytes, off + 4 + k * 3)
            if num == 0xFFFF { continue }
            guard let column = columns.first(where: { $0.number == num }) else {
                throw AccessWriteError(message: "An index of \(name) names a column that doesn't exist.")
            }
            cols.append((column, bytes[off + 6 + k * 3] == 1))
        }
        indexes.append(RealIndex(offset: off, headerOffset: headerOffsets[i], columns: cols, usageMap: u32(bytes, off + 34), firstPage: u32(bytes, off + 38)))
        off += 52
    }
    return TableDef(name: name, pages: pages, bytes: bytes, maxColumns: maxColumns, columns: columns,
                    usedPagesMap: u32(bytes, 55), freePagesMap: u32(bytes, 59), indexes: indexes)
}

private func writeTableDef(_ file: PageFile, _ def: TableDef) throws {
    var at = 0
    for (i, n) in def.pages.enumerated() {
        let base = try file.base(n)
        if i == 0 {
            let len = min(AccessWriter.pageSize, def.bytes.count)
            file.bytes.replaceSubrange(base..<(base + len), with: def.bytes[0..<len])
            at = len
        } else {
            let len = min(AccessWriter.pageSize - 8, def.bytes.count - at)
            file.bytes.replaceSubrange((base + 8)..<(base + 8 + len), with: def.bytes[at..<(at + len)])
            at += len
        }
    }
}

/// The rows on a data page, skipping deleted and moved rows.
private func dataRows(_ p: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
    var rows: [ArraySlice<UInt8>] = []
    let count = u16(p, 12)
    for i in 0..<count {
        let raw = u16(p, 14 + i * 2)
        let end = i == 0 ? AccessWriter.pageSize : u16(p, 12 + i * 2) & 0x1FFF
        if raw & 0xC000 != 0 { continue }
        let start = raw & 0x1FFF
        guard start <= end else { continue }
        rows.append(p[(p.startIndex + start)..<(p.startIndex + end)])
    }
    return rows
}

/// Where row `pointer` sits in the file: its byte range.
private func rowRange(_ file: PageFile, _ pointer: Int) throws -> Range<Int> {
    let page = pointer >> 8, row = pointer & 0xFF
    let p = try file.page(page)
    guard row < u16(p, 12) else { throw AccessWriteError(message: "Row \(row) of page \(page) doesn't exist.") }
    let start = u16(p, 14 + row * 2) & 0x1FFF
    let end = row == 0 ? AccessWriter.pageSize : u16(p, 12 + row * 2) & 0x1FFF
    return (p.startIndex + start)..<(p.startIndex + max(start, end))
}

private enum CatalogValue { case number(Int), text(String) }

/// Reads the few column values the catalog lookup needs: text, long and integer.
private func readRowValues(_ row: ArraySlice<UInt8>, _ wanted: [WColumn]) -> [String: CatalogValue] {
    var out: [String: CatalogValue] = [:]
    guard row.count >= 2 else { return out }
    let columnCount = u16(row, 0)
    let nullBytes = (columnCount + 7) >> 3
    guard row.count >= nullBytes + 2 else { return out }
    let nullMask = row.suffix(nullBytes)
    let varCount = u16(row, row.count - nullBytes - 2)
    func varStart(_ i: Int) -> Int { u16(row, row.count - nullBytes - 4 - i * 2) }
    for c in wanted {
        let present = c.number < columnCount && nullMask[nullMask.startIndex + (c.number >> 3)] & (1 << (c.number & 7)) != 0
        if !present { continue }
        if c.flags & AccessWriter.fixedFlag != 0 {
            let o = 2 + c.fixedOffset
            if c.type == AccessWriter.tLong { out[c.name] = .number(Int(Int32(truncatingIfNeeded: u32(row, o)))) }
            else if c.type == AccessWriter.tInt { out[c.name] = .number(Int(Int16(truncatingIfNeeded: u16(row, o)))) }
        } else if c.varIndex < varCount && c.type == AccessWriter.tText {
            let s = varStart(c.varIndex), e = varStart(c.varIndex + 1)
            guard s <= e, e <= row.count else { continue }
            out[c.name] = .text(decodeText(row[(row.startIndex + s)..<(row.startIndex + e)]))
        }
    }
    return out
}

private func decodeText(_ b: ArraySlice<UInt8>) -> String {
    let b = Array(b)
    if b.count < 2 || b[0] != 0xFF || b[1] != 0xFE { return ucs2(b, 0, b.count) }
    var units: [UInt16] = []
    var compressed = true
    var i = 2
    while i < b.count {
        if b[i] == 0 {
            compressed.toggle()
            i += 1
        } else if compressed {
            units.append(UInt16(b[i]))
            i += 1
        } else {
            units.append(UInt16(b[i]) | (i + 1 < b.count ? UInt16(b[i + 1]) << 8 : 0))
            i += 2
        }
    }
    return String(decoding: units, as: UTF16.self)
}

// MARK: - Usage maps

private func usageMapPages(_ file: PageFile, _ pointer: Int) throws -> [Int] {
    let range = try rowRange(file, pointer)
    let row = file.bytes[range]
    let s = row.startIndex
    var pages: [Int] = []
    switch row.first {
    case 0:
        let start = u32(row, 1)
        for i in 0..<((row.count - 5) * 8) where row[s + 5 + (i >> 3)] & (1 << (i & 7)) != 0 { pages.append(start + i) }
    case 1:
        var k = 0
        while k * 4 + 1 + 4 <= row.count {
            let mapPage = u32(row, 1 + k * 4)
            if mapPage != 0 {
                let m = try file.page(mapPage)
                let ms = m.startIndex
                for i in 0..<((AccessWriter.pageSize - 4) * 8) where m[ms + 4 + (i >> 3)] & (1 << (i & 7)) != 0 {
                    pages.append(k * AccessWriter.referenceMapPages + i)
                }
            }
            k += 1
        }
    default:
        throw AccessWriteError(message: "Unknown usage map type \(row.first.map(String.init) ?? "").")
    }
    return pages
}

/// Rewrites a usage map so exactly `pages` are set. An inline map covers 512
/// pages from its start page; more than that takes a reference map, whose
/// bitmap pages are added to `mapPages`. `outOfRangeSet` marks every page past
/// the end of the file too, as Access does on the free page map.
private func writeUsageMap(_ file: PageFile, _ pointer: Int, _ pages: [Int], outOfRangeSet: Bool = false, mapPages: inout [Int]) throws {
    let range = try rowRange(file, pointer)
    guard range.count == AccessWriter.usageMapRow else {
        throw AccessWriteError(message: "A usage map row is \(range.count) bytes, not \(AccessWriter.usageMapRow).")
    }
    let r = range.lowerBound
    let sorted = pages.sorted()
    let minPage = sorted.first ?? 0, maxPage = sorted.last ?? 0
    for i in range { file.bytes[i] = 0 }
    func setBit(_ base: Int, _ bit: Int) { file.bytes[base + (bit >> 3)] |= UInt8(1 << (bit & 7)) }
    func put32At(_ o: Int, _ v: Int) { for i in 0..<4 { file.bytes[o + i] = UInt8(truncatingIfNeeded: v >> (8 * i)) } }
    let inline = AccessWriter.inlineMapPages
    if !outOfRangeSet && maxPage - minPage < inline {
        // Access starts inline maps at page 0 when they fit there.
        let start = maxPage < inline ? 0 : minPage
        put32At(r + 1, start)
        for p in sorted { setBit(r + 5, p - start) }
        return
    }
    if outOfRangeSet && file.count <= inline {
        put32At(r + 1, 0)
        for p in sorted { setBit(r + 5, p) }
        for p in file.count..<inline { setBit(r + 5, p) }
        return
    }
    file.bytes[r] = 1
    let perMap = AccessWriter.referenceMapPages
    let reach = outOfRangeSet ? max(maxPage, file.count) : maxPage
    let needed = reach / perMap + 1
    if needed > AccessWriter.maxReferenceMapPages { throw AccessWriteError(message: "The database is too large for its usage maps.") }
    var bitmaps: [Int] = []
    for k in 0..<needed {
        let n = file.allocate()
        mapPages.append(n)
        put32At(r + 1 + k * 4, n)
        let b = try file.base(n)
        file.bytes[b] = 0x05
        file.bytes[b + 1] = 0x01
        bitmaps.append(b + 4)
    }
    for p in sorted { setBit(bitmaps[p / perMap], p % perMap) }
    if outOfRangeSet {
        for p in file.count..<(needed * perMap) { setBit(bitmaps[p / perMap], p % perMap) }
    }
}

// MARK: - Encoding values

private func encodeText(_ value: String, _ column: WColumn, allowCompression: Bool) -> [UInt8] {
    let units = Array(value.utf16)
    let compressible = allowCompression && column.miscFlags & AccessWriter.compressedUnicode != 0 && !units.isEmpty
        && value.unicodeScalars.allSatisfy { $0.value > 0 && $0.value < 0x100 }
    if compressible && units.count + 2 < units.count * 2 {
        return [0xFF, 0xFE] + units.map { UInt8($0) }
    }
    var out = [UInt8](repeating: 0, count: units.count * 2)
    for (i, u) in units.enumerated() { put16(&out, i * 2, Int(u)) }
    return out
}

/// An ISO date or date-time, read as wall-clock time, in OLE automation days.
func oleDate(_ value: String) throws -> Double {
    let t = JS.trim(value)
    // ^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?$
    let c = Array(t)
    func num(_ from: Int, _ len: Int) -> Int? {
        guard from + len <= c.count else { return nil }
        let s = c[from..<(from + len)]
        guard s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(String(s))
    }
    var parts: [Int] = []
    var ok = c.count >= 10 && c[4] == "-" && c[7] == "-"
    if ok, let y = num(0, 4), let m = num(5, 2), let d = num(8, 2) { parts = [y, m, d] } else { ok = false }
    if ok && c.count > 10 {
        if (c.count == 16 || c.count == 19), c[10] == "T" || c[10] == " ", c[13] == ":", let h = num(11, 2), let mi = num(14, 2) {
            parts += [h, mi]
            if c.count == 19 {
                if c[16] == ":", let s = num(17, 2) { parts.append(s) } else { ok = false }
            }
        } else {
            ok = false
        }
    }
    guard ok else { throw AccessWriteError(message: "\"\(value)\" isn't a date.") }
    let ms = JS.dateUTC(parts[0], parts[1] - 1, parts[2], parts.count > 3 ? parts[3] : 0, parts.count > 4 ? parts[4] : 0, parts.count > 5 ? parts[5] : 0)
    return (ms - JS.dateUTC(1899, 11, 30)) / 86_400_000
}

private func encodeNumeric(_ value: Double, _ column: WColumn) throws -> [UInt8] {
    var out = [UInt8](repeating: 0, count: 17)
    let scaled = JS.round(abs(value) * pow(10, Double(column.scale)))
    guard scaled.isFinite, scaled < 0x1p128 else { throw AccessWriteError(message: "\(JS.string(value)) doesn't fit \(column.name).") }
    let n = UInt128(scaled)
    if value < 0 && n != 0 { out[0] = 0x80 }
    // 128-bit integer as four little-endian 32-bit words, most significant word first.
    for k in 0..<4 {
        let word = Int(truncatingIfNeeded: (n >> UInt128(32 * (3 - k))) & 0xFFFF_FFFF)
        put32(&out, 1 + 4 * k, word)
    }
    return out
}

private func fixedBytes(_ value: AccessValue, _ column: WColumn) throws -> [UInt8] {
    var out = [UInt8](repeating: 0, count: column.size)
    func num() throws -> Double {
        guard case .number(let d) = value, d.isFinite else {
            throw AccessWriteError(message: "\(column.name) needs a number, not \(jsonText(value)).")
        }
        return d
    }
    func putLE(_ bits: UInt64, _ bytes: Int) {
        for i in 0..<min(bytes, out.count) { out[i] = UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i))) }
    }
    switch column.type {
    case AccessWriter.tByte: putLE(JS.wrap(try num(), bits: 8), 1)
    case AccessWriter.tInt: putLE(JS.wrap(try num(), bits: 16), 2)
    case AccessWriter.tLong: putLE(JS.wrap(try num(), bits: 32), 4)
    case AccessWriter.tFloat: putLE(UInt64(Float(try num()).bitPattern), 4)
    case AccessWriter.tDouble: putLE(try num().bitPattern, 8)
    case AccessWriter.tMoney: putLE(JS.wrap(JS.round(try num() * 10000), bits: 64), 8)
    case AccessWriter.tDateTime:
        let days: Double = if case .number(let d) = value { d } else { try oleDate(value.jsString) }
        putLE(days.bitPattern, 8)
    case AccessWriter.tNumeric:
        return try encodeNumeric(try num(), column)
    default:
        throw AccessWriteError(message: "\(column.name) has a column type (\(column.type)) that can't be written.")
    }
    return out
}

/// `JSON.stringify(value)` for error messages.
private func jsonText(_ value: AccessValue) -> String {
    switch value {
    case .text(let s): "\"\(s)\""
    case .null: "null"
    default: value.jsString
    }
}

// MARK: - Long values (memo)

/// Packs long-value rows onto LVAL pages.
private final class LongValueWriter {
    private let file: PageFile
    private var current: (page: Int, rows: [[UInt8]], used: Int)?
    private(set) var pages: [Int] = []

    init(_ file: PageFile) { self.file = file }

    /// Stores `data` and returns the 12-byte header that goes in the row, followed by inline data when small.
    func write(_ data: [UInt8]) throws -> [UInt8] {
        if data.count > 0x3FFF_FFFF { throw AccessWriteError(message: "A long value is too large.") }
        if data.count <= AccessWriter.maxInlineLongValue {
            var out = [UInt8](repeating: 0, count: 12)
            put32(&out, 0, data.count | 0x8000_0000)
            return out + data
        }
        var out = [UInt8](repeating: 0, count: 12)
        if data.count <= AccessWriter.lvalRowMax {
            put32(&out, 0, data.count | 0x4000_0000)
            put32(&out, 4, try addRow(data))
            return out
        }
        // A chain of rows, each on its own page, each starting with the next row's pointer.
        var pieces: [ArraySlice<UInt8>] = []
        var at = 0
        while at < data.count {
            pieces.append(data[at..<min(at + AccessWriter.lvalChainPiece, data.count)])
            at += AccessWriter.lvalChainPiece
        }
        var next = 0
        for piece in pieces.reversed() {
            var row = [UInt8](repeating: 0, count: 4)
            put32(&row, 0, next)
            row += piece
            next = try addRowOnNewPage(row)
        }
        put32(&out, 0, data.count)
        put32(&out, 4, next)
        return out
    }

    private func addRow(_ row: [UInt8]) throws -> Int {
        if var c = current, c.rows.count < AccessWriter.maxRowsPerPage,
           c.used + row.count + 2 <= AccessWriter.pageSize - AccessWriter.dataPageHeader {
            c.rows.append(row)
            c.used += row.count + 2
            current = c
            try flush()
            return rowPointer(c.page, c.rows.count - 1)
        }
        return try addRowOnNewPage(row)
    }

    private func addRowOnNewPage(_ row: [UInt8]) throws -> Int {
        let page = file.allocate()
        pages.append(page)
        current = (page, [row], row.count + 2)
        try flush()
        return rowPointer(page, 0)
    }

    private func flush() throws {
        guard let c = current else { return }
        _ = try writeDataPage(file, c.page, owner: AccessWriter.lvalMark, rows: c.rows)
    }
}

/// Lays rows onto a data page from its end; returns the free space left.
private func writeDataPage(_ file: PageFile, _ page: Int, owner: Int, rows: [[UInt8]]) throws -> Int {
    let size = AccessWriter.pageSize
    var p = [UInt8](repeating: 0, count: size)
    p[0] = 0x01
    p[1] = 0x01
    put32(&p, 4, owner)
    put16(&p, 12, rows.count)
    var end = size
    for (i, r) in rows.enumerated() {
        end -= r.count
        guard end >= 0 else { throw AccessWriteError(message: "A data page overflowed.") }
        p.replaceSubrange(end..<(end + r.count), with: r)
        put16(&p, 14 + i * 2, end)
    }
    let free = end - (AccessWriter.dataPageHeader + rows.count * 2)
    if free < 0 { throw AccessWriteError(message: "A data page overflowed.") }
    put16(&p, 2, free)
    let base = try file.base(page)
    file.bytes.replaceSubrange(base..<(base + size), with: p)
    return free
}

// MARK: - Rows

private func encodeRow(_ def: TableDef, _ values: AccessRow, _ longValues: LongValueWriter) throws -> [UInt8] {
    for f in values.fields where !def.columns.contains(where: { $0.name == f.name }) {
        throw AccessWriteError(message: "\(def.name) has no column \(f.name).")
    }
    let fixedFlag = AccessWriter.fixedFlag
    let fixed = def.columns.filter { $0.flags & fixedFlag != 0 && $0.type != AccessWriter.tBool }
    let variable = def.columns.filter { $0.flags & fixedFlag == 0 }.enumerated()
        .sorted { $0.element.varIndex != $1.element.varIndex ? $0.element.varIndex < $1.element.varIndex : $0.offset < $1.offset }
        .map(\.element)
    let fixedLength = fixed.reduce(0) { max($0, $1.fixedOffset + $1.size) }
    let columnCount = max(def.maxColumns, def.columns.map { $0.number + 1 }.max() ?? Int.min)
    let nullBytes = (columnCount + 7) >> 3
    var nullMask = [UInt8](repeating: 0, count: nullBytes)
    func setPresent(_ c: WColumn) { nullMask[c.number >> 3] |= UInt8(1 << (c.number & 7)) }

    var fixedArea = [UInt8](repeating: 0, count: fixedLength)
    for c in def.columns {
        let v = values[c.name]
        if c.type == AccessWriter.tBool {
            if v == .bool(true) { setPresent(c) } else if v != .bool(false) && v != .null {
                throw AccessWriteError(message: "\(c.name) needs true or false.")
            }
            continue
        }
        if c.flags & fixedFlag == 0 || v == .null { continue }
        let b = try fixedBytes(v, c)
        fixedArea.replaceSubrange(c.fixedOffset..<(c.fixedOffset + b.count), with: b)
        setPresent(c)
    }

    let varCount = variable.reduce(0) { max($0, $1.varIndex + 1) }
    var varData = [[UInt8]?](repeating: nil, count: varCount)
    for c in variable {
        let v = values[c.name]
        if v == .null { continue }
        let bytes: [UInt8]
        switch c.type {
        case AccessWriter.tText:
            let s = v.jsString
            if JS.length(s) * 2 > c.size {
                throw AccessWriteError(message: "\(c.name) holds \(JS.string(Double(c.size) / 2)) characters; \"\(s)\" is \(JS.length(s)).")
            }
            bytes = encodeText(s, c, allowCompression: true)
        case AccessWriter.tMemo:
            let s = v.jsString
            bytes = try longValues.write(encodeText(s, c, allowCompression: JS.length(s) <= AccessWriter.maxCompressedMemoChars))
        case AccessWriter.tNumeric:
            guard case .number(let n) = v else { throw AccessWriteError(message: "\(c.name) needs a number.") }
            bytes = try encodeNumeric(n, c)
        default:
            throw AccessWriteError(message: "\(c.name) has a column type (\(c.type)) that can't be written.")
        }
        varData[c.varIndex] = bytes
        setPresent(c)
    }

    let varLength = varData.reduce(0) { $0 + ($1?.count ?? 0) }
    let size = 2 + fixedLength + varLength + 2 + varCount * 2 + 2 + nullBytes
    if size > AccessWriter.lvalRowMax { throw AccessWriteError(message: "A \(def.name) row is \(size) bytes, more than a page holds.") }
    var row = [UInt8](repeating: 0, count: size)
    put16(&row, 0, columnCount)
    row.replaceSubrange(2..<(2 + fixedLength), with: fixedArea)
    var at = 2 + fixedLength
    let tail = size - nullBytes
    put16(&row, tail - 2, varCount)
    for (i, b) in varData.enumerated() {
        put16(&row, tail - 4 - i * 2, at)
        if let b {
            row.replaceSubrange(at..<(at + b.count), with: b)
            at += b.count
        }
    }
    put16(&row, tail - 4 - varCount * 2, at) // end of data
    row.replaceSubrange(tail..<(tail + nullBytes), with: nullMask)
    return row
}

// MARK: - Indexes

private struct IndexEntry {
    var key: [UInt8]
    var pointer: Int
}

private func indexKey(_ index: RealIndex, _ values: AccessRow, _ table: String) throws -> [UInt8] {
    var parts: [UInt8] = []
    for (column, ascending) in index.columns {
        if !ascending { throw AccessWriteError(message: "\(table) has a descending index, which can't be written.") }
        let v = values[column.name]
        if v == .null {
            parts.append(0x00)
            continue
        }
        guard column.type == AccessWriter.tLong, case .number(let n) = v else {
            throw AccessWriteError(message: "\(table) is indexed on \(column.name), which can't be written yet.")
        }
        let u = UInt32(JS.wrap(n, bits: 32))
        parts += [0x7F, UInt8((u >> 24) & 0xFF) ^ 0x80, UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }
    return parts
}

private func compareBytes(_ a: [UInt8], _ b: [UInt8]) -> Int {
    for i in 0..<min(a.count, b.count) where a[i] != b[i] { return Int(a[i]) - Int(b[i]) }
    return a.count - b.count
}

private func entryBytes(_ e: IndexEntry, child: Int? = nil) -> [UInt8] {
    let page = e.pointer >> 8
    var out = e.key + [UInt8((page >> 16) & 0xFF), UInt8((page >> 8) & 0xFF), UInt8(page & 0xFF), UInt8(e.pointer & 0xFF)]
    if let child {
        out += [UInt8((child >> 24) & 0xFF), UInt8((child >> 16) & 0xFF), UInt8((child >> 8) & 0xFF), UInt8(child & 0xFF)]
    }
    return out
}

private func writeIndexPage(_ file: PageFile, _ page: Int, type: UInt8, tdefPage: Int, level: UInt8, entries: [[UInt8]], prev: Int, next: Int, tail: Int) throws {
    let size = AccessWriter.pageSize
    var p = [UInt8](repeating: 0, count: size)
    p[0] = type
    p[1] = 0x01
    put32(&p, 4, tdefPage)
    put32(&p, 12, prev)
    put32(&p, 16, next)
    put32(&p, 20, tail)
    p[26] = level
    var at = 0
    for e in entries {
        p.replaceSubrange((AccessWriter.indexEntryStart + at)..<(AccessWriter.indexEntryStart + at + e.count), with: e)
        at += e.count
        p[AccessWriter.indexMaskStart + (at >> 3)] |= UInt8(1 << (at & 7))
    }
    put16(&p, 2, size - AccessWriter.indexEntryStart - at)
    let base = try file.base(page)
    file.bytes.replaceSubrange(base..<(base + size), with: p)
}

/// Splits entries into pages that fit.
private func pack(_ entries: [[UInt8]]) -> [[[UInt8]]] {
    var pages: [[[UInt8]]] = [[]]
    var used = 0
    for e in entries {
        if used + e.count > AccessWriter.pageSize - AccessWriter.indexEntryStart && !pages[pages.count - 1].isEmpty {
            pages.append([])
            used = 0
        }
        pages[pages.count - 1].append(e)
        used += e.count
    }
    return pages
}

/// Writes the index pages; returns the root page and every page used.
private func buildIndex(_ file: PageFile, _ def: TableDef, _ unsorted: [IndexEntry], _ tdefPage: Int) throws -> (root: Int, pages: [Int]) {
    let entries = unsorted.enumerated().sorted { a, b in
        let c = compareBytes(a.element.key, b.element.key)
        if c != 0 { return c < 0 }
        if a.element.pointer != b.element.pointer { return a.element.pointer < b.element.pointer }
        return a.offset < b.offset
    }.map(\.element)
    let leafGroups = pack(entries.map { entryBytes($0) })
    let leafPages = leafGroups.map { _ in file.allocate() }
    // Each node entry is the last entry of its child leaf.
    var lastOfLeaf: [IndexEntry] = []
    var k = 0
    for (i, group) in leafGroups.enumerated() {
        k += group.count
        if !group.isEmpty { lastOfLeaf.append(entries[k - 1]) }
        try writeIndexPage(file, leafPages[i], type: 4, tdefPage: tdefPage, level: 0, entries: group,
                           prev: i > 0 ? leafPages[i - 1] : 0, next: i + 1 < leafPages.count ? leafPages[i + 1] : 0, tail: 0)
    }
    if leafPages.count == 1 { return (leafPages[0], leafPages) }
    let nodeEntries = lastOfLeaf.enumerated().map { entryBytes($0.element, child: leafPages[$0.offset]) }
    let nodeGroups = pack(nodeEntries)
    if nodeGroups.count > 1 { throw AccessWriteError(message: "\(def.name) has too many rows for its index.") }
    let root = file.allocate()
    try writeIndexPage(file, root, type: 3, tdefPage: tdefPage, level: 1, entries: nodeGroups[0], prev: 0, next: 0, tail: leafPages[leafPages.count - 1])
    return (root, leafPages + [root])
}
