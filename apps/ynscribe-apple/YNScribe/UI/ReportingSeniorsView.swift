//
//  ReportingSeniorsView.swift
//  YN Scribe
//
//  Saved reporting seniors (blocks 22–27, 44) that reports can be filled from,
//  with their RSCA per paygrade and the choice to group enlisted reports across UICs.
//

import SwiftUI

struct SeniorListView: View {
    @Binding var document: YNScribeDocument
    @Binding var selection: String?
    @State private var pendingRemove: ReportingSeniorProfile?

    var body: some View {
        List(selection: $selection) {
            ForEach(document.reportingSeniors) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.senior.label).font(.headline).lineLimit(1)
                    Text([p.senior.uic.nilIfBlank, "used on \(usedOn(p.senior)) report(s)"].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .tag(p.id)
                .contextMenu {
                    Button("Remove…", systemImage: "trash", role: .destructive) { pendingRemove = p }
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) { pendingRemove = p }
                }
            }
            if document.reportingSeniors.isEmpty {
                Text("None saved yet. Use “Save as reporting senior” in a report, or add one here.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Reporting Seniors")
        .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Reporting Senior", systemImage: "plus") {
                    let p = ReportingSeniorProfile()
                    document.reportingSeniors.append(p)
                    selection = p.id
                }
            }
        }
        .confirmationDialog(
            "Remove \(pendingRemove?.senior.label ?? "") from saved reporting seniors?",
            isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemove
        ) { p in
            Button("Remove", role: .destructive) {
                document.reportingSeniors.removeAll { $0.id == p.id }
                if selection == p.id { selection = document.reportingSeniors.first?.id }
            }
        } message: { p in
            Text("Reports that already use them are not changed." + (p.rsca.isEmpty ? "" : " Their saved RSCA\(p.rsca.count == 1 ? "" : "s") (\(p.rsca.map(\.paygrade).joined(separator: ", "))) will be removed too."))
        }
    }

    private func usedOn(_ senior: ReportingSenior) -> Int {
        document.evaluations.filter { $0.reportingSenior?.isSame(as: senior) ?? false }.count
    }
}

struct SeniorDetailView: View {
    @Binding var profile: ReportingSeniorProfile
    var evaluations: [Evaluation]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.senior.label).font(.title2.weight(.semibold))
                    Text("Saved reporting senior. Fill a report from it in the report's Reporting Senior section.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section("Reporting Senior (Blocks 22–27)") {
                TextRow(label: "Last name", block: "22", text: $profile.senior.last.text(upper: true), upper: true)
                HStack(alignment: .top) {
                    TextRow(label: "First initial", block: "22", text: $profile.senior.first.text(upper: true, maxLength: 1), upper: true)
                    TextRow(label: "MI", block: "22", text: $profile.senior.middleInitial.text(upper: true, maxLength: 1), upper: true)
                }
                TextRow(label: "Grade", block: "23", text: $profile.senior.rank.text(upper: true), upper: true, suggestions: LookupCatalog.dte.officerRanks)
                TextRow(label: "Designator", block: "24", text: $profile.senior.desig.text(maxLength: 4), keyboard: .numberPad)
                TextRow(label: "Title", block: "25", text: $profile.senior.title.text(upper: true), upper: true)
                TextRow(label: "UIC", block: "26", text: $profile.senior.uic.text(upper: true, maxLength: 5), upper: true)
                TextRow(label: "SSN", block: "27", text: $profile.senior.ssn.text(maxLength: 11), sensitive: true, keyboard: .numbersAndPunctuation)
            }
            Section("Address (Block 44)") {
                SeniorAddressFields(senior: $profile.senior)
            }
            Section {
                Toggle("Group my enlisted reports together across UICs", isOn: $profile.groupEnlistedAcrossUICs)
            } header: {
                Text("Summary Groups")
            } footer: {
                Text("Enlisted reports are grouped by UIC (block 6). A reporting senior with more than one UIC may group all their enlisted reports together instead (BUPERSINST 1610.10H, table 1-4). Officer reports are never grouped by UIC.")
            }
            Section {
                if profile.rsca.isEmpty {
                    Text("None saved yet. Add one from a summary group of this reporting senior.").foregroundStyle(.secondary)
                }
                ForEach(profile.rsca, id: \.paygrade) { r in
                    HStack {
                        Text(r.paygrade).font(.body.weight(.semibold)).frame(minWidth: 40, alignment: .leading)
                        Text(r.reports > 0 ? String(format: "%.2f", r.average) : "—").monospacedDigit()
                        Text("\(r.reports) report\(r.reports == 1 ? "" : "s")").foregroundStyle(.secondary)
                        Spacer()
                        Text(r.asOf.map { "as of \(formatNavyDate($0))" } ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { profile.rsca.removeAll { $0.paygrade == r.paygrade } }
                    }
                    .contextMenu {
                        Button("Remove", role: .destructive) { profile.rsca.removeAll { $0.paygrade == r.paygrade } }
                    }
                }
            } header: {
                Text("Cumulative averages (RSCA)")
            } footer: {
                Text("Entered from BUPERS Online in Summary Groups, one per paygrade, to plan each summary group against.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(profile.senior.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Optional where Wrapped == String {
    var nilIfBlank: String? { isBlank ? nil : self }
}
