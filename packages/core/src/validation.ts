// Validation v1: required fields, DTE vocabulary, and NOB constraints from the
// AccDB lookup lists + BUPERSINST 1610.10 (clean-room; no EXE decompile).
//
// Ported rule-for-rule from apps/ynscribe-apple/Legacy/FitrepValidation.swift. Issue ids
// are kept identical so both apps report the same problems the same way.
// The one deliberate difference: a missing period start/end date is reported
// (`period.missing`) instead of silently treated as "today".

import { commentsFit } from "./comments";
import {
  compareDates,
  daysBetween,
  formatDayMonth,
  formatMonthDay,
  monthDaySpan,
  parseISODate,
} from "./dates";
import { DTE_LOOKUPS, physicalReadinessPickerValues, type LookupCatalog } from "./lookups";
import {
  TRAIT_ACCDB_COLUMN,
  activeTraits,
  evalTypeOf,
  recommendationAccDBValue,
  traitDisplayName,
  type Evaluation,
  type IndividualRecommendation,
  type Trait,
} from "./model";

export type ValidationSeverity = "error" | "warning";

export interface ValidationIssue {
  id: string;
  severity: ValidationSeverity;
  /** Form block(s) or trait title the issue belongs to, for display. */
  field: string;
  message: string;
}

export interface ValidationResult {
  issues: ValidationIssue[];
  errors: ValidationIssue[];
  warnings: ValidationIssue[];
  isValid: boolean;
}

export function validateEvaluation(evaluation: Evaluation, lookups: LookupCatalog = DTE_LOOKUPS): ValidationResult {
  const issues: ValidationIssue[] = [];
  const add = (id: string, severity: ValidationSeverity, field: string, message: string) =>
    issues.push({ id, severity, field, message });

  validateRequiredIdentity(add, evaluation);
  validatePeriodAndOccasion(add, evaluation, lookups);
  validateTypeFlags(add, evaluation);
  validateLookupVocabulary(add, evaluation, lookups);
  validateTraitScores(add, evaluation);
  validatePromotionAndAdverse(add, evaluation);
  validateNOBConstraints(add, evaluation);
  validatePartialNOB(add, evaluation);
  validateReportingSenior(add, evaluation);
  validateCommentsFit(add, evaluation);

  const errors = issues.filter((i) => i.severity === "error");
  const warnings = issues.filter((i) => i.severity === "warning");
  return { issues, errors, warnings, isValid: errors.length === 0 };
}

type Add = (id: string, severity: ValidationSeverity, field: string, message: string) => void;

// MARK: - Comments fit (web version only)

/**
 * Comments that run past the end of their block, which the printed form cuts
 * off. Not one of the first Swift app's rules: it uses the PDF's own line count.
 */
function validateCommentsFit(add: Add, e: Evaluation): void {
  const fit = commentsFit(e.reportType, e.commentsPitch, e.comments);
  if (!fit || fit.overflow === 0) return;
  const { layout } = fit;
  add(
    "comments.overflow",
    "error",
    layout.block,
    `Comments run ${fit.lines.length} lines; ${layout.block} holds ${layout.lines} at ${layout.size} POINT. ` +
      `The last ${fit.overflow === 1 ? "line" : `${fit.overflow} lines`} won't print.`,
  );
}

// MARK: - Required fields

function validateRequiredIdentity(add: Add, e: Evaluation): void {
  const m = e.member;
  if (blank(m.lastName)) add("req.lastName", "error", "Block 1", "Last name is required.");
  if (blank(m.firstName)) add("req.firstName", "error", "Block 1", "First name is required.");
  if (blank(m.rate)) add("req.rate", "error", "Block 2", "Rate/rank is required.");
  if (blank(m.uic)) add("req.uic", "error", "Block 6", "UIC is required.");
  if (blank(e.command)) add("req.command", "error", "Block 7", "Ship/Station is required.");
  if (blank(e.promotionStatus)) add("req.promoStatus", "error", "Block 8", "Promotion status is required.");
  if (blank(e.physicalReadiness)) add("req.pfa", "error", "Block 20", "Physical readiness is required.");
  if (blank(e.billetSubcategory)) add("req.billet", "error", "Block 21", "Billet subcategory is required.");
  if (blank(m.social)) {
    add("req.ssn", "warning", "Block 4", "SSN is required for official PES filing (prefer last-4 locally until export).");
  }
  // Enlisted Sailors have no designator, so only the officer FITREP asks for one.
  if (e.reportType === "FitRep" && blank(m.designator)) {
    add("req.desig", "warning", "Block 3", "Designator is usually required on FITREP.");
  }
}

// MARK: - Period and occasion

function validatePeriodAndOccasion(add: Add, e: Evaluation, lookups: LookupCatalog): void {
  const start = e.periodStart ? parseISODate(e.periodStart) : null;
  const end = e.periodEnd ? parseISODate(e.periodEnd) : null;

  if (!start || !end) {
    add("period.missing", "error", "Blocks 14–15", "Period start and end dates are required.");
  } else {
    if (compareDates(end, start) < 0) {
      add("period.order", "error", "Blocks 14–15", "Period end must be on or after period start.");
    }
    const span = monthDaySpan(start, end);
    if (span.months > 15 || (span.months === 15 && span.days > 0)) {
      add("period.max", "error", "Blocks 14–15", "Period exceeds the 15-month maximum authorized for a report.");
    }
  }

  const occasionCount = [e.periodic, e.detInd, e.frocking, e.special].filter(Boolean).length;
  if (occasionCount === 0) {
    add(
      "occ.missing",
      "error",
      "Blocks 10–13",
      "Select at least one occasion for report (Periodic, Detachment, Frocking, or Special).",
    );
  }

  if (e.periodic && end) {
    const hint = periodEndHint(e, lookups);
    if (hint != null) {
      const actual = formatDayMonth(end); // e.g. 30SEP
      const normalizedHint = hint.trim().toUpperCase(); // e.g. SEP30
      // Compare month loosely first (as the first Swift app did), then exact MMMdd.
      if (!actual.includes(normalizedHint.slice(0, 3)) && !normalizedHint.includes(actual.slice(-3))) {
        const alt = formatMonthDay(end);
        if (alt !== normalizedHint) {
          add(
            "period.hint",
            "warning",
            "Block 15",
            `Periodic end date (${alt}) does not match PerDates hint ${normalizedHint} for this grade.`,
          );
        }
      }
    }
  }

  if (isWhollyNOB(e) && start && end) {
    const inclusiveDays = daysBetween(start, end) + 1;
    if (inclusiveDays < 10) {
      add(
        "nob.short",
        "warning",
        "Blocks 14–15",
        "Periods under 10 days are normally covered by a PIM, not an NOB report (BUPERSINST 1610.10 ch. 6).",
      );
    } else if (inclusiveDays > 93) {
      add(
        "nob.long",
        "warning",
        "Blocks 14–15",
        "Typical NOB periods are ≤ 3 months; longer NOBs need justification in comments.",
      );
    }
  }
}

function validateTypeFlags(add: Add, e: Evaluation): void {
  const selected = [e.regularFlag, e.concurrentFlag, e.nobFlag, e.opsCdrFlag].filter(Boolean).length;
  if (selected === 0) {
    add("type.missing", "error", "Blocks 16–17", "Select a report type (Regular, Concurrent, NOB, or Ops Cdr).");
  } else if (selected > 1) {
    add("type.multi", "error", "Blocks 16–17", "Report type flags must be mutually exclusive.");
  }
}

// MARK: - Vocabulary (DTE / AccDB lists)

function validateLookupVocabulary(add: Add, e: Evaluation, lookups: LookupCatalog): void {
  const status = e.promotionStatus;
  if (status) {
    const allowed = new Set(lookups.promotionStatuses.map((r) => r.promotionStatusDn));
    if (allowed.size > 0 && !allowed.has(status)) {
      add("vocab.promoStatus", "error", "Block 8", `Promotion status “${status}” is not in the DTE PromotionStatus list.`);
    }
  }

  const pfa = e.physicalReadiness;
  if (pfa) {
    if (!physicalReadinessPickerValues(lookups).includes(pfa)) {
      add("vocab.pfa", "error", "Block 20", `Physical readiness “${pfa}” is not in the AccDB/DTE vocabulary.`);
    }
  }

  const billet = e.billetSubcategory;
  if (billet) {
    const allowed = new Set(lookups.billetSubcategories.map((r) => r.billetSubCatDn));
    if (allowed.size > 0 && !allowed.has(billet)) {
      add("vocab.billet", "error", "Block 21", `Billet subcategory “${billet}” is not in the DTE BilletSubCat list.`);
    }
  }

  const promo = e.individualRecommendation;
  if (promo) {
    const labels = new Set(lookups.promotionRecommendations.map((r) => r.promotionDn));
    const values = new Set(lookups.promotionRecommendations.map((r) => r.value));
    if (labels.size > 0 && !labels.has(promo) && !values.has(recommendationAccDBValue(promo))) {
      add("vocab.promo", "error", "Block 42", `Promotion recommendation “${promo}” is not in the DTE PromotionRecom list.`);
    }
  } else if (!isWhollyNOB(e)) {
    add("req.promo", "error", "Block 42", "Individual promotion recommendation is required.");
  }

  const rate = e.member.rate;
  if (rate) {
    const navy = new Set(lookups.ranks.map((r) => r.rankRate.trim()));
    const other = new Set(lookups.otherRanks.map((r) => r.othRank));
    const grade = paygradeForRate(rate, lookups);
    if (navy.size > 0 && !navy.has(rate) && !other.has(rate)) {
      add("vocab.rank", "warning", "Block 2", `Rate/rank “${rate}” was not found in DTE RankRating/OtherRanks catalogs.`);
    } else if (grade != null && !isValidGradeBand(grade)) {
      add("vocab.grade", "error", "Block 2", `Grade “${grade}” must be E1–E9, W1–W5, or O1–O9 (DTE validation fragment).`);
    }
  }

  if (lookups.traitPerformance.length > 0) {
    const allowedScores = new Set(lookups.traitPerformance.map((r) => r.score));
    for (const trait of activeTraits(e)) {
      const score = scoreValue(trait, e);
      if (score != null && !allowedScores.has(score)) {
        add(
          `vocab.trait.${TRAIT_ACCDB_COLUMN[trait]}`,
          "error",
          traitDisplayName(trait, e.reportType),
          `Trait score ${score} is outside the DTE TraitPerformance scale (NOB / 1–5).`,
        );
      }
    }
  }

  const state = e.reportingSenior?.state;
  if (state) {
    const allowed = new Set(lookups.states.map((r) => r.stateCd));
    if (allowed.size > 0 && !allowed.has(state)) {
      add("vocab.state", "warning", "Block 44", `State “${state}” is not in the DTE StateTbl list.`);
    }
  }
}

// MARK: - Traits

function validateTraitScores(add: Add, e: Evaluation): void {
  for (const trait of activeTraits(e)) {
    const score = scoreValue(trait, e);
    const column = TRAIT_ACCDB_COLUMN[trait];
    if (score != null) {
      if (score < 0 || score > 5) {
        add(`trait.range.${column}`, "error", traitDisplayName(trait, e.reportType), "Trait score must be NOB (0) or 1–5.");
      }
    } else if (!isWhollyNOB(e)) {
      add(
        `trait.missing.${column}`,
        "error",
        traitDisplayName(trait, e.reportType),
        `Observed reports require a trait mark (NOB or 1–5) for ${column}.`,
      );
    }
  }
}

const PROMOTABLE_OR_HIGHER: ReadonlySet<IndividualRecommendation> = new Set([
  "Promotable",
  "Must Promote",
  "Early Promote",
]);

function validatePromotionAndAdverse(add: Add, e: Evaluation): void {
  const promo = e.individualRecommendation;
  if (!promo || promo === "NOB") return;

  const graded = gradedTraitScores(e);
  const ones = graded.filter((s) => s === 1).length;
  const twos = graded.filter((s) => s === 2).length;
  const promotable = PROMOTABLE_OR_HIGHER.has(promo);
  const chief = e.reportType === "ChiefEval";
  // Graded at 2.0 or below (0 is NOB, blank is unmarked).
  const lowAt = (trait: Trait) => {
    const s = scoreValue(trait, e) ?? 0;
    return s > 0 && s <= 2;
  };

  // BUPERSINST 1610.10H, block 42 note 2: non-LDO (6xxx) ensigns and LTJGs get Promotable at most.
  const grade = paygradeForRate(e.member.rate.trim());
  if ((grade === "O1" || grade === "O2") && (promo === "Must Promote" || promo === "Early Promote") && !(e.member.designator ?? "").trim().startsWith("6")) {
    add("promo.o1o2", "error", "Block 42", "Ensigns and LTJGs other than LDOs (6xxx) can be recommended Promotable at most.");
  }
  if (ones > 0 && promotable) {
    add("adverse.1.0", "error", "Block 42", "Promotable or higher is not allowed with any trait graded 1.0.");
  }
  // BUPERSINST 1610.10H, encl (2), ch 1, block 42: Promotable allows up to two 2.0 traits, but not
  // in Character or Equal Opportunity; Must Promote and Early Promote allow none; Command or
  // Organizational Climate/EO (FITREP, EVAL) and Accountability (CHIEFEVAL) must be 3.0 or higher.
  if (twos >= 3 && promotable) {
    add("adverse.three2", "error", "Block 42", "Promotable or higher is not allowed with three or more traits graded 2.0.");
  }
  if (twos > 0 && (promo === "Must Promote" || promo === "Early Promote")) {
    add("promo.mpep2", "error", "Block 42", "Must Promote and Early Promote are not allowed with any trait graded 2.0; Promotable is the highest allowed.");
  }
  if (chief) {
    if (promotable && lowAt("missionAccomplishment")) {
      add("adverse.accountability", "error", traitDisplayName("missionAccomplishment", e.reportType), "Promotable or higher is not allowed with Accountability graded 2.0 or below.");
    }
  } else {
    if (promotable && lowAt("equalOpportunity")) {
      add(
        "adverse.eo",
        "error",
        traitDisplayName("equalOpportunity", e.reportType),
        "Promotable or higher is not allowed with Command or Organizational Climate/Equal Opportunity graded 2.0 or below.",
      );
    }
    if (promotable && lowAt("militaryBearing")) {
      add(
        "adverse.mil",
        "error",
        traitDisplayName("militaryBearing", e.reportType),
        "Promotable or higher is not allowed with Military Bearing/Character graded 2.0 or below.",
      );
    }
  }
  if (graded.length === 0) {
    add("promo.allNob", "error", "Block 42", "A non-NOB promotion recommendation requires at least one graded trait (1–5).");
  }
}

// MARK: - Wholly NOB (block 16)

function validateNOBConstraints(add: Add, e: Evaluation): void {
  if (!isWhollyNOB(e)) return;

  for (const trait of activeTraits(e)) {
    const score = scoreValue(trait, e);
    if (score != null && score !== 0) {
      add(
        `nob.trait.${TRAIT_ACCDB_COLUMN[trait]}`,
        "error",
        traitDisplayName(trait, e.reportType),
        "Wholly NOB reports must leave traits blank/NOB (block 16). Graded traits require an Observed report.",
      );
    }
  }

  if (e.individualRecommendation && e.individualRecommendation !== "NOB") {
    add("nob.promo", "error", "Block 42", "Wholly NOB reports must use promotion recommendation NOB.");
  } else if (e.individualRecommendation == null) {
    add("nob.promo.missing", "error", "Block 42", "Wholly NOB reports require promotion recommendation NOB.");
  }

  if (!blank(e.primaryRecommendation) || !blank(e.secondaryRecommendation)) {
    add(
      "nob.career",
      "error",
      "Block 40",
      "Career recommendations are not permitted on wholly NOB reports (leave Block 40 blank).",
    );
  }

  if (e.billetSubcategory && e.billetSubcategory !== "NA") {
    add("nob.billet", "error", "Block 21", "NOB reports must use billet subcategory NA.");
  }

  const summaryFilled = [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].some((v) => {
    const t = v?.trim();
    return t != null && t !== "" && t !== "0";
  });
  if (summaryFilled) {
    add("nob.summary", "error", "Block 43", "Promotion recommendation summary must be blank on wholly NOB reports.");
  }

  if (blank(e.comments) && blank(e.commentsPitch)) {
    add(
      "nob.comments",
      "warning",
      "Block 41",
      "NOB comments should state the reason (TEMADD, school, fellowship, etc.) and stay administrative/training-focused.",
    );
  }
  if (blank(e.commandEmploymentAchievements)) {
    add("nob.achievements", "warning", "Block 28", "NOB reports should include a brief command employment statement.");
  }
  if (blank(e.primaryDutyAbbrev) && blank(e.primaryCollateralDuties)) {
    add("nob.duties", "warning", "Block 29", "NOB reports should include primary/collateral duty statements.");
  }
}

/** Observed report with NOB promotion and ≤ 3 graded traits (BUPERSINST 6-3). */
function validatePartialNOB(add: Add, e: Evaluation): void {
  if (isWhollyNOB(e)) return;

  const gradedCount = gradedTraitScores(e).length;
  const promoIsNOB = e.individualRecommendation == null || e.individualRecommendation === "NOB";

  if (promoIsNOB) {
    if (gradedCount > 3) {
      add(
        "partial.tooMany",
        "error",
        "Blocks 33–39 / 42",
        "An Observed report with NOB promotion recommendation may grade at most three traits; mark the rest NOB.",
      );
    } else if (gradedCount > 0 && blank(e.comments) && blank(e.commentsPitch)) {
      add(
        "partial.reason",
        "warning",
        "Block 41",
        "Explain why no promotion recommendation was made when grading up to three traits (BUPERSINST 6-3).",
      );
    }
  }
  // 6-3: an Observed report with an NOB recommendation can't carry a 1.0, a 2.0 or below in
  // Command or Organizational Climate/EO or Character (FITREP, EVAL), or three 2.0s.
  if (e.individualRecommendation === "NOB" && gradedCount > 0) {
    const graded = gradedTraitScores(e);
    const low = (trait: Trait) => {
      const s = scoreValue(trait, e) ?? 0;
      return s > 0 && s <= 2;
    };
    const reasons: string[] = [];
    if (graded.includes(1)) reasons.push("a trait graded 1.0");
    if (e.reportType !== "ChiefEval") {
      if (low("equalOpportunity")) reasons.push(`${traitDisplayName("equalOpportunity", e.reportType)} at 2.0 or below`);
      if (low("militaryBearing")) reasons.push(`${traitDisplayName("militaryBearing", e.reportType)} at 2.0 or below`);
    }
    if (graded.filter((s) => s === 2).length >= 3) reasons.push("three traits graded 2.0");
    if (reasons.length > 0) {
      add(
        "partial.adverse",
        "error",
        "Block 42",
        `An Observed report with an NOB promotion recommendation can't be submitted with ${reasons.join(", ")} (BUPERSINST 1610.10H, 6-3).`,
      );
    }
  }
  if (!promoIsNOB && gradedCount > 0 && gradedCount < 3) {
    add(
      "partial.minThree",
      "warning",
      "Blocks 33–39",
      "Fewer than three graded traits with a promotion recommendation is unusual; confirm this is intentional.",
    );
  }
}

function validateReportingSenior(add: Add, e: Evaluation): void {
  const rs = e.reportingSenior;
  if (blank(rs?.last)) add("rs.last", "error", "Block 22", "Reporting senior last name is required.");
  if (blank(rs?.rank)) add("rs.grade", "error", "Block 23", "Reporting senior grade is required.");
  if (blank(rs?.title)) add("rs.title", "warning", "Block 25", "Reporting senior title is usually required.");
  if (blank(rs?.uic)) add("rs.uic", "warning", "Block 26", "Reporting senior UIC is usually required.");
  if (blank(rs?.ssn)) {
    add("rs.ssn", "warning", "Block 27", "Reporting senior SSN is required to compute RSCA for official filing.");
  }
}

// MARK: - Helpers

export function isWhollyNOB(e: Evaluation): boolean {
  return e.nobFlag || evalTypeOf(e) === "notObserved";
}

export function scoreValue(trait: Trait, e: Evaluation): number | null {
  return e.traitScores[trait] ?? null;
}

/** Scores of the active traits that are graded 1 or higher (NOB/blank excluded). */
export function gradedTraitScores(e: Evaluation): number[] {
  const out: number[] = [];
  for (const trait of activeTraits(e)) {
    const s = scoreValue(trait, e);
    if (s != null && s >= 1) out.push(s);
  }
  return out;
}

function blank(value: string | null | undefined): boolean {
  return value == null || value.trim() === "";
}

/** Paygrade (E6, O3, …) for a rate or rank, from the DTE rank tables. */
export function paygradeForRate(rate: string, lookups: LookupCatalog = DTE_LOOKUPS): string | null {
  const rank = lookups.ranks.find((r) => r.rankRate.trim() === rate);
  if (rank) return rank.grade.trim();
  const other = lookups.otherRanks.find((r) => r.othRank === rate);
  return other ? other.grade.trim() : null;
}

/** DTE fragment: grade must be E1–E9, W1–W5, or O1–O9. */
export function isValidGradeBand(grade: string): boolean {
  const g = grade.trim().toUpperCase();
  const m = /^([EWO])(\d+)$/.exec(g);
  if (!m) return false;
  const n = Number(m[2]);
  return m[1] === "W" ? n >= 1 && n <= 5 : n >= 1 && n <= 9;
}

/** DTE PerDates periodic end (e.g. "OCT31") for the member's grade, if known. */
export function periodEndHint(e: Evaluation, lookups: LookupCatalog = DTE_LOOKUPS): string | null {
  const rate = e.member.rate;
  if (!rate) return null;
  const rank = lookups.ranks.find((r) => r.rankRate.trim() === rate);
  if (rank) {
    const grade = rank.grade.trim();
    const match = lookups.periodicDates.find((p) => p.perGRADE.trim() === grade);
    if (match) return match.perDATE;
  }
  const lower = rate.toLowerCase();
  return lookups.periodicDates.find((p) => p.perGRADE !== "" && lower.includes(p.perGRADE.toLowerCase()))?.perDATE ?? null;
}
