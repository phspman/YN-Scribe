//
//  Validation.swift
//  YN Scribe
//
//  Required fields, DTE vocabulary, NOB constraints and promotion rules from the
//  AccDB lookup lists and BUPERSINST 1610.10H. Ported rule-for-rule from
//  packages/core/src/validation.ts; issue ids are identical so this app and
//  the web version report the same problems the same way.
//

import Foundation

enum ValidationSeverity: String, Hashable {
    case error, warning
}

struct ValidationIssue: Hashable, Identifiable {
    var id: String
    var severity: ValidationSeverity
    /// Form block(s) or trait title the issue belongs to, for display.
    var field: String
    var message: String
}

struct ValidationResult {
    var issues: [ValidationIssue]
    var errors: [ValidationIssue] { issues.filter { $0.severity == .error } }
    var warnings: [ValidationIssue] { issues.filter { $0.severity == .warning } }
    var isValid: Bool { errors.isEmpty }
}

func validateEvaluation(_ e: Evaluation, lookups: LookupCatalog = .dte) -> ValidationResult {
    var v = Validator(e: e, lookups: lookups)
    v.requiredIdentity()
    v.periodAndOccasion()
    v.typeFlags()
    v.lookupVocabulary()
    v.traitScores()
    v.promotionAndAdverse()
    v.nobConstraints()
    v.partialNOB()
    v.reportingSenior()
    v.commentsFitCheck()
    return ValidationResult(issues: v.issues)
}

private struct Validator {
    let e: Evaluation
    let lookups: LookupCatalog
    var issues: [ValidationIssue] = []

    mutating func add(_ id: String, _ severity: ValidationSeverity, _ field: String, _ message: String) {
        issues.append(ValidationIssue(id: id, severity: severity, field: field, message: message))
    }

    func traitName(_ t: Trait) -> String { t.displayName(for: e.reportType) }

    // MARK: Comments fit (the web version rule)

    mutating func commentsFitCheck() {
        guard let fit = commentsFit(e.reportType, pitch: e.commentsPitch, text: e.comments), fit.overflow > 0 else { return }
        let l = fit.layout
        add("comments.overflow", .error, l.block,
            "Comments run \(fit.lines.count) lines; \(l.block) holds \(l.lines) at \(l.size) POINT. "
            + "The last \(fit.overflow == 1 ? "line" : "\(fit.overflow) lines") won't print.")
    }

    // MARK: Required fields

    mutating func requiredIdentity() {
        let m = e.member
        if m.lastName.isBlank { add("req.lastName", .error, "Block 1", "Last name is required.") }
        if m.firstName.isBlank { add("req.firstName", .error, "Block 1", "First name is required.") }
        if m.rate.isBlank { add("req.rate", .error, "Block 2", "Rate/rank is required.") }
        if m.uic.isBlank { add("req.uic", .error, "Block 6", "UIC is required.") }
        if e.command.isBlank { add("req.command", .error, "Block 7", "Ship/Station is required.") }
        if e.promotionStatus.isBlank { add("req.promoStatus", .error, "Block 8", "Promotion status is required.") }
        if e.physicalReadiness.isBlank { add("req.pfa", .error, "Block 20", "Physical readiness is required.") }
        if e.billetSubcategory.isBlank { add("req.billet", .error, "Block 21", "Billet subcategory is required.") }
        if m.social.isBlank {
            add("req.ssn", .warning, "Block 4", "SSN is required for official PES filing (prefer last-4 locally until export).")
        }
        // Enlisted Sailors have no designator, so only the officer FITREP asks for one.
        if e.reportType == .fitRep && m.designator.isBlank {
            add("req.desig", .warning, "Block 3", "Designator is usually required on FITREP.")
        }
    }

    // MARK: Period and occasion

    mutating func periodAndOccasion() {
        let start = parseISODate(e.periodStart)
        let end = parseISODate(e.periodEnd)

        if let start, let end {
            if compareDates(end, start) < 0 {
                add("period.order", .error, "Blocks 14–15", "Period end must be on or after period start.")
            }
            let span = monthDaySpan(start, end)
            if span.months > 15 || (span.months == 15 && span.days > 0) {
                add("period.max", .error, "Blocks 14–15", "Period exceeds the 15-month maximum authorized for a report.")
            }
        } else {
            add("period.missing", .error, "Blocks 14–15", "Period start and end dates are required.")
        }

        if ![e.periodic, e.detInd, e.frocking, e.special].contains(true) {
            add("occ.missing", .error, "Blocks 10–13",
                "Select at least one occasion for report (Periodic, Detachment, Frocking, or Special).")
        }

        if e.periodic, let end, let hint = periodEndHint(e, lookups: lookups) {
            let actual = formatDayMonth(end) // e.g. 30SEP
            let normalizedHint = hint.trimmed.uppercased() // e.g. SEP30
            // Compare month loosely first (as the first Swift app did), then exact MMMdd.
            if !actual.contains(String(normalizedHint.prefix(3))) && !normalizedHint.contains(String(actual.suffix(3))) {
                let alt = formatMonthDay(end)
                if alt != normalizedHint {
                    add("period.hint", .warning, "Block 15",
                        "Periodic end date (\(alt)) does not match PerDates hint \(normalizedHint) for this grade.")
                }
            }
        }

        if isWhollyNOB(e), let start, let end {
            let inclusiveDays = daysBetween(start, end) + 1
            if inclusiveDays < 10 {
                add("nob.short", .warning, "Blocks 14–15",
                    "Periods under 10 days are normally covered by a PIM, not an NOB report (BUPERSINST 1610.10 ch. 6).")
            } else if inclusiveDays > 93 {
                add("nob.long", .warning, "Blocks 14–15",
                    "Typical NOB periods are ≤ 3 months; longer NOBs need justification in comments.")
            }
        }
    }

    mutating func typeFlags() {
        let selected = [e.regularFlag, e.concurrentFlag, e.nobFlag, e.opsCdrFlag].filter { $0 }.count
        if selected == 0 {
            add("type.missing", .error, "Blocks 16–17", "Select a report type (Regular, Concurrent, NOB, or Ops Cdr).")
        } else if selected > 1 {
            add("type.multi", .error, "Blocks 16–17", "Report type flags must be mutually exclusive.")
        }
    }

    // MARK: Vocabulary (DTE / AccDB lists)

    mutating func lookupVocabulary() {
        if let status = e.promotionStatus, !status.isEmpty {
            let allowed = Set(lookups.promotionStatuses.map(\.promotionStatusDn))
            if !allowed.isEmpty && !allowed.contains(status) {
                add("vocab.promoStatus", .error, "Block 8", "Promotion status “\(status)” is not in the DTE PromotionStatus list.")
            }
        }
        if let pfa = e.physicalReadiness, !pfa.isEmpty, !lookups.physicalReadinessPickerValues.contains(pfa) {
            add("vocab.pfa", .error, "Block 20", "Physical readiness “\(pfa)” is not in the AccDB/DTE vocabulary.")
        }
        if let billet = e.billetSubcategory, !billet.isEmpty {
            let allowed = Set(lookups.billetSubcategories.map(\.billetSubCatDn))
            if !allowed.isEmpty && !allowed.contains(billet) {
                add("vocab.billet", .error, "Block 21", "Billet subcategory “\(billet)” is not in the DTE BilletSubCat list.")
            }
        }
        if let promo = e.individualRecommendation {
            let labels = Set(lookups.promotionRecommendations.map(\.promotionDn))
            let values = Set(lookups.promotionRecommendations.map(\.value))
            if !labels.isEmpty && !labels.contains(promo.rawValue) && !values.contains(promo.accdbValue) {
                add("vocab.promo", .error, "Block 42", "Promotion recommendation “\(promo.rawValue)” is not in the DTE PromotionRecom list.")
            }
        } else if !isWhollyNOB(e) {
            add("req.promo", .error, "Block 42", "Individual promotion recommendation is required.")
        }

        let rate = e.member.rate
        if !rate.isEmpty {
            let navy = Set(lookups.ranks.map { $0.rankRate.trimmed })
            let other = Set(lookups.otherRanks.map(\.othRank))
            let grade = lookups.paygrade(forRate: rate)
            if !navy.isEmpty && !navy.contains(rate) && !other.contains(rate) {
                add("vocab.rank", .warning, "Block 2", "Rate/rank “\(rate)” was not found in DTE RankRating/OtherRanks catalogs.")
            } else if let grade, !isValidGradeBand(grade) {
                add("vocab.grade", .error, "Block 2", "Grade “\(grade)” must be E1–E9, W1–W5, or O1–O9 (DTE validation fragment).")
            }
        }

        if !lookups.traitPerformance.isEmpty {
            let allowedScores = Set(lookups.traitPerformance.map(\.score))
            for trait in e.activeTraits {
                if let score = e.traitScores[trait], !allowedScores.contains(score) {
                    add("vocab.trait.\(trait.accdbColumn)", .error, traitName(trait),
                        "Trait score \(score) is outside the DTE TraitPerformance scale (NOB / 1–5).")
                }
            }
        }

        if let state = e.reportingSenior?.state, !state.isEmpty {
            let allowed = Set(lookups.states.map(\.stateCd))
            if !allowed.isEmpty && !allowed.contains(state) {
                add("vocab.state", .warning, "Block 44", "State “\(state)” is not in the DTE StateTbl list.")
            }
        }
    }

    // MARK: Traits

    mutating func traitScores() {
        for trait in e.activeTraits {
            let column = trait.accdbColumn
            if let score = e.traitScores[trait] {
                if score < 0 || score > 5 {
                    add("trait.range.\(column)", .error, traitName(trait), "Trait score must be NOB (0) or 1–5.")
                }
            } else if !isWhollyNOB(e) {
                add("trait.missing.\(column)", .error, traitName(trait),
                    "Observed reports require a trait mark (NOB or 1–5) for \(column).")
            }
        }
    }

    func lowAt(_ trait: Trait) -> Bool {
        let s = e.traitScores[trait] ?? 0
        return s > 0 && s <= 2
    }

    mutating func promotionAndAdverse() {
        guard let promo = e.individualRecommendation, promo != .nob else { return }
        let graded = gradedTraitScores(e)
        let ones = graded.filter { $0 == 1 }.count
        let twos = graded.filter { $0 == 2 }.count
        let promotable = [.promotable, .mustPromote, .earlyPromote].contains(promo)
        let mpep = promo == .mustPromote || promo == .earlyPromote

        // BUPERSINST 1610.10H, block 42 note 2: non-LDO (6xxx) ensigns and LTJGs get Promotable at most.
        let grade = lookups.paygrade(forRate: e.member.rate.trimmed)
        if (grade == "O1" || grade == "O2") && mpep && !e.member.designator.trimmed.hasPrefix("6") {
            add("promo.o1o2", .error, "Block 42", "Ensigns and LTJGs other than LDOs (6xxx) can be recommended Promotable at most.")
        }
        if ones > 0 && promotable {
            add("adverse.1.0", .error, "Block 42", "Promotable or higher is not allowed with any trait graded 1.0.")
        }
        if twos >= 3 && promotable {
            add("adverse.three2", .error, "Block 42", "Promotable or higher is not allowed with three or more traits graded 2.0.")
        }
        if twos > 0 && mpep {
            add("promo.mpep2", .error, "Block 42",
                "Must Promote and Early Promote are not allowed with any trait graded 2.0; Promotable is the highest allowed.")
        }
        if e.reportType == .chiefEval {
            if promotable && lowAt(.missionAccomplishment) {
                add("adverse.accountability", .error, traitName(.missionAccomplishment),
                    "Promotable or higher is not allowed with Accountability graded 2.0 or below.")
            }
        } else {
            if promotable && lowAt(.equalOpportunity) {
                add("adverse.eo", .error, traitName(.equalOpportunity),
                    "Promotable or higher is not allowed with Command or Organizational Climate/Equal Opportunity graded 2.0 or below.")
            }
            if promotable && lowAt(.militaryBearing) {
                add("adverse.mil", .error, traitName(.militaryBearing),
                    "Promotable or higher is not allowed with Military Bearing/Character graded 2.0 or below.")
            }
        }
        if graded.isEmpty {
            add("promo.allNob", .error, "Block 42", "A non-NOB promotion recommendation requires at least one graded trait (1–5).")
        }
    }

    // MARK: Wholly NOB (block 16)

    mutating func nobConstraints() {
        guard isWhollyNOB(e) else { return }
        for trait in e.activeTraits {
            if let score = e.traitScores[trait], score != 0 {
                add("nob.trait.\(trait.accdbColumn)", .error, traitName(trait),
                    "Wholly NOB reports must leave traits blank/NOB (block 16). Graded traits require an Observed report.")
            }
        }
        if let promo = e.individualRecommendation, promo != .nob {
            add("nob.promo", .error, "Block 42", "Wholly NOB reports must use promotion recommendation NOB.")
        } else if e.individualRecommendation == nil {
            add("nob.promo.missing", .error, "Block 42", "Wholly NOB reports require promotion recommendation NOB.")
        }
        if !e.primaryRecommendation.isBlank || !e.secondaryRecommendation.isBlank {
            add("nob.career", .error, "Block 40",
                "Career recommendations are not permitted on wholly NOB reports (leave Block 40 blank).")
        }
        if let billet = e.billetSubcategory, !billet.isEmpty, billet != "NA" {
            add("nob.billet", .error, "Block 21", "NOB reports must use billet subcategory NA.")
        }
        let summaryFilled = [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].contains { v in
            guard let t = v?.trimmed else { return false }
            return !t.isEmpty && t != "0"
        }
        if summaryFilled {
            add("nob.summary", .error, "Block 43", "Promotion recommendation summary must be blank on wholly NOB reports.")
        }
        if e.comments.isBlank && e.commentsPitch.isBlank {
            add("nob.comments", .warning, "Block 41",
                "NOB comments should state the reason (TEMADD, school, fellowship, etc.) and stay administrative/training-focused.")
        }
        if e.commandEmploymentAchievements.isBlank {
            add("nob.achievements", .warning, "Block 28", "NOB reports should include a brief command employment statement.")
        }
        if e.primaryDutyAbbrev.isBlank && e.primaryCollateralDuties.isBlank {
            add("nob.duties", .warning, "Block 29", "NOB reports should include primary/collateral duty statements.")
        }
    }

    /// Observed report with NOB promotion and ≤ 3 graded traits (BUPERSINST 6-3).
    mutating func partialNOB() {
        guard !isWhollyNOB(e) else { return }
        let graded = gradedTraitScores(e)
        let promoIsNOB = e.individualRecommendation == nil || e.individualRecommendation == .nob

        if promoIsNOB {
            if graded.count > 3 {
                add("partial.tooMany", .error, "Blocks 33–39 / 42",
                    "An Observed report with NOB promotion recommendation may grade at most three traits; mark the rest NOB.")
            } else if !graded.isEmpty && e.comments.isBlank && e.commentsPitch.isBlank {
                add("partial.reason", .warning, "Block 41",
                    "Explain why no promotion recommendation was made when grading up to three traits (BUPERSINST 6-3).")
            }
        }
        // 6-3: an Observed report with an NOB recommendation can't carry a 1.0, a 2.0 or below in
        // Command or Organizational Climate/EO or Character (FITREP, EVAL), or three 2.0s.
        if e.individualRecommendation == .nob && !graded.isEmpty {
            var reasons: [String] = []
            if graded.contains(1) { reasons.append("a trait graded 1.0") }
            if e.reportType != .chiefEval {
                if lowAt(.equalOpportunity) { reasons.append("\(traitName(.equalOpportunity)) at 2.0 or below") }
                if lowAt(.militaryBearing) { reasons.append("\(traitName(.militaryBearing)) at 2.0 or below") }
            }
            if graded.filter({ $0 == 2 }).count >= 3 { reasons.append("three traits graded 2.0") }
            if !reasons.isEmpty {
                add("partial.adverse", .error, "Block 42",
                    "An Observed report with an NOB promotion recommendation can't be submitted with \(reasons.joined(separator: ", ")) (BUPERSINST 1610.10H, 6-3).")
            }
        }
        if !promoIsNOB && !graded.isEmpty && graded.count < 3 {
            add("partial.minThree", .warning, "Blocks 33–39",
                "Fewer than three graded traits with a promotion recommendation is unusual; confirm this is intentional.")
        }
    }

    mutating func reportingSenior() {
        let rs = e.reportingSenior
        if rs?.last.isBlank ?? true { add("rs.last", .error, "Block 22", "Reporting senior last name is required.") }
        if (rs?.rank ?? "").isBlank { add("rs.grade", .error, "Block 23", "Reporting senior grade is required.") }
        if rs?.title.isBlank ?? true { add("rs.title", .warning, "Block 25", "Reporting senior title is usually required.") }
        if rs?.uic.isBlank ?? true { add("rs.uic", .warning, "Block 26", "Reporting senior UIC is usually required.") }
        if rs?.ssn.isBlank ?? true {
            add("rs.ssn", .warning, "Block 27", "Reporting senior SSN is required to compute RSCA for official filing.")
        }
    }
}

// MARK: - Helpers

func isWhollyNOB(_ e: Evaluation) -> Bool { e.nobFlag || e.evalType == .notObserved }

/// Scores of the active traits that are graded 1 or higher (NOB/blank excluded).
func gradedTraitScores(_ e: Evaluation) -> [Int] {
    e.activeTraits.compactMap { e.traitScores[$0] }.filter { $0 >= 1 }
}

/// DTE fragment: grade must be E1–E9, W1–W5, or O1–O9.
func isValidGradeBand(_ grade: String) -> Bool {
    let g = grade.trimmed.uppercased()
    guard let kind = g.first, "EWO".contains(kind), let n = Int(g.dropFirst()), g.dropFirst().allSatisfy(\.isNumber) else { return false }
    return kind == "W" ? (1...5).contains(n) : (1...9).contains(n)
}

/// DTE PerDates periodic end (e.g. "OCT31") for the member's grade, if known.
func periodEndHint(_ e: Evaluation, lookups: LookupCatalog = .dte) -> String? {
    let rate = e.member.rate
    guard !rate.isEmpty else { return nil }
    if let rank = lookups.ranks.first(where: { $0.rankRate.trimmed == rate }) {
        let grade = rank.grade.trimmed
        if let match = lookups.periodicDates.first(where: { $0.perGRADE.trimmed == grade }) { return match.perDATE }
    }
    let lower = rate.lowercased()
    return lookups.periodicDates.first { !$0.perGRADE.isEmpty && lower.contains($0.perGRADE.lowercased()) }?.perDATE
}

/// Paygrade for a report's rate, or the rate itself uppercased when the DTE doesn't know it.
func paygradeOrRate(_ e: Evaluation, lookups: LookupCatalog = .dte) -> String {
    let rate = e.member.rate.trimmed
    return lookups.paygrade(forRate: rate) ?? rate.uppercased()
}
