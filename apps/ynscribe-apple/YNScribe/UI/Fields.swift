//
//  Fields.swift
//  YN Scribe
//
//  Form controls for the editors. Each takes the validation issues for its
//  field and shows them underneath, and carries the field key as its scroll id
//  so the issue list can jump to it.
//

import SwiftUI

// MARK: - Bindings

extension Binding where Value == String? {
    /// A text binding that stores nil for "" (and uppercases when asked), as the web version does.
    func text(upper: Bool = false, maxLength: Int? = nil) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue ?? "" },
            set: { new in
                var v = upper ? new.uppercased() : new
                if let maxLength, v.count > maxLength { v = String(v.prefix(maxLength)) }
                wrappedValue = v.isEmpty ? nil : v
            })
    }
}

extension Binding where Value == String {
    func text(upper: Bool = false, maxLength: Int? = nil) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue },
            set: { new in
                var v = upper ? new.uppercased() : new
                if let maxLength, v.count > maxLength { v = String(v.prefix(maxLength)) }
                wrappedValue = v
            })
    }
}

// MARK: - Issues

struct IssueList: View {
    var issues: [ValidationIssue]

    var body: some View {
        ForEach(issues) { issue in
            Label(issue.message, systemImage: issue.severity == .error ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(issue.severity == .error ? Color.red : Color.orange)
        }
    }
}

/// A block number tag, e.g. "Block 22".
struct BlockTag: View {
    var block: String?
    var body: some View {
        if let block {
            Text(block)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
        }
    }
}

/// Label, control and the field's issues, stacked.
struct FieldRow<Content: View>: View {
    var label: String
    var block: String?
    var fieldKey: FieldKey?
    var issues: [ValidationIssue] = []
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                BlockTag(block: block.map { "Block \($0)" })
                Spacer(minLength: 0)
            }
            content
            IssueList(issues: issues)
        }
        .padding(.vertical, 2)
        .id(fieldKey ?? label)
    }
}

// MARK: - Controls

struct TextRow: View {
    var label: String
    var block: String?
    var fieldKey: FieldKey?
    var issues: [ValidationIssue] = []
    @Binding var text: String
    var prompt: String?
    var upper = false
    var sensitive = false
    var keyboard: UIKeyboardType = .default
    /// Choices offered in a menu beside the field (DTE ranks, for example).
    var suggestions: [String] = []

    @State private var showingSuggestions = false

    var body: some View {
        FieldRow(label: label, block: block, fieldKey: fieldKey, issues: issues) {
            HStack {
                field
                    .textInputAutocapitalization(upper ? .characters : .sentences)
                    .autocorrectionDisabled(upper || sensitive)
                    .keyboardType(keyboard)
                    .privacySensitive(sensitive)
                    .textFieldStyle(.roundedBorder)
                if !suggestions.isEmpty {
                    Button {
                        showingSuggestions = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Choose \(label)")
                    .sheet(isPresented: $showingSuggestions) {
                        SuggestionPicker(title: label, values: suggestions, selection: $text)
                    }
                }
            }
        }
    }

    @ViewBuilder private var field: some View {
        if sensitive {
            SensitiveField(label: label, text: $text)
        } else {
            TextField(label, text: $text, prompt: prompt.map { Text($0) })
        }
    }
}

/// An SSN or DoD ID shown masked (last four digits) until revealed. Not a SecureField:
/// iOS offers to fill those with saved or generated passwords.
private struct SensitiveField: View {
    var label: String
    @Binding var text: String
    @State private var revealed = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            if revealed {
                TextField(label, text: $text)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } else {
                Text(masked)
                    .foregroundStyle(text.isEmpty ? .tertiary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { reveal() }
                    .accessibilityLabel(text.isEmpty ? "\(label), not entered" : "\(label), hidden")
                    .accessibilityAddTraits(.isButton)
            }
            Button {
                revealed ? (revealed = false) : reveal()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(revealed ? "Hide \(label)" : "Show \(label)")
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { revealed = false } }
    }

    private var masked: String {
        guard !text.isEmpty else { return label }
        // Every digit but the last four becomes a dot; dashes stay, so it reads ***-**-1234.
        var keep = 4
        return String(text.reversed().map { c -> Character in
            guard c.isNumber else { return c }
            if keep > 0 { keep -= 1; return c }
            return "•"
        }.reversed())
    }

    private func reveal() {
        revealed = true
        focused = true
    }
}

struct SuggestionPicker: View {
    var title: String
    var values: [String]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { value in
                Button {
                    selection = value
                    dismiss()
                } label: {
                    HStack {
                        Text(value).foregroundStyle(.primary)
                        Spacer()
                        if value == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var filtered: [String] {
        let q = query.trimmed.uppercased()
        return q.isEmpty ? values : values.filter { $0.uppercased().contains(q) }
    }
}

struct TextAreaRow: View {
    var label: String
    var block: String?
    var fieldKey: FieldKey?
    var issues: [ValidationIssue] = []
    @Binding var text: String
    var minLines = 2

    var body: some View {
        FieldRow(label: label, block: block, fieldKey: fieldKey, issues: issues) {
            TextField(label, text: $text, axis: .vertical)
                .lineLimit(minLines...)
                .textFieldStyle(.roundedBorder)
        }
    }
}

/// A menu of fixed choices, with "None" for a blank value.
struct ChoiceRow: View {
    var label: String
    var block: String?
    var fieldKey: FieldKey?
    var issues: [ValidationIssue] = []
    @Binding var value: String?
    var options: [(value: String, label: String)]

    var body: some View {
        FieldRow(label: label, block: block, fieldKey: fieldKey, issues: issues) {
            Picker(label, selection: $value) {
                Text("None").tag(String?.none)
                // A value from an import that isn't in the list still shows.
                if let v = value, !options.contains(where: { $0.value == v }) {
                    Text(v).tag(String?.some(v))
                }
                ForEach(options, id: \.value) { o in
                    Text(o.label).tag(String?.some(o.value))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }
}

/// An optional calendar date: "Add date" until set, then a date picker with a clear button.
struct DateRow: View {
    var label: String
    var block: String?
    var fieldKey: FieldKey?
    var issues: [ValidationIssue] = []
    @Binding var value: ISODate?
    var hint: String?

    var body: some View {
        FieldRow(label: label, block: block, fieldKey: fieldKey, issues: issues) {
            HStack {
                if let date = localDate(from: value) {
                    DatePicker(label, selection: Binding(get: { date }, set: { value = isoDate(from: $0) }), displayedComponents: .date)
                        .labelsHidden()
                    Text(formatNavyDate(value)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        value = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear \(label)")
                } else {
                    Button {
                        value = todayISO()
                    } label: {
                        Label("Add date", systemImage: "calendar.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    if let v = value, !v.isEmpty {
                        Text("“\(v)” isn't a date").font(.caption).foregroundStyle(.orange)
                    }
                    Spacer()
                }
            }
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Yes / No / neither, for paired AccDB flags.
struct YesNoRow: View {
    var label: String
    @Binding var yes: Bool
    @Binding var no: Bool

    var body: some View {
        FieldRow(label: label) {
            Picker(label, selection: Binding<Int>(
                get: { yes ? 1 : no ? 2 : 0 },
                set: { yes = $0 == 1; no = $0 == 2 })) {
                Text("—").tag(0)
                Text("Yes").tag(1)
                Text("No").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

/// A big number with a caption, for summary group statistics.
struct StatTile: View {
    var label: String
    var value: String
    var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(over ? Color.red : Color.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A status dot for list rows: errors, warnings, or a check.
struct StatusBadge: View {
    var errors: Int
    var warnings: Int

    var body: some View {
        if errors > 0 {
            badge("\(errors)", .red, "\(errors) error\(errors == 1 ? "" : "s")")
        } else if warnings > 0 {
            badge("\(warnings)", .orange, "\(warnings) warning\(warnings == 1 ? "" : "s")")
        } else {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("No problems found")
        }
    }

    private func badge(_ text: String, _ color: Color, _ a11y: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color, in: Capsule())
            .accessibilityLabel(a11y)
    }
}

/// Equal-width tiles in as many columns as fit. Not lazy, so it sizes in one pass inside a Form row.
struct TileGrid: Layout {
    var minimum: CGFloat = 110
    var spacing: CGFloat = 8

    private func columns(_ width: CGFloat, count: Int) -> Int {
        max(1, min(count, Int((width + spacing) / (minimum + spacing))))
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (cols: Int, tile: CGFloat, heights: [CGFloat]) {
        let cols = columns(width, count: subviews.count)
        let tile = ((width - spacing * CGFloat(cols - 1)) / CGFloat(cols)).rounded(.down)
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: cols) {
            let row = subviews[start..<min(start + cols, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(.init(width: tile, height: nil)).height.rounded(.up) }.max() ?? 0)
        }
        return (cols, tile, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = (proposal.width ?? minimum * 3).rounded(.down)
        let r = rows(subviews, width: width)
        return CGSize(width: width, height: r.heights.reduce(0, +) + spacing * CGFloat(max(r.heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = rows(subviews, width: bounds.width.rounded(.down))
        var y = bounds.minY
        for (rowIndex, height) in r.heights.enumerated() {
            for col in 0..<r.cols {
                let i = rowIndex * r.cols + col
                guard i < subviews.count else { break }
                let x = bounds.minX + CGFloat(col) * (r.tile + spacing)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: .init(width: r.tile, height: height))
            }
            y += height + spacing
        }
    }
}
