//
//  AccDBImport.swift
//  YN Scribe
//
//  NAVFIT98A database (.accdb) → reports, folders and summary profiles, a port
//  of packages/core/src/accdb.ts and accdbFile.ts. Values are coerced the way
//  the web version coerces them, so importing a database in either app gives the
//  same `.ynscribe` document.
//

import Foundation

struct AccDBImportError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

struct AccDBImportResult {
    var sourceName: String
    var evaluations: [Evaluation]
    var folders: [ReportFolder]
    var summaryProfiles: [SummaryProfile]
    var skippedReports: Int
    var gaps: [String]
    var messages: [String]
}

// MARK: - Value coercion

enum AccDBValue {
    /// Trimmed text, or nil for blank/missing. Numbers print as JavaScript prints them.
    static func string(_ cell: AccessCell?) -> String? {
        switch cell {
        case .text(let s)?:
            let t = JS.trim(s)
            return t.isEmpty ? nil : t
        case .number(let d)?: return d.isFinite ? JS.string(d) : nil
        case .bool(let b)?: return b ? "true" : "false"
        default: return nil
        }
    }

    static func int(_ cell: AccessCell?) -> Int? {
        switch cell {
        case .number(let d)?: return whole(d)
        case .bool(let b)?: return b ? 1 : 0
        case .text(let s)?:
            let t = JS.trim(s)
            return t.isEmpty ? nil : whole(JS.number(t))
        default: return nil
        }
    }

    private static func whole(_ d: Double) -> Int? {
        guard d.isFinite else { return nil }
        let t = d.rounded(.towardZero)
        return abs(t) < 9.2e18 ? Int(t) : nil
    }

    static func bool(_ cell: AccessCell?) -> Bool {
        switch cell {
        case .bool(let b)?: return b
        case .number(let d)?: return d != 0
        case .text(let s)?: return ["true", "yes", "y", "1"].contains(JS.trim(s).lowercased())
        default: return false
        }
    }

    /// Fixed-point text for Access decimal columns (RSCA "3.85").
    static func decimal(_ cell: AccessCell?, places: Int = 2) -> String? {
        guard let s = string(cell) else { return nil }
        let n = JS.number(s)
        return n.isFinite ? JS.toFixed(n, places) : s
    }

    /// The date part of a Date/Time or date text.
    static func isoDate(_ cell: AccessCell?) -> ISODate? {
        let raw: String
        switch cell {
        case nil, .null?, .other?: return nil
        case .date(let ms)?:
            guard let d = JS.utcDate(milliseconds: ms) else { return nil }
            let year = String(d.year)
            let padded = String(repeating: "0", count: max(0, 4 - year.count)) + year
            return padded + String(format: "-%02d-%02d", d.month, d.day)
        case .text(let s)?: raw = JS.trim(s)
        case .number(let d)?: raw = JS.string(d)
        case .bool(let b)?: raw = b ? "true" : "false"
        }
        guard JS.length(raw) >= 10 else { return nil }
        let prefix = JS.prefix(raw, 10)
        return parseISODate(prefix) != nil ? prefix : nil
    }
}

/// "LAST, FIRST M" or "LAST FIRST M".
func parseFullName(_ full: String) -> (last: String, first: String, middle: String?) {
    let trimmed = JS.trim(full)
    func words(_ s: String) -> [String] { s.split(separator: " ", omittingEmptySubsequences: true).map(String.init) }
    guard let comma = trimmed.firstIndex(of: ",") else {
        let tokens = words(trimmed)
        return (tokens.first ?? trimmed, tokens.count > 1 ? tokens[1] : "", tokens.count > 2 ? tokens.last : nil)
    }
    let last = JS.trim(String(trimmed[..<comma]))
    let rest = words(JS.trim(String(trimmed[trimmed.index(after: comma)...])))
    return (last, rest.first ?? "", rest.count > 1 ? rest.dropFirst().joined(separator: " ") : nil)
}

private func isInteger(_ s: some StringProtocol) -> Bool {
    let digits = s.hasPrefix("-") ? Substring(s.dropFirst()) : Substring(s)
    return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
}

/// AccDB `Parent` usually looks like "a 2"; take the trailing number.
func parseParentFolderID(_ cell: AccessCell?) -> Int? {
    switch cell {
    case .number(let d)?:
        guard d.isFinite, abs(d) < 9.2e18 else { return nil }
        return Int(d.rounded(.towardZero))
    case .text(let s)?:
        let t = JS.trim(s)
        if isInteger(t) { return Int(t) }
        return t.split(separator: " ").last(where: { isInteger($0) }).flatMap { Int($0) }
    default:
        return nil
    }
}

extension ReportType {
    init(accdb raw: String) {
        let trimmed = JS.trim(raw)
        switch trimmed.lowercased() {
        case "fitrep", "fit rep", "fit-rep": self = .fitRep
        case "eval", "evaluation": self = .eval
        case "chief", "chiefeval", "chief eval", "chief-eval": self = .chiefEval
        default: self = ReportType(rawValue: trimmed) ?? .unknown
        }
    }
}

// MARK: - Row mapping

enum AccDBRows {
    static func member(_ row: AccessRecord) -> Member {
        var m = Member()
        var last = AccDBValue.string(row["LastName"]) ?? ""
        var first = AccDBValue.string(row["FirstName"]) ?? ""
        var mi = AccDBValue.string(row["MI"])
        if last.isEmpty || first.isEmpty, let full = AccDBValue.string(row["FullName"]) {
            let parsed = parseFullName(full)
            if last.isEmpty { last = parsed.last }
            if first.isEmpty { first = parsed.first }
            if mi == nil { mi = parsed.middle }
        }
        m.dodId = AccDBValue.string(row["DoDID"]) ?? ""
        m.lastName = last
        m.firstName = first
        m.middleInitial = mi
        m.suffix = AccDBValue.string(row["Suffix"])
        m.rate = AccDBValue.string(row["Rate"]) ?? ""
        m.designator = AccDBValue.string(row["Desig"])
        m.social = AccDBValue.string(row["SSN"])
        m.uic = AccDBValue.string(row["UIC"])
        m.warfareQuals = nil
        m.atType = AccDBValue.bool(row["Active"]) ? .act
            : AccDBValue.bool(row["TAR"]) ? .tar
            : AccDBValue.bool(row["Inactive"]) ? .inact
            : AccDBValue.bool(row["ATADSW"]) ? .atADSW265
            : .act
        return m
    }

    static func reportingSenior(_ row: AccessRecord) -> ReportingSenior? {
        let last = AccDBValue.string(row["RSLastName"])
        let grade = AccDBValue.string(row["RSGrade"])
        let combined = AccDBValue.string(row["ReportingSenior"])
        if last == nil && grade == nil && combined == nil { return nil }

        var parsedLast = last ?? ""
        var parsedFirst = AccDBValue.string(row["RSFI"])
        var parsedMI = AccDBValue.string(row["RSMI"])
        if parsedLast.isEmpty, let combined {
            let parts = parseFullName(combined)
            parsedLast = parts.last
            if parsedFirst == nil { parsedFirst = parts.first.isEmpty ? nil : JS.prefix(parts.first, 1) }
            if parsedMI == nil { parsedMI = parts.middle }
        }

        var rs = ReportingSenior()
        rs.last = parsedLast
        rs.first = parsedFirst
        rs.middleInitial = parsedMI
        rs.rank = grade ?? ""
        rs.desig = AccDBValue.string(row["RSDesig"])
        rs.title = AccDBValue.string(row["RSTitle"])
        rs.uic = AccDBValue.string(row["RSUIC"])
        rs.ssn = AccDBValue.string(row["RSSSN"])
        rs.address = AccDBValue.string(row["RSAddress"])
        rs.address1 = AccDBValue.string(row["RSAddress1"])
        rs.address2 = AccDBValue.string(row["RSAddress2"])
        rs.city = AccDBValue.string(row["RSCity"])
        rs.state = AccDBValue.string(row["RSState"])
        rs.zipCode = AccDBValue.string(row["RSZipCd"])
        rs.phone = AccDBValue.string(row["RSPhone"])
        rs.dsn = AccDBValue.string(row["RSDSN"])
        return rs
    }

    static func traitScores(_ row: AccessRecord) -> TraitScores {
        var scores = TraitScores()
        for trait in Trait.allCases {
            if let raw = AccDBValue.int(row[trait.accdbColumn]) { scores[trait] = raw }
        }
        return scores
    }

    /// True for the placeholder rows NAVFIT98A leaves in `Reports` (no type and no name).
    static func isEmptyReport(_ row: AccessRecord) -> Bool {
        AccDBValue.string(row["ReportType"]) == nil && AccDBValue.string(row["FullName"]) == nil && AccDBValue.string(row["LastName"]) == nil
    }

    static func evaluation(_ row: AccessRecord, sourceName: String?) -> Evaluation {
        let v = AccDBValue.self
        let periodStart = v.isoDate(row["FromDate"])
        var e = Evaluation(reportType: v.string(row["ReportType"]).map { ReportType(accdb: $0) } ?? .fitRep)
        e.dateReported = v.isoDate(row["DateReported"]) ?? periodStart
        e.periodStart = periodStart
        e.periodEnd = v.isoDate(row["ToDate"])
        e.member = member(row)
        e.reportingSenior = reportingSenior(row)
        e.sourceDatabase = sourceName
        e.reportID = v.int(row["ReportID"])
        e.parentFolderID = parseParentFolderID(row["Parent"])
        e.command = v.string(row["ShipStation"])
        e.billetSubcategory = v.string(row["BilletSubcat"])
        e.physicalReadiness = v.string(row["PhysicalReadiness"])
        e.physicalReadiness2 = v.string(row["PhysicalReadiness2"])
        e.physicalReadinessDate = v.isoDate(row["PhysicalReadinessDt"])
        e.promotionStatus = v.string(row["PromotionStatus"])
        e.primaryDutyAbbrev = v.string(row["PrimaryDuty"])
        e.primaryCollateralDuties = v.string(row["Duties"])
        e.commandEmploymentAchievements = v.string(row["Achievements"])
        e.comments = v.string(row["Comments"])
        e.commentsPitch = v.string(row["CommentsPitch"])
        e.qualifications = v.string(row["Qualifications"])
        e.userComments = v.string(row["UserComments"])
        e.primaryRecommendation = v.string(row["RecommendA"])
        e.secondaryRecommendation = v.string(row["RecommendB"])
        e.individualRecommendation = v.int(row["PromotionRecom"]).flatMap { i in
            IndividualRecommendation.allCases.indices.contains(i) ? IndividualRecommendation.allCases[i] : nil
        }
        e.periodic = v.bool(row["Periodic"])
        e.detInd = v.bool(row["DetInd"])
        e.frocking = v.bool(row["Frocking"])
        e.special = v.bool(row["Special"])
        e.nobFlag = v.bool(row["NOB"])
        e.regularFlag = v.bool(row["Regular"])
        e.concurrentFlag = v.bool(row["Concurrent"])
        e.opsCdrFlag = v.bool(row["OpsCdr"])
        e.isValidated = v.bool(row["IsValidated"])
        e.dateCounseled = v.string(row["DateCounseled"])
        e.counselor = v.string(row["Counseler"]) ?? v.string(row["Counselor"])
        e.rater = v.string(row["Rater"])
        e.raterDate = v.isoDate(row["RaterDate"])
        e.seniorRater = v.string(row["SeniorRater"])
        e.seniorRaterDate = v.isoDate(row["SeniorRaterDate"])
        e.retentionYes = v.bool(row["RetentionYes"])
        e.retentionNo = v.bool(row["RetentionNo"])
        e.statementYes = v.bool(row["StatementYes"])
        e.statementNo = v.bool(row["StatementNo"])
        e.summarySP = v.string(row["SummarySP"])
        e.summaryProg = v.string(row["SummaryProg"])
        e.summaryProm = v.string(row["SummaryProm"])
        e.summaryMP = v.string(row["SummaryMP"])
        e.summaryEP = v.string(row["SummaryEP"])
        e.summaryRank = v.int(row["SummaryRank"])
        e.rsca = v.decimal(row["RSCA"])
        e.standards = v.string(row["Standards"])
        e.rrsFirstInitial = v.string(row["RRSFI"])
        e.rrsMiddleInitial = v.string(row["RRSMI"])
        e.rrsLastName = v.string(row["RRSLastName"])
        e.rrsGrade = v.string(row["RRSGrade"])
        e.rrsCommand = v.string(row["RRSCommand"])
        e.rrsUIC = v.string(row["RRSUIC"])
        e.traitScores = traitScores(row)
        return e
    }

    static func folder(_ row: AccessRecord, sourceName: String?) -> ReportFolder {
        var f = ReportFolder()
        f.folderID = AccDBValue.int(row["FolderID"]) ?? 0
        f.parentFolderID = AccDBValue.int(row["Parent"])
        f.folderName = AccDBValue.string(row["FolderName"]) ?? "Folder"
        f.sourceDatabase = sourceName
        return f
    }

    static func summaryProfile(_ row: AccessRecord, sourceName: String?) -> SummaryProfile {
        var p = SummaryProfile()
        p.profileName = AccDBValue.string(row["ProfileName"]) ?? "Summary"
        p.onTimeYes = AccDBValue.bool(row["OnTimeYes"])
        p.onTimeNo = AccDBValue.bool(row["OnTimeNo"])
        p.isicAddress = AccDBValue.string(row["ISICAddress"])
        p.isicUic = nil
        p.email = AccDBValue.string(row["EMail"])
        p.phone = AccDBValue.string(row["Phone"])
        p.sourceDatabase = sourceName
        return p
    }
}

// MARK: - Whole database

enum AccDBImport {
    private static let userTables = ["Folders", "Reports", "Summary"]

    /// Imports a NAVFIT98A user database (.accdb) from its bytes.
    static func read(_ data: Data, sourceName: String) throws -> AccDBImportResult {
        let reader: AccessReader
        do {
            reader = try AccessReader(data)
        } catch let error as AccessReadError {
            throw AccDBImportError(message: "This file could not be read as an Access database (\(error.message)).")
        }
        let names = Set(reader.tableNames)
        if !names.contains("Reports") {
            if names.contains("RankRating") || names.contains("TraitPerfRel") {
                throw AccDBImportError(message: "\(sourceName) is the NAVFIT98A lookup database (NF98A_Dte), not a database of reports. Choose the .accdb that holds your reports.")
            }
            throw AccDBImportError(message: "\(sourceName) has no Reports table, so it is not a NAVFIT98A report database.")
        }

        var tables: [String: [AccessRecord]] = [:]
        var gaps: [String] = []
        for table in userTables where names.contains(table) {
            do {
                tables[table] = try reader.records(of: table)
            } catch {
                let detail = (error as? AccessReadError)?.message ?? error.localizedDescription
                gaps.append("\(table): unreadable — \(detail)")
            }
        }
        guard tables["Reports"] != nil else {
            throw AccDBImportError(message: "The Reports table in \(sourceName) could not be read. \(gaps.joined(separator: " "))")
        }
        return importTables(tables, sourceName: sourceName, gaps: gaps)
    }

    /// Maps the three NAVFIT98A user tables into model records.
    static func importTables(_ tables: [String: [AccessRecord]], sourceName: String, gaps: [String] = []) -> AccDBImportResult {
        let folders = (tables["Folders"] ?? []).map { AccDBRows.folder($0, sourceName: sourceName) }
        let profiles = (tables["Summary"] ?? []).map { AccDBRows.summaryProfile($0, sourceName: sourceName) }
        var evaluations: [Evaluation] = []
        var skipped = 0
        for row in tables["Reports"] ?? [] {
            if AccDBRows.isEmptyReport(row) {
                skipped += 1
            } else {
                evaluations.append(AccDBRows.evaluation(row, sourceName: sourceName))
            }
        }
        var messages = ["Imported \(evaluations.count) report(s), \(folders.count) folder(s), \(profiles.count) summary profile(s)"]
        if skipped > 0 { messages.append("Skipped \(skipped) empty/null report row(s)") }
        return AccDBImportResult(sourceName: sourceName, evaluations: evaluations, folders: folders, summaryProfiles: profiles,
                                 skippedReports: skipped, gaps: gaps, messages: messages)
    }
}

extension YNScribeDocument {
    /// Adds an AccDB import, replacing what an earlier import of the same file
    /// brought in. Reporting seniors on the imported reports join the profile list.
    mutating func mergeImport(_ result: AccDBImportResult, replaceExistingFromSameSource replace: Bool = true, now: Date = Date()) {
        func keep<T>(_ items: [T], _ source: KeyPath<T, String?>) -> [T] {
            replace ? items.filter { $0[keyPath: source] != result.sourceName } : items
        }
        evaluations = keep(evaluations, \.sourceDatabase) + result.evaluations
        folders = keep(folders, \.sourceDatabase) + result.folders
        summaryProfiles = keep(summaryProfiles, \.sourceDatabase) + result.summaryProfiles
        reportingSeniors = addReportingSeniors(reportingSeniors, from: result.evaluations)
        imports.append(ImportRecord(sourceName: result.sourceName, importedAt: isoTimestamp(now), reports: result.evaluations.count))
    }
}
