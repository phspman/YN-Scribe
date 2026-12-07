//
//  Model.swift
//  YN Scribe
//
//  Core domain model for Navy FITREP / EVAL / CHIEFEVAL reports, ported from
//  packages/core/src/model.ts. Everything is plain value data that encodes to
//  the same JSON as the web version, so both apps open and save the same `.ynscribe`
//  file. AccDB column names are noted beside each field.
//

import Foundation

/// Calendar date with no time or zone, `YYYY-MM-DD`.
typealias ISODate = String

// MARK: - Report type

enum ReportType: String, Codable, CaseIterable, Identifiable, Hashable {
    case fitRep = "FitRep"
    case eval = "Eval"
    case chiefEval = "ChiefEval"
    case unknown = "Unknown"

    var id: String { rawValue }

    /// Values offered in the editor picker (excludes `.unknown`).
    static let editable: [ReportType] = [.fitRep, .eval, .chiefEval]

    var displayName: String {
        switch self {
        case .fitRep: "FITREP"
        case .eval: "EVAL"
        case .chiefEval: "CHIEFEVAL"
        case .unknown: "Unknown"
        }
    }

    var formTitle: String {
        switch self {
        case .fitRep: "FITNESS REPORT & COUNSELING RECORD (W2-O6)"
        case .eval: "EVALUATION REPORT & COUNSELING RECORD (E1-E6)"
        case .chiefEval: "EVALUATION & COUNSELING RECORD (E7-E9)"
        case .unknown: "PERFORMANCE EVALUATION"
        }
    }

    var formEdition: String {
        switch self {
        case .fitRep: "NAVPERS 1610/2 (REV 05-2025)"
        case .eval: "NAVPERS 1616/26 (REV 05-2025)"
        case .chiefEval: "NAVPERS 1616/27 (REV 05-2025)"
        case .unknown: "NAVPERS (working copy)"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ReportType(rawValue: raw) ?? .unknown
    }
}

// MARK: - Eval type (blocks 16–17)

enum EvalType: String, CaseIterable, Identifiable, Hashable {
    case regular, concurrent, notObserved, opsCdr
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .regular: "Regular"
        case .concurrent: "Concurrent"
        case .notObserved: "NOB"
        case .opsCdr: "Ops Cdr"
        }
    }
}

// MARK: - Traits (blocks 33–39)

enum Trait: String, Codable, CaseIterable, Identifiable, Hashable {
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

    /// AccDB `Reports` column holding the trait's score.
    var accdbColumn: String {
        switch self {
        case .professionalKnowledge: "PROF"
        case .qualityOfWork: "QUAL"
        case .equalOpportunity: "EO"
        case .militaryBearing: "MIL"
        case .personalJobAccomplishment: "PA"
        case .teamwork: "TEAM"
        case .missionAccomplishment: "MIS"
        case .leadership: "LEAD"
        case .tacticalPerformance: "TAC"
        }
    }

    private var fitrepName: String {
        switch self {
        case .professionalKnowledge: "PROFESSIONAL EXPERTISE"
        case .qualityOfWork: "QUALITY OF WORK"
        case .equalOpportunity: "COMMAND OR ORGANIZATIONAL CLIMATE"
        case .militaryBearing: "MILITARY BEARING/CHARACTER"
        case .personalJobAccomplishment: "PERSONAL / JOB ACCOMPLISHMENT"
        case .teamwork: "TEAMWORK"
        case .missionAccomplishment: "MISSION ACCOMPLISHMENT AND INITIATIVE"
        case .leadership: "LEADERSHIP"
        case .tacticalPerformance: "TACTICAL PERFORMANCE"
        }
    }

    /// Report-type-specific trait titles from the NAVPERS forms.
    func displayName(for reportType: ReportType = .fitRep) -> String {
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
            default: return fitrepName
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
            default: return fitrepName
            }
        case .fitRep, .unknown:
            return fitrepName
        }
    }

    /// FITREP blocks 33–39 (PROF/EO/MIL/TEAM/MIS/LEAD/TAC).
    static let fitrepTraits: [Trait] = [.professionalKnowledge, .equalOpportunity, .militaryBearing, .teamwork, .missionAccomplishment, .leadership, .tacticalPerformance]
    /// EVAL blocks 33–39 (PROF/QUAL/EO/MIL/PA/TEAM/LEAD): QUAL + PA replace MIS/TAC.
    static let evalTraits: [Trait] = [.professionalKnowledge, .qualityOfWork, .equalOpportunity, .militaryBearing, .personalJobAccomplishment, .teamwork, .leadership]
    /// CHIEFEVAL blocks 33–39 reuse the FITREP AccDB columns with Chief-specific titles.
    static let chiefEvalTraits: [Trait] = fitrepTraits

    static func traits(for reportType: ReportType) -> [Trait] {
        switch reportType {
        case .eval: evalTraits
        case .chiefEval: chiefEvalTraits
        case .fitRep, .unknown: fitrepTraits
        }
    }

    /// DTE `TraitPerfRel.TraitID` for a trait on a given form.
    func standardId(for reportType: ReportType) -> Int? {
        switch reportType {
        case .eval:
            switch self {
            case .professionalKnowledge: 1
            case .qualityOfWork: 2
            case .equalOpportunity: 3
            case .militaryBearing: 4
            case .personalJobAccomplishment: 5
            case .teamwork: 6
            case .leadership: 7
            default: nil
            }
        case .chiefEval:
            // TraitIDs 15–21 carry Chief-specific standards text in TraitPerfRel.
            switch self {
            case .professionalKnowledge: 20
            case .equalOpportunity: 21
            case .militaryBearing: 15
            case .teamwork: 19
            case .missionAccomplishment: 16
            case .leadership: 18
            case .tacticalPerformance: 17
            default: nil
            }
        case .fitRep, .unknown:
            switch self {
            case .professionalKnowledge: 8
            case .equalOpportunity: 9
            case .militaryBearing: 10
            case .teamwork: 11
            case .missionAccomplishment: 12
            case .leadership: 13
            case .tacticalPerformance: 14
            default: nil
            }
        }
    }
}

// MARK: - Duty status (block 5)

enum AtType: String, Codable, CaseIterable, Identifiable, Hashable {
    case act = "ACT"
    case tar = "TAR"
    case inact = "INACT"
    case atADSW265 = "AT/ADSW/265"
    var id: String { rawValue }
}

// MARK: - Promotion recommendation (block 42)

enum IndividualRecommendation: String, Codable, CaseIterable, Identifiable, Hashable {
    case nob = "NOB"
    case significantProblems = "Significant Problems"
    case progressing = "Progressing"
    case promotable = "Promotable"
    case mustPromote = "Must Promote"
    case earlyPromote = "Early Promote"

    var id: String { rawValue }

    /// AccDB `PromotionRecom` / DTE `PromotionVal` (0–5).
    var accdbValue: Int { Self.allCases.firstIndex(of: self)! }

    var shortName: String {
        switch self {
        case .nob: "NOB"
        case .significantProblems: "Sig Prob"
        case .progressing: "Prog"
        case .promotable: "Prom"
        case .mustPromote: "MP"
        case .earlyPromote: "EP"
        }
    }
}

// MARK: - Records

struct Member: Codable, Hashable {
    var dodId = ""
    var lastName = ""
    var firstName = ""
    var middleInitial: String?
    var suffix: String?
    /// AccDB: Rate (block 2)
    var rate = ""
    /// AccDB: Desig (block 3)
    var designator: String?
    /// AccDB: SSN (block 4). Sensitive.
    var social: String?
    /// AccDB: UIC (block 6)
    var uic: String?
    var warfareQuals: String?
    /// Derived from AccDB Active/TAR/Inactive/ATADSW (block 5)
    var atType: AtType?

    init() {}

    private enum K: String, CodingKey {
        case dodId, lastName, firstName, middleInitial, suffix, rate, designator, social, uic, warfareQuals, atType
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dodId = c.lenient(.dodId) ?? ""
        lastName = c.lenient(.lastName) ?? ""
        firstName = c.lenient(.firstName) ?? ""
        middleInitial = c.lenient(.middleInitial)
        suffix = c.lenient(.suffix)
        rate = c.lenient(.rate) ?? ""
        designator = c.lenient(.designator)
        social = c.lenient(.social)
        uic = c.lenient(.uic)
        warfareQuals = c.lenient(.warfareQuals)
        atType = c.lenient(.atType)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(dodId, forKey: .dodId)
        try c.encode(lastName, forKey: .lastName)
        try c.encode(firstName, forKey: .firstName)
        try c.encode(middleInitial, forKey: .middleInitial)
        try c.encode(suffix, forKey: .suffix)
        try c.encode(rate, forKey: .rate)
        try c.encode(designator, forKey: .designator)
        try c.encode(social, forKey: .social)
        try c.encode(uic, forKey: .uic)
        try c.encode(warfareQuals, forKey: .warfareQuals)
        try c.encode(atType, forKey: .atType)
    }
}

struct ReportingSenior: Codable, Hashable {
    /// AccDB: RSLastName
    var last: String?
    /// AccDB: RSFI
    var first: String?
    /// AccDB: RSMI
    var middleInitial: String?
    /// AccDB: RSGrade
    var rank = ""
    var desig: String?
    var title: String?
    var uic: String?
    /// AccDB: RSSSN. Sensitive.
    var ssn: String?
    var address: String?
    var address1: String?
    var address2: String?
    var city: String?
    var state: String?
    var zipCode: String?
    var phone: String?
    var dsn: String?

    init() {}

    private enum K: String, CodingKey {
        case last, first, middleInitial, rank, desig, title, uic, ssn, address, address1, address2, city, state, zipCode, phone, dsn
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        last = c.lenient(.last)
        first = c.lenient(.first)
        middleInitial = c.lenient(.middleInitial)
        rank = c.lenient(.rank) ?? ""
        desig = c.lenient(.desig)
        title = c.lenient(.title)
        uic = c.lenient(.uic)
        ssn = c.lenient(.ssn)
        address = c.lenient(.address)
        address1 = c.lenient(.address1)
        address2 = c.lenient(.address2)
        city = c.lenient(.city)
        state = c.lenient(.state)
        zipCode = c.lenient(.zipCode)
        phone = c.lenient(.phone)
        dsn = c.lenient(.dsn)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(last, forKey: .last)
        try c.encode(first, forKey: .first)
        try c.encode(middleInitial, forKey: .middleInitial)
        try c.encode(rank, forKey: .rank)
        try c.encode(desig, forKey: .desig)
        try c.encode(title, forKey: .title)
        try c.encode(uic, forKey: .uic)
        try c.encode(ssn, forKey: .ssn)
        try c.encode(address, forKey: .address)
        try c.encode(address1, forKey: .address1)
        try c.encode(address2, forKey: .address2)
        try c.encode(city, forKey: .city)
        try c.encode(state, forKey: .state)
        try c.encode(zipCode, forKey: .zipCode)
        try c.encode(phone, forKey: .phone)
        try c.encode(dsn, forKey: .dsn)
    }
}

struct ReportFolder: Codable, Hashable {
    var folderID = 0
    var parentFolderID: Int?
    var folderName = "Folder"
    var sourceDatabase: String?

    init() {}

    private enum K: String, CodingKey { case folderID, parentFolderID, folderName, sourceDatabase }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        folderID = c.lenient(.folderID) ?? 0
        parentFolderID = c.lenient(.parentFolderID)
        folderName = c.lenient(.folderName) ?? "Folder"
        sourceDatabase = c.lenient(.sourceDatabase)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(folderID, forKey: .folderID)
        try c.encode(parentFolderID, forKey: .parentFolderID)
        try c.encode(folderName, forKey: .folderName)
        try c.encode(sourceDatabase, forKey: .sourceDatabase)
    }
}

/// What the reporting senior fills in once for summary letters (NAVFIT98A's "Summary" table).
struct SummaryProfile: Codable, Hashable {
    var profileName = "Summary"
    var onTimeYes = false
    var onTimeNo = false
    var isicAddress: String?
    /// ISIC UIC for the summary letter. Not in NAVFIT98A's Summary table.
    var isicUic: String?
    var email: String?
    var phone: String?
    var sourceDatabase: String?

    init() {}

    private enum K: String, CodingKey { case profileName, onTimeYes, onTimeNo, isicAddress, isicUic, email, phone, sourceDatabase }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        profileName = c.lenient(.profileName) ?? "Summary"
        onTimeYes = c.lenient(.onTimeYes) ?? false
        onTimeNo = c.lenient(.onTimeNo) ?? false
        isicAddress = c.lenient(.isicAddress)
        isicUic = c.lenient(.isicUic)
        email = c.lenient(.email)
        phone = c.lenient(.phone)
        sourceDatabase = c.lenient(.sourceDatabase)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(profileName, forKey: .profileName)
        try c.encode(onTimeYes, forKey: .onTimeYes)
        try c.encode(onTimeNo, forKey: .onTimeNo)
        try c.encode(isicAddress, forKey: .isicAddress)
        try c.encode(isicUic, forKey: .isicUic)
        try c.encode(email, forKey: .email)
        try c.encode(phone, forKey: .phone)
        try c.encode(sourceDatabase, forKey: .sourceDatabase)
    }
}

/// Trait marks: 0 = NOB, 1–5 = standards scale. A missing key means "not marked".
struct TraitScores: Codable, Hashable {
    private var values: [Trait: Int] = [:]

    init() {}

    subscript(trait: Trait) -> Int? {
        get { values[trait] }
        set { values[trait] = newValue }
    }

    var isEmpty: Bool { values.isEmpty }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        for key in c.allKeys {
            guard let trait = Trait(rawValue: key.stringValue) else { continue }
            if let n = try? c.decode(Int.self, forKey: key) {
                values[trait] = n
            } else if let d = try? c.decode(Double.self, forKey: key), d.rounded() == d {
                values[trait] = Int(d)
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for trait in Trait.allCases {
            if let v = values[trait] { try c.encode(v, forKey: Key(stringValue: trait.rawValue)) }
        }
    }
}

struct Evaluation: Codable, Hashable, Identifiable {
    /// Stable id within a `.ynscribe` file.
    var id: String = newIdentifier()
    var createdAt: String = isoTimestamp()
    var reportType: ReportType = .fitRep

    var dateReported: ISODate?
    /// Block 14
    var periodStart: ISODate?
    /// Block 15
    var periodEnd: ISODate?

    var member = Member()
    var reportingSenior: ReportingSenior?

    var billetSubcategory: String?          // BilletSubcat
    var command: String?                    // ShipStation
    var physicalReadiness: String?
    var physicalReadiness2: String?
    var physicalReadinessDate: ISODate?
    var primaryDutyAbbrev: String?          // PrimaryDuty
    var primaryCollateralDuties: String?    // Duties
    var commandEmploymentAchievements: String? // Achievements
    var comments: String?
    var commentsPitch: String?
    var raterComments: String?
    var qualifications: String?
    var userComments: String?
    var primaryRecommendation: String?      // RecommendA
    var secondaryRecommendation: String?    // RecommendB
    var individualRecommendation: IndividualRecommendation? // PromotionRecom
    var promotionStatus: String?

    // Occasion (blocks 10–13)
    var periodic = false
    var detInd = false
    var frocking = false
    var special = false
    // Type (blocks 16–17)
    var nobFlag = false
    var regularFlag = true
    var concurrentFlag = false
    var opsCdrFlag = false

    var traitScores = TraitScores()

    // AccDB identity / process
    var reportID: Int?
    var parentFolderID: Int?
    var sourceDatabase: String?
    var isValidated = false
    var dateCounseled: String?
    var counselor: String?
    var rater: String?
    var raterDate: ISODate?
    var seniorRater: String?
    var seniorRaterDate: ISODate?
    var retentionYes = false
    var retentionNo = false
    var statementYes = false
    var statementNo = false
    var summarySP: String?
    var summaryProg: String?
    var summaryProm: String?
    var summaryMP: String?
    var summaryEP: String?
    var summaryRank: Int?
    var rsca: String?
    var standards: String?

    // Regular reporting senior (higher)
    var rrsFirstInitial: String?
    var rrsMiddleInitial: String?
    var rrsLastName: String?
    var rrsGrade: String?
    var rrsCommand: String?
    var rrsUIC: String?

    /// A blank report with NAVFIT98A's defaults (Regular type, nothing else set).
    init(reportType: ReportType = .fitRep) {
        self.reportType = reportType
    }

    /// Block 16/17 type as a single value (NOB wins, then Concurrent, then Ops Cdr).
    var evalType: EvalType {
        if nobFlag { return .notObserved }
        if concurrentFlag { return .concurrent }
        if opsCdrFlag { return .opsCdr }
        return .regular
    }

    var activeTraits: [Trait] { Trait.traits(for: reportType) }

    // MARK: Coding (same keys, order and nulls as the web version)

    private enum K: String, CodingKey {
        case id, createdAt, reportType, dateReported, periodStart, periodEnd, member, reportingSenior
        case billetSubcategory, command, physicalReadiness, physicalReadiness2, physicalReadinessDate
        case primaryDutyAbbrev, primaryCollateralDuties, commandEmploymentAchievements, comments, commentsPitch
        case raterComments, qualifications, userComments, primaryRecommendation, secondaryRecommendation
        case individualRecommendation, promotionStatus
        case periodic, detInd, frocking, special, nobFlag, regularFlag, concurrentFlag, opsCdrFlag
        case traitScores, reportID, parentFolderID, sourceDatabase, isValidated, dateCounseled, counselor
        case rater, raterDate, seniorRater, seniorRaterDate, retentionYes, retentionNo, statementYes, statementNo
        case summarySP, summaryProg, summaryProm, summaryMP, summaryEP, summaryRank, rsca, standards
        case rrsFirstInitial, rrsMiddleInitial, rrsLastName, rrsGrade, rrsCommand, rrsUIC
    }

    /// Fields missing from older or hand-edited files get their defaults, so adding a field never breaks a file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        if let id: String = c.lenient(.id), !id.isEmpty { self.id = id }
        if let v: String = c.lenient(.createdAt) { createdAt = v }
        reportType = c.lenient(.reportType) ?? .fitRep
        dateReported = c.lenient(.dateReported)
        periodStart = c.lenient(.periodStart)
        periodEnd = c.lenient(.periodEnd)
        member = c.lenient(.member) ?? Member()
        reportingSenior = c.lenient(.reportingSenior)
        billetSubcategory = c.lenient(.billetSubcategory)
        command = c.lenient(.command)
        physicalReadiness = c.lenient(.physicalReadiness)
        physicalReadiness2 = c.lenient(.physicalReadiness2)
        physicalReadinessDate = c.lenient(.physicalReadinessDate)
        primaryDutyAbbrev = c.lenient(.primaryDutyAbbrev)
        primaryCollateralDuties = c.lenient(.primaryCollateralDuties)
        commandEmploymentAchievements = c.lenient(.commandEmploymentAchievements)
        comments = c.lenient(.comments)
        commentsPitch = c.lenient(.commentsPitch)
        raterComments = c.lenient(.raterComments)
        qualifications = c.lenient(.qualifications)
        userComments = c.lenient(.userComments)
        primaryRecommendation = c.lenient(.primaryRecommendation)
        secondaryRecommendation = c.lenient(.secondaryRecommendation)
        individualRecommendation = c.lenient(.individualRecommendation)
        promotionStatus = c.lenient(.promotionStatus)
        periodic = c.lenient(.periodic) ?? false
        detInd = c.lenient(.detInd) ?? false
        frocking = c.lenient(.frocking) ?? false
        special = c.lenient(.special) ?? false
        nobFlag = c.lenient(.nobFlag) ?? false
        regularFlag = c.lenient(.regularFlag) ?? true
        concurrentFlag = c.lenient(.concurrentFlag) ?? false
        opsCdrFlag = c.lenient(.opsCdrFlag) ?? false
        traitScores = c.lenient(.traitScores) ?? TraitScores()
        reportID = c.lenient(.reportID)
        parentFolderID = c.lenient(.parentFolderID)
        sourceDatabase = c.lenient(.sourceDatabase)
        isValidated = c.lenient(.isValidated) ?? false
        dateCounseled = c.lenient(.dateCounseled)
        counselor = c.lenient(.counselor)
        rater = c.lenient(.rater)
        raterDate = c.lenient(.raterDate)
        seniorRater = c.lenient(.seniorRater)
        seniorRaterDate = c.lenient(.seniorRaterDate)
        retentionYes = c.lenient(.retentionYes) ?? false
        retentionNo = c.lenient(.retentionNo) ?? false
        statementYes = c.lenient(.statementYes) ?? false
        statementNo = c.lenient(.statementNo) ?? false
        summarySP = c.lenient(.summarySP)
        summaryProg = c.lenient(.summaryProg)
        summaryProm = c.lenient(.summaryProm)
        summaryMP = c.lenient(.summaryMP)
        summaryEP = c.lenient(.summaryEP)
        summaryRank = c.lenient(.summaryRank)
        rsca = c.lenient(.rsca)
        standards = c.lenient(.standards)
        rrsFirstInitial = c.lenient(.rrsFirstInitial)
        rrsMiddleInitial = c.lenient(.rrsMiddleInitial)
        rrsLastName = c.lenient(.rrsLastName)
        rrsGrade = c.lenient(.rrsGrade)
        rrsCommand = c.lenient(.rrsCommand)
        rrsUIC = c.lenient(.rrsUIC)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(id, forKey: .id)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(reportType, forKey: .reportType)
        try c.encode(dateReported, forKey: .dateReported)
        try c.encode(periodStart, forKey: .periodStart)
        try c.encode(periodEnd, forKey: .periodEnd)
        try c.encode(member, forKey: .member)
        try c.encode(reportingSenior, forKey: .reportingSenior)
        try c.encode(billetSubcategory, forKey: .billetSubcategory)
        try c.encode(command, forKey: .command)
        try c.encode(physicalReadiness, forKey: .physicalReadiness)
        try c.encode(physicalReadiness2, forKey: .physicalReadiness2)
        try c.encode(physicalReadinessDate, forKey: .physicalReadinessDate)
        try c.encode(primaryDutyAbbrev, forKey: .primaryDutyAbbrev)
        try c.encode(primaryCollateralDuties, forKey: .primaryCollateralDuties)
        try c.encode(commandEmploymentAchievements, forKey: .commandEmploymentAchievements)
        try c.encode(comments, forKey: .comments)
        try c.encode(commentsPitch, forKey: .commentsPitch)
        try c.encode(raterComments, forKey: .raterComments)
        try c.encode(qualifications, forKey: .qualifications)
        try c.encode(userComments, forKey: .userComments)
        try c.encode(primaryRecommendation, forKey: .primaryRecommendation)
        try c.encode(secondaryRecommendation, forKey: .secondaryRecommendation)
        try c.encode(individualRecommendation, forKey: .individualRecommendation)
        try c.encode(promotionStatus, forKey: .promotionStatus)
        try c.encode(periodic, forKey: .periodic)
        try c.encode(detInd, forKey: .detInd)
        try c.encode(frocking, forKey: .frocking)
        try c.encode(special, forKey: .special)
        try c.encode(nobFlag, forKey: .nobFlag)
        try c.encode(regularFlag, forKey: .regularFlag)
        try c.encode(concurrentFlag, forKey: .concurrentFlag)
        try c.encode(opsCdrFlag, forKey: .opsCdrFlag)
        try c.encode(traitScores, forKey: .traitScores)
        try c.encode(reportID, forKey: .reportID)
        try c.encode(parentFolderID, forKey: .parentFolderID)
        try c.encode(sourceDatabase, forKey: .sourceDatabase)
        try c.encode(isValidated, forKey: .isValidated)
        try c.encode(dateCounseled, forKey: .dateCounseled)
        try c.encode(counselor, forKey: .counselor)
        try c.encode(rater, forKey: .rater)
        try c.encode(raterDate, forKey: .raterDate)
        try c.encode(seniorRater, forKey: .seniorRater)
        try c.encode(seniorRaterDate, forKey: .seniorRaterDate)
        try c.encode(retentionYes, forKey: .retentionYes)
        try c.encode(retentionNo, forKey: .retentionNo)
        try c.encode(statementYes, forKey: .statementYes)
        try c.encode(statementNo, forKey: .statementNo)
        try c.encode(summarySP, forKey: .summarySP)
        try c.encode(summaryProg, forKey: .summaryProg)
        try c.encode(summaryProm, forKey: .summaryProm)
        try c.encode(summaryMP, forKey: .summaryMP)
        try c.encode(summaryEP, forKey: .summaryEP)
        try c.encode(summaryRank, forKey: .summaryRank)
        try c.encode(rsca, forKey: .rsca)
        try c.encode(standards, forKey: .standards)
        try c.encode(rrsFirstInitial, forKey: .rrsFirstInitial)
        try c.encode(rrsMiddleInitial, forKey: .rrsMiddleInitial)
        try c.encode(rrsLastName, forKey: .rrsLastName)
        try c.encode(rrsGrade, forKey: .rrsGrade)
        try c.encode(rrsCommand, forKey: .rrsCommand)
        try c.encode(rrsUIC, forKey: .rrsUIC)
    }
}

// MARK: - Helpers

func newIdentifier() -> String { UUID().uuidString.lowercased() }

/// `2026-12-06T12:00:00.000Z`, as JavaScript's `Date.toISOString()` writes it.
func isoTimestamp(_ date: Date = Date()) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
}

extension KeyedDecodingContainer {
    /// The value for `key`, or nil when it is missing, null or of the wrong type (a hand-edited file shouldn't fail to open).
    func lenient<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

extension Optional where Wrapped == String {
    /// True for nil or only whitespace.
    var isBlank: Bool { (self ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Trimmed value, "" for nil.
    var trimmed: String { (self ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmed.isEmpty }
    /// nil when blank, for optional fields.
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
