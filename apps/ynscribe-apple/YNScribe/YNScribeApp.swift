//
//  YNScribeApp.swift
//  YN Scribe
//
//  YN Scribe for iPhone, iPad and Mac (the iPad app, Designed for iPad, on Apple silicon Macs).
//  Each window edits one `.ynscribe` file, the same file the web version opens.
//

import SwiftUI

@main
struct YNScribeApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: YNScribeFile()) { file in
            DocumentView(document: file.$document.document, fileName: file.fileURL?.deletingPathExtension().lastPathComponent)
        }
        .commands {
            YNScribeCommands()
        }
    }
}

/// Menu bar commands (Mac and iPad with a keyboard). They act on the front window through focused values.
struct YNScribeCommands: Commands {
    @FocusedValue(\.documentActions) private var actions

    var body: some Commands {
        CommandGroup(after: .importExport) {
            Button("Import NAVFIT98A Database…") { actions?.importAccDB() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Export NAVFIT98A Database…") { actions?.exportAccDB() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(actions?.canExport != true)
        }
        CommandMenu("Report") {
            ForEach(ReportType.editable) { type in
                Button("New \(type.displayName)") { actions?.newReport(type) }
                    .keyboardShortcut(type == .fitRep ? "1" : type == .eval ? "2" : "3", modifiers: [.command, .option])
            }
            .disabled(actions == nil)
            Divider()
            Button("Duplicate Report") { actions?.duplicate() }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(actions?.hasSelection != true)
            Divider()
            Button("Print / PDF…") { actions?.printPDF() }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(actions == nil)
            Button("Summary Letters…") { actions?.summaryLetters() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
    }
}

struct DocumentActions {
    var hasSelection: Bool
    var newReport: (ReportType) -> Void
    var duplicate: () -> Void
    var printPDF: () -> Void
    var summaryLetters: () -> Void
    var importAccDB: () -> Void
    var exportAccDB: () -> Void
    var canExport: Bool
}

extension FocusedValues {
    @Entry var documentActions: DocumentActions?
}
