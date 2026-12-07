//
//  Models.swift
//  YN Scribe
//
//  Core domain models for Navy FITREP/EVAL evaluations.
//  AccDB column names are kept as serialization aliases for import/export honesty.
//

import Foundation
import SwiftData

@Model
final class Member {
    var dodId: String
    var lastName: String
    var firstName: String
    var middleInitial: String?
    var suffix: String?
    var rate: String        // AccDB: Rate
    var designator: String? // AccDB: Desig
    var social: String?     // AccDB: SSN (sensitive — prefer last-4 in UI later)
    var uic: String?        // AccDB: UIC
    var warfareQuals: String?
    var atTypeRaw: String?  // Derived from Active/TAR/Inactive/ATADSW

    var atType: AtType? {
        get { atTypeRaw.flatMap { AtType(rawValue: $0) } }
        set { atTypeRaw = newValue?.rawValue }
    }

    @Relationship(deleteRule: .cascade, inverse: \Evaluation.member)
    var evaluations: [Evaluation] = []

    init(dodId: String = "", lastName: String, firstName: String, middleInitial: String? = nil, rate: String, designator: String? = nil, uic: String? = nil, warfareQuals: String? = nil) {
        self.dodId = dodId
        self.lastName = lastName
        self.firstName = firstName
        self.middleInitial = middleInitial
        self.rate = rate
        self.designator = designator
        self.uic = uic
        self.warfareQuals = warfareQuals
    }
}

@Model
final class ReportingSenior {
    var last: String?           // AccDB: RSLastName
    var first: String?          // AccDB: RSFI (initial) / ReportingSenior full
    var middleInitial: String?  // AccDB: RSMI
    var rank: String            // AccDB: RSGrade
    var desig: String?          // AccDB: RSDesig
    var title: String?          // AccDB: RSTitle
    var uic: String?            // AccDB: RSUIC
    var ssn: String?            // AccDB: RSSSN
    var address: String?        // AccDB: RSAddress (combined)
    var address1: String?
    var address2: String?
    var city: String?
    var state: String?
    var zipCode: String?
    var phone: String?
    var dsn: String?

    init(last: String? = "", first: String? = "", middleInitial: String? = "", rank: String, desig: String? = "", title: String? = "", uic: String? = "", ssn: String? = "", address: String? = "") {
        self.last = last
        self.first = first
        self.middleInitial = middleInitial
        self.rank = rank
        self.desig = desig
        self.title = title
        self.uic = uic
        self.ssn = ssn
        self.address = address
    }
}

@Model
final class ReportFolder {
    var folderID: Int
    var parentFolderID: Int?
    var folderName: String
    var sourceDatabase: String?

    init(folderID: Int, parentFolderID: Int? = nil, folderName: String, sourceDatabase: String? = nil) {
        self.folderID = folderID
        self.parentFolderID = parentFolderID
        self.folderName = folderName
        self.sourceDatabase = sourceDatabase
    }
}

@Model
final class SummaryProfile {
    var profileName: String
    var onTimeYes: Bool
    var onTimeNo: Bool
    var isicAddress: String?
    var email: String?
    var phone: String?
    var sourceDatabase: String?

    init(profileName: String, onTimeYes: Bool = false, onTimeNo: Bool = false, isicAddress: String? = nil, email: String? = nil, phone: String? = nil, sourceDatabase: String? = nil) {
        self.profileName = profileName
        self.onTimeYes = onTimeYes
        self.onTimeNo = onTimeNo
        self.isicAddress = isicAddress
        self.email = email
        self.phone = phone
        self.sourceDatabase = sourceDatabase
    }
}

enum EvalType: String, Codable, CaseIterable, Identifiable {
    case regular
    case concurrent
    case notObserved
    case opsCdr

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .regular: return "Regular"
        case .concurrent: return "Concurrent"
        case .notObserved: return "NOB"
        case .opsCdr: return "Ops Cdr"
        }
    }
}

enum ReportType: String, Codable, CaseIterable, Identifiable {
    case fitRep = "FitRep"
    case eval = "Eval"
    case chiefEval = "ChiefEval"
    case unknown = "Unknown"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fitRep: return "FITREP"
        case .eval: return "EVAL"
        case .chiefEval: return "CHIEFEVAL"
        case .unknown: return "Unknown"
        }
    }

    /// Short form title used on PDF headers / editor chrome.
    var formTitle: String {
        switch self {
        case .fitRep: return "FITNESS REPORT & COUNSELING RECORD (W2-O6)"
        case .eval: return "EVALUATION REPORT & COUNSELING RECORD (E1-E6)"
        case .chiefEval: return "EVALUATION & COUNSELING RECORD (E7-E9)"
        case .unknown: return "PERFORMANCE EVALUATION"
        }
    }

    /// NAVPERS form edition string for working-copy footers.
    var formEdition: String {
        switch self {
        case .fitRep: return "NAVPERS 1610/2 (REV 05-2025)"
        case .eval: return "NAVPERS 1616/26 (REV 05-2025)"
        case .chiefEval: return "NAVPERS 1616/27 (REV 05-2025)"
        case .unknown: return "NAVPERS (working copy)"
        }
    }

    /// AccDB `ReportType` values observed in user DBs (`Chief`, `Eval`, `FitRep`).
    static func fromAccDB(_ raw: String?) -> ReportType {
        guard let raw else { return .unknown }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "fitrep", "fit rep", "fit-rep":
            return .fitRep
        case "eval", "evaluation":
            return .eval
        case "chief", "chiefeval", "chief eval", "chief-eval":
            return .chiefEval
        default:
            return ReportType(rawValue: trimmed) ?? .unknown
        }
    }

    /// Values offered in the editor picker (excludes `.unknown`).
    static var editableCases: [ReportType] { [.fitRep, .eval, .chiefEval] }
}

enum Trait: String, Codable, CaseIterable, Identifiable {
    case professionalKnowledge
    case qualityOfWork
    case equalOpportunity
    case militaryBearing
    case personalJobAccomplishment
    case teamwork
    case missionAccomplishment
    case leadership
    case tacticalPerformance

    var id: String { rawValue }

    /// AccDB Reports column alias
    var accdbColumn: String {
        switch self {
        case .professionalKnowledge: return "PROF"
        case .qualityOfWork: return "QUAL"
        case .equalOpportunity: return "EO"
        case .militaryBearing: return "MIL"
        case .personalJobAccomplishment: return "PA"
        case .teamwork: return "TEAM"
        case .missionAccomplishment: return "MIS"
        case .leadership: return "LEAD"
        case .tacticalPerformance: return "TAC"
        }
    }

    /// Default FITREP-oriented display name (blocks 33–39).
    var displayName: String { displayName(for: .fitRep) }

    /// Report-type-specific trait titles from NAVPERS forms + AccDB column reuse.
    func displayName(for reportType: ReportType) -> String {
        switch reportType {
        case .eval:
            switch self {
            case .professionalKnowledge: return "PROFESSIONAL KNOWLEDGE"
            case .qualityOfWork: return "QUALITY OF WORK"
            case .equalOpportunity: return "COMMAND OR ORGANIZATIONAL CLIMATE"
            case .militaryBearing: return "MILITARY BEARING/CHARACTER"
            case .personalJobAccomplishment: return "PERSONAL JOB ACCOMPLISHMENT / INITIATIVE"
            case .teamwork: return "TEAMWORK"
            case .leadership: return "LEADERSHIP"
            case .missionAccomplishment, .tacticalPerformance:
                return displayName(for: .fitRep)
            }
        case .chiefEval:
            switch self {
            case .professionalKnowledge: return "TECHNICAL MASTERY"
            case .equalOpportunity: return "INSTITUTIONAL EXPERTISE"
            case .militaryBearing: return "PROFESSIONALISM"
            case .teamwork: return "INTEGRITY"
            case .missionAccomplishment: return "ACCOUNTABILITY"
            case .leadership: return "DECKPLATE LEADERSHIP"
            case .tacticalPerformance: return "TEAM EFFECTIVENESS"
            case .qualityOfWork, .personalJobAccomplishment:
                return displayName(for: .fitRep)
            }
        case .fitRep, .unknown:
            switch self {
            case .professionalKnowledge: return "PROFESSIONAL EXPERTISE"
            case .qualityOfWork: return "QUALITY OF WORK"
            case .equalOpportunity: return "COMMAND OR ORGANIZATIONAL CLIMATE"
            case .militaryBearing: return "MILITARY BEARING/CHARACTER"
            case .personalJobAccomplishment: return "PERSONAL / JOB ACCOMPLISHMENT"
            case .teamwork: return "TEAMWORK"
            case .missionAccomplishment: return "MISSION ACCOMPLISHMENT AND INITIATIVE"
            case .leadership: return "LEADERSHIP"
            case .tacticalPerformance: return "TACTICAL PERFORMANCE"
            }
        }
    }

    /// FITREP blocks 33–39 (PROF/EO/MIL/TEAM/MIS/LEAD/TAC).
    static var fitrepTraits: [Trait] {
        [.professionalKnowledge, .equalOpportunity, .militaryBearing, .teamwork, .missionAccomplishment, .leadership, .tacticalPerformance]
    }

    /// EVAL blocks 33–39 (PROF/QUAL/EO/MIL/PA/TEAM/LEAD) — QUAL + PA replace MIS/TAC.
    static var evalTraits: [Trait] {
        [.professionalKnowledge, .qualityOfWork, .equalOpportunity, .militaryBearing, .personalJobAccomplishment, .teamwork, .leadership]
    }

    /// CHIEFEVAL blocks 33–39 reuse FITREP AccDB columns with Chief-specific titles.
    /// Observed `chief test.accdb` scores PROF/EO/MIL/TEAM/MIS/LEAD/TAC (QUAL/PA unused).
    static var chiefEvalTraits: [Trait] {
        [.professionalKnowledge, .equalOpportunity, .militaryBearing, .teamwork, .missionAccomplishment, .leadership, .tacticalPerformance]
    }

    static func traits(for reportType: ReportType) -> [Trait] {
        switch reportType {
        case .eval: return evalTraits
        case .chiefEval: return chiefEvalTraits
        case .fitRep, .unknown: return fitrepTraits
        }
    }

    /// DTE `TraitPerfRel.TraitID` guess by report type (PerformanceTraits table unreadable).
    func traitStandardId(for reportType: ReportType) -> Int? {
        switch reportType {
        case .eval:
            switch self {
            case .professionalKnowledge: return 1
            case .qualityOfWork: return 2
            case .equalOpportunity: return 3
            case .militaryBearing: return 4
            case .personalJobAccomplishment: return 5
            case .teamwork: return 6
            case .leadership: return 7
            default: return nil
            }
        case .chiefEval:
            // TraitIDs 15–21 carry Chief-specific standards text in TraitPerfRel.
            switch self {
            case .professionalKnowledge: return 20 // Technical Mastery
            case .equalOpportunity: return 21      // Institutional Expertise
            case .militaryBearing: return 15       // Professionalism
            case .teamwork: return 19              // Integrity
            case .missionAccomplishment: return 16 // Accountability
            case .leadership: return 18            // Deckplate Leadership
            case .tacticalPerformance: return 17   // Team Effectiveness
            default: return nil
            }
        case .fitRep, .unknown:
            switch self {
            case .professionalKnowledge: return 8
            case .equalOpportunity: return 9
            case .militaryBearing: return 10
            case .teamwork: return 11
            case .missionAccomplishment: return 12
            case .leadership: return 13
            case .tacticalPerformance: return 14
            default: return nil
            }
        }
    }

    static func fromAccDBColumn(_ column: String) -> Trait? {
        allCases.first { $0.accdbColumn == column }
    }
}

enum AtType: String, Codable, CaseIterable, Identifiable {
    case act = "ACT"
    case tar = "TAR"
    case inact = "INACT"
    case atADSW265 = "AT/ADSW/265"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .act: return "ACT"
        case .tar: return "TAR"
        case .inact: return "INACT"
        case .atADSW265: return "AT/ADSW/265"
        }
    }

    static func fromAccDBFlags(active: Bool, tar: Bool, inactive: Bool, atadsw: Bool) -> AtType {
        if active { return .act }
        if tar { return .tar }
        if inactive { return .inact }
        if atadsw { return .atADSW265 }
        return .act
    }
}

enum IndividualRecommendation: String, Codable, CaseIterable, Identifiable {
    case nob = "NOB"
    case significantProblems = "Significant Problems"
    case progressing = "Progressing"
    case promotable = "Promotable"
    case mustPromote = "Must Promote"
    case earlyPromote = "Early Promote"

    var id: String { rawValue }

    var displayName: String { rawValue }

    /// AccDB PromotionRecom / PromotionVal (0–5)
    var accdbValue: Int {
        switch self {
        case .nob: return 0
        case .significantProblems: return 1
        case .progressing: return 2
        case .promotable: return 3
        case .mustPromote: return 4
        case .earlyPromote: return 5
        }
    }

    static func fromAccDBValue(_ value: Int?) -> IndividualRecommendation? {
        guard let value else { return nil }
        return allCases.first { $0.accdbValue == value }
    }
}

@Model
final class TraitScore {
    var traitKey: String // Trait.rawValue
    var score: Int       // 0 = NOB, 1–5 = standards scale
    var notes: String?

    init(trait: Trait, score: Int, notes: String? = nil) {
        self.traitKey = trait.rawValue
        self.score = score
        self.notes = notes
    }

    var trait: Trait { Trait(rawValue: traitKey) ?? .professionalKnowledge }
}

@Model
final class Evaluation {
    var createdAt: Date
    var dateReported: Date
    var periodStart: Date
    var periodEnd: Date
    var evalTypeRaw: String
    var billetSubcategory: String?      // AccDB: BilletSubcat
    var command: String?                // AccDB: ShipStation
    var physicalReadiness: String?      // AccDB: PhysicalReadiness
    var physicalReadiness2: String?
    var physicalReadinessDate: Date?
    var primaryDutyAbbrev: String?      // AccDB: PrimaryDuty
    var primaryCollateralDuties: String? // AccDB: Duties
    var commandEmploymentAchievements: String? // AccDB: Achievements
    var reportingSenior: ReportingSenior?
    var member: Member?
    var comments: String?               // AccDB: Comments
    var commentsPitch: String?
    var raterComments: String?
    var qualifications: String?
    var userComments: String?
    var primaryRecommendation: String?  // AccDB: RecommendA
    var secondaryRecommendation: String? // AccDB: RecommendB
    var individualRecommendationRaw: String?
    var promotionStatus: String?        // AccDB: PromotionStatus

    // Occasion / type flags (AccDB booleans)
    var periodic: Bool = false
    var detInd: Bool = false
    var frocking: Bool = false
    var special: Bool = false
    var nobFlag: Bool = false
    var regularFlag: Bool = true
    var concurrentFlag: Bool = false
    var opsCdrFlag: Bool = false

    // AccDB identity / process
    var reportID: Int?
    var reportTypeRaw: String?          // AccDB: ReportType
    var parentFolderID: Int?
    var sourceDatabase: String?
    var isValidated: Bool = false
    var dateCounseled: String?
    var counselor: String?
    var rater: String?
    var raterDate: Date?
    var seniorRater: String?
    var seniorRaterDate: Date?
    var retentionYes: Bool = false
    var retentionNo: Bool = false
    var statementYes: Bool = false
    var statementNo: Bool = false
    var summarySP: String?
    var summaryProg: String?
    var summaryProm: String?
    var summaryMP: String?
    var summaryEP: String?
    var summaryRank: Int?
    var rsca: String?
    var standards: String?

    // Reviewing senior (higher)
    var rrsFirstInitial: String?
    var rrsMiddleInitial: String?
    var rrsLastName: String?
    var rrsGrade: String?
    var rrsCommand: String?
    var rrsUIC: String?

    var individualRecommendation: IndividualRecommendation? {
        get { individualRecommendationRaw.flatMap { IndividualRecommendation(rawValue: $0) } }
        set { individualRecommendationRaw = newValue?.rawValue }
    }

    var reportType: ReportType {
        get { ReportType.fromAccDB(reportTypeRaw) }
        set { reportTypeRaw = newValue.rawValue }
    }

    /// Traits applicable to this report's AccDB/form variant.
    var activeTraits: [Trait] { Trait.traits(for: reportType) }

    @Relationship(deleteRule: .cascade)
    var traitScores: [TraitScore] = []

    init(dateReported: Date = Date(), periodStart: Date, periodEnd: Date, evalType: EvalType, member: Member? = nil, reportingSenior: ReportingSenior? = nil) {
        self.createdAt = Date()
        self.dateReported = dateReported
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.evalTypeRaw = evalType.rawValue
        self.member = member
        self.reportingSenior = reportingSenior
    }

    var evalType: EvalType { EvalType(rawValue: evalTypeRaw) ?? .regular }

    func syncEvalTypeFromFlags() {
        if nobFlag {
            evalTypeRaw = EvalType.notObserved.rawValue
        } else if concurrentFlag {
            evalTypeRaw = EvalType.concurrent.rawValue
        } else if opsCdrFlag {
            evalTypeRaw = EvalType.opsCdr.rawValue
        } else {
            evalTypeRaw = EvalType.regular.rawValue
        }
    }
}
