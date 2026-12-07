//
//  CommentsEditor.swift
//  YN Scribe
//
//  Performance comments (FITREP block 41, EVAL 43, CHIEFEVAL 40) as they print:
//  Courier New at the report's pitch in a box exactly one printed line wide,
//  a live count of the lines the form holds, and one-tap centering for opening
//  and closing lines. Same rules as the web version's comments field.
//

import SwiftUI

private enum Pitch: String, CaseIterable, Identifiable {
    case ten = "10 POINT", twelve = "12 POINT"
    var id: String { rawValue }
    var label: String { self == .ten ? "10 point" : "12 point" }
}

struct CommentsEditor: View {
    @Binding var evaluation: Evaluation
    var issues: [ValidationIssue]
    /// The member's summary group, so the Composer knows the breakout.
    var summaryGroup: [Evaluation] = []

    @State private var showingComposer = false

    var body: some View {
        let block = commentsLayout(evaluation.reportType, pitch: evaluation.commentsPitch)?.block
        FieldRow(label: "Comments on performance", block: block?.replacingOccurrences(of: "Block ", with: ""),
                 fieldKey: "comments", issues: issues) {
            CommentsCanvas(evaluation: $evaluation) {
                Button { showingComposer = true } label: {
                    Label { Text("Composer") } icon: { Image(systemName: "sparkles").foregroundStyle(.white) }
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(evaluation.reportType == .unknown)
                    .help("Write or audit these comments with YN1")
            }
        }
        // The whole window, so the comments and the chat have room on iPad and on the Mac.
        .fullScreenCover(isPresented: $showingComposer) {
            Block41Composer(evaluation: $evaluation, summaryGroup: summaryGroup)
        }
    }
}

/// The comments box with its tools: type size, Center Line, the line count and
/// the rule under the last printed line. Shared by the report editor and the Composer.
struct CommentsCanvas<Accessory: View>: View {
    @Binding var evaluation: Evaluation
    /// Extra controls after Center Line, such as the Composer button.
    @ViewBuilder var accessory: Accessory

    @State private var selection: TextSelection?
    @State private var note: String?
    /// Grows the Courier type with Dynamic Type; 1 at the default size.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    /// The width the comments box has to fill.
    @State private var boxWidth: CGFloat = 0

    var body: some View {
        let text = evaluation.comments ?? ""
        let fit = commentsFit(evaluation.reportType, pitch: evaluation.commentsPitch, text: text)
        let (size, columns) = commentsPitch(evaluation.commentsPitch)
        let maxLines = fit?.layout.lines ?? 0
        let used = fit?.lines.count ?? 0
        let over = fit?.overflow ?? 0

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Type size", selection: pitchBinding) {
                    ForEach(Pitch.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
                Button("Center Line", systemImage: "text.aligncenter") { toggleCenter(columns: columns) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("e", modifiers: .command)
                accessory
                Spacer()
                if fit != nil {
                    Text("\(used) / \(maxLines) lines")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(over > 0 ? Color.red : used == maxLines ? Color.orange : Color.secondary)
                }
            }
            if fit != nil {
                ProgressView(value: Double(min(used, maxLines)), total: Double(max(maxLines, 1)))
                    .tint(over > 0 ? .red : used == maxLines ? .orange : .accentColor)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.orange) }

            // The box is one printed line wide, so lines wrap where they will print. The type grows to fill the
            // width it has (never smaller than the printed size), and the box scrolls sideways on narrow screens.
            let advance = courierAdvance
            let smallest = CGFloat(size) * textScale
            let filling = boxWidth > 0 ? (boxWidth - 14) / (advance * CGFloat(columns)) : smallest
            let points = max(smallest, min(filling, 24 * textScale))
            let font = UIFont(name: "CourierNewPSMT", size: points) ?? .monospacedSystemFont(ofSize: points, weight: .regular)
            let charWidth = advance * points
            let lineHeight = font.lineHeight
            ScrollView(.horizontal) {
                TextEditor(text: commentsBinding, selection: $selection)
                    .font(Font(font))
                    .scrollDisabled(true)
                    .frame(width: charWidth * CGFloat(columns) + 12, alignment: .leading)
                    .frame(minHeight: lineHeight * CGFloat(max(maxLines, used, 6)) + 16, alignment: .topLeading)
                    .overlay(alignment: .topLeading) {
                        // A rule under the last line that prints.
                        if maxLines > 0 {
                            Rectangle()
                                .fill(over > 0 ? Color.red : Color.secondary.opacity(0.4))
                                .frame(height: 1)
                                .offset(y: lineHeight * CGFloat(maxLines) + 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { boxWidth = $0 }

            if let fit {
                Text(hint(fit: fit, size: size, columns: columns))
                    .font(.caption)
                    .foregroundStyle(over > 0 ? Color.red : Color.secondary)
            }
        }
    }

    private func hint(fit: CommentsFit, size: Int, columns: Int) -> String {
        let used = fit.lines.count, max = fit.layout.lines
        if used == 0 { return "Holds \(max) lines of \(columns) characters." }
        if fit.overflow > 0 {
            return "\(fit.overflow) line\(fit.overflow == 1 ? "" : "s") past the end of the block (below the rule): shorten the comments\(size == 12 ? " or switch to 10 point" : "")."
        }
        let left = max - used
        return "\(used == max ? "The block is full" : "\(left) line\(left == 1 ? "" : "s") left"); \(columns - (fit.lines.last?.count ?? 0)) characters left on the last line."
    }

    private var commentsBinding: Binding<String> {
        Binding(get: { evaluation.comments ?? "" }, set: { note = nil; evaluation.comments = $0.isEmpty ? nil : $0 })
    }

    private var pitchBinding: Binding<Pitch> {
        Binding(
            get: { commentsPitch(evaluation.commentsPitch).size == 12 ? .twelve : .ten },
            set: { p in
                let from = commentsPitch(evaluation.commentsPitch).columns
                let to = commentsPitch(p.rawValue).columns
                evaluation.commentsPitch = p.rawValue
                if let c = evaluation.comments { evaluation.comments = recenterComments(c, from: from, to: to) }
            })
    }

    /// Centers the lines the caret or selection is on, or un-centers them if they all are.
    private func toggleCenter(columns: Int) {
        let text = evaluation.comments ?? ""
        var lines = text.components(separatedBy: "\n")
        let range: Range<String.Index>
        switch selection?.indices {
        case .selection(let r): range = r
        case .multiSelection(let set): range = set.ranges.first ?? text.endIndex..<text.endIndex
        default: range = text.endIndex..<text.endIndex
        }
        let lower = min(range.lowerBound, text.endIndex), upper = min(range.upperBound, text.endIndex)
        let startLine = text[..<lower].filter { $0 == "\n" }.count
        let endLine = text[..<upper].filter { $0 == "\n" }.count
        let picked = Array(lines[startLine...min(endLine, lines.count - 1)])
        let filled = picked.filter { !$0.isBlank }
        guard !filled.isEmpty else {
            note = "Put the cursor on the line to center, such as an opening or closing statement."
            return
        }
        if let tooLong = filled.first(where: { $0.trimmed.count >= columns }) {
            let n = tooLong.trimmed.count
            note = n > columns
                ? "That paragraph runs onto more than one printed line (\(n) characters; a line holds \(columns)), so it can't be centered. Center a short line such as an opening or closing statement."
                : "That line fills the whole printed line (\(columns) characters), so there's no room to center it."
            return
        }
        let uncenter = filled.allSatisfy { isCentered($0, columns: columns) }
        let changed = picked.map { $0.isBlank ? $0 : uncenter ? $0.trimmingCharacters(in: .whitespaces) : centerLine($0, columns: columns) }
        lines.replaceSubrange(startLine..<(startLine + picked.count), with: changed)
        let next = lines.joined(separator: "\n")
        evaluation.comments = next.isEmpty ? nil : next
        // Caret to the end of the changed lines.
        let endOffset = lines[...(startLine + changed.count - 1)].joined(separator: "\n").count
        let caret = next.index(next.startIndex, offsetBy: min(endOffset, next.count))
        selection = TextSelection(insertionPoint: caret)
        note = nil
    }
}

extension CommentsCanvas where Accessory == EmptyView {
    init(evaluation: Binding<Evaluation>) {
        self.init(evaluation: evaluation) { EmptyView() }
    }
}

/// Courier New's character width per point of type size.
private let courierAdvance: CGFloat = {
    let font = UIFont(name: "CourierNewPSMT", size: 100) ?? .monospacedSystemFont(ofSize: 100, weight: .regular)
    return ("M" as NSString).size(withAttributes: [.font: font]).width / 100
}()
