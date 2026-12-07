//
//  Editing.swift
//  YN Scribe
//
//  Editing rules shared with the web version (packages/core/src/editing.ts): what
//  changing one field does to others, which form field each validation issue
//  belongs to, the block labels that differ between FITREP / EVAL /
//  CHIEFEVAL, and reporting senior profiles.
//

import Foundation

// MARK: - Report type (blocks 16–17)

extension Evaluation {
    /// Sets the block 16/17 type. The four flags are mutually exclusive; choosing
    /// NOB also sets promotion recommendation NOB and, if blank, billet NA.
    mutating func applyEvalType(_ type: EvalType) {
        regularFlag = type == .regular
        concurrentFlag = type == .concurrent
        nobFlag = type == .notObserved
        opsCdrFlag = type == .opsCdr
        if type == .notObserved {
            individualRecommendation = .nob
            if billetSubcategory.isBlank { billetSubcategory = "NA" }
        }
    }

    /// Whether exactly one of the block 16/17 flags is set.
    var hasSingleEvalType: Bool {
        [regularFlag, concurrentFlag, nobFlag, opsCdrFlag].filter { $0 }.count == 1
    }

    /// A copy to start a new report from: new id, no import identity, not validated.
    func duplicated() -> Evaluation {
        var copy = self
        copy.id = newIdentifier()
        copy.createdAt = isoTimestamp()
        copy.reportID = nil
        copy.sourceDatabase = nil
        copy.isValidated = false
        return copy
    }

    /// LAST, FIRST, or "" when the member has no name yet.
    var memberListName: String {
        [member.lastName, member.firstName].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

// MARK: - Validation issue → form field

/// Form field keys. Trait fields are `traits.<trait>`; reporting senior fields are `rs.<field>`.
typealias FieldKey = String

private let issueFields: [String: FieldKey] = [
    "req.lastName": "member.lastName",
    "req.firstName": "member.firstName",
    "req.rate": "member.rate",
    "vocab.rank": "member.rate",
    "vocab.grade": "member.rate",
    "req.desig": "member.designator",
    "req.ssn": "member.social",
    "req.uic": "member.uic",
    "req.command": "command",
    "req.promoStatus": "promotionStatus",
    "vocab.promoStatus": "promotionStatus",
    "req.pfa": "physicalReadiness",
    "vocab.pfa": "physicalReadiness",
    "req.billet": "billetSubcategory",
    "vocab.billet": "billetSubcategory",
    "nob.billet": "billetSubcategory",
    "period.missing": "periodStart",
    "period.order": "periodEnd",
    "period.max": "periodStart",
    "period.hint": "periodEnd",
    "nob.short": "periodStart",
    "nob.long": "periodStart",
    "occ.missing": "occasion",
    "type.missing": "evalType",
    "type.multi": "evalType",
    "req.promo": "individualRecommendation",
    "vocab.promo": "individualRecommendation",
    "promo.o1o2": "individualRecommendation",
    "adverse.1.0": "individualRecommendation",
    "adverse.three2": "individualRecommendation",
    "promo.allNob": "individualRecommendation",
    "nob.promo": "individualRecommendation",
    "nob.promo.missing": "individualRecommendation",
    "adverse.eo": "traits.equalOpportunity",
    "adverse.mil": "traits.militaryBearing",
    "adverse.accountability": "traits.missionAccomplishment",
    "promo.mpep2": "individualRecommendation",
    "partial.adverse": "individualRecommendation",
    "partial.tooMany": "traits",
    "partial.minThree": "traits",
    "partial.reason": "comments",
    "nob.comments": "comments",
    "comments.overflow": "comments",
    "nob.career": "primaryRecommendation",
    "nob.summary": "summary",
    "nob.achievements": "commandEmploymentAchievements",
    "nob.duties": "primaryDutyAbbrev",
    "rs.last": "rs.last",
    "rs.grade": "rs.rank",
    "rs.title": "rs.title",
    "rs.uic": "rs.uic",
    "rs.ssn": "rs.ssn",
    "vocab.state": "rs.state",
]

/// The form field a validation issue is about, so the editor can show it there.
func issueField(_ issue: ValidationIssue) -> FieldKey? {
    if let direct = issueFields[issue.id] { return direct }
    for prefix in ["vocab.trait.", "trait.range.", "trait.missing.", "nob.trait."] where issue.id.hasPrefix(prefix) {
        let column = String(issue.id.dropFirst(prefix.count))
        return Trait.allCases.first { $0.accdbColumn == column }.map { "traits.\($0.rawValue)" } ?? "traits"
    }
    return nil
}

/// Issues grouped by field key; issues with no field land under "".
func issuesByField(_ issues: [ValidationIssue]) -> [FieldKey: [ValidationIssue]] {
    Dictionary(grouping: issues) { issueField($0) ?? "" }
}

// MARK: - Form-specific labels

struct FormLabels {
    var counseling: String
    var counselingHelp: String?
    var traits: String
    var career: String
    var careerHelp: String
    var primaryRecommendation: String
    var secondaryRecommendation: String
    var comments: String
    var promotion: String
    var duties: String
    var collateralDuties: String
    var rate: String
    /// EVAL has its own Qualifications/Achievements block (44); the others keep it with duties.
    var qualificationsBlock: String?

    init(_ reportType: ReportType) {
        switch reportType {
        case .eval:
            counseling = "Mid-term Counseling (Blocks 30–32)"
            counselingHelp = "Enter Date Counseled and Counselor from the counseling worksheet."
            traits = "Performance Traits (Blocks 33–39)"
            career = "Career Recommendations (Block 41)"
            careerHelp = "I recommend this individual for (maximum of two): Assignment in Rating, Sea/Shore Special Programs, Commissioning Programs, Special Warfare, Rating Instructor Duty, Other."
            primaryRecommendation = "Primary Recommendation"
            secondaryRecommendation = "Secondary Recommendation"
            comments = "Comments on Performance (Block 43)"
            promotion = "Promotion Recommendation & Summary (Blocks 45–46)"
            duties = "Duties (Blocks 28–29)"
            collateralDuties = "Primary/Collateral/Watchstanding Duties"
            rate = "Rate/Rating (E1–E6)"
            qualificationsBlock = "Qualifications / Achievements (Block 44)"
        case .chiefEval:
            counseling = "Mid-term Counseling (Blocks 30–32 / NAVPERS 1610/19)"
            counselingHelp = "Enter Date Counseled and Counselor from the Military Individual Development Plan (NAVPERS 1610/19)."
            traits = "Performance Traits (Blocks 33–39)"
            career = "Career Milestone Recommendations (Blocks 46–47)"
            careerHelp = "Career milestone recommendations (maximum of two)."
            primaryRecommendation = "First Recommendation"
            secondaryRecommendation = "Second Recommendation"
            comments = "Reporting Senior Comments on Performance (Block 40)"
            promotion = "Promotion Recommendation & Summary (Blocks 41–45 / 48)"
            duties = "Duties (Blocks 28–29) — Primary/Watchstanding/Collateral"
            collateralDuties = "Primary/Watchstanding Duties/Collateral"
            rate = "Rating (E7–E9)"
            qualificationsBlock = nil
        case .fitRep, .unknown:
            counseling = "Mid-term Counseling"
            counselingHelp = nil
            traits = "Performance Traits (Blocks 33–39)"
            career = "Career Recommendations (Block 40)"
            careerHelp = "I recommend screening this individual for next career milestone(s). Examples: SCP, DH, XO, OIC, CO, Major Command, War College, PG School."
            primaryRecommendation = "Primary Recommendation"
            secondaryRecommendation = "Secondary Recommendation"
            comments = "Comments on Performance (Block 41)"
            promotion = "Promotion Recommendation & Summary (Blocks 42–43)"
            duties = "Duties (Blocks 28–29)"
            collateralDuties = "Primary/Collateral/Watchstanding Duties"
            rate = "Rate/Rank"
            qualificationsBlock = nil
        }
    }
}

// MARK: - Reporting senior profiles

/// A reporting senior's cumulative average (RSCA) for one paygrade, entered from BUPERS Online.
struct RscaEntry: Codable, Hashable {
    /// Paygrade code as summary groups show it: E6, O3, W2.
    var paygrade: String
    /// The RSCA, e.g. 3.85.
    var average: Double
    /// Reports it is figured on.
    var reports: Int
    /// When it was read, for showing how current it is.
    var asOf: ISODate?

    init(paygrade: String, average: Double, reports: Int, asOf: ISODate?) {
        self.paygrade = paygrade
        self.average = average
        self.reports = reports
        self.asOf = asOf
    }

    private enum K: String, CodingKey { case paygrade, average, reports, asOf }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(paygrade, forKey: .paygrade)
        try c.encode(average, forKey: .average)
        try c.encode(reports, forKey: .reports)
        try c.encode(asOf, forKey: .asOf)
    }
}

/// A saved reporting senior (blocks 22–27, 44) to fill new reports from.
struct ReportingSeniorProfile: Codable, Hashable, Identifiable {
    var id: String = newIdentifier()
    var senior = ReportingSenior()
    /// Group this reporting senior's enlisted reports across UICs (block 6), as
    /// BUPERSINST 1610.10H table 1-4 allows a reporting senior with more than one UIC.
    var groupEnlistedAcrossUICs = false
    /// The reporting senior's cumulative averages as BUPERS Online last showed them, one per paygrade.
    var rsca: [RscaEntry] = []

    init(senior: ReportingSenior = ReportingSenior()) {
        self.senior = senior
    }

    private enum K: String, CodingKey { case id, senior, groupEnlistedAcrossUICs, rsca }

    private struct RawRsca: Decodable {
        var paygrade: String?
        var average: Double?
        var reports: Double?
        var asOf: String?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        if let id: String = c.lenient(.id), !id.isEmpty { self.id = id }
        senior = c.lenient(.senior) ?? ReportingSenior()
        groupEnlistedAcrossUICs = c.lenient(.groupEnlistedAcrossUICs) ?? false
        let raw: [RawRsca] = c.lenient(.rsca) ?? []
        rsca = raw.compactMap { r in
            guard let paygrade = r.paygrade, let average = r.average, let reports = r.reports else { return nil }
            return RscaEntry(paygrade: paygrade, average: average, reports: max(0, Int(reports.rounded())), asOf: r.asOf)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(id, forKey: .id)
        try c.encode(senior, forKey: .senior)
        try c.encode(groupEnlistedAcrossUICs, forKey: .groupEnlistedAcrossUICs)
        try c.encode(rsca, forKey: .rsca)
    }
}

private func norm(_ v: String?) -> String { v.trimmed.uppercased() }
private func ssnDigits(_ v: String?) -> String { (v ?? "").filter(\.isNumber) }

extension ReportingSenior {
    /// Two reporting seniors are the same person if their SSNs match, when both
    /// have a full one: NAVPERSCOM tracks a senior (and their RSCA) by SSN. Without
    /// both SSNs, name, grade and UIC must match.
    func isSame(as other: ReportingSenior) -> Bool {
        let a = ssnDigits(ssn), b = ssnDigits(other.ssn)
        if a.count == 9 && b.count == 9 { return a == b }
        return norm(last) == norm(other.last) && norm(first) == norm(other.first)
            && norm(rank) == norm(other.rank) && norm(uic) == norm(other.uic)
    }

    /// `CDR EXAMPLE, J A (CO)`, or "(unnamed)".
    var label: String {
        let initials = [first, middleInitial].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let name = [last ?? "", initials].filter { !$0.isEmpty }.joined(separator: ", ")
        let text = [rank, name].filter { !$0.isEmpty }.joined(separator: " ") + (title.map { $0.isEmpty ? "" : " (\($0))" } ?? "")
        return text.isEmpty ? "(unnamed)" : text
    }
}

/// Adds the reporting seniors used on these reports to the profile list, skipping ones already there.
func addReportingSeniors(_ profiles: [ReportingSeniorProfile], from evaluations: [Evaluation]) -> [ReportingSeniorProfile] {
    var out = profiles
    for e in evaluations {
        guard let rs = e.reportingSenior, !(norm(rs.last).isEmpty && norm(rs.rank).isEmpty) else { continue }
        if !out.contains(where: { $0.senior.isSame(as: rs) }) { out.append(ReportingSeniorProfile(senior: rs)) }
    }
    return out
}
