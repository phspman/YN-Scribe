//
//  ReportListView.swift
//  YN Scribe
//

import SwiftUI

struct ReportListView: View {
    @Binding var document: YNScribeDocument
    @Binding var selection: String?
    var onNew: (ReportType) -> Void
    var onPrint: (String) -> Void

    @State private var query = ""
    @State private var pendingDelete: Evaluation?

    var body: some View {
        List(selection: $selection) {
            ForEach(rows, id: \.e.id) { row in
                ReportRow(evaluation: row.e, result: row.v)
                    .tag(row.e.id)
                    .contextMenu {
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(row.e) }
                        Button("Print / PDF…", systemImage: "printer") { onPrint(row.e.id) }
                        Divider()
                        Button("Delete…", systemImage: "trash", role: .destructive) { pendingDelete = row.e }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = row.e }
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(row.e) }.tint(.blue)
                    }
            }
            if rows.isEmpty && !query.isEmpty {
                Text("No reports match “\(query)”.").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $query, prompt: "Search \(document.evaluations.count) report\(document.evaluations.count == 1 ? "" : "s")")
        .navigationTitle("Reports")
        .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ForEach(ReportType.editable) { type in
                        Button("New \(type.displayName)") { onNew(type) }
                    }
                } label: {
                    Label("New Report", systemImage: "plus")
                }
            }
        }
        .confirmationDialog(
            "Delete the report for \(pendingDelete?.memberListName.nilIfEmpty ?? "this report")?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { victim in
            Button("Delete Report", role: .destructive) { delete(victim) }
        } message: { _ in
            Text("You can undo this with Undo (⌘Z or shake), or by reverting to an earlier version of the file.")
        }
    }

    private var rows: [(e: Evaluation, v: ValidationResult)] {
        let q = query.trimmed.uppercased()
        return document.evaluations
            .filter { e in
                guard !q.isEmpty else { return true }
                let hay = [e.member.lastName, e.member.firstName, e.member.rate, e.command ?? "", e.reportType.displayName]
                    .joined(separator: " ").uppercased()
                return hay.contains(q)
            }
            .sorted(by: reportOrder)
            .map { ($0, validateEvaluation($0)) }
    }

    private func duplicate(_ e: Evaluation) {
        let copy = e.duplicated()
        document.evaluations.append(copy)
        selection = copy.id
    }

    private func delete(_ victim: Evaluation) {
        let rest = document.evaluations.filter { $0.id != victim.id }
        document.evaluations = rest
        if selection == victim.id { selection = firstReportId(rest) }
    }
}

private struct ReportRow: View {
    var evaluation: Evaluation
    var result: ValidationResult

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(evaluation.memberListName.nilIfEmpty ?? "(no name)")
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            StatusBadge(errors: result.errors.count, warnings: result.warnings.count)
        }
    }

    private var subtitle: String {
        [evaluation.member.rate.nilIfEmpty, evaluation.reportType.displayName,
         evaluation.periodEnd.map { "to \(formatNavyDate($0))" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
