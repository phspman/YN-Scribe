//
//  AccDBImporter.swift
//  YN Scribe
//
//  Loads AccDB→JSON dumps (from tools/accdb_import) into SwiftData.
//

import Foundation
import SwiftData

struct AccDBImportResult: Sendable {
    var sourceName: String
    var foldersImported: Int
    var reportsImported: Int
    var summaryProfilesImported: Int
    var skippedReports: Int
    var gaps: [String]
    var messages: [String]
}

enum AccDBImporter {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let localDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    private static let spaceDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    // MARK: - Public entry points

    @discardableResult
    static func importBundledFixture(named name: String, into context: ModelContext, replaceExistingFromSameSource: Bool = true) throws -> AccDBImportResult {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
                ?? Bundle.main.url(forResource: name, withExtension: "json") else {
            throw ImportError.fixtureMissing(name)
        }
        return try importJSON(from: url, into: context, replaceExistingFromSameSource: replaceExistingFromSameSource)
    }

    @discardableResult
    static func importJSON(from url: URL, into context: ModelContext, replaceExistingFromSameSource: Bool = true) throws -> AccDBImportResult {
        let data = try Data(contentsOf: url)
        return try importJSON(data: data, into: context, replaceExistingFromSameSource: replaceExistingFromSameSource)
    }

    @discardableResult
    static func importJSON(data: Data, into context: ModelContext, replaceExistingFromSameSource: Bool = true) throws -> AccDBImportResult {
        let decoder = JSONDecoder()
        let dump = try decoder.decode(AccDBDump.self, from: data)
        guard dump.kind == "user" else {
            throw ImportError.notUserDatabase(dump.kind)
        }

        let sourceName = dump.sourceName
        var messages: [String] = []
        let gaps = dump.gaps.map { "\($0.table): \($0.status) — \($0.detail)" }

        if replaceExistingFromSameSource {
            try deleteExisting(sourceDatabase: sourceName, in: context)
            messages.append("Cleared prior import from \(sourceName)")
        }

        var foldersImported = 0
        for row in dump.tables.Folders?.rows ?? [] {
            let folder = ReportFolder(
                folderID: intValue(row["FolderID"]) ?? 0,
                parentFolderID: intValue(row["Parent"]),
                folderName: stringValue(row["FolderName"]) ?? "Folder",
                sourceDatabase: sourceName
            )
            context.insert(folder)
            foldersImported += 1
        }

        var summaryImported = 0
        for row in dump.tables.Summary?.rows ?? [] {
            let profile = SummaryProfile(
                profileName: stringValue(row["ProfileName"]) ?? "Summary",
                onTimeYes: boolValue(row["OnTimeYes"]),
                onTimeNo: boolValue(row["OnTimeNo"]),
                isicAddress: stringValue(row["ISICAddress"]),
                email: stringValue(row["EMail"]),
                phone: stringValue(row["Phone"]),
                sourceDatabase: sourceName
            )
            context.insert(profile)
            summaryImported += 1
        }

        var reportsImported = 0
        var skipped = 0
        for row in dump.tables.Reports?.rows ?? [] {
            if stringValue(row["ReportType"]) == nil && stringValue(row["FullName"]) == nil && stringValue(row["LastName"]) == nil {
                skipped += 1
                continue
            }
            let evaluation = makeEvaluation(from: row, sourceName: sourceName)
            context.insert(evaluation)
            if let member = evaluation.member {
                context.insert(member)
            }
            if let rs = evaluation.reportingSenior {
                context.insert(rs)
            }
            for score in evaluation.traitScores {
                context.insert(score)
            }
            reportsImported += 1
        }

        try context.save()
        messages.append("Imported \(reportsImported) report(s), \(foldersImported) folder(s), \(summaryImported) summary profile(s)")
        if skipped > 0 {
            messages.append("Skipped \(skipped) empty/null report row(s)")
        }

        return AccDBImportResult(
            sourceName: sourceName,
            foldersImported: foldersImported,
            reportsImported: reportsImported,
            summaryProfilesImported: summaryImported,
            skippedReports: skipped,
            gaps: gaps,
            messages: messages
        )
    }

    static func bundledFixtureNames() -> [String] {
        [
            "folder-fitrep",
            "fitrep-roster",
            "placeholder-row",
            "fitrep-roster-converted"
        ]
    }

    // MARK: - Mapping

    private static func makeEvaluation(from row: [String: JSONValue], sourceName: String) -> Evaluation {
        let periodStart = dateValue(row["FromDate"]) ?? Date()
        let periodEnd = dateValue(row["ToDate"]) ?? Date()
        let dateReported = dateValue(row["DateReported"]) ?? periodStart

        let member = makeMember(from: row)
        let reportingSenior = makeReportingSenior(from: row)

        let evaluation = Evaluation(
            dateReported: dateReported,
            periodStart: periodStart,
            periodEnd: periodEnd,
            evalType: .regular,
            member: member,
            reportingSenior: reportingSenior
        )

        evaluation.sourceDatabase = sourceName
        evaluation.reportID = intValue(row["ReportID"])
        if let rawType = stringValue(row["ReportType"]) {
            evaluation.reportTypeRaw = ReportType.fromAccDB(rawType).rawValue
        } else {
            evaluation.reportTypeRaw = ReportType.fitRep.rawValue
        }
        evaluation.parentFolderID = parseParentFolderID(row["Parent"])
        evaluation.command = stringValue(row["ShipStation"])
        evaluation.billetSubcategory = stringValue(row["BilletSubcat"])
        evaluation.physicalReadiness = stringValue(row["PhysicalReadiness"])
        evaluation.physicalReadiness2 = stringValue(row["PhysicalReadiness2"])
        evaluation.physicalReadinessDate = dateValue(row["PhysicalReadinessDt"])
        evaluation.promotionStatus = stringValue(row["PromotionStatus"])
        evaluation.primaryDutyAbbrev = stringValue(row["PrimaryDuty"])
        evaluation.primaryCollateralDuties = stringValue(row["Duties"])
        evaluation.commandEmploymentAchievements = stringValue(row["Achievements"])
        evaluation.comments = stringValue(row["Comments"])
        evaluation.commentsPitch = stringValue(row["CommentsPitch"])
        evaluation.qualifications = stringValue(row["Qualifications"])
        evaluation.userComments = stringValue(row["UserComments"])
        evaluation.primaryRecommendation = stringValue(row["RecommendA"])
        evaluation.secondaryRecommendation = stringValue(row["RecommendB"])
        evaluation.individualRecommendation = IndividualRecommendation.fromAccDBValue(intValue(row["PromotionRecom"]))

        evaluation.periodic = boolValue(row["Periodic"])
        evaluation.detInd = boolValue(row["DetInd"])
        evaluation.frocking = boolValue(row["Frocking"])
        evaluation.special = boolValue(row["Special"])
        evaluation.nobFlag = boolValue(row["NOB"])
        evaluation.regularFlag = boolValue(row["Regular"])
        evaluation.concurrentFlag = boolValue(row["Concurrent"])
        evaluation.opsCdrFlag = boolValue(row["OpsCdr"])
        evaluation.syncEvalTypeFromFlags()

        evaluation.isValidated = boolValue(row["IsValidated"])
        evaluation.dateCounseled = stringValue(row["DateCounseled"])
        evaluation.counselor = stringValue(row["Counseler"]) ?? stringValue(row["Counselor"])
        evaluation.rater = stringValue(row["Rater"])
        evaluation.raterDate = dateValue(row["RaterDate"])
        evaluation.seniorRater = stringValue(row["SeniorRater"])
        evaluation.seniorRaterDate = dateValue(row["SeniorRaterDate"])
        evaluation.retentionYes = boolValue(row["RetentionYes"])
        evaluation.retentionNo = boolValue(row["RetentionNo"])
        evaluation.statementYes = boolValue(row["StatementYes"])
        evaluation.statementNo = boolValue(row["StatementNo"])
        evaluation.summarySP = stringValue(row["SummarySP"])
        evaluation.summaryProg = stringValue(row["SummaryProg"])
        evaluation.summaryProm = stringValue(row["SummaryProm"])
        evaluation.summaryMP = stringValue(row["SummaryMP"])
        evaluation.summaryEP = stringValue(row["SummaryEP"])
        evaluation.summaryRank = intValue(row["SummaryRank"])
        evaluation.rsca = stringValue(row["RSCA"])
        evaluation.standards = stringValue(row["Standards"])

        evaluation.rrsFirstInitial = stringValue(row["RRSFI"])
        evaluation.rrsMiddleInitial = stringValue(row["RRSMI"])
        evaluation.rrsLastName = stringValue(row["RRSLastName"])
        evaluation.rrsGrade = stringValue(row["RRSGrade"])
        evaluation.rrsCommand = stringValue(row["RRSCommand"])
        evaluation.rrsUIC = stringValue(row["RRSUIC"])

        member.atType = AtType.fromAccDBFlags(
            active: boolValue(row["Active"]),
            tar: boolValue(row["TAR"]),
            inactive: boolValue(row["Inactive"]),
            atadsw: boolValue(row["ATADSW"])
        )

        var traitScores: [TraitScore] = []
        for trait in Trait.allCases {
            if let raw = intValue(row[trait.accdbColumn]) {
                traitScores.append(TraitScore(trait: trait, score: raw))
            }
        }
        evaluation.traitScores = traitScores
        return evaluation
    }

    private static func makeMember(from row: [String: JSONValue]) -> Member {
        var last = stringValue(row["LastName"]) ?? ""
        var first = stringValue(row["FirstName"]) ?? ""
        var mi = stringValue(row["MI"])
        let full = stringValue(row["FullName"])
        if last.isEmpty || first.isEmpty, let full, !full.isEmpty {
            let parsed = parseFullName(full)
            if last.isEmpty { last = parsed.last }
            if first.isEmpty { first = parsed.first }
            if mi == nil { mi = parsed.middle }
        }

        let member = Member(
            dodId: stringValue(row["DoDID"]) ?? "",
            lastName: last,
            firstName: first,
            middleInitial: mi,
            rate: stringValue(row["Rate"]) ?? "",
            designator: stringValue(row["Desig"]),
            uic: stringValue(row["UIC"])
        )
        member.suffix = stringValue(row["Suffix"])
        member.social = stringValue(row["SSN"])
        return member
    }

    private static func makeReportingSenior(from row: [String: JSONValue]) -> ReportingSenior? {
        let last = stringValue(row["RSLastName"])
        let grade = stringValue(row["RSGrade"])
        let combined = stringValue(row["ReportingSenior"])
        if last == nil && grade == nil && combined == nil {
            return nil
        }

        var parsedLast = last ?? ""
        var parsedFirst = stringValue(row["RSFI"])
        var parsedMI = stringValue(row["RSMI"])
        if parsedLast.isEmpty, let combined {
            let parts = parseFullName(combined)
            parsedLast = parts.last
            if parsedFirst == nil { parsedFirst = parts.first.isEmpty ? nil : String(parts.first.prefix(1)) }
            if parsedMI == nil { parsedMI = parts.middle }
        }

        let rs = ReportingSenior(
            last: parsedLast,
            first: parsedFirst,
            middleInitial: parsedMI,
            rank: grade ?? "",
            desig: stringValue(row["RSDesig"]),
            title: stringValue(row["RSTitle"]),
            uic: stringValue(row["RSUIC"]),
            ssn: stringValue(row["RSSSN"]),
            address: stringValue(row["RSAddress"])
        )
        rs.address1 = stringValue(row["RSAddress1"])
        rs.address2 = stringValue(row["RSAddress2"])
        rs.city = stringValue(row["RSCity"])
        rs.state = stringValue(row["RSState"])
        rs.zipCode = stringValue(row["RSZipCd"])
        rs.phone = stringValue(row["RSPhone"])
        rs.dsn = stringValue(row["RSDSN"])
        return rs
    }

    private static func parseFullName(_ full: String) -> (last: String, first: String, middle: String?) {
        // Expected: "LAST, FIRST M" or "LAST, FIRST"
        let trimmed = full.trimmingCharacters(in: .whitespacesAndNewlines)
        let commaParts = trimmed.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard commaParts.count == 2 else {
            let tokens = trimmed.split(separator: " ").map(String.init)
            return (tokens.first ?? trimmed, tokens.dropFirst().first ?? "", tokens.count > 2 ? tokens.last : nil)
        }
        let last = commaParts[0]
        let rest = commaParts[1].split(separator: " ").map(String.init)
        let first = rest.first ?? ""
        let middle = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : nil
        return (last, first, middle)
    }

    private static func parseParentFolderID(_ value: JSONValue?) -> Int? {
        // AccDB Parent often looks like "a 2"
        guard let value else { return nil }
        switch value {
        case .number(let n):
            return Int(n)
        case .string(let s):
            if let direct = Int(s.trimmingCharacters(in: .whitespaces)) { return direct }
            if let match = s.split(separator: " ").compactMap({ Int($0) }).last {
                return match
            }
            return nil
        default:
            return nil
        }
    }

    private static func deleteExisting(sourceDatabase: String, in context: ModelContext) throws {
        let evaluations = try context.fetch(FetchDescriptor<Evaluation>())
        for evaluation in evaluations where evaluation.sourceDatabase == sourceDatabase {
            context.delete(evaluation)
        }
        let folders = try context.fetch(FetchDescriptor<ReportFolder>())
        for folder in folders where folder.sourceDatabase == sourceDatabase {
            context.delete(folder)
        }
        let profiles = try context.fetch(FetchDescriptor<SummaryProfile>())
        for profile in profiles where profile.sourceDatabase == sourceDatabase {
            context.delete(profile)
        }
    }

    // MARK: - JSON helpers

    private static func stringValue(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .number(let n):
            if n.rounded() == n { return String(Int(n)) }
            return String(n)
        case .bool(let b):
            return b ? "true" : "false"
        case .null:
            return nil
        case .object, .array:
            return nil
        }
    }

    private static func intValue(_ value: JSONValue?) -> Int? {
        guard let value else { return nil }
        switch value {
        case .number(let n):
            return Int(n)
        case .string(let s):
            if let i = Int(s.trimmingCharacters(in: .whitespaces)) { return i }
            if let d = Double(s.trimmingCharacters(in: .whitespaces)) { return Int(d) }
            return nil
        case .bool(let b):
            return b ? 1 : 0
        default:
            return nil
        }
    }

    private static func boolValue(_ value: JSONValue?) -> Bool {
        guard let value else { return false }
        switch value {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            let lowered = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["true", "yes", "y", "1"].contains(lowered)
        default: return false
        }
    }

    private static func dateValue(_ value: JSONValue?) -> Date? {
        guard let raw = stringValue(value) else { return nil }
        if let d = isoFractional.date(from: raw) { return d }
        if let d = isoBasic.date(from: raw) { return d }
        if let d = localDateTime.date(from: raw) { return d }
        if let d = spaceDateTime.date(from: raw) { return d }
        // Date-only
        let prefix = String(raw.prefix(10))
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df.date(from: prefix)
    }

    enum ImportError: LocalizedError {
        case fixtureMissing(String)
        case notUserDatabase(String)

        var errorDescription: String? {
            switch self {
            case .fixtureMissing(let name):
                return "Bundled fixture \(name).json was not found in the app resources."
            case .notUserDatabase(let kind):
                return "JSON kind '\(kind)' is not a user AccDB dump (expected Reports/Folders/Summary)."
            }
        }
    }
}

// MARK: - Dump DTOs

private struct AccDBDump: Decodable {
    var sourceName: String
    var kind: String
    var tables: Tables
    var gaps: [Gap]

    struct Tables: Decodable {
        var Folders: Table?
        var Reports: Table?
        var Summary: Table?
    }

    struct Table: Decodable {
        var rows: [[String: JSONValue]]
    }

    struct Gap: Decodable {
        var table: String
        var status: String
        var detail: String
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceName = try container.decode(String.self, forKey: .sourceName)
        kind = try container.decode(String.self, forKey: .kind)
        tables = try container.decode(Tables.self, forKey: .tables)
        gaps = try container.decodeIfPresent([Gap].self, forKey: .gaps) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case sourceName, kind, tables, gaps
    }
}

enum JSONValue: Decodable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .number(Double(i))
        } else if let d = try? container.decode(Double.self) {
            self = .number(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let o = try? container.decode([String: JSONValue].self) {
            self = .object(o)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .null
        }
    }
}
