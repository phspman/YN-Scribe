//
//  YN1Engine.swift
//  YN Scribe
//
//  YN1's calls to Apple Intelligence's on-device model. Each call starts a
//  fresh session that carries the report brief and the facts gathered so
//  far, so a long conversation never outgrows the model's small context.
//  Drafts come back structured (opening, paragraphs, closing) and are laid
//  out in code, so every draft has a breakout, trait paragraphs on their own
//  lines, and a closing, whatever the model's formatting habits.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels

@Generable
struct YN1Paragraph {
    @Guide(description: "The trait or role this paragraph proves, in caps, such as LEADERSHIP, WARFIGHTER or TECHNICAL EXPERT.")
    var header: String
    @Guide(description: "One or two sentences: what the member did and the result, using only the reporting senior's facts and numbers.")
    var text: String
}

@Generable
struct YN1Draft {
    @Guide(description: "One or two sentences to the reporting senior about the draft or the change, in plain sentence case.")
    var note: String
    @Guide(description: "The opening breakout line in caps, built from the breakout the reporting senior gave.")
    var opening: String
    @Guide(description: "Two to four paragraphs, each on a different trait or accomplishment.", .count(2...4))
    var paragraphs: [YN1Paragraph]
    @Guide(description: "The closing promotion line in caps.")
    var closing: String
}

enum YN1Engine {
    static var isAvailable: Bool { SystemLanguageModel.default.availability == .available }

    static func session(_ brief: ComposerBrief) -> LanguageModelSession {
        LanguageModelSession(instructions: YN1.instructions(brief))
    }

    private static func budget(_ brief: ComposerBrief, pitch: String?) -> String {
        let columns = commentsPitch(pitch).columns
        return "\(brief.lines) printed lines of \(columns) characters, about \(brief.lines * columns * 8 / 10) characters in all"
    }

    /// A full draft from the facts, laid out for the form.
    static func draft(_ brief: ComposerBrief, facts: [YN1Fact], pitch: String?) async throws -> (note: String, comments: String) {
        let prompt = """
        Facts from the reporting senior:
        \(YN1.factList(facts))

        Write the \(brief.block) comments from these facts only. Opening: the breakout exactly as given. Then two to \
        four paragraphs, one per accomplishment, each headed by the trait or role it proves (match the header to the \
        content). Qualifications and awards can be their own short paragraph or join a related one. Closing: push for \
        the next job or milestone the reporting senior named, or \(brief.nextStep); never make it a paragraph. \
        Use every number exactly as given and add none. It must fit \(budget(brief, pitch: pitch)).
        """
        let d = try await session(brief).respond(to: prompt, generating: YN1Draft.self).content
        return (d.note, layOut(d, columns: commentsPitch(pitch).columns))
    }

    /// The user's change to the comments, returned as a full structured draft.
    static func edit(_ brief: ComposerBrief, facts: [YN1Fact], current: String, request: String, pitch: String?) async throws -> (message: String, comments: String) {
        let prompt = """
        Facts from the reporting senior:
        \(YN1.factList(facts))

        Current comments:
        \"\"\"
        \(current.trimmed.prefix(2200))
        \"\"\"

        The reporting senior asks: \(request)

        Return the comments with only that change made. Copy every other part word for word: the opening, each \
        paragraph's header and text, and the closing. Add no facts or numbers that aren't above. \
        It must fit \(budget(brief, pitch: pitch)).
        """
        let d = try await session(brief).respond(to: prompt, generating: YN1Draft.self).content
        let laid = layOut(d, columns: commentsPitch(pitch).columns)
        return (d.note, keepBreakout(original: current, revised: laid, request: request))
    }

    /// The model sometimes rewrites the opening breakout from its examples. Unless the user asked about
    /// the opening, put back the original breakout line.
    static func keepBreakout(original: String, revised: String, request: String) -> String {
        let asked = request.range(of: #"breakout|rank|opening|first line|#\s*\d|\d+\s+of\s+\d+"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard !asked, !revised.isBlank,
              let old = original.components(separatedBy: "\n").first(where: { !$0.isBlank }),
              old.range(of: #"#\s*\d+|\d+\s+of\s+\d+"#, options: [.regularExpression, .caseInsensitive]) != nil else { return revised }
        var lines = revised.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { !$0.isBlank }) else { return revised }
        if lines[i].trimmed.lowercased() != old.trimmed.lowercased() {
            let line = lines[i].trimmed
            let hasBreakout = line.range(of: #"#\s*\d+|\d+\s+of\s+\d+"#, options: [.regularExpression, .caseInsensitive]) != nil
            if hasBreakout || (line.count < 70 && !line.contains(":")) { lines[i] = old } else { lines.insert(old, at: i) }
        }
        return lines.joined(separator: "\n")
    }

    /// A review of existing comments: a revision rebuilt from the comments' own facts (and any interview
    /// answers) that fixes what the rules checks found.
    static func review(_ brief: ComposerBrief, facts: [YN1Fact], current: String, findings: [AuditFinding], pitch: String?) async throws -> (message: String, comments: String) {
        let existing = current.components(separatedBy: "\n").map { $0.trimmed }.filter { !$0.isEmpty }
            .map { YN1Fact(topic: "Existing comment", answer: $0.trimmingCharacters(in: CharacterSet(charactersIn: "*- "))) }
        let notes = findings.filter { $0.level > .info }.map { "- \($0.message)" }.joined(separator: "\n")
        let prompt = """
        Facts (the current comments, line by line, and anything else the reporting senior said):
        \(YN1.factList(existing + facts))

        Problems a selection board would see:
        \(notes.isEmpty ? "- none from the rules checks; improve impact and clarity" : notes)

        Rewrite the comments to fix these problems. Keep the opening breakout and every fact and number above, \
        and add no new facts or numbers; where a fix needs a result you don't have, write [FILL IN]. \
        In note, name the two or three most important improvements in plain sentence case. \
        It must fit \(budget(brief, pitch: pitch)).
        """
        let d = try await session(brief).respond(to: prompt, generating: YN1Draft.self).content
        let laid = layOut(d, columns: commentsPitch(pitch).columns)
        return (d.note, keepBreakout(original: current, revised: laid, request: ""))
    }

    /// Opening centered, each paragraph on its own line, closing centered.
    static func layOut(_ d: YN1Draft, columns: Int) -> String {
        var lines: [String] = []
        let opening = exclaim(d.opening)
        if !opening.isEmpty { lines.append(opening.uppercased()) }
        for p in d.paragraphs {
            let header = p.header.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ":.-")).uppercased()
            let text = p.text.trimmed
            guard !text.isEmpty else { continue }
            lines.append(header.isEmpty ? text : "\(header): \(text)")
        }
        let closing = exclaim(d.closing)
        if !closing.isEmpty { lines.append(closing.uppercased()) }
        return tidyDraft(lines.joined(separator: "\n"), columns: columns)
    }

    /// A headline line ending in "!" rather than a stray ";", "," or ".".
    private static func exclaim(_ s: String) -> String {
        var t = s.trimmed
        while let last = t.last, ";,.:".contains(last) { t.removeLast() }
        guard !t.isEmpty else { return "" }
        return t.hasSuffix("!") ? t : t + "!"
    }

    /// A user-facing explanation of a model error.
    static func explain(_ error: Error) -> String {
        if let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .guardrailViolation: return "I can't help with that wording. Try rephrasing it in plain performance terms."
            case .exceededContextWindowSize: return "That was too long for the on-device model. Try a shorter request."
            case .unsupportedLanguageOrLocale: return "Apple Intelligence doesn't support this language yet."
            case .rateLimited, .concurrentRequests: return "Apple Intelligence is busy. Try again in a moment."
            case .refusal: return "I can't write that. Try asking a different way."
            case .assetsUnavailable: return "Apple Intelligence's model isn't ready on this device yet. Try again later; the rules-based audit still works."
            default: break
            }
            return "Apple Intelligence couldn't answer (\(e.localizedDescription)). Try again; the rules-based audit still works."
        }
        return "Something went wrong: \(error.localizedDescription)"
    }
}
#endif
