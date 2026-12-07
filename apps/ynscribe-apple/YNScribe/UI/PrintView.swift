//
//  PrintView.swift
//  YN Scribe
//
//  Preview of the filled NAVPERS forms, with Print, Share and Save to Files.
//

import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PrintView: View {
    var document: YNScribeDocument
    @State var scope: PrintScope
    var fileName: String

    @State private var maskSSN = false
    @State private var output: PdfResult?
    @State private var error: String?
    @State private var exporting = false
    @Environment(\.dismiss) private var dismiss

    private var printable: [Evaluation] { document.evaluations.filter { $0.reportType != .unknown }.sorted(by: reportOrder) }
    private var selected: Evaluation? {
        if case .report(let id) = scope { return document.evaluations.first { $0.id == id } }
        return nil
    }
    private var reports: [Evaluation] { selected.map { [$0] } ?? printable }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                options
                notes
                if let output {
                    PDFKitView(data: output.data)
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
            }
            .navigationTitle("Print / PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Print", systemImage: "printer") { printPDF() }.disabled(output == nil)
                    if let output {
                        ShareLink(item: PDFFile(data: output.data, name: pdfName),
                                  preview: SharePreview(pdfName, image: Image(systemName: "doc.richtext"))) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("Save to Files", systemImage: "folder") { exporting = true }.disabled(output == nil)
                }
            }
            .fileExporter(isPresented: $exporting, document: output.map { PDFDocumentFile(data: $0.data) }, contentType: .pdf,
                          defaultFilename: pdfName) { _ in }
            .task(id: RenderKey(scope: scope, maskSSN: maskSSN)) { render() }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Reports to include", selection: $scope) {
                if let selected, selected.reportType != .unknown {
                    Text("This report").tag(PrintScope.report(selected.id))
                }
                Text("All reports (\(printable.count))").tag(PrintScope.all)
            }
            .pickerStyle(.segmented)
            Toggle("Mask SSNs (working copy)", isOn: $maskSSN)
                .font(.callout)
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder private var notes: some View {
        let skipped = document.evaluations.count - printable.count
        if error != nil || !(output?.overflow.isEmpty ?? true) || (skipped > 0 && scope == .all) {
            VStack(alignment: .leading, spacing: 4) {
                if let error { Label("Couldn't make the PDF: \(error)", systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                if let output, !output.overflow.isEmpty {
                    Label("Text that doesn't fit was cut off. Shorten it before printing the final copy:", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    ForEach(Array(Set(output.overflow)).sorted(), id: \.self) { Text("• \($0)").font(.caption) }
                }
                if skipped > 0 && scope == .all {
                    Text("\(skipped) report\(skipped == 1 ? " has" : "s have") no form type and \(skipped == 1 ? "is" : "are") left out.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private var pdfName: String {
        if reports.count == 1, let e = reports.first {
            return "\(e.reportType.displayName) \(e.member.lastName.trimmed.isEmpty ? "report" : e.member.lastName.trimmed).pdf"
        }
        return "\(fileName) reports.pdf"
    }

    private func render() {
        error = nil
        output = nil
        let all = document.evaluations
        let options = SummaryGroupOptions(reportingSeniors: document.reportingSeniors)
        do {
            output = try FormPDF.render(reports) { e in
                PdfOptions(maskSSN: maskSSN, summaryGroup: summaryGroupStats(e, in: all, options: options))
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func printPDF() {
        guard let output else { return }
        let info = UIPrintInfo.printInfo()
        info.jobName = pdfName
        info.outputType = .grayscale
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = output.data
        controller.present(animated: true)
    }
}

private struct RenderKey: Hashable {
    var scope: PrintScope
    var maskSSN: Bool
}

/// A PDF shared under a file name.
struct PDFFile: Transferable {
    var data: Data
    var name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name)
            try file.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

struct PDFDocumentFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct PDFKitView: UIViewRepresentable {
    var data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .secondarySystemBackground
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != data {
            view.document = PDFKit.PDFDocument(data: data)
        }
    }
}
