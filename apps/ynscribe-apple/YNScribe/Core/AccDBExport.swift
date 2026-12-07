//
//  AccDBExport.swift
//  YN Scribe
//
//  YN Scribe reports → a NAVFIT98A database (.accdb), the reverse of
//  AccDBImport.swift and a port of packages/core/src/accdbExport.ts. The rows
//  go into a copy of an empty NAVFIT98A database (the template, bundled from
//  packages/core/forms/navfit98a-empty.accdb.gz), so the file has exactly the
//  tables, columns and settings NAVFIT98A expects.
//

import Compression
import Foundation

struct AccDBExportResult {
    var bytes: [UInt8]
    var reports: Int
    var folders: Int
    /// Things that didn't carry over exactly, for the user to see.
    var notes: [String]
}

enum AccDBExport {
    private static let rootFolderID = 1

    /// NAVFIT98A's folder link in Reports.Parent: "a <FolderID>".
    static func parent(_ folderID: Int) -> String { "a \(folderID)" }

    /// "LAST, FIRST M": how NAVFIT98A combines a name.
    static func combinedName(_ last: String?, _ first: String?, _ middle: String?) -> String? {
        let l = JS.trim(last ?? "")
        let rest = [first, middle].map { JS.trim($0 ?? "") }.filter { !$0.isEmpty }.joined(separator: " ")
        if l.isEmpty && rest.isEmpty { return nil }
        return rest.isEmpty ? l : "\(l), \(rest)"
    }

    /// NAVFIT98A (an Access app) breaks lines with CR LF.
    private static func crlf(_ s: String?) -> String? {
        guard let s else { return nil }
        // /\r?\n/g → "\r\n", working on UTF-16 units so "\r\n" isn't one Character.
        var out: [UInt16] = []
        let units = Array(s.utf16)
        for (i, u) in units.enumerated() {
            if u == 0x0D, i + 1 < units.count, units[i + 1] == 0x0A { continue }
            if u == 0x0A { out += [0x0D, 0x0A] } else { out.append(u) }
        }
        return String(decoding: out, as: UTF16.self)
    }

    private static func blank(_ s: String?) -> String? {
        guard let s, !JS.trim(s).isEmpty else { return nil }
        return s
    }

    /// NAVFIT98A keeps SSNs, phone numbers, ZIP codes and DoD IDs as digits only.
    private static func digits(_ s: String?) -> String? {
        let d = String((s ?? "").unicodeScalars.filter { $0.value >= 0x30 && $0.value <= 0x39 }.map(Character.init))
        return d.isEmpty ? blank(s) : d
    }

    /// MI and RSMI hold 3 characters; a longer middle name lives only in the combined name.
    private static func initials(_ s: String?) -> String? {
        guard let s, JS.length(JS.trim(s)) <= 3 else { return nil }
        return blank(s)
    }

    private struct FolderKey: Hashable {
        var source: String?
        var id: Int
    }

    /// Folders for the file: Root (1), then each imported folder under a new ID.
    /// Reports keep their folder when it came from the same source database.
    private static func planFolders(_ evaluations: [Evaluation], _ folders: [ReportFolder]) -> (rows: [AccessRow], folderOf: (Evaluation) -> Int) {
        var rows = [AccessRow(fields: [("FolderName", .text("Root")), ("FolderID", .number(Double(rootFolderID))), ("Parent", .number(0))])]
        var ids: [FolderKey: Int] = [:]
        let sources = Set(evaluations.map(\.sourceDatabase))
        // Root folders of every source become the one Root; keep the others, parents first.
        let kept = folders.filter { sources.contains($0.sourceDatabase) && $0.folderID != rootFolderID && ($0.parentFolderID ?? 0) != 0 }
        for f in folders where f.folderID == rootFolderID || (f.parentFolderID ?? 0) == 0 {
            ids[FolderKey(source: f.sourceDatabase, id: f.folderID)] = rootFolderID
        }
        var next = rootFolderID + 1
        for f in kept {
            ids[FolderKey(source: f.sourceDatabase, id: f.folderID)] = next
            next += 1
        }
        for f in kept {
            rows.append(AccessRow(fields: [
                ("FolderName", .text(f.folderName)),
                ("FolderID", .number(Double(ids[FolderKey(source: f.sourceDatabase, id: f.folderID)]!))),
                ("Parent", .number(Double(ids[FolderKey(source: f.sourceDatabase, id: f.parentFolderID ?? rootFolderID)] ?? rootFolderID))),
            ]))
        }
        let snapshot = ids
        let folderOf: (Evaluation) -> Int = { e in
            guard let parent = e.parentFolderID else { return rootFolderID }
            return snapshot[FolderKey(source: e.sourceDatabase, id: parent)] ?? rootFolderID
        }
        return (rows, folderOf)
    }

    static func reportRow(_ e: Evaluation, reportID: Int, folderID: Int) -> AccessRow {
        let m = e.member
        let rs = e.reportingSenior
        // When the middle name won't fit MI, store the name only combined, as older NAVFIT98A files do.
        let splitName = m.middleInitial == nil || initials(m.middleInitial) != nil
        let typeText: String? = switch e.reportType {
        case .fitRep: "FitRep"
        case .eval: "Eval"
        case .chiefEval: "Chief"
        case .unknown: nil
        }
        var rsca = 0.0
        if let r = e.rsca, JS.number(r).isFinite { rsca = JS.number(r) }
        var row = AccessRow(fields: [
            ("Parent", .text(parent(folderID))),
            ("ReportID", .number(Double(reportID))),
            ("ReportType", AccessValue(typeText)),
            // NAVFIT98A writes NMN (no middle name) when there's no middle initial.
            ("FullName", AccessValue(combinedName(m.lastName, m.firstName, blank(m.middleInitial) ?? (blank(m.firstName) != nil ? "NMN" : nil)))),
            ("FirstName", AccessValue(splitName ? blank(m.firstName) : nil)),
            ("MI", AccessValue(splitName ? initials(m.middleInitial) : nil)),
            ("LastName", AccessValue(splitName ? blank(m.lastName) : nil)),
            ("Suffix", AccessValue(m.suffix)),
            ("Rate", AccessValue(blank(m.rate))),
            ("Desig", AccessValue(m.designator)),
            ("SSN", AccessValue(digits(m.social))),
            ("DoDID", AccessValue(digits(m.dodId))),
            ("Active", .bool(m.atType == .act)),
            ("TAR", .bool(m.atType == .tar)),
            ("Inactive", .bool(m.atType == .inact)),
            ("ATADSW", .bool(m.atType == .atADSW265)),
            ("UIC", AccessValue(m.uic)),
            ("ShipStation", AccessValue(e.command)),
            ("PromotionStatus", AccessValue(e.promotionStatus)),
            ("DateReported", AccessValue(e.dateReported)),
            ("Periodic", .bool(e.periodic)),
            ("DetInd", .bool(e.detInd)),
            ("Frocking", .bool(e.frocking)),
            ("Special", .bool(e.special)),
            ("FromDate", AccessValue(e.periodStart)),
            ("ToDate", AccessValue(e.periodEnd)),
            ("NOB", .bool(e.nobFlag)),
            ("Regular", .bool(e.regularFlag)),
            ("Concurrent", .bool(e.concurrentFlag)),
            ("OpsCdr", .bool(e.opsCdrFlag)),
            ("PhysicalReadiness", AccessValue(e.physicalReadiness)),
            ("PhysicalReadiness2", AccessValue(e.physicalReadiness2)),
            ("PhysicalReadinessDt", AccessValue(e.physicalReadinessDate)),
            ("BilletSubcat", AccessValue(e.billetSubcategory)),
            ("RSLastName", AccessValue(blank(rs?.last))),
            ("RSFI", AccessValue(rs?.first)),
            ("RSMI", AccessValue(initials(rs?.middleInitial))),
            ("ReportingSenior", AccessValue(rs.flatMap { combinedName($0.last, $0.first, $0.middleInitial) })),
            ("RSGrade", AccessValue(blank(rs?.rank))),
            ("RSDesig", AccessValue(rs?.desig)),
            ("RSTitle", AccessValue(rs?.title)),
            ("RSUIC", AccessValue(rs?.uic)),
            ("RSSSN", AccessValue(digits(rs?.ssn))),
            ("RSAddress", AccessValue(crlf(rs?.address))),
            ("RSAddress1", AccessValue(rs?.address1)),
            ("RSAddress2", AccessValue(rs?.address2)),
            ("RSCity", AccessValue(rs?.city)),
            ("RSState", AccessValue(rs?.state)),
            ("RSZipCd", AccessValue(digits(rs?.zipCode))),
            ("RSPhone", AccessValue(digits(rs?.phone))),
            ("RSDSN", AccessValue(digits(rs?.dsn))),
            ("Achievements", AccessValue(crlf(e.commandEmploymentAchievements))),
            ("PrimaryDuty", AccessValue(e.primaryDutyAbbrev)),
            ("Duties", AccessValue(crlf(e.primaryCollateralDuties))),
            ("DateCounseled", AccessValue(e.dateCounseled)),
            ("Counseler", AccessValue(e.counselor)),
            ("RecommendA", AccessValue(e.primaryRecommendation)),
            ("RecommendB", AccessValue(e.secondaryRecommendation)),
            ("Rater", AccessValue(e.rater)),
            ("RaterDate", AccessValue(e.raterDate)),
            ("CommentsPitch", AccessValue(e.commentsPitch)),
            ("Comments", AccessValue(crlf(e.comments))),
            ("Qualifications", AccessValue(crlf(e.qualifications))),
            ("PromotionRecom", AccessValue(e.individualRecommendation?.accdbValue)),
            // NAVFIT98A's column defaults, which Access fills in when a report is saved.
            ("SummaryRank", .number(Double(e.summaryRank ?? 0))),
            ("SummarySP", .text(e.summarySP ?? "0")),
            ("SummaryProg", .text(e.summaryProg ?? "0")),
            ("SummaryProm", .text(e.summaryProm ?? "0")),
            ("SummaryMP", .text(e.summaryMP ?? "0")),
            ("SummaryEP", .text(e.summaryEP ?? "0")),
            ("RSCA", .number(rsca)),
            ("RetentionYes", .bool(e.retentionYes)),
            ("RetentionNo", .bool(e.retentionNo)),
            ("SeniorRater", AccessValue(e.seniorRater)),
            ("SeniorRaterDate", AccessValue(e.seniorRaterDate)),
            ("StatementYes", .bool(e.statementYes)),
            ("StatementNo", .bool(e.statementNo)),
            ("RRSFI", AccessValue(e.rrsFirstInitial)),
            ("RRSMI", AccessValue(e.rrsMiddleInitial)),
            ("RRSLastName", AccessValue(e.rrsLastName)),
            ("RRSGrade", AccessValue(e.rrsGrade)),
            ("RRSCommand", AccessValue(e.rrsCommand)),
            ("RRSUIC", AccessValue(e.rrsUIC)),
            ("UserComments", AccessValue(crlf(e.userComments))),
            ("Standards", AccessValue(e.standards)),
            ("IsValidated", .bool(e.isValidated)),
        ])
        for trait in Trait.allCases { row[trait.accdbColumn] = AccessValue(e.traitScores[trait]) }
        return row
    }

    /// Drops columns the template lacks and shortens text to fit, noting both.
    private static func fitRow(_ row: AccessRow, _ columns: [AccessColumnInfo], label: String,
                               notes: inout [String], missing: inout Set<String>) -> AccessRow {
        var out = AccessRow()
        for (name, value) in row.fields {
            guard let col = columns.first(where: { $0.name == name }) else {
                if value != .null && value != .bool(false) && value != .text("") { missing.insert(name) }
                continue
            }
            if case .text(let s) = value, let max = col.maxLength, JS.length(s) > max {
                out.fields.append((name, .text(JS.prefix(s, max))))
                let note = "\(label): \(name) shortened to \(max) characters."
                if !notes.contains(note) { notes.append(note) }
            } else {
                out.fields.append((name, value))
            }
        }
        return out
    }

    private static func reportLabel(_ e: Evaluation) -> String {
        combinedName(e.member.lastName, e.member.firstName, nil) ?? "Unnamed report"
    }

    /// Writes the document's reports (and the folders they came from) into a copy of the empty NAVFIT98A database `template`.
    static func export(evaluations: [Evaluation], folders: [ReportFolder], template: [UInt8]) throws -> AccDBExportResult {
        let reportColumns = try AccessWriter.columns(template, table: "Reports")
        let folderColumns = try AccessWriter.columns(template, table: "Folders")
        var notes: [String] = []
        var missing = Set<String>()
        let plan = planFolders(evaluations, folders)
        let reports = evaluations.enumerated().map { i, e in
            fitRow(reportRow(e, reportID: i + 1, folderID: plan.folderOf(e)), reportColumns, label: reportLabel(e), notes: &notes, missing: &missing)
        }
        let folderRows = plan.rows.map { f in
            fitRow(f, folderColumns, label: "Folder \(f["FolderName"].jsString)", notes: &notes, missing: &missing)
        }
        let bytes = try AccessWriter.write(template, tables: [("Reports", reports), ("Folders", folderRows)])
        if !missing.isEmpty {
            notes.append("This NAVFIT98A database has no \(missing.sorted(by: jsLess).joined(separator: ", ")) column, so those values were left out.")
        }
        if evaluations.contains(where: { !($0.raterComments ?? "").isEmpty }) {
            notes.append("NAVFIT98A has no place for rater comments, so they were left out.")
        }
        return AccDBExportResult(bytes: bytes, reports: reports.count, folders: folderRows.count, notes: notes)
    }

    /// JavaScript's default sort order (UTF-16 code units).
    private static func jsLess(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    /// Writes a whole document with the bundled template.
    static func export(_ document: YNScribeDocument) throws -> AccDBExportResult {
        try export(evaluations: document.evaluations, folders: document.folders, template: try bundledTemplate())
    }

    // MARK: Template

    /// The empty NAVFIT98A database bundled with the app, unpacked.
    static func bundledTemplate() throws -> [UInt8] {
        guard let url = Bundle.main.url(forResource: "navfit98a-empty.accdb", withExtension: "gz"),
              let packed = try? Data(contentsOf: url) else {
            throw AccessWriteError(message: "The empty NAVFIT98A database is missing from the app.")
        }
        return try gunzip([UInt8](packed))
    }

    /// Unpacks a gzip file (RFC 1952) with a single member.
    static func gunzip(_ gz: [UInt8]) throws -> [UInt8] {
        let bad = AccessWriteError(message: "The empty NAVFIT98A database in the app is damaged.")
        guard gz.count >= 18, gz[0] == 0x1F, gz[1] == 0x8B, gz[2] == 8 else { throw bad }
        let flags = gz[3]
        var at = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard at + 2 <= gz.count else { throw bad }
            at += 2 + (Int(gz[at]) | Int(gz[at + 1]) << 8)
        }
        if flags & 0x08 != 0 { while at < gz.count && gz[at] != 0 { at += 1 }; at += 1 } // FNAME
        if flags & 0x10 != 0 { while at < gz.count && gz[at] != 0 { at += 1 }; at += 1 } // FCOMMENT
        if flags & 0x02 != 0 { at += 2 } // FHCRC
        guard at < gz.count - 8 else { throw bad }
        let n = gz.count
        let size = Int(gz[n - 4]) | Int(gz[n - 3]) << 8 | Int(gz[n - 2]) << 16 | Int(gz[n - 1]) << 24
        guard size > 0 else { throw bad }
        let deflated = Array(gz[at..<(n - 8)])
        var out = [UInt8](repeating: 0, count: size)
        let written = deflated.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, size, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw bad }
        return out
    }
}
