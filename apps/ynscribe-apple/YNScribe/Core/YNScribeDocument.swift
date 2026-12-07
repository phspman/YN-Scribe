//
//  YNScribeDocument.swift
//  YN Scribe
//
//  The `.ynscribe` file (packages/core/src/document.ts): one JSON document
//  holding every report, folder, summary profile and saved reporting senior.
//  The Apple and web versions of YN Scribe read and write the same file.
//  Files saved before the rename (`.navfit`, format "navfit") still open.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// `.ynscribe`, declared in YNScribe-Info.plist (UTExportedTypeDeclarations).
    static let ynScribe = UTType(exportedAs: "com.ynscribe.document", conformingTo: .json)
    /// `.navfit`, from before the rename; declared in UTImportedTypeDeclarations.
    static let legacyNavfit = UTType(importedAs: "com.navfit27.navfit", conformingTo: .json)
}

struct ImportRecord: Codable, Hashable {
    var sourceName: String
    var importedAt: String
    var reports: Int

    init(sourceName: String, importedAt: String, reports: Int) {
        self.sourceName = sourceName
        self.importedAt = importedAt
        self.reports = reports
    }

    private enum K: String, CodingKey { case sourceName, importedAt, reports }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        sourceName = c.lenient(.sourceName) ?? ""
        importedAt = c.lenient(.importedAt) ?? ""
        reports = c.lenient(.reports) ?? 0
    }
}

enum YNScribeDocumentError: LocalizedError {
    case notJSON, notYNScribe, newerVersion(Int)

    var errorDescription: String? {
        switch self {
        case .notJSON: "This file is not a YN Scribe file (it is not valid JSON)."
        case .notYNScribe: "This file is not a YN Scribe file."
        case .newerVersion(let v):
            "This file was saved by a newer version of YN Scribe (file version \(v), this app reads up to \(YNScribeDocument.version)). Use a newer copy of the app."
        }
    }
}

struct YNScribeDocument: Codable, Hashable {
    static let format = "ynscribe"
    /// The format of files saved before the rename, which still open.
    static let legacyFormats: Set<String> = ["navfit"]
    static let version = 1

    var savedAt: String?
    var evaluations: [Evaluation] = []
    var folders: [ReportFolder] = []
    var summaryProfiles: [SummaryProfile] = []
    /// Saved reporting seniors (blocks 22–27, 44) to fill new reports from.
    var reportingSeniors: [ReportingSeniorProfile] = []
    var imports: [ImportRecord] = []

    init() {}

    private enum K: String, CodingKey { case format, version, savedAt, evaluations, folders, summaryProfiles, reportingSeniors, imports }

    /// Lists decode item by item, so one bad entry doesn't lose the rest.
    private struct Lenient<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        guard let format: String = c.lenient(.format), format == Self.format || Self.legacyFormats.contains(format) else { throw YNScribeDocumentError.notYNScribe }
        let v: Int = c.lenient(.version) ?? 0
        if v > Self.version { throw YNScribeDocumentError.newerVersion(v) }
        func list<T: Decodable>(_ key: K) -> [T] {
            ((c.lenient(key) as [Lenient<T>]?) ?? []).compactMap(\.value)
        }
        savedAt = c.lenient(.savedAt)
        evaluations = list(.evaluations)
        folders = list(.folders)
        summaryProfiles = list(.summaryProfiles)
        reportingSeniors = list(.reportingSeniors)
        imports = list(.imports)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(Self.format, forKey: .format)
        try c.encode(Self.version, forKey: .version)
        try c.encode(savedAt, forKey: .savedAt)
        try c.encode(evaluations, forKey: .evaluations)
        try c.encode(folders, forKey: .folders)
        try c.encode(summaryProfiles, forKey: .summaryProfiles)
        try c.encode(reportingSeniors, forKey: .reportingSeniors)
        try c.encode(imports, forKey: .imports)
    }

    /// Reads a `.ynscribe` (or older `.navfit`) file.
    static func parse(_ data: Data) throws -> YNScribeDocument {
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw YNScribeDocumentError.notJSON }
        return try JSONDecoder().decode(YNScribeDocument.self, from: data)
    }

    /// JSON for saving, stamped with `savedAt`.
    func serialized(now: Date = Date()) throws -> Data {
        var out = self
        out.savedAt = isoTimestamp(now)
        // Same text as the web version's serializeDocument: JSON.stringify(doc, null, 2) + "\n".
        return Data((try OrderedJSON.encode(out) + "\n").utf8)
    }
}

// MARK: - SwiftUI document

/// The file a `DocumentGroup` window edits. SwiftUI handles saving, autosave,
/// undo, renaming and the document browser.
struct YNScribeFile: FileDocument {
    static var readableContentTypes: [UTType] { [.ynScribe, .legacyNavfit, .json] }
    static var writableContentTypes: [UTType] { [.ynScribe] }

    var document: YNScribeDocument

    init(document: YNScribeDocument = YNScribeDocument()) {
        self.document = document
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        document = try YNScribeDocument.parse(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try document.serialized())
    }
}
