//
//  Block41Composer.swift
//  YN Scribe
//
//  The Block 41 Composer: the comments box with its usual tools, and YN1, an
//  assistant on Apple Intelligence's on-device model. On a blank block YN1
//  interviews the reporting senior about the period (breakout, three or four
//  trait examples with results, the closing push) and drafts the comments.
//  On a block that has text, YN1 audits it against EVALMAN and board writing
//  practice and makes the edits the user asks for. The rules-based audit
//  works without Apple Intelligence too.
//

import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Chat model

struct YN1Message: Identifiable, Hashable {
    enum Role { case yn1, user }
    let id = UUID()
    var role: Role
    var text: String
    /// Proposed comments the user can put in the block.
    var draft: String?
    /// Rules-based audit results shown with the message.
    var findings: [AuditFinding] = []
    var applied = false
}

/// YN1's side of the conversation. The interview is driven here, one topic at a
/// time; the model words the questions and writes the drafts and edits.
@MainActor @Observable
final class YN1Assistant {
    enum Status: Equatable { case available, unavailable(String) }

    private(set) var messages: [YN1Message] = []
    private(set) var isThinking = false
    private(set) var status: Status
    /// What YN1 is doing, shown while it works.
    private(set) var activity = ""

    private var brief: ComposerBrief
    private var facts: [YN1Fact] = []
    private var topics: [YN1Topic] = []
    /// The topic YN1 last asked about, while interviewing.
    private var topicIndex: Int?
    private var task: Task<Void, Never>?

    init(brief: ComposerBrief) {
        self.brief = brief
        status = Self.checkAvailability()
    }

    static func checkAvailability() -> Status {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available: return .available
        case .unavailable(.deviceNotEligible): return .unavailable("This device doesn't support Apple Intelligence, so I can't chat, but the rules-based audit still works.")
        case .unavailable(.appleIntelligenceNotEnabled): return .unavailable("Turn on Apple Intelligence in Settings to chat with me. The rules-based audit works now.")
        case .unavailable(.modelNotReady): return .unavailable("Apple Intelligence is still downloading its model. Try again in a few minutes; the rules-based audit works now.")
        case .unavailable: return .unavailable("Apple Intelligence isn't available right now. The rules-based audit still works.")
        }
        #else
        return .unavailable("Apple Intelligence isn't available on this system. The rules-based audit still works.")
        #endif
    }

    var canChat: Bool { status == .available }
    var isInterviewing: Bool { topicIndex != nil }

    /// Opens the conversation: an interview on a blank block, an offer to audit or edit otherwise.
    func start(blank: Bool) {
        guard messages.isEmpty else { return }
        topics = YN1.topics(brief)
        if !canChat {
            if case .unavailable(let why) = status { messages.append(.init(role: .yn1, text: "YN1 here. \(why)")) }
            return
        }
        if blank {
            topicIndex = 0
            messages.append(.init(role: .yn1, text: YN1.greeting(brief)))
        } else {
            messages.append(.init(role: .yn1, text: YN1.auditGreeting(brief)))
        }
        #if canImport(FoundationModels)
        YN1Engine.session(brief).prewarm()
        #endif
    }

    func update(brief: ComposerBrief) {
        self.brief = brief
    }

    /// The user's chat message: an interview answer, or a request about the comments.
    func send(_ text: String, current: String, pitch: String?) {
        let text = text.trimmed
        guard !text.isEmpty, !isThinking, canChat else { return }
        messages.append(.init(role: .user, text: text))
        if let i = topicIndex {
            if YN1.asksForDraft(text) {
                topicIndex = nil
                draft(pitch: pitch)
                return
            }
            facts.append(.init(topic: topics[i].label, answer: text))
            let next = i + 1
            if next < topics.count {
                topicIndex = next
                ask(next)
            } else {
                topicIndex = nil
                draft(pitch: pitch)
            }
        } else if current.isBlank {
            facts.append(.init(topic: "More detail", answer: text))
            draft(pitch: pitch)
        } else {
            edit(text, current: current, pitch: pitch)
        }
    }

    /// Asks YN1 to draft from what it has now.
    func draftNow(current: String, pitch: String?) {
        guard !isThinking, canChat else { return }
        messages.append(.init(role: .user, text: current.isBlank ? "Draft it with what you have." : "Rewrite it with what you have."))
        topicIndex = nil
        if current.isBlank || !facts.isEmpty {
            draft(pitch: pitch)
        } else {
            edit("Rewrite these comments into a breakout line, two to four trait paragraphs with results, and a closing line. Keep every fact and number.", current: current, pitch: pitch)
        }
    }

    /// Audits the block: rules first (always), then YN1's review and a revision when Apple Intelligence is on.
    func audit(current: String, pitch: String?, reportType: ReportType) {
        guard !isThinking else { return }
        messages.append(.init(role: .user, text: "Audit my comments."))
        guard !current.isBlank else {
            messages.append(.init(role: .yn1, text: "The block is empty, so there's nothing to audit yet.\(canChat ? " Answer my questions and I'll draft it." : "")"))
            return
        }
        let findings = auditComments(current, brief: brief, pitch: pitch, reportType: reportType)
        let problems = findings.filter { $0.level > .info }.count
        let summary = problems == 0 ? "The rules checks pass: breakout, closing, results and required comments are all there."
            : "The rules checks found \(problems) thing\(problems == 1 ? "" : "s") to fix."
        messages.append(.init(role: .yn1, text: summary, findings: findings))
        #if canImport(FoundationModels)
        guard canChat else { return }
        run("Reviewing it like a selection board…") { [brief, facts] in
            let r = try await YN1Engine.review(brief, facts: facts, current: current, findings: findings, pitch: pitch)
            return (r.message, r.comments, current)
        }
        #endif
    }

    func markApplied(_ id: YN1Message.ID) {
        if let i = messages.firstIndex(where: { $0.id == id }) { messages[i].applied = true }
    }

    func startOver(blank: Bool) {
        task?.cancel()
        task = nil
        isThinking = false
        activity = ""
        messages = []
        facts = []
        topicIndex = nil
        status = Self.checkAvailability()
        start(blank: blank)
    }

    func stop() { task?.cancel() }

    // MARK: Model calls

    /// YN1's next interview question. Questions are written in code so they never carry invented details.
    private func ask(_ index: Int) {
        let acks = ["Got it.", "Good.", "Copy.", "Noted.", "Thanks."]
        let ack = facts.last.map { YN1.asksForDraft($0.answer) || $0.answer.lowercased() == "skip" ? "Skipping that." : acks[index % acks.count] } ?? ""
        messages.append(.init(role: .yn1, text: "\(ack) " + YN1.question(topics[index], brief: brief, number: index + 1, of: topics.count)))
    }

    private func draft(pitch: String?) {
        #if canImport(FoundationModels)
        run("Drafting \(brief.block)…") { [brief, facts] in
            let d = try await YN1Engine.draft(brief, facts: facts, pitch: pitch)
            return (d.note, d.comments, "")
        }
        #endif
    }

    private func edit(_ request: String, current: String, pitch: String?) {
        #if canImport(FoundationModels)
        run("Working on it…") { [brief, facts] in
            let r = try await YN1Engine.edit(brief, facts: facts, current: current, request: request, pitch: pitch)
            return (r.message, r.comments, current)
        }
        #endif
    }

    /// Runs a model call that may return comments, shortens a draft that runs past
    /// the block, and flags numbers YN1 can't trace to anything the user said.
    private func run(_ label: String, _ call: @escaping @MainActor () async throws -> (message: String, comments: String, current: String)) {
        #if canImport(FoundationModels)
        isThinking = true
        activity = label
        task = Task { [brief] in
            defer { self.isThinking = false; self.activity = "" }
            do {
                var (message, comments, current) = try await call()
                let pitch = self.pitchForFit
                let columns = commentsPitch(pitch).columns
                var draft = comments.trimmed.isEmpty ? nil : tidyDraft(comments, columns: columns)
                if let d = draft, let fit = commentsFit(brief.reportType, pitch: pitch, text: d), fit.overflow > 0, !Task.isCancelled {
                    self.activity = "Trimming to fit \(fit.layout.lines) lines…"
                    let request = "This runs \(fit.lines.count) printed lines; the block holds \(fit.layout.lines). Cut words to fit, keeping the breakout, every number and the closing."
                    if let s = try? await YN1Engine.edit(brief, facts: self.facts, current: d, request: request, pitch: pitch).comments, !s.isBlank {
                        draft = tidyDraft(s, columns: columns)
                    }
                }
                guard !Task.isCancelled else { return }
                if let d = draft {
                    let unknown = YN1.unsupportedNumbers(d, facts: self.facts, current: current, brief: brief)
                    if !unknown.isEmpty {
                        message += (message.isEmpty ? "" : " ") + "Check \(unknown.joined(separator: ", ")): I can't find \(unknown.count == 1 ? "that number" : "those numbers") in what you told me."
                    }
                    if let fit = commentsFit(brief.reportType, pitch: pitch, text: d), fit.overflow > 0 {
                        message += " It still runs \(fit.overflow) line\(fit.overflow == 1 ? "" : "s") long; ask me to tighten a paragraph."
                    }
                }
                let text = message.trimmed.nilIfEmpty ?? (draft == nil ? "I don't have a change to suggest." : "Here's a draft.")
                self.messages.append(.init(role: .yn1, text: text, draft: draft))
            } catch is CancellationError {
                self.messages.append(.init(role: .yn1, text: "Stopped."))
            } catch {
                if Task.isCancelled { self.messages.append(.init(role: .yn1, text: "Stopped.")); return }
                self.messages.append(.init(role: .yn1, text: YN1Engine.explain(error)))
            }
        }
        #endif
    }

    /// The pitch the block is set to when a draft comes back.
    var pitchForFit: String?
}

// MARK: - View

struct Block41Composer: View {
    @Binding var evaluation: Evaluation
    var summaryGroup: [Evaluation]

    @Environment(\.dismiss) private var dismiss
    @State private var assistant: YN1Assistant
    @State private var input = ""
    @State private var previous: String??
    @FocusState private var inputFocused: Bool

    init(evaluation: Binding<Evaluation>, summaryGroup: [Evaluation]) {
        _evaluation = evaluation
        self.summaryGroup = summaryGroup
        _assistant = State(initialValue: YN1Assistant(brief: ComposerBrief(evaluation.wrappedValue, group: summaryGroup)))
    }

    private var brief: ComposerBrief { ComposerBrief(evaluation, group: summaryGroup) }
    private var current: String { evaluation.comments ?? "" }
    private var blockName: String { brief.block }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        CommentsCanvas(evaluation: $evaluation)
                        Divider()
                        chat
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding()
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: assistant.messages.count) { scrollDown(proxy) }
                .onChange(of: assistant.isThinking) { scrollDown(proxy) }
            }
            // Pinned above the scrolling content, clear of the toolbar's edge.
            .safeAreaInset(edge: .top, spacing: 0) {
                BriefStrip(brief: brief)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            .safeAreaInset(edge: .bottom) { inputBar }
            .navigationTitle("\(blockName) Composer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let previous {
                        Button("Undo YN1 Edit", systemImage: "arrow.uturn.backward") {
                            evaluation.comments = previous
                            self.previous = nil
                        }
                    }
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("Audit", systemImage: "checklist") { audit() }
                        Button("Draft Now", systemImage: "square.and.pencil") { assistant.draftNow(current: current, pitch: evaluation.commentsPitch) }
                            .disabled(!assistant.canChat || assistant.isThinking)
                        Divider()
                        Button("Start Over", systemImage: "arrow.counterclockwise") { assistant.startOver(blank: current.isBlank) }
                    }
                }
            }
            .onAppear {
                assistant.pitchForFit = evaluation.commentsPitch
                assistant.start(blank: current.isBlank)
            }
            .onChange(of: evaluation.commentsPitch) { assistant.pitchForFit = evaluation.commentsPitch }
            .onChange(of: brief) { assistant.update(brief: brief) }
        }
        .modifier(MacReadableType())
    }

    // MARK: Chat

    private var chat: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.indigo)
                Text("YN1").font(.headline)
                Text(assistant.canChat ? "Apple Intelligence · on device" : "Rules-based audit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            ForEach(assistant.messages) { message in
                MessageRow(message: message, columns: commentsPitch(evaluation.commentsPitch).columns,
                           onUse: { draft in use(draft, from: message) },
                           onAppend: { draft in append(draft, from: message) })
                    .id(message.id)
            }
            if assistant.isThinking {
                HStack(alignment: .top, spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(assistant.activity.nilIfEmpty ?? "YN1 is thinking…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop", systemImage: "stop.circle") { assistant.stop() }
                        .labelStyle(.iconOnly)
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ActionChip(title: "Audit", systemImage: "checklist") { audit() }
                if assistant.canChat {
                    ActionChip(title: current.isBlank || assistant.isInterviewing ? "Draft Now" : "Rewrite", systemImage: "square.and.pencil") {
                        assistant.draftNow(current: current, pitch: evaluation.commentsPitch)
                    }
                    .disabled(assistant.isThinking)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                TextField(assistant.canChat ? (assistant.isInterviewing || current.isBlank ? "Answer YN1…" : "Ask YN1 to change something…") : "Apple Intelligence is off",
                          text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.background, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
                    .focused($inputFocused)
                    .onSubmit(send)
                    .disabled(!assistant.canChat)
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .disabled(input.isBlank || assistant.isThinking || !assistant.canChat)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: 1100)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func send() {
        guard !input.isBlank else { return }
        assistant.send(input, current: current, pitch: evaluation.commentsPitch)
        input = ""
    }

    private func audit() {
        assistant.audit(current: current, pitch: evaluation.commentsPitch, reportType: evaluation.reportType)
    }

    private func use(_ draft: String, from message: YN1Message) {
        previous = .some(evaluation.comments)
        evaluation.comments = draft.isEmpty ? nil : draft
        assistant.markApplied(message.id)
    }

    private func append(_ draft: String, from message: YN1Message) {
        previous = .some(evaluation.comments)
        let joined = current.isBlank ? draft : current.trimmingTrailingSpaces() + "\n" + draft
        evaluation.comments = joined
        assistant.markApplied(message.id)
    }

    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
    }
}

// MARK: - Pieces

/// What YN1 read from the report.
private struct BriefStrip: View {
    var brief: ComposerBrief

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                Tag(text: brief.reportType.displayName, systemImage: "doc.text")
                Tag(text: brief.who, systemImage: "person")
                if let r = brief.recommendation { Tag(text: r.rawValue, systemImage: "arrow.up.right") }
                if let n = brief.groupSize { Tag(text: "Group of \(n)", systemImage: "person.3") }
                ForEach(brief.strongest, id: \.self) { Tag(text: $0.capitalized, systemImage: "star") }
                if brief.requiresGRGB { Tag(text: "GRGB required", systemImage: "exclamationmark.triangle", tint: .orange) }
                if brief.leadershipFocus { Tag(text: "Lead with leadership", systemImage: "flag", tint: .indigo) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private struct Tag: View {
        var text: String
        var systemImage: String
        var tint: Color = .secondary
        var body: some View {
            Label(text, systemImage: systemImage)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(tint == .secondary ? Color.primary : tint)
                .background((tint == .secondary ? Color.secondary : tint).opacity(0.12), in: Capsule())
        }
    }
}

private struct ActionChip: View {
    var title: String
    var systemImage: String
    var action: () -> Void
    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .font(.callout)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
    }
}

private struct MessageRow: View {
    var message: YN1Message
    var columns: Int
    var onUse: (String) -> Void
    var onAppend: (String) -> Void

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(message.text)
                    .padding(10)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14))
                    .textSelection(.enabled)
            }
        case .yn1:
            HStack(alignment: .top, spacing: 8) {
                Text("YN1")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.indigo.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 8) {
                    Text(message.text).textSelection(.enabled)
                    if !message.findings.isEmpty { findings }
                    if let draft = message.draft { draftCard(draft) }
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                Spacer(minLength: 40)
            }
        }
    }

    private var findings: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(message.findings) { f in
                Label {
                    Text(f.message).font(.callout)
                } icon: {
                    Image(systemName: f.level == .error ? "xmark.octagon.fill" : f.level == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(f.level == .error ? Color.red : f.level == .warning ? Color.orange : Color.secondary)
                }
            }
        }
    }

    private func draftCard(_ draft: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                Text(draft)
                    .font(.custom("CourierNewPSMT", size: 12, relativeTo: .body))
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(8)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
            Text("Check every line against what really happened before you use it.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button(message.applied ? "In the Block" : "Use This", systemImage: message.applied ? "checkmark" : "arrow.down.doc") { onUse(draft) }
                    .buttonStyle(.borderedProminent)
                    .disabled(message.applied)
                Button("Add to End", systemImage: "text.append") { onAppend(draft) }
                    .buttonStyle(.bordered)
                    .disabled(message.applied)
            }
            .controlSize(.small)
        }
    }
}

/// The Mac draws iPad apps at 77% scale, which leaves the Composer's text small.
/// There, step the type up to make up for it; iPhone and iPad keep the user's Dynamic Type size.
private struct MacReadableType: ViewModifier {
    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.isiOSAppOnMac {
            content.dynamicTypeSize(.xxLarge)
        } else {
            content
        }
    }
}
