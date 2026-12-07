//
//  FitrepValidation.swift
//  YN Scribe
//
//  Validation v1 — required fields, DTE vocab, and NOB constraints from
//  AccDB lookup lists + BUPERSINST 1610.10 (clean-room; no EXE decompile).
//

import Foundation

enum ValidationSeverity: String, Codable, Sendable {
    case error
    case warning
}

struct ValidationIssue: Identifiable, Hashable, Sendable {
    let id: String
    let severity: ValidationSeverity
    let field: String
    let message: String

    init(id: String, severity: ValidationSeverity, field: String, message: String) {
        self.id = id
        self.severity = severity
        self.field = field
        self.message = message
    }
}

struct FitrepValidationResult: Sendable {
    var issues: [ValidationIssue]

    var errors: [ValidationIssue] { issues.filter { $0.severity == .error } }
    var warnings: [ValidationIssue] { issues.filter { $0.severity == .warning } }
    var isValid: Bool { errors.isEmpty }
}

enum FitrepValidator {
    /// Official FITREP trait set used for v1 validation (blocks 33–39).
    static let fitrepTraits = Trait.fitrepTraits

    static func activeTraits(for evaluation: Evaluation) -> [Trait] {
        evaluation.activeTraits
    }

    static func validate(
        _ evaluation: Evaluation,
        lookups: LookupCatalog = .shared
    ) -> FitrepValidationResult {
        var issues: [ValidationIssue] = []

        validateRequiredIdentity(&issues, evaluation)
        validatePeriodAndOccasion(&issues, evaluation, lookups: lookups)
        validateTypeFlags(&issues, evaluation)
        validateLookupVocabulary(&issues, evaluation, lookups: lookups)
        validateTraitScores(&issues, evaluation)
        validatePromotionAndAdverse(&issues, evaluation)
        validateNOBConstraints(&issues, evaluation)
        validatePartialNOB(&issues, evaluation)
        validateReportingSenior(&issues, evaluation)

        return FitrepValidationResult(issues: issues)
    }

    // MARK: - Required fields

    private static func validateRequiredIdentity(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        let member = evaluation.member
        if blank(member?.lastName) {
            issues.append(.init(id: "req.lastName", severity: .error, field: "Block 1", message: "Last name is required."))
        }
        if blank(member?.firstName) {
            issues.append(.init(id: "req.firstName", severity: .error, field: "Block 1", message: "First name is required."))
        }
        if blank(member?.rate) {
            issues.append(.init(id: "req.rate", severity: .error, field: "Block 2", message: "Rate/rank is required."))
        }
        if blank(member?.uic) {
            issues.append(.init(id: "req.uic", severity: .error, field: "Block 6", message: "UIC is required."))
        }
        if blank(evaluation.command) {
            issues.append(.init(id: "req.command", severity: .error, field: "Block 7", message: "Ship/Station is required."))
        }
        if blank(evaluation.promotionStatus) {
            issues.append(.init(id: "req.promoStatus", severity: .error, field: "Block 8", message: "Promotion status is required."))
        }
        if blank(evaluation.physicalReadiness) {
            issues.append(.init(id: "req.pfa", severity: .error, field: "Block 20", message: "Physical readiness is required."))
        }
        if blank(evaluation.billetSubcategory) {
            issues.append(.init(id: "req.billet", severity: .error, field: "Block 21", message: "Billet subcategory is required."))
        }
        if blank(member?.social) {
            issues.append(.init(id: "req.ssn", severity: .warning, field: "Block 4", message: "SSN is required for official PES filing (prefer last-4 locally until export)."))
        }
        // Enlisted Sailors have no designator, so only the officer FITREP asks for one.
        if evaluation.reportType == .fitRep && blank(member?.designator) {
            issues.append(.init(id: "req.desig", severity: .warning, field: "Block 3", message: "Designator is usually required on FITREP."))
        }
    }

    private static func validatePeriodAndOccasion(
        _ issues: inout [ValidationIssue],
        _ evaluation: Evaluation,
        lookups: LookupCatalog
    ) {
        if evaluation.periodEnd < evaluation.periodStart {
            issues.append(.init(id: "period.order", severity: .error, field: "Blocks 14–15", message: "Period end must be on or after period start."))
        }

        let start = startOfDay(evaluation.periodStart)
        let end = startOfDay(evaluation.periodEnd)
        let dayCount = Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
        // Inclusive span ≈ dayCount + 1
        let inclusiveDays = dayCount + 1
        let monthSpan = Calendar.current.dateComponents([.month, .day], from: start, to: end)
        if (monthSpan.month ?? 0) > 15 || ((monthSpan.month ?? 0) == 15 && (monthSpan.day ?? 0) > 0) {
            issues.append(.init(id: "period.max", severity: .error, field: "Blocks 14–15", message: "Period exceeds the 15-month maximum authorized for a report."))
        }

        let occasionCount = [evaluation.periodic, evaluation.detInd, evaluation.frocking, evaluation.special].filter { $0 }.count
        if occasionCount == 0 {
            issues.append(.init(id: "occ.missing", severity: .error, field: "Blocks 10–13", message: "Select at least one occasion for report (Periodic, Detachment, Frocking, or Special)."))
        }

        if evaluation.periodic, let hint = periodEndHint(for: evaluation, lookups: lookups) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "ddMMM"
            formatter.timeZone = TimeZone(identifier: "America/Chicago")
            let actual = formatter.string(from: evaluation.periodEnd).uppercased()
            let normalizedHint = hint.trimmingCharacters(in: .whitespaces).uppercased()
            // PerDates values look like OCT31 / JUL15 — compare month+day loosely.
            if !actual.contains(String(normalizedHint.prefix(3))) && !normalizedHint.contains(String(actual.suffix(3))) {
                // Also try MMMDD match against hint like OCT31
                let altFormatter = DateFormatter()
                altFormatter.locale = Locale(identifier: "en_US_POSIX")
                altFormatter.dateFormat = "MMMdd"
                altFormatter.timeZone = TimeZone(identifier: "America/Chicago")
                let alt = altFormatter.string(from: evaluation.periodEnd).uppercased()
                if alt != normalizedHint {
                    issues.append(.init(
                        id: "period.hint",
                        severity: .warning,
                        field: "Block 15",
                        message: "Periodic end date (\(alt)) does not match PerDates hint \(normalizedHint) for this grade."
                    ))
                }
            }
        }

        if isWhollyNOB(evaluation) {
            if inclusiveDays < 10 {
                issues.append(.init(id: "nob.short", severity: .warning, field: "Blocks 14–15", message: "Periods under 10 days are normally covered by a PIM, not an NOB report (BUPERSINST 1610.10 ch. 6)."))
            } else if inclusiveDays > 93 {
                issues.append(.init(id: "nob.long", severity: .warning, field: "Blocks 14–15", message: "Typical NOB periods are ≤ 3 months; longer NOBs need justification in comments."))
            }
        }
    }

    private static func validateTypeFlags(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        let typeFlags = [evaluation.regularFlag, evaluation.concurrentFlag, evaluation.nobFlag, evaluation.opsCdrFlag]
        let selected = typeFlags.filter { $0 }.count
        if selected == 0 {
            issues.append(.init(id: "type.missing", severity: .error, field: "Blocks 16–17", message: "Select a report type (Regular, Concurrent, NOB, or Ops Cdr)."))
        } else if selected > 1 {
            issues.append(.init(id: "type.multi", severity: .error, field: "Blocks 16–17", message: "Report type flags must be mutually exclusive."))
        }
    }

    // MARK: - Vocabulary (DTE / AccDB lists)

    private static func validateLookupVocabulary(
        _ issues: inout [ValidationIssue],
        _ evaluation: Evaluation,
        lookups: LookupCatalog
    ) {
        if let status = evaluation.promotionStatus, !status.isEmpty {
            let allowed = Set(lookups.promotionStatuses.map(\.promotionStatusDn))
            if !allowed.isEmpty && !allowed.contains(status) {
                issues.append(.init(id: "vocab.promoStatus", severity: .error, field: "Block 8", message: "Promotion status “\(status)” is not in the DTE PromotionStatus list."))
            }
        }

        if let pfa = evaluation.physicalReadiness, !pfa.isEmpty {
            let allowed = Set(lookups.physicalReadinessPickerValues)
            if !allowed.contains(pfa) {
                issues.append(.init(id: "vocab.pfa", severity: .error, field: "Block 20", message: "Physical readiness “\(pfa)” is not in the AccDB/DTE vocabulary."))
            }
        }

        if let billet = evaluation.billetSubcategory, !billet.isEmpty {
            let allowed = Set(lookups.billetSubcategories.map(\.billetSubCatDn))
            if !allowed.isEmpty && !allowed.contains(billet) {
                issues.append(.init(id: "vocab.billet", severity: .error, field: "Block 21", message: "Billet subcategory “\(billet)” is not in the DTE BilletSubCat list."))
            }
        }

        if let promo = evaluation.individualRecommendation {
            let allowedLabels = Set(lookups.promotionRecommendations.map(\.promotionDn))
            let allowedValues = Set(lookups.promotionRecommendations.map(\.value))
            if !allowedLabels.isEmpty {
                let ok = allowedLabels.contains(promo.displayName) || allowedValues.contains(promo.accdbValue)
                if !ok {
                    issues.append(.init(id: "vocab.promo", severity: .error, field: "Block 42", message: "Promotion recommendation “\(promo.displayName)” is not in the DTE PromotionRecom list."))
                }
            }
        } else if !isWhollyNOB(evaluation) {
            issues.append(.init(id: "req.promo", severity: .error, field: "Block 42", message: "Individual promotion recommendation is required."))
        }

        if let rate = evaluation.member?.rate, !rate.isEmpty {
            let navy = Set(lookups.ranks.map { $0.rankRate.trimmingCharacters(in: .whitespaces) })
            let other = Set(lookups.otherRanks.map(\.othRank))
            if !navy.isEmpty && !navy.contains(rate) && !other.contains(rate) {
                issues.append(.init(id: "vocab.rank", severity: .warning, field: "Block 2", message: "Rate/rank “\(rate)” was not found in DTE RankRating/OtherRanks catalogs."))
            } else if let grade = grade(for: rate, lookups: lookups), !isValidGradeBand(grade) {
                issues.append(.init(id: "vocab.grade", severity: .error, field: "Block 2", message: "Grade “\(grade)” must be E1–E9, W1–W5, or O1–O9 (DTE validation fragment)."))
            }
        }

        if !lookups.traitPerformance.isEmpty {
            let allowedScores = Set(lookups.traitPerformance.map(\.score))
            for trait in activeTraits(for: evaluation) {
                if let score = scoreValue(for: trait, in: evaluation), !allowedScores.contains(score) {
                    issues.append(.init(
                        id: "vocab.trait.\(trait.accdbColumn)",
                        severity: .error,
                        field: trait.displayName(for: evaluation.reportType),
                        message: "Trait score \(score) is outside the DTE TraitPerformance scale (NOB / 1–5)."
                    ))
                }
            }
        }

        if let state = evaluation.reportingSenior?.state, !state.isEmpty {
            let allowed = Set(lookups.states.map(\.stateCd))
            if !allowed.isEmpty && !allowed.contains(state) {
                issues.append(.init(id: "vocab.state", severity: .warning, field: "Block 44", message: "State “\(state)” is not in the DTE StateTbl list."))
            }
        }
    }

    // MARK: - Traits

    private static func validateTraitScores(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        for trait in activeTraits(for: evaluation) {
            if let score = scoreValue(for: trait, in: evaluation) {
                if score < 0 || score > 5 {
                    issues.append(.init(
                        id: "trait.range.\(trait.accdbColumn)",
                        severity: .error,
                        field: trait.displayName(for: evaluation.reportType),
                        message: "Trait score must be NOB (0) or 1–5."
                    ))
                }
            } else if !isWhollyNOB(evaluation) {
                issues.append(.init(
                    id: "trait.missing.\(trait.accdbColumn)",
                    severity: .error,
                    field: trait.displayName(for: evaluation.reportType),
                    message: "Observed reports require a trait mark (NOB or 1–5) for \(trait.accdbColumn)."
                ))
            }
        }
    }

    private static func validatePromotionAndAdverse(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        guard let promo = evaluation.individualRecommendation, promo != .nob else { return }

        let graded = gradedTraitScores(evaluation)
        let ones = graded.filter { $0 == 1 }.count
        let twos = graded.filter { $0 == 2 }.count
        let isChief = evaluation.reportType == .chiefEval
        // Graded at 2.0 or below (0 is NOB, nil is unmarked).
        func low(_ trait: Trait) -> Bool {
            let s = scoreValue(for: trait, in: evaluation) ?? 0
            return s > 0 && s <= 2
        }

        let isPromotableOrHigher: Bool = {
            switch promo {
            case .promotable, .mustPromote, .earlyPromote: return true
            default: return false
            }
        }()

        // BUPERSINST 1610.10H, encl (2), ch 1, block 42: Promotable allows up to two 2.0 traits, but not
        // in Character or Equal Opportunity; Must Promote and Early Promote allow none; Command or
        // Organizational Climate/EO (FITREP, EVAL) and Accountability (CHIEFEVAL) must be 3.0 or higher.
        if ones > 0 && isPromotableOrHigher {
            issues.append(.init(id: "adverse.1.0", severity: .error, field: "Block 42", message: "Promotable or higher is not allowed with any trait graded 1.0."))
        }
        if twos >= 3 && isPromotableOrHigher {
            issues.append(.init(id: "adverse.three2", severity: .error, field: "Block 42", message: "Promotable or higher is not allowed with three or more traits graded 2.0."))
        }
        if twos > 0 && (promo == .mustPromote || promo == .earlyPromote) {
            issues.append(.init(id: "promo.mpep2", severity: .error, field: "Block 42", message: "Must Promote and Early Promote are not allowed with any trait graded 2.0; Promotable is the highest allowed."))
        }
        if isChief {
            if isPromotableOrHigher && low(.missionAccomplishment) {
                issues.append(.init(id: "adverse.accountability", severity: .error, field: Trait.missionAccomplishment.displayName(for: evaluation.reportType), message: "Promotable or higher is not allowed with Accountability graded 2.0 or below."))
            }
        } else {
            if isPromotableOrHigher && low(.equalOpportunity) {
                issues.append(.init(id: "adverse.eo", severity: .error, field: Trait.equalOpportunity.displayName(for: evaluation.reportType), message: "Promotable or higher is not allowed with Command or Organizational Climate/Equal Opportunity graded 2.0 or below."))
            }
            if isPromotableOrHigher && low(.militaryBearing) {
                issues.append(.init(id: "adverse.mil", severity: .error, field: Trait.militaryBearing.displayName(for: evaluation.reportType), message: "Promotable or higher is not allowed with Military Bearing/Character graded 2.0 or below."))
            }
        }

        if graded.isEmpty {
            issues.append(.init(id: "promo.allNob", severity: .error, field: "Block 42", message: "A non-NOB promotion recommendation requires at least one graded trait (1–5)."))
        }
    }

    // MARK: - Wholly NOB (block 16)

    private static func validateNOBConstraints(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        guard isWhollyNOB(evaluation) else { return }

        for trait in activeTraits(for: evaluation) {
            if let score = scoreValue(for: trait, in: evaluation), score != 0 {
                issues.append(.init(
                    id: "nob.trait.\(trait.accdbColumn)",
                    severity: .error,
                    field: trait.displayName(for: evaluation.reportType),
                    message: "Wholly NOB reports must leave traits blank/NOB (block 16). Graded traits require an Observed report."
                ))
            }
        }

        if let promo = evaluation.individualRecommendation, promo != .nob {
            issues.append(.init(id: "nob.promo", severity: .error, field: "Block 42", message: "Wholly NOB reports must use promotion recommendation NOB."))
        } else if evaluation.individualRecommendation == nil {
            issues.append(.init(id: "nob.promo.missing", severity: .error, field: "Block 42", message: "Wholly NOB reports require promotion recommendation NOB."))
        }

        if !blank(evaluation.primaryRecommendation) || !blank(evaluation.secondaryRecommendation) {
            issues.append(.init(id: "nob.career", severity: .error, field: "Block 40", message: "Career recommendations are not permitted on wholly NOB reports (leave Block 40 blank)."))
        }

        if let billet = evaluation.billetSubcategory, !billet.isEmpty, billet != "NA" {
            issues.append(.init(id: "nob.billet", severity: .error, field: "Block 21", message: "NOB reports must use billet subcategory NA."))
        }

        let summaryFilled = [evaluation.summarySP, evaluation.summaryProg, evaluation.summaryProm, evaluation.summaryMP, evaluation.summaryEP]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .contains { !$0.isEmpty && $0 != "0" }
        if summaryFilled {
            issues.append(.init(id: "nob.summary", severity: .error, field: "Block 43", message: "Promotion recommendation summary must be blank on wholly NOB reports."))
        }

        if blank(evaluation.comments) && blank(evaluation.commentsPitch) {
            issues.append(.init(id: "nob.comments", severity: .warning, field: "Block 41", message: "NOB comments should state the reason (TEMADD, school, fellowship, etc.) and stay administrative/training-focused."))
        }

        if blank(evaluation.commandEmploymentAchievements) {
            issues.append(.init(id: "nob.achievements", severity: .warning, field: "Block 28", message: "NOB reports should include a brief command employment statement."))
        }
        if blank(evaluation.primaryDutyAbbrev) && blank(evaluation.primaryCollateralDuties) {
            issues.append(.init(id: "nob.duties", severity: .warning, field: "Block 29", message: "NOB reports should include primary/collateral duty statements."))
        }
    }

    /// Observed report with NOB promotion / ≤3 graded traits (BUPERSINST 6-3).
    private static func validatePartialNOB(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        guard !isWhollyNOB(evaluation) else { return }

        let gradedCount = gradedTraitScores(evaluation).count
        let promoIsNOB = evaluation.individualRecommendation == .nob || evaluation.individualRecommendation == nil

        if promoIsNOB {
            if gradedCount > 3 {
                issues.append(.init(
                    id: "partial.tooMany",
                    severity: .error,
                    field: "Blocks 33–39 / 42",
                    message: "An Observed report with NOB promotion recommendation may grade at most three traits; mark the rest NOB."
                ))
            } else if gradedCount > 0 {
                if blank(evaluation.comments) && blank(evaluation.commentsPitch) {
                    issues.append(.init(
                        id: "partial.reason",
                        severity: .warning,
                        field: "Block 41",
                        message: "Explain why no promotion recommendation was made when grading up to three traits (BUPERSINST 6-3)."
                    ))
                }
            }
        }
        // 6-3: an Observed report with an NOB recommendation can't carry a 1.0, a 2.0 or below in
        // Command or Organizational Climate/EO or Character (FITREP, EVAL), or three 2.0s.
        if evaluation.individualRecommendation == .nob && gradedCount > 0 {
            let graded = gradedTraitScores(evaluation)
            func low(_ trait: Trait) -> Bool {
                let s = scoreValue(for: trait, in: evaluation) ?? 0
                return s > 0 && s <= 2
            }
            var reasons: [String] = []
            if graded.contains(1) { reasons.append("a trait graded 1.0") }
            if evaluation.reportType != .chiefEval {
                if low(.equalOpportunity) { reasons.append("\(Trait.equalOpportunity.displayName(for: evaluation.reportType)) at 2.0 or below") }
                if low(.militaryBearing) { reasons.append("\(Trait.militaryBearing.displayName(for: evaluation.reportType)) at 2.0 or below") }
            }
            if graded.filter({ $0 == 2 }).count >= 3 { reasons.append("three traits graded 2.0") }
            if !reasons.isEmpty {
                issues.append(.init(
                    id: "partial.adverse",
                    severity: .error,
                    field: "Block 42",
                    message: "An Observed report with an NOB promotion recommendation can't be submitted with \(reasons.joined(separator: ", ")) (BUPERSINST 1610.10H, 6-3)."
                ))
            }
        }
        if !promoIsNOB && gradedCount > 0 && gradedCount < 3 {
            // Soft: adverse/evaluative remarks need ≥3 traits; we can't detect adverse text reliably.
            issues.append(.init(
                id: "partial.minThree",
                severity: .warning,
                field: "Blocks 33–39",
                message: "Fewer than three graded traits with a promotion recommendation is unusual; confirm this is intentional."
            ))
        }
    }

    private static func validateReportingSenior(_ issues: inout [ValidationIssue], _ evaluation: Evaluation) {
        let rs = evaluation.reportingSenior
        if blank(rs?.last) {
            issues.append(.init(id: "rs.last", severity: .error, field: "Block 22", message: "Reporting senior last name is required."))
        }
        if blank(rs?.rank) {
            issues.append(.init(id: "rs.grade", severity: .error, field: "Block 23", message: "Reporting senior grade is required."))
        }
        if blank(rs?.title) {
            issues.append(.init(id: "rs.title", severity: .warning, field: "Block 25", message: "Reporting senior title is usually required."))
        }
        if blank(rs?.uic) {
            issues.append(.init(id: "rs.uic", severity: .warning, field: "Block 26", message: "Reporting senior UIC is usually required."))
        }
        if blank(rs?.ssn) {
            issues.append(.init(id: "rs.ssn", severity: .warning, field: "Block 27", message: "Reporting senior SSN is required to compute RSCA for official filing."))
        }
    }

    // MARK: - Helpers

    static func isWhollyNOB(_ evaluation: Evaluation) -> Bool {
        evaluation.nobFlag || evaluation.evalType == .notObserved
    }

    static func scoreValue(for trait: Trait, in evaluation: Evaluation) -> Int? {
        evaluation.traitScores.first(where: { $0.traitKey == trait.rawValue })?.score
    }

    static func gradedTraitScores(_ evaluation: Evaluation) -> [Int] {
        activeTraits(for: evaluation).compactMap { trait -> Int? in
            guard let score = scoreValue(for: trait, in: evaluation), score >= 1 else { return nil }
            return score
        }
    }

    private static func blank(_ value: String?) -> Bool {
        guard let value else { return true }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func startOfDay(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    private static func grade(for rate: String, lookups: LookupCatalog) -> String? {
        if let rank = lookups.ranks.first(where: { $0.rankRate.trimmingCharacters(in: .whitespaces) == rate }) {
            return rank.grade.trimmingCharacters(in: .whitespaces)
        }
        if let other = lookups.otherRanks.first(where: { $0.othRank == rate }) {
            return other.grade.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// DTE fragment: grade must be E1–E9, W1–W5, or O1–O9.
    private static func isValidGradeBand(_ grade: String) -> Bool {
        let g = grade.trimmingCharacters(in: .whitespaces).uppercased()
        guard let prefix = g.first, let number = Int(g.dropFirst()) else { return false }
        switch prefix {
        case "E": return (1...9).contains(number)
        case "W": return (1...5).contains(number)
        case "O": return (1...9).contains(number)
        default: return false
        }
    }

    private static func periodEndHint(for evaluation: Evaluation, lookups: LookupCatalog) -> String? {
        let rate = evaluation.member?.rate ?? ""
        guard !rate.isEmpty else { return nil }
        if let rank = lookups.ranks.first(where: { $0.rankRate.trimmingCharacters(in: .whitespaces) == rate }) {
            let grade = rank.grade.trimmingCharacters(in: .whitespaces)
            if let match = lookups.periodicDates.first(where: { $0.perGRADE.trimmingCharacters(in: .whitespaces) == grade }) {
                return match.perDATE
            }
        }
        return lookups.periodicDates.first(where: { rate.localizedCaseInsensitiveContains($0.perGRADE) })?.perDATE
    }
}
