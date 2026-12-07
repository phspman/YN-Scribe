//
//  SummaryGroupsView.swift
//  YN Scribe
//
//  Reports grouped into summary groups as BUPERSINST 1610.10H tables 1-3 and
//  1-4 define them, with block 43 counts, Early/Must Promote limits and RSCA
//  planning. Same as the web version's Summary Groups view.
//

import SwiftUI

private func groupMemberName(_ e: Evaluation) -> String { e.memberListName.nilIfEmpty ?? "(no name)" }

private func signed(_ n: Double) -> String {
    (n >= 0.005 ? "+" : n <= -0.005 ? "−" : "±") + String(format: "%.2f", abs(n))
}

struct SummaryGroupListView: View {
    var document: YNScribeDocument
    @Binding var selection: String?
    var onLetter: (String?) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let options = SummaryGroupOptions(reportingSeniors: document.reportingSeniors)
        let groups = summaryGroups(document.evaluations, options: options)
        let outside = reportsOutsideSummaryGroups(document.evaluations)
        let nob = nobLetters(document.evaluations, options: options)
        List(selection: $selection) {
            Section {
                ForEach(groups) { g in
                    GroupRow(group: g).tag(g.key)
                }
            } footer: {
                Text("Reports that share form, paygrade, duty status, competitive category (officers) or UIC (enlisted), promotion status, period end, type of report, billet subcategory and reporting senior. Latest first.")
            }
            if !outside.isEmpty {
                Section {
                    ForEach(nob) { l in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(l.reportingSenior?.label ?? "No reporting senior").lineLimit(1)
                                Text([l.periodEnd.map { "to \(formatNavyDate($0))" } ?? "no period end",
                                      "\(l.reports.count) report\(l.reports.count == 1 ? "" : "s")"].joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Letter…") { onLetter(l.key) }.buttonStyle(.bordered)
                        }
                        .selectionDisabled()
                    }
                } header: {
                    Text("NOB recommendations")
                } footer: {
                    Text("\(outside.count) report\(outside.count == 1 ? " has" : "s have") an NOB promotion recommendation and \(outside.count == 1 ? "is" : "are") in no summary group. Each reporting senior and end date gets its own letter.")
                }
            }
        }
        .navigationTitle("Summary Groups")
        .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("All Summary Letters", systemImage: "envelope") { onLetter(nil) }
                    .disabled(groups.isEmpty && outside.isEmpty)
            }
        }
        .onAppear {
            // Side by side, show the first group; on iPhone a selection would open it over the list.
            if selection == nil, sizeClass == .regular { selection = groups.first?.key }
        }
    }
}

private struct GroupRow: View {
    var group: SummaryGroup

    var body: some View {
        let off = group.differing.count
        let over = group.quota?.problems.count ?? 0
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title).font(.headline)
                Text(([group.periodEnd.map { "to \(formatNavyDate($0))" } ?? "no period end"] + group.traits
                      + [group.reportingSenior?.label ?? "no reporting senior", "\(group.stats.size) report\(group.stats.size == 1 ? "" : "s")"])
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            if over > 0 {
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red).accessibilityLabel(group.quota!.problems.joined(separator: " "))
            } else if off > 0 {
                StatusBadge(errors: 0, warnings: off).accessibilityLabel("Block 43 differs on \(off) report(s)")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Block 43 matches")
            }
        }
    }
}

struct SummaryGroupDetailView: View {
    @Binding var document: YNScribeDocument
    var group: SummaryGroup
    var groups: [SummaryGroup]
    var onOpenReport: (String) -> Void
    var onLetter: (String?) -> Void
    var onNotice: (String) -> Void

    var body: some View {
        let g = group
        let off = g.differing
        let rsca = rscaFor(document.reportingSeniors, senior: g.reportingSenior, paygrade: g.paygrade)
        let cycle = rscaCycleGroups(g, in: groups)
        let outside = rscaReportsOutsideGroups(g, in: document.evaluations)
        let plan = rsca.map { planRsca($0, reports: g.reports) }
        // Other groups of this senior in this paygrade ending the same day move the same RSCA, and so do
        // their reports with an NOB recommendation that grade some traits.
        let cyclePlan = rsca.flatMap { r in cycle.count > 1 || !outside.isEmpty ? planRsca(r, reports: cycle.flatMap(\.reports) + outside) : nil }
        let otherUICs = otherUICGroups(g, in: groups)
        let missingRec = g.reports.filter { $0.individualRecommendation == nil }.count

        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(g.title).font(.title2.weight(.semibold))
                    Text(([g.periodEnd.map { "Period ending \(formatNavyDate($0))" } ?? "No period end"] + g.traits
                          + [g.reportingSenior?.label ?? "No reporting senior"]).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if !otherUICs.isEmpty, let rs = g.reportingSenior {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This reporting senior also has \(otherUICs.reduce(0) { $0 + $1.stats.size }) report(s) like these under \(otherUICs.map { "UIC \($0.categoryOrUic)" }.joined(separator: ", ")). A reporting senior with more than one UIC may group all their enlisted reports together.")
                            .font(.callout)
                        Button("Group Across UICs") { groupAcrossUICs(rs) }.buttonStyle(.bordered)
                    }
                }
            }

            Section {
                TileGrid(minimum: 110) {
                    StatTile(label: "Reports", value: "\(g.stats.size)")
                    StatTile(label: "Summary group average", value: formatAverage(g.stats.average))
                    ForEach(SummaryCountField.allCases, id: \.self) { f in
                        StatTile(label: f.recommendation.rawValue, value: "\(g.counts[f])")
                    }
                }
                if !off.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Block 43 on \(off.count) report\(off.count == 1 ? "" : "s") doesn't match these counts. If some of the group's reports are in another file, the entered counts may be right.")
                            .font(.callout)
                        Button("Fill Block 43 on \(off.count) Report\(off.count == 1 ? "" : "s")") { fillCounts(off.map(\.id), g.counts) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } header: {
                Text("Summary group")
            } footer: {
                Text("Counts are tallied from the promotion recommendation (block 42) of the reports in this file. Reports with an NOB recommendation are in no summary group and leave block 43 blank." + (missingRec > 0 ? " \(missingRec) report(s) have no recommendation yet." : ""))
            }

            if let q = g.quota { QuotaSection(quota: q) }

            if let rs = g.reportingSenior {
                RscaSection(group: g, entry: rsca, plan: plan, cycle: cycle, outside: outside.count, cyclePlan: cyclePlan,
                            onSave: { entry in document.reportingSeniors = withRsca(document.reportingSeniors, senior: rs, paygrade: g.paygrade, entry: entry) },
                            onFill: { ids, value in fillRsca(ids, paygrade: g.paygrade, value: value) })
                    .id(g.key)
            }

            Section {
                let vsRsca: [String: Double]? = plan.flatMap { p in
                    p.before.reports > 0 ? Dictionary(uniqueKeysWithValues: p.members.map { ($0.evaluationId, $0.vsRsca) }) : nil
                }
                let ranks = rankNumbers(g.reports)
                ForEach(g.reports) { r in
                    Button {
                        onOpenReport(r.id)
                    } label: {
                        GroupReportRow(report: r, rank: ranks[r.id], vsRsca: vsRsca.map { $0[r.id] }, differs: off.contains { $0.id == r.id })
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Reports by member trait average")
            } footer: {
                Text("Block 43 shows the entered counts as SP/Prog/Prom/MP/EP where they differ. Tap a report to open it.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(g.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Summary Letter", systemImage: "envelope") { onLetter(g.key) }
            }
        }
    }

    private func rankNumbers(_ reports: [Evaluation]) -> [String: Int] {
        var rank = 0, out: [String: Int] = [:]
        for r in reports where memberTraitAverage(r) != nil {
            rank += 1
            out[r.id] = rank
        }
        return out
    }

    private func fillCounts(_ ids: [String], _ counts: SummaryCounts) {
        let set = Set(ids)
        for i in document.evaluations.indices where set.contains(document.evaluations[i].id) {
            document.evaluations[i].applySummaryCounts(counts)
        }
        onNotice("Filled block 43 on \(ids.count) report(s).")
    }

    private func fillRsca(_ ids: [String], paygrade: String, value: Double) {
        let set = Set(ids)
        for i in document.evaluations.indices where set.contains(document.evaluations[i].id) {
            document.evaluations[i].applyRsca(paygrade: paygrade, rsca: value)
        }
        onNotice("Put the PSG RSCA (\(String(format: "%.2f", value))) on \(ids.count) report(s).")
    }

    private func groupAcrossUICs(_ senior: ReportingSenior) {
        if document.reportingSeniors.contains(where: { $0.senior.isSame(as: senior) }) {
            for i in document.reportingSeniors.indices where document.reportingSeniors[i].senior.isSame(as: senior) {
                document.reportingSeniors[i].groupEnlistedAcrossUICs = true
            }
        } else {
            var p = ReportingSeniorProfile(senior: senior)
            p.groupEnlistedAcrossUICs = true
            document.reportingSeniors.append(p)
        }
        onNotice("\(senior.label): enlisted reports are now grouped across UICs. Change this under Reporting Seniors.")
    }
}

private struct GroupReportRow: View {
    var report: Evaluation
    var rank: Int?
    /// nil: no RSCA column; .some(nil): this report has no average.
    var vsRsca: Double??
    var differs: Bool

    var body: some View {
        let avg = memberTraitAverage(report)
        HStack(spacing: 12) {
            Text(rank.map(String.init) ?? "—")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(groupMemberName(report)).font(.body.weight(.medium))
                HStack(spacing: 6) {
                    Text(report.member.rate)
                    if let rec = report.individualRecommendation {
                        Text(rec.rawValue)
                    } else {
                        Text("No recommendation").foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(avg.map(formatAverage) ?? "—").font(.body.monospacedDigit().weight(.semibold))
                if let vs = vsRsca {
                    Text(vs.map(signed) ?? "—").font(.caption.monospacedDigit())
                        .foregroundStyle((vs ?? 0) > 0.005 ? Color.green : (vs ?? 0) < -0.005 ? Color.red : Color.secondary)
                        .accessibilityLabel("versus RSCA \(vs.map(signed) ?? "none")")
                }
            }
            Group {
                if differs {
                    Text(SummaryCountField.allCases.map { report[keyPath: $0.keyPath].trimmed.nilIfEmpty ?? "0" }.joined(separator: "/"))
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                        .accessibilityLabel("Block 43 differs")
                } else {
                    Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("Block 43 matches")
                }
            }
            .frame(minWidth: 60, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

private struct QuotaSection: View {
    var quota: QuotaCheck

    var body: some View {
        let q = quota
        Section {
            HStack(spacing: 8) {
                StatTile(label: "Early Promote used / allowed", value: "\(q.earlyPromote) / \(q.limits.earlyPromote)", over: q.earlyPromote > q.limits.earlyPromote)
                StatTile(label: "Must Promote used / allowed", value: "\(q.mustPromote) / \(q.mustPromoteAllowed.map(String.init) ?? "no limit")",
                         over: q.mustPromoteAllowed.map { q.mustPromote > $0 } ?? false)
            }
            ForEach(q.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            Text("Early Promote and Must Promote limits")
        } footer: {
            Text("\(q.limits.basis), figured on the group's \(q.limits.observed) report\(q.limits.observed == 1 ? "" : "s") and rounded up. Each Early Promote not used allows one more Must Promote; a group of two may have one of each. Source: BUPERSINST 1610.10H, table 1-2.")
        }
    }
}

/// The reporting senior's RSCA for this paygrade, entered from BUPERS Online, and what this group does to it.
private struct RscaSection: View {
    var group: SummaryGroup
    var entry: RscaEntry?
    var plan: RscaPlan?
    var cycle: [SummaryGroup]
    var outside: Int
    var cyclePlan: RscaPlan?
    var onSave: (RscaEntry?) -> Void
    var onFill: ([String], Double) -> Void

    @State private var editing = false
    @State private var average = ""
    @State private var reports = ""
    @State private var asOf: ISODate?

    var body: some View {
        let g = group
        Section {
            if let entry, let plan, !editing {
                let psg = (cyclePlan ?? plan).after
                let placeable = g.reports.filter { rscaPlacement($0, paygrade: g.paygrade) != nil }
                let pending = placeable.filter { !showsRsca($0, paygrade: g.paygrade, rsca: psg) }
                TileGrid(minimum: 150) {
                    StatTile(label: "RSCA now, \(entry.reports) report\(entry.reports == 1 ? "" : "s")\(entry.asOf.map { " (\(formatNavyDate($0)))" } ?? "")",
                             value: entry.reports > 0 ? formatAverage(entry.average) : "—")
                    StatTile(label: "This group's mean, \(plan.members.count) report\(plan.members.count == 1 ? "" : "s")",
                             value: plan.groupMean.map(formatAverage) ?? "—")
                    StatTile(label: "After this group, \(plan.afterReports) reports", value: formatAverage(plan.after))
                    if let cyclePlan {
                        let parts = ["\(cycle.count) group\(cycle.count == 1 ? "" : "s")", outside > 0 ? "\(outside) NOB recommendation\(outside == 1 ? "" : "s")" : nil]
                        StatTile(label: "After every \(g.paygrade) report ending \(formatNavyDate(g.periodEnd)) (\(parts.compactMap { $0 }.joined(separator: ", "))), \(cyclePlan.afterReports) reports",
                                 value: formatAverage(cyclePlan.after))
                    }
                    if entry.reports > 0 {
                        StatTile(label: "Change", value: signed((cyclePlan ?? plan).after - entry.average))
                    }
                }
                if !placeable.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(pending.isEmpty
                             ? "Every report shows the PSG RSCA, \(formatAverage(psg))."
                             : "\(pending.count) report\(pending.count == 1 ? " doesn't" : "s don't") show the PSG RSCA, \(formatAverage(psg))\(g.reportType == .chiefEval ? ", in block 44" : ", as the last line of the comments").")
                            .font(.callout)
                        if !pending.isEmpty {
                            Button("Put It on \(pending.count) Report\(pending.count == 1 ? "" : "s")") { onFill(pending.map(\.id), psg) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                HStack {
                    Button("Change RSCA") {
                        average = entry.reports > 0 ? String(format: "%.2f", entry.average) : ""
                        reports = String(entry.reports)
                        asOf = entry.asOf
                        editing = true
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { onSave(nil) }
                }
                .buttonStyle(.borderless)
            } else {
                form
            }
        } header: {
            Text("Reporting senior cumulative average (\(g.paygrade))")
        } footer: {
            Text(footer)
        }
    }

    private var count: Int? { Int(reports.trimmed) }
    private var avg: Double? { Double(average.trimmed) }
    private var canSave: Bool {
        guard let count, count >= 0 else { return false }
        return count == 0 || (avg.map { (1...5).contains($0) } ?? false)
    }

    @ViewBuilder private var form: some View {
        Text("Copy the reporting senior's current \(group.paygrade) RSCA and the number of reports behind it from their BUPERS Online summary (0 reports if these are their first). YN Scribe keeps it with the reporting senior and shows where this group leaves it.")
            .font(.callout)
        HStack(alignment: .top) {
            TextRow(label: "RSCA", text: $average, prompt: "3.85", keyboard: .decimalPad)
            TextRow(label: "Reports", text: $reports, prompt: "24", keyboard: .numberPad)
        }
        DateRow(label: "As of", value: $asOf)
        if !canSave && !reports.trimmed.isEmpty {
            Text(count.map { $0 >= 0 } ?? false ? "Enter the RSCA, from 1.00 to 5.00." : "Reports must be a whole number.")
                .font(.caption).foregroundStyle(.orange)
        }
        HStack {
            Button("Save RSCA") {
                guard canSave, let count else { return }
                onSave(RscaEntry(paygrade: group.paygrade, average: count == 0 ? 0 : (avg ?? 0), reports: count, asOf: asOf))
                editing = false
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSave)
            if entry != nil {
                Button("Cancel") { editing = false }.buttonStyle(.bordered)
            }
        }
    }

    private var footer: String {
        guard entry != nil, !editing else { return "Source: BUPERSINST 1610.10H." }
        var s = "The RSCA is the average of every member trait average the reporting senior has given in this paygrade, each report counting once; reports with no graded trait don't count. Above zero in the list means above the current RSCA."
        if cycle.count > 1 { s += " The reporting senior has other groups in this paygrade ending the same day; all of them move the same RSCA." }
        if outside > 0 { s += " Reports with an NOB recommendation that grade some traits are in no summary group but still count toward the RSCA (6-3)." }
        if cyclePlan != nil { s += " The reports take the RSCA after all of them." }
        if group.reportType == .eval && (group.paygrade == "E5" || group.paygrade == "E6") {
            s += " E5 and E6 EVALs must end their comments (block 43) with the post summary group (PSG) RSCA."
        }
        if group.reportType == .chiefEval {
            s += " YN Scribe puts the PSG RSCA in the CHIEFEVAL's RSCA box (block 44); the instruction doesn't say whether that box takes it before or after the group."
        }
        return s + " Source: BUPERSINST 1610.10H."
    }
}
