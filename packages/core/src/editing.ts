// Editing rules shared by every YN Scribe front end: what changing one field does
// to others, which form field each validation issue belongs to, the block
// labels that differ between FITREP / EVAL / CHIEFEVAL, and reporting senior
// profiles. Ported from EvaluationDetailView.swift / ReportingSeniorProfileView.swift.

import {
  TRAITS,
  TRAIT_ACCDB_COLUMN,
  emptyReportingSenior,
  newEvaluation,
  type EvalType,
  type Evaluation,
  type ReportType,
  type ReportingSenior,
  type Trait,
} from "./model";
import type { ValidationIssue } from "./validation";

// MARK: - Report type (blocks 16–17)

/**
 * Sets the block 16/17 type. The four flags are mutually exclusive; choosing
 * NOB also sets promotion recommendation NOB and, if blank, billet NA
 * (the first Swift app's `applyEvalType`).
 */
export function applyEvalType(e: Evaluation, type: EvalType): Evaluation {
  const next: Evaluation = {
    ...e,
    regularFlag: type === "regular",
    concurrentFlag: type === "concurrent",
    nobFlag: type === "notObserved",
    opsCdrFlag: type === "opsCdr",
  };
  if (type === "notObserved") {
    next.individualRecommendation = "NOB";
    if (!next.billetSubcategory) next.billetSubcategory = "NA";
  }
  return next;
}

/** Sets or clears one trait mark (null = not marked). */
export function setTraitScore(e: Evaluation, trait: Trait, score: number | null): Evaluation {
  const traitScores = { ...e.traitScores };
  if (score == null) delete traitScores[trait];
  else traitScores[trait] = score;
  return { ...e, traitScores };
}

/** A copy to start a new report from: new id, no import identity, not validated. */
export function duplicateEvaluation(e: Evaluation): Evaluation {
  const copy: Evaluation = structuredClone(e);
  const fresh = newEvaluation();
  return {
    ...copy,
    id: fresh.id,
    createdAt: fresh.createdAt,
    reportID: null,
    sourceDatabase: null,
    isValidated: false,
  };
}

// MARK: - Validation issue → form field

/** Form field keys. Trait fields are `traits.<trait>`; reporting senior fields are `rs.<field>`. */
export type FieldKey = string;

const ISSUE_FIELDS: Record<string, FieldKey> = {
  "req.lastName": "member.lastName",
  "req.firstName": "member.firstName",
  "req.rate": "member.rate",
  "vocab.rank": "member.rate",
  "vocab.grade": "member.rate",
  "req.desig": "member.designator",
  "req.ssn": "member.social",
  "req.uic": "member.uic",
  "req.command": "command",
  "req.promoStatus": "promotionStatus",
  "vocab.promoStatus": "promotionStatus",
  "req.pfa": "physicalReadiness",
  "vocab.pfa": "physicalReadiness",
  "req.billet": "billetSubcategory",
  "vocab.billet": "billetSubcategory",
  "nob.billet": "billetSubcategory",
  "period.missing": "periodStart",
  "period.order": "periodEnd",
  "period.max": "periodStart",
  "period.hint": "periodEnd",
  "nob.short": "periodStart",
  "nob.long": "periodStart",
  "occ.missing": "occasion",
  "type.missing": "evalType",
  "type.multi": "evalType",
  "req.promo": "individualRecommendation",
  "vocab.promo": "individualRecommendation",
  "promo.o1o2": "individualRecommendation",
  "adverse.1.0": "individualRecommendation",
  "adverse.three2": "individualRecommendation",
  "promo.allNob": "individualRecommendation",
  "nob.promo": "individualRecommendation",
  "nob.promo.missing": "individualRecommendation",
  "adverse.eo": "traits.equalOpportunity",
  "adverse.mil": "traits.militaryBearing",
  "adverse.accountability": "traits.missionAccomplishment",
  "promo.mpep2": "individualRecommendation",
  "partial.adverse": "individualRecommendation",
  "partial.tooMany": "traits",
  "partial.minThree": "traits",
  "partial.reason": "comments",
  "nob.comments": "comments",
  "comments.overflow": "comments",
  "nob.career": "primaryRecommendation",
  "nob.summary": "summary",
  "nob.achievements": "commandEmploymentAchievements",
  "nob.duties": "primaryDutyAbbrev",
  "rs.last": "rs.last",
  "rs.grade": "rs.rank",
  "rs.title": "rs.title",
  "rs.uic": "rs.uic",
  "rs.ssn": "rs.ssn",
  "vocab.state": "rs.state",
};

const TRAIT_ISSUE = /^(?:vocab\.trait|trait\.range|trait\.missing|nob\.trait)\.([A-Z]+)$/;

/** The form field a validation issue is about, so the editor can show it there. */
export function issueField(issue: Pick<ValidationIssue, "id">): FieldKey | null {
  const direct = ISSUE_FIELDS[issue.id];
  if (direct) return direct;
  const m = TRAIT_ISSUE.exec(issue.id);
  if (m) {
    const trait = TRAITS.find((t) => TRAIT_ACCDB_COLUMN[t] === m[1]);
    return trait ? `traits.${trait}` : "traits";
  }
  return null;
}

/** Issues grouped by field key; issues with no field land under "". */
export function issuesByField(issues: readonly ValidationIssue[]): Map<FieldKey, ValidationIssue[]> {
  const map = new Map<FieldKey, ValidationIssue[]>();
  for (const issue of issues) {
    const key = issueField(issue) ?? "";
    const list = map.get(key);
    if (list) list.push(issue);
    else map.set(key, [issue]);
  }
  return map;
}

// MARK: - Form-specific labels

export interface FormLabels {
  counseling: string;
  counselingHelp: string | null;
  traits: string;
  career: string;
  careerHelp: string;
  primaryRecommendation: string;
  secondaryRecommendation: string;
  comments: string;
  promotion: string;
  duties: string;
  collateralDuties: string;
  rate: string;
  /** EVAL has its own Qualifications/Achievements block (44); the others keep it with duties. */
  qualificationsBlock: string | null;
}

export function formLabels(reportType: ReportType): FormLabels {
  switch (reportType) {
    case "Eval":
      return {
        counseling: "Mid-term Counseling (Blocks 30–32)",
        counselingHelp: "Enter Date Counseled and Counselor from the counseling worksheet.",
        traits: "Performance Traits (Blocks 33–39)",
        career: "Career Recommendations (Block 41)",
        careerHelp:
          "I recommend this individual for (maximum of two): Assignment in Rating, Sea/Shore Special Programs, Commissioning Programs, Special Warfare, Rating Instructor Duty, Other.",
        primaryRecommendation: "Primary Recommendation",
        secondaryRecommendation: "Secondary Recommendation",
        comments: "Comments on Performance (Block 43)",
        promotion: "Promotion Recommendation & Summary (Blocks 45–46)",
        duties: "Duties (Blocks 28–29)",
        collateralDuties: "Primary/Collateral/Watchstanding Duties",
        rate: "Rate/Rating (E1–E6)",
        qualificationsBlock: "Qualifications / Achievements (Block 44)",
      };
    case "ChiefEval":
      return {
        counseling: "Mid-term Counseling (Blocks 30–32 / NAVPERS 1610/19)",
        counselingHelp:
          "Enter Date Counseled and Counselor from the Military Individual Development Plan (NAVPERS 1610/19).",
        traits: "Performance Traits (Blocks 33–39)",
        career: "Career Milestone Recommendations (Blocks 46–47)",
        careerHelp: "Career milestone recommendations (maximum of two).",
        primaryRecommendation: "First Recommendation",
        secondaryRecommendation: "Second Recommendation",
        comments: "Reporting Senior Comments on Performance (Block 40)",
        promotion: "Promotion Recommendation & Summary (Blocks 41–45 / 48)",
        duties: "Duties (Blocks 28–29) — Primary/Watchstanding/Collateral",
        collateralDuties: "Primary/Watchstanding Duties/Collateral",
        rate: "Rating (E7–E9)",
        qualificationsBlock: null,
      };
    default:
      return {
        counseling: "Mid-term Counseling",
        counselingHelp: null,
        traits: "Performance Traits (Blocks 33–39)",
        career: "Career Recommendations (Block 40)",
        careerHelp:
          "I recommend screening this individual for next career milestone(s). Examples: SCP, DH, XO, OIC, CO, Major Command, War College, PG School.",
        primaryRecommendation: "Primary Recommendation",
        secondaryRecommendation: "Secondary Recommendation",
        comments: "Comments on Performance (Block 41)",
        promotion: "Promotion Recommendation & Summary (Blocks 42–43)",
        duties: "Duties (Blocks 28–29)",
        collateralDuties: "Primary/Collateral/Watchstanding Duties",
        rate: "Rate/Rank",
        qualificationsBlock: null,
      };
  }
}

// MARK: - Reporting senior profiles

export interface ReportingSeniorProfile {
  id: string;
  senior: ReportingSenior;
  /**
   * Group this reporting senior's enlisted reports across UICs (block 6), as
   * BUPERSINST 1610.10H table 1-4 allows a reporting senior with more than one UIC.
   */
  groupEnlistedAcrossUICs: boolean;
  /** The reporting senior's cumulative averages as BUPERS Online last showed them, one per paygrade. */
  rsca: RscaEntry[];
}

/** A reporting senior's cumulative average (RSCA) for one paygrade, entered from BUPERS Online. */
export interface RscaEntry {
  /** Paygrade code as summary groups show it: E6, O3, W2. */
  paygrade: string;
  /** The RSCA, e.g. 3.85. */
  average: number;
  /** Reports it is figured on. */
  reports: number;
  /** When it was read, for showing how current it is. */
  asOf: string | null;
}

function profileId(): string {
  return newEvaluation().id;
}

const norm = (v: string | null | undefined) => (v ?? "").trim().toUpperCase();

const ssnDigits = (v: string | null | undefined) => (v ?? "").replace(/\D/g, "");

/**
 * Two reporting seniors are the same person if their SSNs match, when both
 * have a full one: NAVPERSCOM tracks a senior (and their RSCA) by SSN, so a
 * promotion or a corrected name doesn't make them someone else. Without both
 * SSNs, name, grade and UIC must match.
 */
export function sameReportingSenior(a: ReportingSenior, b: ReportingSenior): boolean {
  const sa = ssnDigits(a.ssn);
  const sb = ssnDigits(b.ssn);
  if (sa.length === 9 && sb.length === 9) return sa === sb;
  return norm(a.last) === norm(b.last) && norm(a.first) === norm(b.first) && norm(a.rank) === norm(b.rank) && norm(a.uic) === norm(b.uic);
}

export function newReportingSeniorProfile(senior: ReportingSenior = emptyReportingSenior()): ReportingSeniorProfile {
  return { id: profileId(), senior: { ...senior }, groupEnlistedAcrossUICs: false, rsca: [] };
}

/** Adds the reporting seniors used on these reports to the profile list, skipping ones already there. */
export function addReportingSeniorsFrom(
  profiles: readonly ReportingSeniorProfile[],
  evaluations: readonly Evaluation[],
): ReportingSeniorProfile[] {
  const out = [...profiles];
  for (const e of evaluations) {
    const rs = e.reportingSenior;
    if (!rs || (!norm(rs.last) && !norm(rs.rank))) continue;
    if (!out.some((p) => sameReportingSenior(p.senior, rs))) out.push(newReportingSeniorProfile(rs));
  }
  return out;
}

/** Fills a report's reporting senior blocks (22–27, 44) from a profile. */
export function applyReportingSeniorProfile(e: Evaluation, profile: ReportingSeniorProfile): Evaluation {
  return { ...e, reportingSenior: { ...profile.senior } };
}

export function reportingSeniorLabel(rs: ReportingSenior): string {
  const name = [rs.last, [rs.first, rs.middleInitial].filter(Boolean).join(" ")].filter(Boolean).join(", ");
  return [rs.rank, name].filter(Boolean).join(" ") + (rs.title ? ` (${rs.title})` : "") || "(unnamed)";
}
