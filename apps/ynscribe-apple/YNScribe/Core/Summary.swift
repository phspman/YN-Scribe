//
//  Summary.swift
//  YN Scribe
//
//  Member trait average, summary groups and Early/Must Promote limits
//  (packages/core/src/summary.ts), as BUPERSINST 1610.10H (through CH-4),
//  encl (2), ch 1, tables 1-2, 1-3 and 1-4 define them.
//

import Foundation

/// Mean of the graded trait marks (NOB and blank excluded), or nil if none are graded.
func memberTraitAverage(_ e: Evaluation) -> Double? {
    let scores = gradedTraitScores(e)
    guard !scores.isEmpty else { return nil }
    return Double(scores.reduce(0, +)) / Double(scores.count)
}

/// Two-decimal print form; NAVFIT98A prints 0.00 when nothing is graded.
func formatAverage(_ value: Double?) -> String { String(format: "%.2f", value ?? 0) }

private func norm(_ v: String?) -> String { v.trimmed.uppercased() }

// MARK: - Competitive categories

private struct Category {
    var pattern: String
    var name: String
    var only: String? = nil // "active" or "reserve"
    var manyDesignators = false

    func matches(_ desig: String) -> Bool { desig.range(of: pattern, options: .regularExpression) != nil }
}

/// Officer competitive categories (block 3), most specific first.
private let competitiveCategories: [Category] = [
    .init(pattern: "^123", name: "Special Duty (Permanent Military Professor)"),
    .init(pattern: "^128", name: "Special Duty (Permanent Professional Recruiter)"),
    .init(pattern: "^1[139]", name: "Unrestricted Line", manyDesignators: true),
    .init(pattern: "^12", name: "Special Duty (Human Resources)"),
    .init(pattern: "^14", name: "Engineering Duty"),
    .init(pattern: "^150", name: "Aerospace Engineering Duty"),
    .init(pattern: "^151", name: "Aerospace Engineering Duty (Engineering)"),
    .init(pattern: "^152", name: "Aerospace Engineering Duty (Maintenance)"),
    .init(pattern: "^154", name: "Aviation Duty"),
    .init(pattern: "^165", name: "Special Duty (Public Affairs)"),
    .init(pattern: "^166", name: "Special Duty (Strategic Sealift)"),
    .init(pattern: "^168", name: "Special Duty (Recruiter)"),
    .init(pattern: "^17", name: "Special Duty (Foreign Area)"),
    .init(pattern: "^180", name: "Information Warfare Oceanography"),
    .init(pattern: "^181", name: "Information Warfare Cryptologic Warfare"),
    .init(pattern: "^182", name: "Information Warfare Information Professional"),
    .init(pattern: "^183", name: "Information Warfare Intelligence"),
    .init(pattern: "^184", name: "Information Warfare Cyber Warfare Engineer"),
    .init(pattern: "^186", name: "Information Warfare Flag Officer"),
    .init(pattern: "^187", name: "Information Warfare Maritime Space"),
    .init(pattern: "^188", name: "Information Warfare Maritime Cyber Warfare"),
    .init(pattern: "^210", name: "Medical Corps"),
    .init(pattern: "^220", name: "Dental Corps"),
    .init(pattern: "^230", name: "Medical Service Corps"),
    .init(pattern: "^250", name: "Judge Advocate General's Corps"),
    .init(pattern: "^270", name: "Senior Health Care Executive"),
    .init(pattern: "^290", name: "Nurse Corps"),
    .init(pattern: "^310", name: "Supply Corps"),
    .init(pattern: "^410", name: "Chaplain Corps"),
    .init(pattern: "^510", name: "Civil Engineer Corps"),
    .init(pattern: "^6[1-4]", name: "Limited Duty Officer (Line)", only: "reserve", manyDesignators: true),
    .init(pattern: "^65", name: "Limited Duty Officer (Staff)", only: "reserve"),
    .init(pattern: "^7", name: "Chief Warrant Officer", only: "reserve", manyDesignators: true),
    .init(pattern: "^61", name: "LDO Surface", only: "active"),
    .init(pattern: "^62", name: "LDO Submarine/Nuclear", only: "active"),
    .init(pattern: "^63", name: "LDO Aviation", only: "active"),
    .init(pattern: "^64", name: "LDO General Line", only: "active"),
    .init(pattern: "^651", name: "LDO Supply", only: "active"),
    .init(pattern: "^653", name: "LDO Civil Engineer", only: "active"),
    .init(pattern: "^68", name: "LDO Information Warfare", only: "active"),
    .init(pattern: "^71", name: "CWO Surface", only: "active"),
    .init(pattern: "^(72|740)", name: "CWO Submarine/Nuclear", only: "active", manyDesignators: true),
    .init(pattern: "^7371", name: "CWO Unmanned Aerial Vehicle", only: "active"),
    .init(pattern: "^73", name: "CWO Aviation", only: "active"),
    .init(pattern: "^74", name: "CWO General Line", only: "active"),
    .init(pattern: "^75", name: "CWO General Staff", only: "active"),
    .init(pattern: "^78", name: "CWO Information Warfare Community", only: "active"),
    .init(pattern: "^79", name: "CWO Executive Support Technician", only: "active"),
]

private func isReserve(_ e: Evaluation) -> Bool { e.member.atType == .inact || e.member.atType == .atADSW265 }

private func category(for e: Evaluation, desig: String) -> Category? {
    let service = isReserve(e) ? "reserve" : "active"
    return competitiveCategories.first { $0.matches(desig) && ($0.only == nil || $0.only == service) }
}

/// An officer's competitive category from block 3. Designators the instruction doesn't list are grouped by their first three digits.
func competitiveCategory(_ e: Evaluation) -> String {
    let desig = norm(e.member.designator)
    guard !desig.isEmpty else { return "No designator" }
    return category(for: e, desig: desig)?.name ?? "Designator \(desig.prefix(3))x"
}

/// Whether an officer's competitive category spans several designators (URL 11xx/13xx/19xx, for example).
func categorySpansDesignators(_ e: Evaluation) -> Bool {
    let desig = norm(e.member.designator)
    return !desig.isEmpty && category(for: e, desig: desig)?.manyDesignators == true
}

/// Block 5 as grouped: officers by each box; enlisted with ACT and FTS (TAR) together.
func dutyStatusGroup(_ e: Evaluation) -> String {
    let status = e.member.atType ?? .act
    if e.reportType != .fitRep && (status == .act || status == .tar) { return "ACT/FTS" }
    return status.rawValue
}

/// Whether a report belongs to a summary group at all: an NOB promotion recommendation doesn't.
func inSummaryGroup(_ e: Evaluation) -> Bool { !isWhollyNOB(e) && e.individualRecommendation != .nob }

struct SummaryGroupOptions {
    var lookups: LookupCatalog = .dte
    /// Saved reporting seniors; those with `groupEnlistedAcrossUICs` group their enlisted reports across UICs.
    var reportingSeniors: [ReportingSeniorProfile] = []
}

/// Whether `e`'s reporting senior has chosen to group enlisted reports across UICs.
func groupsAcrossUICs(_ e: Evaluation, _ reportingSeniors: [ReportingSeniorProfile]) -> Bool {
    guard e.reportType != .fitRep, let rs = e.reportingSenior else { return false }
    return reportingSeniors.contains { $0.groupEnlistedAcrossUICs && $0.senior.isSame(as: rs) }
}

private func summaryGroupKey(_ e: Evaluation, _ o: SummaryGroupOptions) -> String? {
    guard inSummaryGroup(e) else { return nil }
    let officer = e.reportType == .fitRep
    return [
        e.reportType.rawValue,
        paygradeOrRate(e, lookups: o.lookups),
        dutyStatusGroup(e),
        officer ? competitiveCategory(e) : groupsAcrossUICs(e, o.reportingSeniors) ? "*" : norm(e.member.uic),
        norm(e.promotionStatus),
        e.periodEnd ?? "",
        e.evalType.rawValue,
        norm(e.billetSubcategory).isEmpty ? "NA" : norm(e.billetSubcategory),
    ].joined(separator: "|")
}

/// Reports in the same summary group as `e`, `e` included. Empty when `e` has an NOB recommendation.
func summaryGroupOf(_ e: Evaluation, in all: [Evaluation], options: SummaryGroupOptions = .init()) -> [Evaluation] {
    guard let k = summaryGroupKey(e, options) else { return [] }
    return all.filter { x in
        if x.id == e.id { return true }
        guard summaryGroupKey(x, options) == k, let a = x.reportingSenior, let b = e.reportingSenior else { return false }
        return a.isSame(as: b)
    }
}

struct SummaryGroupStats: Hashable {
    /// Reports in the group, the report itself included.
    var size: Int
    /// Summary group average, or nil if no trait is graded.
    var average: Double?
}

/// Every graded trait mark in the group summed and divided by the number of graded marks (exhibit 1-7).
func summaryGroupAverage(_ group: [Evaluation]) -> Double? {
    let marks = group.flatMap(gradedTraitScores)
    return marks.isEmpty ? nil : Double(marks.reduce(0, +)) / Double(marks.count)
}

/// Size and average of `e`'s summary group, or nil when `e` is in none (NOB).
func summaryGroupStats(_ e: Evaluation, in all: [Evaluation], options: SummaryGroupOptions = .init()) -> SummaryGroupStats? {
    let group = summaryGroupOf(e, in: all, options: options)
    guard !group.isEmpty else { return nil }
    return SummaryGroupStats(size: group.count, average: summaryGroupAverage(group))
}

// MARK: - Block 43 counts

enum SummaryCountField: String, CaseIterable, Hashable {
    case summarySP, summaryProg, summaryProm, summaryMP, summaryEP

    var recommendation: IndividualRecommendation {
        switch self {
        case .summarySP: .significantProblems
        case .summaryProg: .progressing
        case .summaryProm: .promotable
        case .summaryMP: .mustPromote
        case .summaryEP: .earlyPromote
        }
    }

    var keyPath: WritableKeyPath<Evaluation, String?> {
        switch self {
        case .summarySP: \.summarySP
        case .summaryProg: \.summaryProg
        case .summaryProm: \.summaryProm
        case .summaryMP: \.summaryMP
        case .summaryEP: \.summaryEP
        }
    }
}

struct SummaryCounts: Hashable {
    var values: [SummaryCountField: Int] = [:]
    subscript(f: SummaryCountField) -> Int {
        get { values[f] ?? 0 }
        set { values[f] = newValue }
    }
    /// Breakout total: the observed reports in the group.
    var total: Int { SummaryCountField.allCases.reduce(0) { $0 + self[$1] } }
}

/// Block 43 counts tallied from the group's block 42 recommendations. NOB reports don't count.
func summaryCounts(for group: [Evaluation]) -> SummaryCounts {
    var counts = SummaryCounts()
    for e in group where inSummaryGroup(e) {
        if let f = SummaryCountField.allCases.first(where: { $0.recommendation == e.individualRecommendation }) { counts[f] += 1 }
    }
    return counts
}

/// Whether a report's block 43 differs from the counts its group's recommendations give. NOB reports never do.
func summaryCountsDiffer(_ e: Evaluation, _ counts: SummaryCounts) -> Bool {
    guard inSummaryGroup(e) else { return false }
    return SummaryCountField.allCases.contains { f in
        let raw = e[keyPath: f.keyPath].trimmed
        let entered: Int? = raw.isEmpty ? 0 : (raw.allSatisfy(\.isASCII) && raw.allSatisfy(\.isNumber) ? Int(raw) : nil)
        return entered != counts[f]
    }
}

extension Evaluation {
    /// Writes the group's tallied counts into block 43; NOB reports are left blank.
    mutating func applySummaryCounts(_ counts: SummaryCounts) {
        guard inSummaryGroup(self) else { return }
        for f in SummaryCountField.allCases { self[keyPath: f.keyPath] = String(counts[f]) }
    }
}

/// Reports in no summary group: those with an NOB promotion recommendation.
func reportsOutsideSummaryGroups(_ all: [Evaluation]) -> [Evaluation] { all.filter { !inSummaryGroup($0) } }

struct SummaryGroup: Hashable, Identifiable {
    /// Stable for the same reports, for selecting a group across edits.
    var key: String
    var id: String { key }
    var reportType: ReportType
    var reportingSenior: ReportingSenior?
    var paygrade: String
    var promotionStatus: String
    var periodEnd: ISODate?
    /// Block 5 as grouped (officers by box; enlisted ACT and FTS together).
    var dutyStatus: String
    /// Officers: competitive category. Enlisted: UIC (block 6).
    var categoryOrUic: String
    var reportKind: EvalType
    var billetSubcategory: String
    /// Reports in the group, highest member trait average first (ungraded last).
    var reports: [Evaluation]
    var stats: SummaryGroupStats
    var counts: SummaryCounts
    var quota: QuotaCheck?

    var title: String { "\(reportType.displayName) \(paygrade)\(promotionStatus.isEmpty ? "" : " \(promotionStatus)")" }

    /// Distinguishing traits after the title: duty status, category/UIC, report kind, billet.
    var traits: [String] {
        [
            dutyStatus,
            reportType == .fitRep || categoryOrUic == "All UICs" ? categoryOrUic : "UIC \(categoryOrUic)",
            reportKind == .regular ? nil : reportKind.displayName,
            billetSubcategory == "NA" ? nil : billetSubcategory,
        ].compactMap { $0 }
    }

    /// Reports whose block 43 doesn't match the tallied counts.
    var differing: [Evaluation] { reports.filter { summaryCountsDiffer($0, counts) } }
}

/// Every summary group in `all`, each report with a promotion recommendation in exactly one. Latest period end first.
func summaryGroups(_ all: [Evaluation], options: SummaryGroupOptions = .init()) -> [SummaryGroup] {
    var assigned = Set<String>()
    var groups: [SummaryGroup] = []
    for e in all where !assigned.contains(e.id) && inSummaryGroup(e) {
        let members = summaryGroupOf(e, in: all, options: options).filter { !assigned.contains($0.id) }
        for x in members { assigned.insert(x.id) }
        let avg = Dictionary(uniqueKeysWithValues: members.map { ($0.id, memberTraitAverage($0)) })
        let reports = members.sorted { a, b in
            let aa = avg[a.id]! ?? -1, bb = avg[b.id]! ?? -1
            if aa != bb { return aa > bb }
            if a.member.lastName != b.member.lastName { return a.member.lastName.localizedCompare(b.member.lastName) == .orderedAscending }
            return a.member.firstName.localizedCompare(b.member.firstName) == .orderedAscending
        }
        groups.append(SummaryGroup(
            key: members.map(\.id).sorted().joined(separator: ","),
            reportType: e.reportType,
            reportingSenior: e.reportingSenior,
            paygrade: paygradeOrRate(e, lookups: options.lookups),
            promotionStatus: norm(e.promotionStatus),
            periodEnd: e.periodEnd,
            dutyStatus: dutyStatusGroup(e),
            categoryOrUic: e.reportType == .fitRep ? competitiveCategory(e)
                : groupsAcrossUICs(e, options.reportingSeniors) ? "All UICs"
                : (norm(e.member.uic).isEmpty ? "No UIC" : norm(e.member.uic)),
            reportKind: e.evalType,
            billetSubcategory: norm(e.billetSubcategory).isEmpty ? "NA" : norm(e.billetSubcategory),
            reports: reports,
            stats: SummaryGroupStats(size: members.count, average: summaryGroupAverage(members)),
            counts: summaryCounts(for: members),
            quota: checkPromotionQuota(members, lookups: options.lookups)
        ))
    }
    return groups.sorted { a, b in
        if (a.periodEnd ?? "") != (b.periodEnd ?? "") { return (a.periodEnd ?? "") > (b.periodEnd ?? "") }
        if a.reportType != b.reportType { return a.reportType.rawValue < b.reportType.rawValue }
        if a.paygrade != b.paygrade { return a.paygrade < b.paygrade }
        return (a.reportingSenior?.last ?? "") < (b.reportingSenior?.last ?? "")
    }
}

/// Other groups of the same reporting senior that differ from `g` only by UIC: what grouping across UICs would merge.
func otherUICGroups(_ g: SummaryGroup, in groups: [SummaryGroup]) -> [SummaryGroup] {
    guard g.reportType != .fitRep, g.categoryOrUic != "All UICs", let rs = g.reportingSenior else { return [] }
    return groups.filter { o in
        o.key != g.key && o.reportType == g.reportType && o.paygrade == g.paygrade && o.dutyStatus == g.dutyStatus
            && o.promotionStatus == g.promotionStatus && o.periodEnd == g.periodEnd && o.reportKind == g.reportKind
            && o.billetSubcategory == g.billetSubcategory && (o.reportingSenior?.isSame(as: rs) ?? false)
    }
}

// MARK: - Early Promote / Must Promote limits (table 1-2)

/// Early Promote + Must Promote combined, percent of the summary group. `.some(nil)` = no limit; `nil` = unknown grade.
private func combinedLimitPercent(_ paygrade: String, ldo: Bool) -> Int?? {
    let g = paygrade.trimmed.uppercased()
    guard g.count == 2, let kind = g.first, "EWO".contains(kind), let n = Int(String(g.last!)) else { return nil }
    switch kind {
    case "E": return n <= 4 ? .some(nil) : n <= 6 ? 60 : n <= 9 ? 50 : nil
    case "W": return n <= 2 ? .some(nil) : n <= 5 ? 50 : nil
    default:
        if n <= 2 { return ldo ? .some(nil) : 0 }
        return n == 3 ? 60 : n == 4 ? 50 : n <= 6 ? 40 : nil
    }
}

struct PromotionLimits: Hashable {
    /// Observed (not NOB) reports in the group: the size the limits are figured on.
    var observed: Int
    var earlyPromote: Int
    /// Most Must Promote allowed with every Early Promote used; nil = no limit.
    var mustPromote: Int?
    var basis: String
}

/// Early Promote and Must Promote maximums for a summary group, or nil where the instruction sets none.
func promotionLimits(paygrade: String, observed: Int, ldo: Bool = false) -> PromotionLimits? {
    guard let pct = combinedLimitPercent(paygrade, ldo: ldo) else { return nil }
    let grade = paygrade.trimmed.uppercased()
    if pct == 0 {
        return PromotionLimits(observed: observed, earlyPromote: 0, mustPromote: 0,
                               basis: "Non-LDO \(grade): Promotable is the highest recommendation allowed")
    }
    func ceilPct(_ p: Int) -> Int { (observed * p + 99) / 100 }
    var earlyPromote = ceilPct(20)
    var mustPromote = pct.map { ceilPct($0) - earlyPromote }
    if observed == 2 {
        earlyPromote = 1
        if let mp = mustPromote { mustPromote = max(mp, 1) }
    }
    let basis = pct == nil
        ? "\(ldo ? "LDO " : "")\(grade): Early Promote 20%, no combined limit"
        : "\(grade): Early Promote 20%, Early + Must Promote \(pct!)%"
    return PromotionLimits(observed: observed, earlyPromote: earlyPromote, mustPromote: mustPromote, basis: basis)
}

struct QuotaCheck: Hashable {
    var limits: PromotionLimits
    var earlyPromote: Int
    var mustPromote: Int
    /// Must Promote allowed with this many Early Promotes used (unused EP add to MP); nil = no limit.
    var mustPromoteAllowed: Int?
    /// Plain-language problems; empty when within limits.
    var problems: [String]
}

/// Checks a summary group's block 42 recommendations against the limits, or nil where none apply.
func checkPromotionQuota(_ group: [Evaluation], lookups: LookupCatalog = .dte) -> QuotaCheck? {
    guard let first = group.first else { return nil }
    let observed = group.filter(inSummaryGroup)
    let paygrade = paygradeOrRate(first, lookups: lookups)
    let ldo = !observed.isEmpty && observed.allSatisfy { $0.member.designator.trimmed.hasPrefix("6") }
    guard let limits = promotionLimits(paygrade: paygrade, observed: observed.count, ldo: ldo) else { return nil }
    let counts = summaryCounts(for: group)
    let ep = counts[.summaryEP], mp = counts[.summaryMP]
    let mpAllowed = limits.mustPromote.map { $0 + max(0, limits.earlyPromote - ep) }
    func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    var problems: [String] = []
    if ep > limits.earlyPromote {
        problems.append(limits.earlyPromote == 0
            ? "Early Promote isn't allowed here; \(plural(ep, "report")) have it."
            : "\(plural(ep, "Early Promote")); at most \(limits.earlyPromote) allowed in a group of \(limits.observed).")
    }
    if let allowed = mpAllowed, mp > allowed {
        problems.append(allowed == 0 && limits.mustPromote == 0 && limits.earlyPromote == 0
            ? "Must Promote isn't allowed here; \(plural(mp, "report")) have it."
            : "\(plural(mp, "Must Promote")); at most \(allowed) allowed with \(plural(min(ep, limits.earlyPromote), "Early Promote")) used.")
    }
    return QuotaCheck(limits: limits, earlyPromote: ep, mustPromote: mp, mustPromoteAllowed: mpAllowed, problems: problems)
}
