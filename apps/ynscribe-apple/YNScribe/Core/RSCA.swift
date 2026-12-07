//
//  RSCA.swift
//  YN Scribe
//
//  Reporting senior cumulative average (packages/core/src/rsca.ts): the average
//  of every member trait average a reporting senior has given in a paygrade,
//  each report counting once (BUPERSINST 1610.10H). YN Scribe only knows what the
//  senior copies in from BUPERS Online, and projects what a summary group does to it.
//

import Foundation

private func normGrade(_ v: String) -> String { v.trimmed.uppercased() }

/// The saved RSCA of `senior` for `paygrade`, or nil when none is saved.
func rscaFor(_ profiles: [ReportingSeniorProfile], senior: ReportingSenior?, paygrade: String) -> RscaEntry? {
    guard let senior, let profile = profiles.first(where: { $0.senior.isSame(as: senior) }) else { return nil }
    return profile.rsca.first { normGrade($0.paygrade) == normGrade(paygrade) }
}

/// Profiles with `senior`'s RSCA for the paygrade replaced, or removed when `entry` is nil. A senior with no saved profile gets one.
func withRsca(_ profiles: [ReportingSeniorProfile], senior: ReportingSenior, paygrade: String, entry: RscaEntry?) -> [ReportingSeniorProfile] {
    let grade = normGrade(paygrade)
    func update(_ p: ReportingSeniorProfile) -> ReportingSeniorProfile {
        var p = p
        var list = p.rsca.filter { normGrade($0.paygrade) != grade }
        if var e = entry { e.paygrade = grade; list.append(e) }
        p.rsca = list.sorted { $0.paygrade < $1.paygrade }
        return p
    }
    if profiles.contains(where: { $0.senior.isSame(as: senior) }) {
        return profiles.map { $0.senior.isSame(as: senior) ? update($0) : $0 }
    }
    return entry == nil ? profiles : profiles + [update(ReportingSeniorProfile(senior: senior))]
}

struct RscaMember: Hashable {
    var evaluationId: String
    var average: Double
    /// Member trait average minus the RSCA before this group: above the RSCA when positive.
    var vsRsca: Double
}

struct RscaPlan: Hashable {
    var before: RscaEntry
    /// Reports that add to the RSCA: those with at least one graded trait.
    var members: [RscaMember]
    var groupMean: Double?
    /// The post summary group (PSG) RSCA, with these reports added.
    var after: Double
    var afterReports: Int
}

/// What adding `reports` (a summary group) does to the RSCA `before`.
func planRsca(_ before: RscaEntry, reports: [Evaluation]) -> RscaPlan {
    let members = reports.compactMap { e in
        memberTraitAverage(e).map { RscaMember(evaluationId: e.id, average: $0, vsRsca: $0 - before.average) }
    }
    let sum = members.reduce(0) { $0 + $1.average }
    let afterReports = before.reports + members.count
    return RscaPlan(
        before: before, members: members,
        groupMean: members.isEmpty ? nil : sum / Double(members.count),
        after: afterReports > 0 ? (before.average * Double(before.reports) + sum) / Double(afterReports) : before.average,
        afterReports: afterReports)
}

/// Summary groups that move the same RSCA as `group` in the same cycle: same senior and paygrade, ending the same day.
func rscaCycleGroups(_ group: SummaryGroup, in groups: [SummaryGroup]) -> [SummaryGroup] {
    guard let rs = group.reportingSenior else { return [group] }
    return groups.filter { g in
        g.key == group.key || ((g.reportingSenior?.isSame(as: rs) ?? false)
            && normGrade(g.paygrade) == normGrade(group.paygrade) && g.periodEnd == group.periodEnd)
    }
}

/// Reports in no summary group (NOB recommendation) that still add to the RSCA because they grade some traits (6-3).
func rscaReportsOutsideGroups(_ group: SummaryGroup, in all: [Evaluation], lookups: LookupCatalog = .dte) -> [Evaluation] {
    guard let rs = group.reportingSenior else { return [] }
    return all.filter { e in
        guard !inSummaryGroup(e), memberTraitAverage(e) != nil, e.periodEnd == group.periodEnd,
              let ers = e.reportingSenior, ers.isSame(as: rs) else { return false }
        let rate = e.member.rate.trimmed
        return normGrade(lookups.paygrade(forRate: rate) ?? rate) == normGrade(group.paygrade)
    }
}

/// The line E5 and E6 EVALs end their comments with (BUPERSINST 1610.10H, encl (2), ch 13).
func rscaCommentLine(_ rsca: Double) -> String { "PSG RSCA: \(String(format: "%.2f", rsca))" }

private func isRscaLine(_ line: String) -> Bool {
    line.range(of: #"^\s*(?:PSG\s+)?RSCA\s*:?\s*\d*(?:\.\d*)?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// Comments with the PSG RSCA as the last line, replacing an RSCA line already there.
func withRscaComment(_ comments: String?, rsca: Double) -> String {
    let text = (comments ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var lines = String(text.reversed().drop(while: \.isWhitespace).reversed()).components(separatedBy: "\n")
    if let last = lines.last, isRscaLine(last) { lines.removeLast() }
    while let last = lines.last, last.isBlank { lines.removeLast() }
    return (lines + [rscaCommentLine(rsca)]).joined(separator: "\n")
}

enum RscaPlacement { case box, comments }

/// Where a report takes the RSCA: CHIEFEVAL block 44, the last comment line of E5/E6 EVALs, or nowhere.
func rscaPlacement(_ e: Evaluation, paygrade: String) -> RscaPlacement? {
    if e.reportType == .chiefEval { return .box }
    let grade = normGrade(paygrade)
    return e.reportType == .eval && (grade == "E5" || grade == "E6") ? .comments : nil
}

/// Whether a report already shows `rsca` where its form takes it.
func showsRsca(_ e: Evaluation, paygrade: String, rsca: Double) -> Bool {
    switch rscaPlacement(e, paygrade: paygrade) {
    case .box: return e.rsca.trimmed == String(format: "%.2f", rsca)
    case .comments:
        let trimmed = String((e.comments ?? "").reversed().drop(while: \.isWhitespace).reversed())
        return trimmed.components(separatedBy: "\n").last.map { $0.replacingOccurrences(of: "\r", with: "") } == rscaCommentLine(rsca)
    case nil: return true
    }
}

extension Evaluation {
    /// Puts `rsca` where the report's form takes it.
    mutating func applyRsca(paygrade: String, rsca value: Double) {
        switch rscaPlacement(self, paygrade: paygrade) {
        case .box: rsca = String(format: "%.2f", value)
        case .comments: comments = withRscaComment(comments, rsca: value)
        case nil: break
        }
    }
}
