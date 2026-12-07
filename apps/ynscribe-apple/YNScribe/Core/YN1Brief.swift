//
//  YN1Brief.swift
//  YN Scribe
//
//  What YN1, the Block 41 Composer's assistant, knows about a report before
//  it says a word: the member's grade, the report type, the trait marks and
//  promotion recommendation, the summary group, and how much text the block
//  holds. Also the writing rules it follows and a rules-based audit of the
//  comments that works with or without Apple Intelligence.
//
//  The rules come from BUPERSINST 1610.10G (EVALMAN) chapter 13 and the
//  GRGB requirement in enclosure (1), plus common Navy writing practice:
//  a breakout opener, three or four trait paragraphs with quantified
//  results, and a closing promotion statement.
//

import Foundation

/// Everything about a report that shapes its comments.
struct ComposerBrief: Hashable {
    var reportType: ReportType
    var rate: String
    /// "O4", "E6", … from the DTE rank tables (nil when the rate isn't known).
    var paygrade: String?
    var designator: String?
    var billet: String?
    var duty: String?
    var duties: String?
    var command: String?
    var periodStart: String?
    var periodEnd: String?
    var recommendation: IndividualRecommendation?
    /// (trait name, mark) for every trait on the form; mark 0 is NOB, nil is blank.
    var traits: [(name: String, mark: Int?)]
    /// Observed reports in the member's summary group, the member included.
    var groupSize: Int?
    var summaryCounts: SummaryCounts?
    var block: String
    var columns: Int
    var lines: Int

    static func == (a: ComposerBrief, b: ComposerBrief) -> Bool { a.description == b.description }
    func hash(into h: inout Hasher) { h.combine(description) }

    init(_ e: Evaluation, group: [Evaluation] = []) {
        reportType = e.reportType
        rate = e.member.rate.trimmed
        paygrade = rate.isEmpty ? nil : LookupCatalog.dte.paygrade(forRate: rate)?.nilIfEmpty
        designator = e.member.designator.trimmed.nilIfEmpty
        billet = e.billetSubcategory.trimmed.nilIfEmpty.flatMap { $0 == "NA" ? nil : $0 }
        duty = e.primaryDutyAbbrev.trimmed.nilIfEmpty
        duties = e.primaryCollateralDuties.trimmed.nilIfEmpty
        command = e.command.trimmed.nilIfEmpty
        periodStart = formatNavyDate(e.periodStart).nilIfEmpty
        periodEnd = formatNavyDate(e.periodEnd).nilIfEmpty
        recommendation = e.individualRecommendation
        traits = Trait.traits(for: e.reportType).map { ($0.displayName(for: e.reportType), e.traitScores[$0]) }
        if group.count > 1 {
            groupSize = group.count
            summaryCounts = YNScribe.summaryCounts(for: group)
        }
        let layout = commentsLayout(e.reportType, pitch: e.commentsPitch)
        block = layout?.block ?? "Block 41"
        columns = layout?.columns ?? commentsPitch(e.commentsPitch).columns
        lines = layout?.lines ?? 18
    }

    /// The pay grade as a number, with its kind: ("O", 4), ("E", 6), ("W", 3).
    var grade: (kind: Character, level: Int)? {
        guard let p = paygrade, let kind = p.first, let level = Int(p.dropFirst().filter(\.isNumber)) else { return nil }
        return (Character(kind.uppercased()), level)
    }

    var isOfficer: Bool { reportType == .fitRep }
    /// O-5 and O-6 FITREPs must carry GRGB comments (BUPERSINST 1610.10G, encl (1) para 9).
    var requiresGRGB: Bool {
        guard reportType == .fitRep, let g = grade, g.kind == "O" else { return false }
        return g.level >= 5
    }
    /// Boards look for leadership at O-4 and above and from every Chief.
    var leadershipFocus: Bool {
        if reportType == .chiefEval { return true }
        if let g = grade, g.kind == "O" { return g.level >= 4 }
        if let g = grade, g.kind == "E" { return g.level >= 7 }
        return false
    }
    /// Who the member is, as a selection board reads it.
    var who: String {
        let grade = paygrade.map { " (\($0.prefix(1))-\($0.dropFirst()))" } ?? ""
        return rate.isEmpty ? "the member" : "\(rate)\(grade)"
    }
    /// The next step the closing statement pushes for.
    var nextStep: String {
        if let g = grade {
            switch (g.kind, g.level) {
            case ("E", 1...3): return "advancement to Petty Officer Third Class"
            case ("E", 4): return "advancement to Petty Officer Second Class"
            case ("E", 5): return "advancement to Petty Officer First Class"
            case ("E", 6): return "advancement to Chief Petty Officer"
            case ("E", 7): return "advancement to Senior Chief"
            case ("E", 8): return "advancement to Master Chief"
            case ("E", 9): return "Command Master Chief or the next senior enlisted leader billet"
            case ("W", _): return "promotion to the next warrant grade"
            case ("O", 1): return "promotion to LTJG"
            case ("O", 2): return "promotion to LT"
            case ("O", 3): return "Department Head and promotion to LCDR"
            case ("O", 4): return "XO/CO screening and promotion to CDR"
            case ("O", 5): return "Major Command and promotion to CAPT"
            case ("O", 6): return "Major Command and flag"
            default: break
            }
        }
        return "promotion and the next challenging assignment"
    }

    /// A line per fact, for the model and for the context card.
    var description: String {
        var out: [String] = []
        out.append("Report: \(reportType.displayName) \(block), \(lines) lines of \(columns) characters.")
        out.append("Member: \(who)\(designator.map { ", designator \($0)" } ?? "").")
        if let duty { out.append("Primary duty: \(duty).") }
        if let duties { out.append("Duties: \(duties.replacingOccurrences(of: "\n", with: " ").prefix(240)).") }
        if let command { out.append("Command: \(command).") }
        if let billet { out.append("Billet: \(billet).") }
        if let periodStart, let periodEnd { out.append("Period: \(periodStart) to \(periodEnd).") }
        let marks = traits.map { "\($0.name) \($0.mark.map { $0 == 0 ? "NOB" : "\($0).0" } ?? "blank")" }
        out.append("Trait marks: \(marks.joined(separator: "; ")).")
        if !strongest.isEmpty { out.append("Strongest traits: \(strongest.joined(separator: ", ")).") }
        if let r = recommendation { out.append("Promotion recommendation: \(r.rawValue).") }
        if let groupSize { out.append("Summary group: \(groupSize) observed reports.") }
        if requiresGRGB { out.append("GRGB comments are REQUIRED (O-5/O-6 FITREP).") }
        if leadershipFocus { out.append("Leadership must be a lead theme.") }
        out.append("Closing pushes for: \(nextStep).")
        return out.joined(separator: "\n")
    }

    /// The highest marked traits, best first (up to four).
    var strongest: [String] {
        let marked = traits.compactMap { t in t.mark.flatMap { $0 > 0 ? (t.name, $0) : nil } }
        guard let top = marked.map(\.1).max() else { return [] }
        return marked.filter { $0.1 >= max(top - 1, 1) }.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }

    /// Traits marked 1.0, or 2.0 when three or more are, which the comments must substantiate.
    var mustSubstantiate: [String] {
        let ones = traits.filter { $0.mark == 1 }.map(\.name)
        let twos = traits.filter { $0.mark == 2 }.map(\.name)
        return ones + (twos.count >= 3 ? twos : [])
    }
}

// MARK: - YN1's instructions

/// What YN1 learned from the reporting senior: the topic it asked about and the answer.
struct YN1Fact: Hashable {
    var topic: String
    var answer: String
}

/// What YN1 asks about.
enum YN1Topic: Hashable {
    case breakout, biggest, leadership, grgb, trait(String), milestones, push

    /// The label the fact carries in prompts.
    var label: String {
        switch self {
        case .breakout: "Breakout (opening line)"
        case .biggest: "Biggest accomplishment"
        case .leadership: "Leadership and developing Sailors"
        case .grgb: "GRGB example"
        case .trait(let t): "Example of \(t.lowercased())"
        case .milestones: "Qualifications, awards, milestones"
        case .push: "Closing push (next job or milestone)"
        }
    }
}

enum YN1 {
    /// The model's standing instructions for this report. Short, because the on-device model's context is small.
    static func instructions(_ brief: ComposerBrief) -> String {
        """
        You are YN1, a Navy Yeoman First Class who helps a reporting senior write \(brief.reportType.displayName) \
        performance comments (\(brief.block)) for \(brief.who). Be brief, direct and professional.

        Strong comments have: an opening breakout line built from the reporting senior's ranking (in the form \
        "#X OF Y <PEERS>!"); two to four short paragraphs, each led by a caps header naming the trait or role that \
        paragraph proves, starting with a strong action verb and ending with the measured result; and a closing line \
        in caps pushing for \(brief.nextStep), such as "\(closingExample(brief))".
        \(brief.leadershipFocus ? "Leadership and developing Sailors must be a lead theme.\n" : "")\
        \(brief.requiresGRGB ? "GRGB is required: describe a Get Real, Get Better behavior (finding the red, root cause analysis, fixing or elevating barriers, building learning teams, ownership) and its measured outcome.\n" : "")\
        Rules: use only facts and numbers the reporting senior gave. Never invent a number, percent, or count; \
        if a result has no number, describe it without one. Plain text only. Never mention marital status, family, \
        medical issues, unfinished investigations or NJP, letters of caution, failures of selection, award \
        recommendations, or civilian jobs.

        Report facts:
        \(brief.description)
        """
    }

    /// YN1's question about a topic, tailored to the member. Written in code rather than by the
    /// model: the on-device model tends to invent details when it words questions.
    static func question(_ topic: YN1Topic, brief: ComposerBrief, number: Int, of total: Int) -> String {
        let who = brief.isOfficer ? "this officer" : "this Sailor"
        let q: String
        switch topic {
        case .breakout:
            return firstQuestion(brief)
        case .biggest:
            q = "What was \(who)'s biggest accomplishment this period, and what changed because of it? Numbers help: people, percent, dollars, hours, readiness, inspection grades."
        case .leadership:
            q = brief.reportType == .chiefEval
                ? "How did they lead on the deckplates? Think Sailors qualified, advanced, retained or mentored, and the results."
                : "How did they lead and develop Sailors? Think qualifications, advancements, retention, or a team they built, with numbers."
        case .grgb:
            q = "For GRGB: what problem did they find (the red), what root cause did they uncover, what did they fix or elevate, and what was the measured result?"
        case .trait(let name):
            q = "Your \(name.lowercased()) mark is one of the highest. What's an example that proves it, with a result?"
        case .milestones:
            q = "Any qualifications, warfare pins, awards received, collateral duties or education completed this period? (Awards only once received, not recommended.)"
        case .push:
            q = "Last one: what should the closing push for? For example \(brief.nextStep). Any screening or next job you want named?"
        }
        return "(\(number)/\(total)) " + q
    }

    static func closingExample(_ b: ComposerBrief) -> String {
        if let g = b.grade {
            switch (g.kind, g.level) {
            case ("E", 1...4): return "ADVANCE TO PETTY OFFICER NOW!"
            case ("E", 5): return "ADVANCE TO FIRST CLASS NOW!"
            case ("E", 6): return "MAKE CHIEF NOW!"
            case ("E", 7): return "SELECT FOR SENIOR CHIEF NOW!"
            case ("E", 8): return "SELECT FOR MASTER CHIEF NOW!"
            case ("E", 9): return "READY FOR COMMAND MASTER CHIEF!"
            case ("O", 1...2): return "PROMOTE AHEAD OF PEERS!"
            case ("O", 3): return "MUST SELECT FOR DEPARTMENT HEAD!"
            case ("O", 4): return "SCREEN FOR XO/CO AND PROMOTE TO CDR!"
            case ("O", 5): return "SELECT FOR MAJOR COMMAND AND PROMOTE TO CAPTAIN NOW!"
            case ("O", 6): return "SELECT FOR FLAG NOW!"
            default: break
            }
        }
        return "PROMOTE AHEAD OF PEERS!"
    }

    /// YN1's first message on a blank canvas.
    static func greeting(_ brief: ComposerBrief) -> String {
        var s = "YN1 here. I'll help you write \(brief.block) for \(brief.who)."
        if !brief.strongest.isEmpty { s += " Your highest marks are in \(brief.strongest.prefix(3).joined(separator: ", ").lowercased()), so I'll build around those." }
        if brief.requiresGRGB { s += " This is an O-5/O-6 FITREP, so it needs specific GRGB comments with results." }
        s += " I'll ask \(topics(brief).count) quick questions; answer in your own words, say \"skip\" to move on, or tap Draft Now anytime."
        return s + "\n\n(1/\(topics(brief).count)) " + firstQuestion(brief)
    }

    static func firstQuestion(_ brief: ComposerBrief) -> String {
        let group = brief.groupSize.map { " (the summary group has \($0) observed report\($0 == 1 ? "" : "s"))" } ?? ""
        return "First, the breakout: where does this \(brief.isOfficer ? "officer" : "Sailor") rank among peers\(group), for example #2 of 9, or should it be a soft breakout?"
    }

    /// YN1's first message when the block already has comments.
    static func auditGreeting(_ brief: ComposerBrief) -> String {
        "YN1 here. You already have comments for \(brief.who). Tap Audit and I'll check them against EVALMAN and what boards look for, or tell me what to change, for example \"tighten the second paragraph\" or \"make the closing stronger\"."
    }

    /// The topics YN1 asks about, in order, before drafting. The first is the breakout.
    static func topics(_ brief: ComposerBrief) -> [YN1Topic] {
        var topics: [YN1Topic] = [.breakout, .biggest]
        if brief.leadershipFocus || brief.strongest.contains(where: { $0.contains("LEADERSHIP") }) { topics.append(.leadership) }
        if brief.requiresGRGB { topics.append(.grgb) }
        for t in brief.strongest where !t.contains("LEADERSHIP") && topics.count < 5 { topics.append(.trait(t)) }
        topics.append(.milestones)
        topics.append(.push)
        return topics
    }

    /// Whether a chat message asks YN1 to write the comments now.
    static func asksForDraft(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["draft", "write it", "go ahead", "that's all", "thats all", "that is all", "done"].contains { t.contains($0) }
    }

    /// The facts as a list for a prompt.
    static func factList(_ facts: [YN1Fact]) -> String {
        let real = facts.filter { !$0.answer.isBlank && !["skip", "n/a", "none"].contains($0.answer.trimmed.lowercased()) }
        guard !real.isEmpty else { return "(none yet)" }
        return real.map { "- \($0.topic): \($0.answer.trimmed)" }.joined(separator: "\n")
    }

    /// Numbers in a draft that appear nowhere in what the user gave YN1, which the model may have invented.
    static func unsupportedNumbers(_ draft: String, facts: [YN1Fact], current: String = "", brief: ComposerBrief) -> [String] {
        let source = facts.map(\.answer).joined(separator: " ") + " " + current + " " + brief.rate
        func numbers(_ s: String) -> Set<String> {
            Set(s.matches(of: /\d+(?:[.,]\d+)*/).map { String($0.output).replacingOccurrences(of: ",", with: "") })
        }
        let known = numbers(source)
        return numbers(draft).subtracting(known).subtracting(["1", "2", "3", "4"]).sorted()
    }
}

// MARK: - Audit

struct AuditFinding: Identifiable, Hashable {
    enum Level: Int, Comparable { case info, warning, error
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    var id: String
    var level: Level
    var message: String
}

/// Rules-based checks of the comments against EVALMAN chapter 13 and board writing practice.
func auditComments(_ text: String, brief: ComposerBrief, pitch: String?, reportType: ReportType) -> [AuditFinding] {
    var out: [AuditFinding] = []
    func add(_ id: String, _ level: AuditFinding.Level, _ message: String) { out.append(.init(id: id, level: level, message: message)) }
    let body = text.trimmed
    guard !body.isEmpty else { return [.init(id: "empty", level: .info, message: "The block is empty.")] }
    let lower = body.lowercased()
    let lines = body.components(separatedBy: "\n").filter { !$0.isBlank }

    if let fit = commentsFit(reportType, pitch: pitch, text: text), fit.overflow > 0 {
        add("fit", .error, "\(fit.overflow) line\(fit.overflow == 1 ? "" : "s") past the end of \(fit.layout.block). Cut words\(commentsPitch(pitch).size == 12 ? " or switch to 10 point" : "").")
    }

    // Opening breakout.
    let first = lines.first?.trimmed ?? ""
    let breakoutPattern = #"#\s*\d+|\bnumber (one|1)\b|\b(top|1st|one of)\b|\d+\s+of\s+\d+|\bmy (#|number|top|best|finest|most)"#
    if first.range(of: breakoutPattern, options: [.regularExpression, .caseInsensitive]) == nil {
        add("breakout", .warning, "The first line has no breakout (for example \"#2 of 9 \(brief.isOfficer ? "LTs" : "E-6s")\"). Boards read it first; use a soft breakout if you can't rank.")
    }

    // Closing statement.
    let last = lines.count > 1 ? lines.last!.trimmed : ""
    let letters = last.filter(\.isLetter)
    let closingWords = ["promote", "select", "advance", "screen", "must", "make", "ready", "command", "chief"]
    if last.isEmpty || !(letters == letters.uppercased() && closingWords.contains(where: { lower.hasSuffix($0) || last.lowercased().contains($0) })) {
        add("closing", .warning, "End with a closing line in caps that pushes for \(brief.nextStep), such as \"PROMOTE AHEAD OF PEERS!\"")
    }

    // Trait paragraphs.
    let paragraphs = body.components(separatedBy: "\n").map(\.trimmed).filter { $0.count > 60 }
    if paragraphs.count < 2 {
        add("paragraphs", .info, "Most strong comments carry three or four short paragraphs, each on one trait or role with a result.")
    }

    // Quantified results.
    let numbers = body.matches(of: /\d[\d,.]*\s*(%|percent|hours|hrs|\$|k\b|M\b|Sailors|personnel|members|days|events)?/).count
    if numbers < 3 {
        add("metrics", .warning, "Few numbers. Tie each accomplishment to a measurable result: percent, dollars, hours, people qualified, readiness.")
    }

    if brief.leadershipFocus && !lower.contains("lead") && !lower.contains("mentor") && !lower.contains("develop") {
        add("leadership", .warning, "No leadership comment. Boards look for it at \(brief.reportType == .chiefEval ? "every Chief" : "O-4 and above").")
    }
    if brief.requiresGRGB {
        let grgb = ["grgb", "get real", "get better", "red", "root cause", "barrier", "learning team", "ownership", "problem-solving", "problem solving"]
        if !grgb.contains(where: lower.contains) {
            add("grgb", .error, "O-5/O-6 FITREPs must comment on specific GRGB behaviors tied to measurable outcomes (BUPERSINST 1610.10G).")
        } else if lower.contains("grgb behaviors") || lower.contains("embraces the red") {
            add("grgb-generic", .warning, "GRGB comments must be specific: say what the member found, fixed or elevated and the measured result, not just \"embraces the red\".")
        }
    }
    for trait in brief.mustSubstantiate {
        let word = trait.split(separator: " ").first.map(String.init)?.lowercased() ?? trait.lowercased()
        if !lower.contains(word) {
            add("subst-\(trait)", .error, "\(trait) is marked low enough that the comments must substantiate it (EVALMAN 13-4).")
        }
    }
    if brief.recommendation == .significantProblems && !lower.contains("significant problem") && !lower.contains("retention") {
        add("sp", .error, "A Significant Problems recommendation must be substantiated in the comments.")
    }

    // Prohibited comments (EVALMAN 13-5).
    let prohibited: [(String, [String])] = [
        ("family or marital status", ["wife", "husband", "spouse", "married", "divorce", "his family", "her family", "children", "pregnan"]),
        ("medical issues", ["medical", "pregnan", "hypertension", "convalescent", "limdu", "injury", "surgery"]),
        ("letters of caution", ["letter of caution", "nonpunitive letter", "non-punitive letter"]),
        ("investigations", ["investigation", "ncis", "command investigation"]),
        ("failures of selection", ["failed to select", "failure of selection", "not selected", " fos "]),
        ("award recommendations", ["recommended for", "submitted for a", "pending award", "award pending"]),
        ("civilian employment", ["civilian employ", "civilian job", "civilian career", "private sector"]),
        ("resignation", ["resignation", "resign"]),
    ]
    for (what, words) in prohibited {
        if let hit = words.first(where: { lower.contains($0) }) {
            add("prohibited-\(what)", .error, "\"\(hit.trimmed)\" may be a prohibited comment on \(what) (EVALMAN 13-5). Remove it unless it is clearly allowed.")
        }
    }
    if body.contains("•") || body.contains("##") || body.range(of: #"(?<!\*)\*\*(?!\*)"#, options: .regularExpression) != nil {
        add("formatting", .info, "Bullets and markdown don't print on the form; use plain text, dashes, or caps headers.")
    }
    return out.sorted { $0.level > $1.level }
}

// MARK: - Drafts

/// A draft from YN1 tidied for the form: printable characters, no markdown, no
/// trailing spaces, and the opening and closing lines centered when they're short.
func tidyDraft(_ draft: String, columns: Int) -> String {
    let split = printable(draft).replacingOccurrences(of: #"(?<=[.!;])[ ]+(?=[A-Z][A-Z/&' -]{2,}[A-Z]:)"#, with: "\n", options: .regularExpression)
    var lines = split
        .replacingOccurrences(of: #"(?<!\*)\*\*(?!\*)"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "##", with: "")
        .components(separatedBy: "\n")
        .map { $0.trimmingTrailingSpaces() }
    // Bullet markers the model may add.
    lines = lines.map { line in
        var l = line.trimmingLeadingSpaces()
        for marker in ["- ", "* ", "• "] where l.hasPrefix(marker) { l = String(l.dropFirst(marker.count)) }
        return l
    }
    while lines.first?.isBlank == true { lines.removeFirst() }
    while lines.last?.isBlank == true { lines.removeLast() }
    // Collapse runs of blank lines to one.
    var collapsed: [String] = []
    for l in lines where !(l.isBlank && collapsed.last?.isBlank == true) { collapsed.append(l) }
    lines = collapsed
    func headline(_ l: String) -> Bool {
        let t = l.trimmed
        return !t.isEmpty && t.count < columns - 1 && t.range(of: #"^[A-Z][A-Z/&' -]{2,}:"#, options: .regularExpression) == nil
    }
    if let first = lines.first, headline(first) { lines[0] = centerLine(first, columns: columns) }
    if lines.count > 1, let last = lines.last, headline(last), last.filter(\.isLetter) == last.filter(\.isLetter).uppercased() {
        lines[lines.count - 1] = centerLine(last, columns: columns)
    }
    return lines.joined(separator: "\n")
}
