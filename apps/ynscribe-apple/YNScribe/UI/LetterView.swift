//
//  LetterView.swift
//  YN Scribe
//
//  Summary letters (NAVPERS 1616/26 summary): the details the reporting senior
//  fills in once (on time, ISIC, contact), saved as summary profiles in the file,
//  and a preview of the letters to print or share.
//

import SwiftUI
import UniformTypeIdentifiers

struct LetterView: View {
    @Binding var document: YNScribeDocument
    /// One letter's key, or nil for every letter in the file.
    var groupKey: String?
    var fileName: String

    @State private var details = SummaryLetterDetails()
    @State private var profileIndex: Int?
    @State private var maskSSN = false
    @State private var output: PdfResult?
    @State private var error: String?
    @State private var exporting = false
    @State private var showDetails = true
    @Environment(\.dismiss) private var dismiss

    private var letters: [SummaryLetter] {
        let all = summaryLetters(document.evaluations, options: .init(reportingSeniors: document.reportingSeniors))
        guard let groupKey else { return all }
        return all.filter { $0.key == groupKey }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                form
                if let error {
                    Label("Couldn't make the letter: \(error)", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red).padding()
                }
                if letters.isEmpty {
                    ContentUnavailableView("No summary letters", systemImage: "doc.text",
                                           description: Text("Summary letters are made from reports with a promotion recommendation and a reporting senior."))
                } else if let output {
                    PDFKitView(data: output.data)
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(groupKey == nil ? "Summary Letters (\(letters.count))" : "Summary Letter")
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
            .task(id: RenderKey(details: details, maskSSN: maskSSN, evaluations: document.evaluations)) { render() }
            .onAppear {
                if let first = document.summaryProfiles.indices.first {
                    profileIndex = first
                    details = SummaryLetterDetails(profile: document.summaryProfiles[first])
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("Letter details", isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("Saved details", selection: profileBinding) {
                            Text("None").tag(Int?.none)
                            ForEach(document.summaryProfiles.indices, id: \.self) { i in
                                Text(document.summaryProfiles[i].profileName).tag(Int?.some(i))
                            }
                        }
                        Spacer()
                        Button(profileIndex == nil ? "Save Details" : "Update Saved", systemImage: "square.and.arrow.down") { saveProfile() }
                            .buttonStyle(.bordered)
                    }
                    Picker("Submitted on time", selection: $details.onTime) {
                        Text("Yes").tag(Bool?.some(true))
                        Text("No").tag(Bool?.some(false))
                        Text("Leave blank").tag(Bool?.none)
                    }
                    .pickerStyle(.segmented)
                    TextField("ISIC address", text: $details.isicAddress, axis: .vertical)
                        .lineLimit(2...4)
                    HStack {
                        TextField("ISIC UIC", text: $details.isicUic)
                            .textInputAutocapitalization(.characters)
                        TextField("Email", text: $details.email)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        TextField("Phone", text: $details.phone)
                            .keyboardType(.phonePad)
                    }
                    Toggle("Mask SSNs (working copy)", isOn: $maskSSN)
                }
                .textFieldStyle(.roundedBorder)
                .padding(.top, 6)
            }
            if let output, !output.overflow.isEmpty {
                Label("Cut off: " + Array(Set(output.overflow)).sorted().joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding()
        .background(.bar)
    }

    private var profileBinding: Binding<Int?> {
        Binding(get: { profileIndex }, set: { i in
            profileIndex = i
            if let i, document.summaryProfiles.indices.contains(i) {
                details = SummaryLetterDetails(profile: document.summaryProfiles[i])
            }
        })
    }

    private func saveProfile() {
        var p = profileIndex.flatMap { document.summaryProfiles.indices.contains($0) ? document.summaryProfiles[$0] : nil } ?? SummaryProfile()
        p.onTimeYes = details.onTime == true
        p.onTimeNo = details.onTime == false
        p.isicAddress = details.isicAddress.nilIfEmpty
        p.isicUic = details.isicUic.trimmed.uppercased().nilIfEmpty
        p.email = details.email.trimmed.nilIfEmpty
        p.phone = details.phone.trimmed.nilIfEmpty
        if let i = profileIndex, document.summaryProfiles.indices.contains(i) {
            document.summaryProfiles[i] = p
        } else {
            let names = Set(document.summaryProfiles.map(\.profileName))
            var name = "Summary", n = 2
            while names.contains(name) { name = "Summary \(n)"; n += 1 }
            p.profileName = name
            document.summaryProfiles.append(p)
            profileIndex = document.summaryProfiles.count - 1
        }
    }

    private var pdfName: String {
        if letters.count == 1, let l = letters.first { return "Summary letter \(l.label).pdf".replacingOccurrences(of: "/", with: "-") }
        return "\(fileName) summary letters.pdf"
    }

    private func render() {
        error = nil
        output = nil
        guard !letters.isEmpty else { return }
        do {
            output = try LetterPDF.render(letters, details: details, maskSSN: maskSSN)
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
    var details: SummaryLetterDetails
    var maskSSN: Bool
    var evaluations: [Evaluation]
}
