//
//  ReportEditor.swift
//  YN Scribe
//
//  Every block of a FITREP, EVAL or CHIEFEVAL, with the validation issues shown
//  at the field they belong to and a summary at the top that jumps to them.
//  Same sections, labels and rules as the web version's report editor.
//

import SwiftUI

private let lookups = LookupCatalog.dte
private let officerRanks = lookups.officerRanks
private let enlistedRates = lookups.enlistedRates
private let promotionStatuses = lookups.promotionStatuses.map { ($0.promotionStatusDn, $0.promotionStatusDn) }
private let pfaValues = lookups.physicalReadinessPickerValues.map { ($0, $0) }
private let billets = lookups.billetSubcategories.map { ($0.billetSubCatDn, $0.billetSubCatDn) }
private let states = lookups.states.map { ($0.stateCd, "\($0.stateCd) — \($0.stateDn)") }

struct ReportEditor: View {
    @Binding var evaluation: Evaluation
    @Binding var document: YNScribeDocument
    var onPrint: () -> Void

    @State private var issuesExpanded: Bool?

    var body: some View {
        let validation = validateEvaluation(evaluation)
        let byField = issuesByField(validation.issues)
        let labels = FormLabels(evaluation.reportType)
        ScrollViewReader { proxy in
            Form {
                IssueSummary(evaluation: evaluation, validation: validation, expanded: $issuesExpanded) { issue in
                    withAnimation { proxy.scrollTo(issueField(issue) ?? "", anchor: .center) }
                }
                reportSection(byField)
                memberSection(byField, labels: labels)
                periodSection(byField)
                readinessSection(byField)
                SeniorSection(evaluation: $evaluation, document: $document, byField: byField)
                dutiesSection(byField, labels: labels)
                counselingSection(labels: labels)
                TraitSection(evaluation: $evaluation, title: labels.traits, byField: byField)
                careerSection(byField, labels: labels)
                Section(labels.comments) {
                    CommentsEditor(evaluation: $evaluation, issues: byField["comments"] ?? [],
                                   summaryGroup: summaryGroupOf(evaluation, in: document.evaluations, options: .init(reportingSeniors: document.reportingSeniors)))
                    TextAreaRow(label: "Notes to self (not printed)", text: $evaluation.userComments.text())
                }
                if let block = labels.qualificationsBlock {
                    Section {
                        TextAreaRow(label: "Qualifications / achievements", text: $evaluation.qualifications.text(), minLines: 4)
                    } header: {
                        Text(block)
                    } footer: {
                        Text("Education, awards, community involvement, etc., during this period.")
                    }
                }
                promotionSection(byField, labels: labels)
                signaturesSection
                regularSeniorSection
                if let source = evaluation.sourceDatabase {
                    Section("Imported From") {
                        Text([source, evaluation.reportID.map { "ReportID \($0)" }, evaluation.parentFolderID.map { "Folder \($0)" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .navigationTitle(evaluation.memberListName.nilIfEmpty ?? "New report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Print / PDF", systemImage: "printer", action: onPrint)
                    .disabled(evaluation.reportType == .unknown)
            }
        }
    }

    // MARK: Sections

    private func reportSection(_ byField: [FieldKey: [ValidationIssue]]) -> some View {
        Section("Report") {
            Picker("Form", selection: $evaluation.reportType) {
                ForEach(ReportType.editable) { t in
                    Text("\(t.displayName) — \(t.formEdition)").tag(t)
                }
                if evaluation.reportType == .unknown { Text("Unknown").tag(ReportType.unknown) }
            }
            FieldRow(label: "Type of report", block: "16–17", fieldKey: "evalType", issues: byField["evalType"] ?? []) {
                Picker("Type of report", selection: Binding<EvalType?>(
                    get: { evaluation.hasSingleEvalType ? evaluation.evalType : nil },
                    set: { if let t = $0 { evaluation.applyEvalType(t) } }
                )) {
                    ForEach(EvalType.allCases) { Text($0.displayName).tag(EvalType?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            FieldRow(label: "Occasion for report", block: "10–13", fieldKey: "occasion", issues: byField["occasion"] ?? []) {
                Toggle("Periodic", isOn: $evaluation.periodic)
                Toggle("Detachment of Individual", isOn: $evaluation.detInd)
                Toggle("Promotion/Frocking", isOn: $evaluation.frocking)
                Toggle("Special", isOn: $evaluation.special)
            }
        }
    }

    private func memberSection(_ byField: [FieldKey: [ValidationIssue]], labels: FormLabels) -> some View {
        Section("Member (Blocks 1–9)") {
            TextRow(label: "Last name", block: "1", fieldKey: "member.lastName", issues: byField["member.lastName"] ?? [],
                    text: $evaluation.member.lastName.text(upper: true), upper: true)
            TextRow(label: "First name", block: "1", fieldKey: "member.firstName", issues: byField["member.firstName"] ?? [],
                    text: $evaluation.member.firstName.text(upper: true), upper: true)
            HStack(alignment: .top) {
                TextRow(label: "MI", block: "1", text: $evaluation.member.middleInitial.text(upper: true, maxLength: 3), upper: true)
                TextRow(label: "Suffix", block: "1", text: $evaluation.member.suffix.text(upper: true, maxLength: 4), upper: true)
            }
            TextRow(label: labels.rate, block: "2", fieldKey: "member.rate", issues: byField["member.rate"] ?? [],
                    text: $evaluation.member.rate.text(upper: true), upper: true,
                    suggestions: evaluation.reportType == .fitRep ? officerRanks : enlistedRates)
            TextRow(label: "Designator", block: "3", fieldKey: "member.designator", issues: byField["member.designator"] ?? [],
                    text: $evaluation.member.designator.text(maxLength: 4), keyboard: .numberPad)
            TextRow(label: "SSN", block: "4", fieldKey: "member.social", issues: byField["member.social"] ?? [],
                    text: $evaluation.member.social.text(maxLength: 11), sensitive: true, keyboard: .numbersAndPunctuation)
            TextRow(label: "DoD ID", text: $evaluation.member.dodId.text(maxLength: 10), sensitive: true, keyboard: .numberPad)
            FieldRow(label: "Duty status", block: "5") {
                Picker("Duty status", selection: $evaluation.member.atType) {
                    Text("None").tag(AtType?.none)
                    ForEach(AtType.allCases) { Text($0.rawValue).tag(AtType?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            TextRow(label: "UIC", block: "6", fieldKey: "member.uic", issues: byField["member.uic"] ?? [],
                    text: $evaluation.member.uic.text(upper: true, maxLength: 5), upper: true)
            TextRow(label: "Ship/Station", block: "7", fieldKey: "command", issues: byField["command"] ?? [],
                    text: $evaluation.command.text(upper: true), upper: true)
            ChoiceRow(label: "Promotion status", block: "8", fieldKey: "promotionStatus", issues: byField["promotionStatus"] ?? [],
                      value: $evaluation.promotionStatus, options: promotionStatuses)
            DateRow(label: "Date reported", block: "9", value: $evaluation.dateReported)
            TextRow(label: "Warfare quals", text: $evaluation.member.warfareQuals.text(upper: true), upper: true)
        }
    }

    private func periodSection(_ byField: [FieldKey: [ValidationIssue]]) -> some View {
        Section("Period of Report (Blocks 14–15)") {
            DateRow(label: "From", block: "14", fieldKey: "periodStart", issues: byField["periodStart"] ?? [], value: $evaluation.periodStart)
            DateRow(label: "To", block: "15", fieldKey: "periodEnd", issues: byField["periodEnd"] ?? [], value: $evaluation.periodEnd,
                    hint: periodEndHint(evaluation).map { "Periodic reports for this grade end \($0)." })
        }
    }

    private func readinessSection(_ byField: [FieldKey: [ValidationIssue]]) -> some View {
        Section("Physical Readiness & Billet (Blocks 20–21)") {
            ChoiceRow(label: "Physical readiness", block: "20", fieldKey: "physicalReadiness", issues: byField["physicalReadiness"] ?? [],
                      value: $evaluation.physicalReadiness, options: pfaValues)
            DateRow(label: "PFA date", value: $evaluation.physicalReadinessDate)
            TextRow(label: "Physical readiness (2nd cycle)", text: $evaluation.physicalReadiness2.text(upper: true), upper: true)
            ChoiceRow(label: "Billet subcategory", block: "21", fieldKey: "billetSubcategory", issues: byField["billetSubcategory"] ?? [],
                      value: $evaluation.billetSubcategory, options: billets)
        }
    }

    private func dutiesSection(_ byField: [FieldKey: [ValidationIssue]], labels: FormLabels) -> some View {
        Section(labels.duties) {
            TextAreaRow(label: "Command employment and command achievements", block: "28", fieldKey: "commandEmploymentAchievements",
                        issues: byField["commandEmploymentAchievements"] ?? [], text: $evaluation.commandEmploymentAchievements.text(), minLines: 3)
            TextRow(label: "Primary duty abbreviation", block: "29", fieldKey: "primaryDutyAbbrev", issues: byField["primaryDutyAbbrev"] ?? [],
                    text: $evaluation.primaryDutyAbbrev.text(upper: true, maxLength: 14), upper: true)
            TextAreaRow(label: labels.collateralDuties, block: "29", text: $evaluation.primaryCollateralDuties.text(), minLines: 3)
            if evaluation.reportType != .eval {
                TextAreaRow(label: "Qualifications", text: $evaluation.qualifications.text())
            }
        }
    }

    private func counselingSection(labels: FormLabels) -> some View {
        Section {
            TextRow(label: "Date counseled", text: $evaluation.dateCounseled.text(upper: true), prompt: "e.g. 25MAR19 or NOT REQ", upper: true)
            TextRow(label: "Counselor", text: $evaluation.counselor.text(upper: true), upper: true)
        } header: {
            Text(labels.counseling)
        } footer: {
            if let help = labels.counselingHelp { Text(help) }
        }
    }

    private func careerSection(_ byField: [FieldKey: [ValidationIssue]], labels: FormLabels) -> some View {
        Section {
            TextRow(label: labels.primaryRecommendation, fieldKey: "primaryRecommendation", issues: byField["primaryRecommendation"] ?? [],
                    text: $evaluation.primaryRecommendation.text(upper: true, maxLength: 20), upper: true)
            TextRow(label: labels.secondaryRecommendation, text: $evaluation.secondaryRecommendation.text(upper: true, maxLength: 20), upper: true)
        } header: {
            Text(labels.career)
        } footer: {
            Text(labels.careerHelp)
        }
    }

    private func promotionSection(_ byField: [FieldKey: [ValidationIssue]], labels: FormLabels) -> some View {
        Section(labels.promotion) {
            FieldRow(label: "Individual promotion recommendation", fieldKey: "individualRecommendation",
                     issues: byField["individualRecommendation"] ?? []) {
                Picker("Individual promotion recommendation", selection: $evaluation.individualRecommendation) {
                    Text("Not set").tag(IndividualRecommendation?.none)
                    ForEach(IndividualRecommendation.allCases) { Text($0.rawValue).tag(IndividualRecommendation?.some($0)) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            FieldRow(label: "Summary group counts", fieldKey: "summary", issues: byField["summary"] ?? []) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        ForEach(SummaryCountField.allCases, id: \.self) { f in
                            Text(f.recommendation.shortName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        ForEach(SummaryCountField.allCases, id: \.self) { f in
                            TextField(f.recommendation.rawValue, text: Binding(
                                get: { evaluation[keyPath: f.keyPath] ?? "" },
                                set: { evaluation[keyPath: f.keyPath] = $0.trimmed.isEmpty ? nil : $0 }))
                                .keyboardType(.numberPad)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
            HStack(alignment: .top) {
                TextRow(label: "Summary rank", text: Binding(
                    get: { evaluation.summaryRank.map(String.init) ?? "" },
                    set: { evaluation.summaryRank = Int($0.trimmed) }), keyboard: .numberPad)
                TextRow(label: "RSCA", text: $evaluation.rsca.text(maxLength: 5), keyboard: .decimalPad)
            }
        }
    }

    private var signaturesSection: some View {
        Section("Signatures & Member Statement") {
            TextRow(label: "Rater", text: $evaluation.rater.text(upper: true), upper: true)
            DateRow(label: "Rater date", value: $evaluation.raterDate)
            TextRow(label: "Senior rater", text: $evaluation.seniorRater.text(upper: true), upper: true)
            DateRow(label: "Senior rater date", value: $evaluation.seniorRaterDate)
            YesNoRow(label: "Retention", yes: $evaluation.retentionYes, no: $evaluation.retentionNo)
            YesNoRow(label: "Member intends to submit a statement", yes: $evaluation.statementYes, no: $evaluation.statementNo)
        }
    }

    private var regularSeniorSection: some View {
        Section("Regular Reporting Senior (Higher)") {
            TextRow(label: "Last name", text: $evaluation.rrsLastName.text(upper: true), upper: true)
            HStack(alignment: .top) {
                TextRow(label: "First initial", text: $evaluation.rrsFirstInitial.text(upper: true, maxLength: 1), upper: true)
                TextRow(label: "MI", text: $evaluation.rrsMiddleInitial.text(upper: true, maxLength: 1), upper: true)
            }
            TextRow(label: "Grade", text: $evaluation.rrsGrade.text(upper: true), upper: true, suggestions: officerRanks)
            TextRow(label: "Command", text: $evaluation.rrsCommand.text(upper: true), upper: true)
            TextRow(label: "UIC", text: $evaluation.rrsUIC.text(upper: true, maxLength: 5), upper: true)
        }
    }
}

// MARK: - Issue summary

private struct IssueSummary: View {
    var evaluation: Evaluation
    var validation: ValidationResult
    @Binding var expanded: Bool?
    var jump: (ValidationIssue) -> Void

    var body: some View {
        let errors = validation.errors, warnings = validation.warnings
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(evaluation.memberListName.nilIfEmpty ?? "New report").font(.title2.weight(.semibold))
                Text("\(evaluation.reportType.displayName) · \(evaluation.reportType.formEdition)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if validation.issues.isEmpty {
                Label("No problems found", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            } else {
                DisclosureGroup(isExpanded: Binding(get: { expanded ?? (!errors.isEmpty && errors.count <= 6) }, set: { expanded = $0 })) {
                    ForEach(errors + warnings) { issue in
                        Button {
                            jump(issue)
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: issue.severity == .error ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(issue.severity == .error ? Color.red : Color.orange)
                                VStack(alignment: .leading) {
                                    Text(issue.field).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(issue.message).foregroundStyle(.primary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } label: {
                    HStack {
                        if !errors.isEmpty { Text("\(errors.count) error\(errors.count == 1 ? "" : "s")").foregroundStyle(.red) }
                        if !warnings.isEmpty { Text("\(warnings.count) warning\(warnings.count == 1 ? "" : "s")").foregroundStyle(.orange) }
                    }
                    .font(.headline)
                }
            }
        } footer: {
            Text("Checks follow the NAVFIT98A lookup lists and BUPERSINST 1610.10. They help catch mistakes but are not an official PES certification.")
        }
    }
}

// MARK: - Reporting senior

private struct SeniorSection: View {
    @Binding var evaluation: Evaluation
    @Binding var document: YNScribeDocument
    var byField: [FieldKey: [ValidationIssue]]

    private var rs: Binding<ReportingSenior> {
        Binding(get: { evaluation.reportingSenior ?? ReportingSenior() }, set: { evaluation.reportingSenior = $0 })
    }

    var body: some View {
        let saved = evaluation.reportingSenior.map { rs in document.reportingSeniors.contains { $0.senior.isSame(as: rs) } } ?? false
        Section {
            HStack {
                Menu {
                    if document.reportingSeniors.isEmpty {
                        Text("No saved reporting seniors yet")
                    }
                    ForEach(document.reportingSeniors) { p in
                        Button(p.senior.label) { evaluation.reportingSenior = p.senior }
                    }
                } label: {
                    Label("Fill from saved", systemImage: "person.crop.circle.badge.checkmark")
                }
                Spacer()
                Button(saved ? "Saved" : "Save as reporting senior", systemImage: saved ? "checkmark" : "square.and.arrow.down") {
                    if let senior = evaluation.reportingSenior {
                        document.reportingSeniors.append(ReportingSeniorProfile(senior: senior))
                    }
                }
                .disabled(evaluation.reportingSenior == nil || saved)
            }
            .buttonStyle(.borderless)
            TextRow(label: "Last name", block: "22", fieldKey: "rs.last", issues: byField["rs.last"] ?? [], text: rs.last.text(upper: true), upper: true)
            HStack(alignment: .top) {
                TextRow(label: "First initial", block: "22", text: rs.first.text(upper: true, maxLength: 1), upper: true)
                TextRow(label: "MI", block: "22", text: rs.middleInitial.text(upper: true, maxLength: 1), upper: true)
            }
            TextRow(label: "Grade", block: "23", fieldKey: "rs.rank", issues: byField["rs.rank"] ?? [], text: rs.rank.text(upper: true), upper: true,
                    suggestions: officerRanks)
            TextRow(label: "Designator", block: "24", text: rs.desig.text(maxLength: 4), keyboard: .numberPad)
            TextRow(label: "Title", block: "25", fieldKey: "rs.title", issues: byField["rs.title"] ?? [], text: rs.title.text(upper: true), upper: true)
            TextRow(label: "UIC", block: "26", fieldKey: "rs.uic", issues: byField["rs.uic"] ?? [], text: rs.uic.text(upper: true, maxLength: 5), upper: true)
            TextRow(label: "SSN", block: "27", fieldKey: "rs.ssn", issues: byField["rs.ssn"] ?? [], text: rs.ssn.text(maxLength: 11), sensitive: true,
                    keyboard: .numbersAndPunctuation)
            SeniorAddressFields(senior: rs, stateIssues: byField["rs.state"] ?? [])
        } header: {
            Text("Reporting Senior (Blocks 22–27, 44)")
        }
    }
}

/// Block 44 address fields, shared by the report editor and saved reporting seniors.
struct SeniorAddressFields: View {
    @Binding var senior: ReportingSenior
    var stateIssues: [ValidationIssue] = []

    var body: some View {
        TextRow(label: "Address line 1", block: "44", text: $senior.address1.text(upper: true), upper: true)
        TextRow(label: "Address line 2", block: "44", text: $senior.address2.text(upper: true), upper: true)
        TextRow(label: "City", block: "44", text: $senior.city.text(upper: true), upper: true)
        HStack(alignment: .top) {
            ChoiceRow(label: "State", block: "44", fieldKey: "rs.state", issues: stateIssues, value: $senior.state, options: states)
            TextRow(label: "ZIP", block: "44", text: $senior.zipCode.text(maxLength: 10), keyboard: .numbersAndPunctuation)
        }
        HStack(alignment: .top) {
            TextRow(label: "Phone", text: $senior.phone.text(), keyboard: .phonePad)
            TextRow(label: "DSN", text: $senior.dsn.text(), keyboard: .phonePad)
        }
        if !senior.address.isBlank && senior.address1.isBlank {
            TextAreaRow(label: "Address (imported, one field)", block: "44", text: $senior.address.text())
        }
    }
}

// MARK: - Traits

private let traitMarks: [(value: Int, label: String, title: String)] = [
    (0, "NOB", "Not observed"),
    (1, "1.0", "Below standards"),
    (2, "2.0", "Progressing"),
    (3, "3.0", "Meets standards"),
    (4, "4.0", "Above standards"),
    (5, "5.0", "Greatly exceeds standards"),
]

private struct TraitSection: View {
    @Binding var evaluation: Evaluation
    var title: String
    var byField: [FieldKey: [ValidationIssue]]

    var body: some View {
        Section {
            IssueList(issues: byField["traits"] ?? []).id("traits")
            ForEach(Array(evaluation.activeTraits.enumerated()), id: \.element) { index, trait in
                TraitRow(evaluation: $evaluation, trait: trait, block: 33 + index, issues: byField["traits.\(trait.rawValue)"] ?? [])
            }
        } header: {
            Text(title)
        }
    }
}

private struct TraitRow: View {
    @Binding var evaluation: Evaluation
    var trait: Trait
    var block: Int
    var issues: [ValidationIssue]

    var body: some View {
        let score = evaluation.traitScores[trait]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(trait.displayName(for: evaluation.reportType)).font(.subheadline.weight(.semibold))
                BlockTag(block: "Block \(block)")
                Spacer()
                Text(trait.accdbColumn).font(.caption.monospaced()).foregroundStyle(.tertiary)
            }
            HStack {
                Picker(trait.displayName(for: evaluation.reportType), selection: Binding<Int?>(
                    get: { score },
                    set: { evaluation.traitScores[trait] = $0 })) {
                    ForEach(traitMarks, id: \.value) { mark in
                        Text(mark.label).tag(Int?.some(mark.value)).accessibilityLabel("\(mark.label), \(mark.title)")
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button("Clear") { evaluation.traitScores[trait] = nil }
                    .buttonStyle(.borderless)
                    .disabled(score == nil)
            }
            if let score, traitMarks.indices.contains(score) {
                Text(traitMarks[score].title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                if let standards = lookups.standardsText(trait, score: score, reportType: evaluation.reportType) {
                    Text(standards).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            IssueList(issues: issues)
        }
        .padding(.vertical, 4)
        .id("traits.\(trait.rawValue)")
    }
}
