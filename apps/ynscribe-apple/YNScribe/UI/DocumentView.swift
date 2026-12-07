//
//  DocumentView.swift
//  YN Scribe
//
//  One `.ynscribe` file: Reports, Summary Groups and Reporting Seniors, as in
//  the web version. Three columns on iPad and Mac; on iPhone, a list with the
//  open item full screen over it.
//

import SwiftUI
import UniformTypeIdentifiers

enum DocumentSection: String, CaseIterable, Identifiable, Hashable {
    case reports, groups, seniors
    var id: String { rawValue }

    var title: String {
        switch self {
        case .reports: "Reports"
        case .groups: "Summary Groups"
        case .seniors: "Reporting Seniors"
        }
    }

    /// For the iPhone's segmented control.
    var shortTitle: String {
        switch self {
        case .reports: "Reports"
        case .groups: "Groups"
        case .seniors: "Seniors"
        }
    }

    var systemImage: String {
        switch self {
        case .reports: "doc.text"
        case .groups: "person.3"
        case .seniors: "person.crop.rectangle.stack"
        }
    }
}

/// What the Print / PDF sheet prints.
enum PrintScope: Hashable {
    case report(String)
    case all
}

struct DocumentView: View {
    @Binding var document: YNScribeDocument
    var fileName: String?

    @State private var section: DocumentSection? = .reports
    @State private var selectedReport: String?
    /// The report picked automatically when the side-by-side layout appeared.
    /// The window can start out regular width on iPhone, so this isn't opened
    /// over the list once it turns compact.
    @State private var autoSelectedReport: String?
    @State private var selectedGroup: String?
    @State private var groupAnchor: String?
    @State private var selectedSenior: String?
    @State private var printScope: PrintScope?
    @State private var showingPrint = false
    @State private var letterRequest: LetterRequest?
    @State private var notice: String?
    @State private var showingImporter = false
    @State private var exportFile: AccDBFile?
    @State private var exportResult: AccDBExportResult?
    @State private var columns = NavigationSplitViewVisibility.all
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if sizeClass == .compact { compactBody } else { splitBody }
        }
        .focusedSceneValue(\.documentActions, actions)
        .modifier(DocumentPresentations(host: self, active: !compactDetailShown))
        .fullScreenCover(isPresented: Binding(get: { compactDetailShown }, set: { if !$0 { closeCompactDetail() } })) {
            // The document window gives this its own back button, which closes it.
            NavigationStack { detail }
            .modifier(DocumentPresentations(host: self, active: true))
        }
        .onChange(of: sizeClass) { _, new in
            if new == .compact, selectedReport != nil, selectedReport == autoSelectedReport { selectedReport = nil }
        }
        .onChange(of: selectedReport) { _, new in
            if new != autoSelectedReport { autoSelectedReport = nil }
        }
    }

    /// iPad and Mac: sidebar, list and detail side by side.
    private var splitBody: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } content: {
            content
        } detail: {
            detail
        }
        .onAppear {
            // Side by side, show the first report. (On iPhone a selection opens
            // it over the list, so nothing is selected there.)
            if selectedReport == nil {
                autoSelectedReport = firstReportId(document.evaluations)
                selectedReport = autoSelectedReport
            }
        }
    }

    /// iPhone. The document window already has a navigation bar (back to the
    /// files, the title, rename) that can't be hidden, and any navigation stack
    /// inside it adds a second bar. So the sections are a segmented control,
    /// the sidebar's actions are a menu in the document's bar, and a report,
    /// group or senior opens full screen over the list.
    private var compactBody: some View {
        // The list runs under the document's bar (so the bar takes its look
        // from the list), with the section picker pinned above it.
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Show", selection: Binding(get: { section ?? .reports }, set: { section = $0 })) {
                    ForEach(DocumentSection.allCases) { s in
                        Text(s.shortTitle).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    Button("Print / PDF…", systemImage: "printer") {
                        printScope = .all
                        showingPrint = true
                    }
                    .disabled(document.evaluations.isEmpty)
                    Button("Summary Letters…", systemImage: "envelope") { letterRequest = LetterRequest(groupKey: nil) }
                        .disabled(document.evaluations.isEmpty)
                    Section("NAVFIT98A") {
                        Button("Import .accdb…", systemImage: "square.and.arrow.down") { showingImporter = true }
                        Button("Export .accdb…", systemImage: "square.and.arrow.up", action: exportAccDB)
                            .disabled(document.evaluations.isEmpty)
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
    }

    /// On iPhone, whether a report, group or senior is open over the list.
    private var compactDetailShown: Bool {
        guard sizeClass == .compact else { return false }
        switch section ?? .reports {
        case .reports: return selectedReport != nil && selectedReport != autoSelectedReport
        case .groups: return selectedGroup != nil
        case .seniors: return selectedSenior != nil
        }
    }

    private func closeCompactDetail() {
        switch section ?? .reports {
        case .reports: selectedReport = nil
        case .groups:
            selectedGroup = nil
            groupAnchor = nil
        case .seniors: selectedSenior = nil
        }
    }

    /// See `DocumentPresentations`.
    fileprivate func presentations<Content: View>(on content: Content, active: Bool) -> some View {
        content
            .sheet(isPresented: Binding(get: { active && showingPrint }, set: { showingPrint = $0 })) {
                PrintView(document: document, scope: printScope ?? .all, fileName: fileName ?? "Untitled")
                    .presentationSizing(.page)
            }
            .sheet(item: Binding(get: { active ? letterRequest : nil }, set: { letterRequest = $0 })) { request in
                LetterView(document: $document, groupKey: request.groupKey, fileName: fileName ?? "Untitled")
                    .presentationSizing(.page)
            }
            .fileImporter(isPresented: Binding(get: { active && showingImporter }, set: { showingImporter = $0 }),
                          allowedContentTypes: [.navfit98a, .navfit98aMDB]) { result in
                switch result {
                case .success(let url): importAccDB(from: url)
                case .failure(let error): notice = error.localizedDescription
                }
            }
            .fileExporter(isPresented: Binding(get: { active && exportFile != nil }, set: { if !$0 { exportFile = nil } }),
                          document: exportFile, contentType: .navfit98a, defaultFilename: fileName ?? "Untitled") { result in
                exportFinished(result)
            }
            .alert("YN Scribe", isPresented: Binding(get: { active && notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) { notice = nil }
            } message: {
                Text(notice ?? "")
            }
    }

    // MARK: Columns

    private var sidebar: some View {
        List(selection: $section) {
            ForEach(DocumentSection.allCases) { s in
                Label {
                    HStack {
                        Text(s.title)
                        Spacer()
                        Text("\(count(s))").foregroundStyle(.secondary).monospacedDigit()
                    }
                } icon: {
                    Image(systemName: s.systemImage)
                }
                .tag(s)
            }
            Section {
                Button {
                    printScope = .all
                    showingPrint = true
                } label: {
                    Label("Print / PDF…", systemImage: "printer")
                }
                .disabled(document.evaluations.isEmpty)
                Button {
                    letterRequest = LetterRequest(groupKey: nil)
                } label: {
                    Label("Summary Letters…", systemImage: "envelope")
                }
                .disabled(document.evaluations.isEmpty)
            }
            Section("NAVFIT98A") {
                Button {
                    showingImporter = true
                } label: {
                    Label("Import .accdb…", systemImage: "square.and.arrow.down")
                }
                .help("Import reports from a NAVFIT98A .accdb database")
                Button(action: exportAccDB) {
                    Label("Export .accdb…", systemImage: "square.and.arrow.up")
                }
                .help("Save the reports as a NAVFIT98A .accdb database")
                .disabled(document.evaluations.isEmpty)
            }
        }
        .navigationTitle(fileName ?? "YN Scribe")
        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
    }

    @ViewBuilder private var content: some View {
        switch section ?? .reports {
        case .reports:
            ReportListView(document: $document, selection: $selectedReport, onNew: newReport, onPrint: printReport)
        case .groups:
            SummaryGroupListView(document: document, selection: groupSelection, onLetter: { letterRequest = LetterRequest(groupKey: $0) })
        case .seniors:
            SeniorListView(document: $document, selection: $selectedSenior)
        }
    }

    @ViewBuilder private var detail: some View {
        switch section ?? .reports {
        case .reports:
            if let id = selectedReport, let binding = evaluationBinding(id) {
                ReportEditor(evaluation: binding, document: $document, onPrint: { printReport(id) })
                    .id(id)
            } else if document.evaluations.isEmpty {
                EmptyDocumentView(onNew: newReport, onImport: { showingImporter = true })
            } else {
                ContentUnavailableView("No Report Selected", systemImage: "doc.text", description: Text("Choose a report, or start a new one."))
            }
        case .groups:
            let groups = summaryGroups(document.evaluations, options: .init(reportingSeniors: document.reportingSeniors))
            if let group = currentGroup(groups) {
                SummaryGroupDetailView(document: $document, group: group, groups: groups,
                                       onOpenReport: openReport, onLetter: { letterRequest = LetterRequest(groupKey: $0) }, onNotice: { notice = $0 })
                    .id(group.key)
            } else {
                ContentUnavailableView("No Summary Groups", systemImage: "person.3",
                                       description: Text("Reports with a promotion recommendation are grouped here as the forms count them."))
            }
        case .seniors:
            if let id = selectedSenior, let i = document.reportingSeniors.firstIndex(where: { $0.id == id }) {
                SeniorDetailView(profile: $document.reportingSeniors[i], evaluations: document.evaluations)
                    .id(id)
            } else {
                ContentUnavailableView("No Reporting Senior Selected", systemImage: "person.crop.rectangle.stack",
                                       description: Text("Save the reporting seniors you use often, then fill blocks 22–27 and 44 of a report in one step."))
            }
        }
    }

    // MARK: Selection

    private func count(_ s: DocumentSection) -> Int {
        switch s {
        case .reports: document.evaluations.count
        case .groups: summaryGroups(document.evaluations, options: .init(reportingSeniors: document.reportingSeniors)).count
        case .seniors: document.reportingSeniors.count
        }
    }

    /// A group's key changes when a report joins or leaves it; then keep showing the group that holds its first report.
    private var groupSelection: Binding<String?> {
        Binding(
            get: { selectedGroup },
            set: { key in
                selectedGroup = key
                let groups = summaryGroups(document.evaluations, options: .init(reportingSeniors: document.reportingSeniors))
                groupAnchor = groups.first { $0.key == key }?.reports.first?.id
            })
    }

    private func currentGroup(_ groups: [SummaryGroup]) -> SummaryGroup? {
        if let key = selectedGroup, let g = groups.first(where: { $0.key == key }) { return g }
        if let anchor = groupAnchor, let g = groups.first(where: { $0.reports.contains { $0.id == anchor } }) { return g }
        return selectedGroup == nil ? nil : groups.first
    }

    private func evaluationBinding(_ id: String) -> Binding<Evaluation>? {
        guard let current = document.evaluations.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { document.evaluations.first { $0.id == id } ?? current },
            set: { new in
                if let i = document.evaluations.firstIndex(where: { $0.id == id }) { document.evaluations[i] = new }
            })
    }

    // MARK: Actions

    private var actions: DocumentActions {
        DocumentActions(
            hasSelection: section == .reports && selectedReport != nil,
            newReport: newReport,
            duplicate: duplicateSelected,
            printPDF: {
                printScope = section == .reports ? selectedReport.map(PrintScope.report) ?? .all : .all
                showingPrint = true
            },
            summaryLetters: { letterRequest = LetterRequest(groupKey: nil) },
            importAccDB: { showingImporter = true },
            exportAccDB: exportAccDB,
            canExport: !document.evaluations.isEmpty)
    }

    // MARK: NAVFIT98A

    /// Reads a NAVFIT98A database and adds its reports, replacing an earlier import of the same file.
    private func importAccDB(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let result = try AccDBImport.read(data, sourceName: url.lastPathComponent)
            document.mergeImport(result)
            section = .reports
            if selectedReport == nil || sizeClass != .compact {
                selectedReport = firstReportId(result.evaluations) ?? selectedReport
            }
            var text = "\(result.sourceName): \(result.messages.joined(separator: ". "))."
            if !result.gaps.isEmpty { text += " Not read: \(result.gaps.joined(separator: " "))" }
            notice = text
        } catch {
            notice = error.localizedDescription
        }
    }

    /// Writes the reports into a new NAVFIT98A database, then asks where to save it.
    private func exportAccDB() {
        do {
            let result = try AccDBExport.export(document)
            exportResult = result
            exportFile = AccDBFile(data: Data(result.bytes))
        } catch {
            notice = error.localizedDescription
        }
    }

    private func exportFinished(_ outcome: Result<URL, Error>) {
        defer { exportResult = nil }
        switch outcome {
        case .success(let url):
            guard let out = exportResult else { return }
            let more = out.notes.count > 3 ? " And \(out.notes.count - 3) more like these." : ""
            let notes = out.notes.isEmpty ? "" : " Note: \(out.notes.prefix(3).joined(separator: " "))\(more)"
            notice = "Exported \(url.lastPathComponent). It has \(out.reports) report(s) for NAVFIT98A. Open it in NAVFIT98A and check the reports before you rely on it. Summary letter profiles aren't exported.\(notes)"
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { notice = error.localizedDescription }
        }
    }

    private func newReport(_ type: ReportType) {
        let e = Evaluation(reportType: type)
        document.evaluations.append(e)
        section = .reports
        selectedReport = e.id
    }

    private func duplicateSelected() {
        guard let id = selectedReport, let source = document.evaluations.first(where: { $0.id == id }) else { return }
        let copy = source.duplicated()
        document.evaluations.append(copy)
        selectedReport = copy.id
        notice = "Duplicated the report. Update the period, marks and comments for the new one."
    }

    private func printReport(_ id: String) {
        printScope = .report(id)
        showingPrint = true
    }

    private func openReport(_ id: String) {
        section = .reports
        selectedReport = id
    }
}

/// The sheets, file pickers and alert a document shows. On iPhone they're
/// attached both to the document and to the full-screen item over it, and
/// only the one in front (`active`) presents.
private struct DocumentPresentations: ViewModifier {
    var host: DocumentView
    var active: Bool

    func body(content: Content) -> some View {
        host.presentations(on: content, active: active)
    }
}

struct LetterRequest: Identifiable {
    var groupKey: String?
    var id: String { groupKey ?? "all" }
}

/// First report in list order (by name), to select after opening a file.
func firstReportId(_ evaluations: [Evaluation]) -> String? {
    evaluations.sorted(by: reportOrder).first?.id
}

/// Report list order: last name, first name, then period end.
func reportOrder(_ a: Evaluation, _ b: Evaluation) -> Bool {
    if a.member.lastName != b.member.lastName { return a.member.lastName.localizedCompare(b.member.lastName) == .orderedAscending }
    if a.member.firstName != b.member.firstName { return a.member.firstName.localizedCompare(b.member.firstName) == .orderedAscending }
    return (a.periodEnd ?? "") < (b.periodEnd ?? "")
}

struct EmptyDocumentView: View {
    var onNew: (ReportType) -> Void
    var onImport: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No Reports Yet", systemImage: "doc.text")
        } description: {
            Text("Start a new report, or import the reports from a NAVFIT98A .accdb database.")
        } actions: {
            HStack {
                ForEach(ReportType.editable) { type in
                    Button("New \(type.displayName)") { onNew(type) }
                        .buttonStyle(.borderedProminent)
                }
            }
            Button("Import NAVFIT98A Database (.accdb)…", action: onImport)
        }
    }
}

// MARK: - NAVFIT98A files

extension UTType {
    /// A NAVFIT98A database (.accdb), declared in YNScribe-Info.plist (UTImportedTypeDeclarations).
    static let navfit98a = UTType(importedAs: "com.microsoft.access.accdb", conformingTo: .data)
    /// An Access 2000–2003 database (.mdb), which the importer also reads.
    static let navfit98aMDB = UTType(importedAs: "com.microsoft.access.mdb", conformingTo: .data)
}

/// An exported `.accdb`, for the save panel.
struct AccDBFile: FileDocument {
    static var readableContentTypes: [UTType] { [.navfit98a] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
