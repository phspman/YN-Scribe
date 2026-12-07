//
//  Comments.swift
//  YN Scribe
//
//  Performance comments (FITREP block 41, EVAL block 43, CHIEFEVAL block 40):
//  how many lines and columns the printed block holds, how text wraps into it,
//  and centering a line in it (packages/core/src/comments.ts). The PDF and the
//  editor both use these, so what the editor counts is what prints.
//

import Foundation

/// Text as it prints: common typography mapped to plain characters, tabs to
/// four spaces, anything outside printable Latin-1 dropped.
func printable(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for u in s.unicodeScalars {
        switch u {
        case "\u{2018}", "\u{2019}", "\u{02BC}": out.append("'")
        case "\u{201C}", "\u{201D}": out.append("\"")
        case "\u{2013}", "\u{2014}": out.append("-")
        case "\u{2026}": out.append(contentsOf: "...".unicodeScalars)
        case "\u{00A0}": out.append(" ")
        case "\t": out.append(contentsOf: "    ".unicodeScalars)
        case "\n": out.append(u)
        default:
            if (0x20...0x7E).contains(u.value) || (0xA1...0xFF).contains(u.value) { out.append(u) }
        }
    }
    return String(out)
}

/// NAVFIT98A's "10 POINT" (the default) sets 92 Courier columns a line, "12 POINT" sets 77.
func commentsPitch(_ pitch: String?) -> (size: Int, columns: Int) {
    (pitch ?? "").contains("12") ? (12, 77) : (10, 92)
}

/// Comment lines are 12 points apart (6 lines per inch) at either pitch.
let commentsLeading: Double = 12

struct CommentsLayout: Hashable {
    /// The form block, e.g. "Block 41".
    var block: String
    var size: Int
    var columns: Int
    /// Lines the block holds.
    var lines: Int
    /// Baseline of the first line and the lowest one allowed (PDF points).
    var top: Double
    var bottom: Double
}

/// The comments box of this report's form at this pitch; nil for a report type with no form.
func commentsLayout(_ reportType: ReportType, pitch: String?) -> CommentsLayout? {
    let box: (block: String, labelBaseline: Double, bottom: Double)
    switch reportType {
    case .fitRep: box = ("Block 41", 452.9, 229)
    case .eval: box = ("Block 43", 467.3, 270)
    case .chiefEval: box = ("Block 40", 371.4, 280)
    case .unknown: return nil
    }
    let (size, columns) = commentsPitch(pitch)
    let top = box.labelBaseline - 2 - Double(size)
    return CommentsLayout(block: box.block, size: size, columns: columns,
                          lines: Int(((top - box.bottom) / commentsLeading).rounded(.down)) + 1, top: top, bottom: box.bottom)
}

/// Wraps comments into printed lines of at most `columns` characters the way a
/// text box does: explicit line breaks are kept, lines break at the last space
/// that fits, and spaces are kept as typed (so indents and centering survive),
/// except those at a break, which fall away. A word longer than a line is cut.
/// Trailing blank lines are dropped.
func wrapComments(_ text: String, columns: Int) -> [String] {
    var out: [String] = []
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        .replacingOccurrences(of: "\t", with: "    ")
    for paragraph in normalized.components(separatedBy: "\n") {
        var rest = Array(paragraph)
        while rest.count > columns {
            // Last space at or before index `columns`.
            var space = -1
            var i = min(columns, rest.count - 1)
            while i >= 0 { if rest[i] == " " { space = i; break }; i -= 1 }
            if space > 0, !String(rest[..<space]).isBlank {
                out.append(String(rest[..<space]).trimmingTrailingSpaces())
                rest = Array(String(rest[space...]).trimmingLeadingSpaces())
            } else {
                out.append(String(rest[..<columns]))
                rest = Array(rest[columns...])
            }
        }
        out.append(String(rest).trimmingTrailingSpaces())
    }
    while out.last == "" { out.removeLast() }
    return out
}

/// How the comments fit their block, counted on the text as it prints.
struct CommentsFit {
    var layout: CommentsLayout
    var lines: [String]
    /// Lines past the end of the block, which don't print.
    var overflow: Int
}

func commentsFit(_ reportType: ReportType, pitch: String?, text: String?) -> CommentsFit? {
    guard let layout = commentsLayout(reportType, pitch: pitch) else { return nil }
    let lines = wrapComments(printable(text ?? ""), columns: layout.columns)
    return CommentsFit(layout: layout, lines: lines, overflow: max(0, lines.count - layout.lines))
}

/// The line centered in `columns`: outer spaces dropped and indented by half the room left (rounded down).
func centerLine(_ line: String, columns: Int) -> String {
    let text = line.trimmingCharacters(in: .whitespaces)
    return String(repeating: " ", count: max(0, (columns - text.count) / 2)) + text
}

/// Whether the line is centered in `columns` the way centerLine() does it.
func isCentered(_ line: String, columns: Int) -> Bool {
    let text = line.trimmingCharacters(in: .whitespaces)
    return !text.isEmpty && text.count < columns && line.trimmingTrailingSpaces() == centerLine(text, columns: columns) && line != text
}

/// Re-centers, for a new pitch, every line that was centered at the old one.
func recenterComments(_ text: String, from: Int, to: Int) -> String {
    guard from != to else { return text }
    return text.components(separatedBy: "\n")
        .map { isCentered($0, columns: from) ? centerLine($0, columns: to) : $0 }
        .joined(separator: "\n")
}

extension String {
    func trimmingTrailingSpaces() -> String {
        var s = Substring(self)
        while let last = s.last, last.isWhitespace, last != "\n" { s.removeLast() }
        return String(s)
    }

    func trimmingLeadingSpaces() -> String {
        var s = Substring(self)
        while let first = s.first, first.isWhitespace, first != "\n" { s.removeFirst() }
        return String(s)
    }
}
