// Member trait average and summary group statistics, as printed on page 2
// of each form (FITREP "Member Trait Average / Summary Group Average", EVAL
// blocks 40 and 50, CHIEFEVAL blocks 42, 43 and 45).

import { DTE_LOOKUPS, type LookupCatalog } from "./lookups";
import { sameReportingSenior, type ReportingSeniorProfile } from "./editing";
import { evalTypeOf, type Evaluation, type IndividualRecommendation } from "./model";
import { gradedTraitScores, isWhollyNOB, paygradeForRate } from "./validation";

/** Mean of the graded trait marks (NOB and blank excluded), or null if none are graded. */
export function memberTraitAverage(e: Evaluation): number | null {
  const scores = gradedTraitScores(e);
  if (scores.length === 0) return null;
  return scores.reduce((a, b) => a + b, 0) / scores.length;
}

/** Two-decimal print form; NAVFIT98A prints 0.00 when nothing is graded. */
export function formatAverage(value: number | null): string {
  return (value ?? 0).toFixed(2);
}

// MARK: - Summary group membership

// BUPERSINST 1610.10H (through CH-4), encl (2), ch 1: table 1-3 (officers, W-1–O-6) and
// table 1-4 (enlisted, E1–E9). A summary group is the reports that share all
// of these; reports with an NOB promotion recommendation are in none.

const norm = (v: string | null | undefined) => (v ?? "").trim().toUpperCase();

/** Officer competitive categories (block 3), most specific first. `reserve` entries apply to INACT and AT/ADSW only, `active` to ACT and TAR. */
const COMPETITIVE_CATEGORIES: readonly { re: RegExp; name: string; only?: "active" | "reserve"; manyDesignators?: true }[] = [
  { re: /^123/, name: "Special Duty (Permanent Military Professor)" },
  { re: /^128/, name: "Special Duty (Permanent Professional Recruiter)" },
  { re: /^1[139]/, name: "Unrestricted Line", manyDesignators: true },
  { re: /^12/, name: "Special Duty (Human Resources)" },
  { re: /^14/, name: "Engineering Duty" },
  { re: /^150/, name: "Aerospace Engineering Duty" },
  { re: /^151/, name: "Aerospace Engineering Duty (Engineering)" },
  { re: /^152/, name: "Aerospace Engineering Duty (Maintenance)" },
  { re: /^154/, name: "Aviation Duty" },
  { re: /^165/, name: "Special Duty (Public Affairs)" },
  { re: /^166/, name: "Special Duty (Strategic Sealift)" },
  { re: /^168/, name: "Special Duty (Recruiter)" },
  { re: /^17/, name: "Special Duty (Foreign Area)" },
  { re: /^180/, name: "Information Warfare Oceanography" },
  { re: /^181/, name: "Information Warfare Cryptologic Warfare" },
  { re: /^182/, name: "Information Warfare Information Professional" },
  { re: /^183/, name: "Information Warfare Intelligence" },
  { re: /^184/, name: "Information Warfare Cyber Warfare Engineer" },
  { re: /^186/, name: "Information Warfare Flag Officer" },
  { re: /^187/, name: "Information Warfare Maritime Space" },
  { re: /^188/, name: "Information Warfare Maritime Cyber Warfare" },
  { re: /^210/, name: "Medical Corps" },
  { re: /^220/, name: "Dental Corps" },
  { re: /^230/, name: "Medical Service Corps" },
  { re: /^250/, name: "Judge Advocate General's Corps" },
  { re: /^270/, name: "Senior Health Care Executive" },
  { re: /^290/, name: "Nurse Corps" },
  { re: /^310/, name: "Supply Corps" },
  { re: /^410/, name: "Chaplain Corps" },
  { re: /^510/, name: "Civil Engineer Corps" },
  { re: /^6[1-4]/, name: "Limited Duty Officer (Line)", only: "reserve", manyDesignators: true },
  { re: /^65/, name: "Limited Duty Officer (Staff)", only: "reserve" },
  { re: /^7/, name: "Chief Warrant Officer", only: "reserve", manyDesignators: true },
  { re: /^61/, name: "LDO Surface", only: "active" },
  { re: /^62/, name: "LDO Submarine/Nuclear", only: "active" },
  { re: /^63/, name: "LDO Aviation", only: "active" },
  { re: /^64/, name: "LDO General Line", only: "active" },
  { re: /^651/, name: "LDO Supply", only: "active" },
  { re: /^653/, name: "LDO Civil Engineer", only: "active" },
  { re: /^68/, name: "LDO Information Warfare", only: "active" },
  { re: /^71/, name: "CWO Surface", only: "active" },
  { re: /^(72|740)/, name: "CWO Submarine/Nuclear", only: "active", manyDesignators: true },
  { re: /^7371/, name: "CWO Unmanned Aerial Vehicle", only: "active" },
  { re: /^73/, name: "CWO Aviation", only: "active" },
  { re: /^74/, name: "CWO General Line", only: "active" },
  { re: /^75/, name: "CWO General Staff", only: "active" },
  { re: /^78/, name: "CWO Information Warfare Community", only: "active" },
  { re: /^79/, name: "CWO Executive Support Technician", only: "active" },
];

/** Active duty and FTS (TAR) vs. inactive and AT/ADSW reserve, for the LDO/CWO categories. */
const isReserve = (e: Evaluation) => e.member.atType === "INACT" || e.member.atType === "AT/ADSW/265";

/**
 * An officer's competitive category from block 3. Designators the instruction
 * doesn't list are grouped by their first three digits.
 */
export function competitiveCategory(e: Evaluation): string {
  const desig = norm(e.member.designator);
  if (!desig) return "No designator";
  return categoryFor(e, desig)?.name ?? `Designator ${desig.slice(0, 3)}x`;
}

function categoryFor(e: Evaluation, desig: string) {
  const service = isReserve(e) ? "reserve" : "active";
  return COMPETITIVE_CATEGORIES.find((c) => c.re.test(desig) && (!c.only || c.only === service));
}

/**
 * Whether an officer's competitive category spans several designators (URL
 * 11xx/13xx/19xx, for example): the summary letter's designator block is then
 * left blank.
 */
export function categorySpansDesignators(e: Evaluation): boolean {
  const desig = norm(e.member.designator);
  return desig !== "" && categoryFor(e, desig)?.manyDesignators === true;
}

/** Block 5 as grouped: officers by each box; enlisted with ACT and FTS (TAR) together. */
export function dutyStatusGroup(e: Evaluation): string {
  const status = e.member.atType ?? "ACT";
  if (e.reportType !== "FitRep" && (status === "ACT" || status === "TAR")) return "ACT/FTS";
  return status;
}

/** Whether a report belongs to a summary group at all: an NOB promotion recommendation doesn't. */
export function inSummaryGroup(e: Evaluation): boolean {
  return !isWhollyNOB(e) && e.individualRecommendation !== "NOB";
}

export interface SummaryGroupOptions {
  lookups?: LookupCatalog;
  /** Saved reporting seniors; those with `groupEnlistedAcrossUICs` group their enlisted reports across UICs. */
  reportingSeniors?: readonly ReportingSeniorProfile[];
}

/** Whether `e`'s reporting senior has chosen to group enlisted reports across UICs. */
export function groupsAcrossUICs(e: Evaluation, reportingSeniors: readonly ReportingSeniorProfile[] = []): boolean {
  const rs = e.reportingSenior;
  return e.reportType !== "FitRep" && rs != null && reportingSeniors.some((p) => p.groupEnlistedAcrossUICs && sameReportingSenior(p.senior, rs));
}

/** Everything but the reporting senior that reports must share to be in one summary group, or null for a report in none. */
function summaryGroupKey(e: Evaluation, { lookups = DTE_LOOKUPS, reportingSeniors }: SummaryGroupOptions): string | null {
  if (!inSummaryGroup(e)) return null;
  const rate = e.member.rate.trim();
  const officer = e.reportType === "FitRep";
  return [
    e.reportType,
    paygradeForRate(rate, lookups) ?? rate.toUpperCase(),
    dutyStatusGroup(e),
    officer ? competitiveCategory(e) : groupsAcrossUICs(e, reportingSeniors) ? "*" : norm(e.member.uic),
    norm(e.promotionStatus),
    e.periodEnd ?? "",
    evalTypeOf(e),
    norm(e.billetSubcategory) || "NA",
  ].join("|");
}

/**
 * Reports in the same summary group as `e`, `e` included: same form, paygrade,
 * duty status, competitive category (officers) or UIC (enlisted), promotion
 * status, period end, type of report, billet subcategory and reporting senior.
 * Enlisted reports of a reporting senior who groups across UICs ignore UIC.
 * Empty when `e` has an NOB recommendation and so is in no group.
 */
export function summaryGroupOf(e: Evaluation, all: readonly Evaluation[], options: SummaryGroupOptions = {}): Evaluation[] {
  const k = summaryGroupKey(e, options);
  if (k === null) return [];
  return all.filter(
    (x) =>
      x.id === e.id ||
      (summaryGroupKey(x, options) === k &&
        x.reportingSenior != null &&
        e.reportingSenior != null &&
        sameReportingSenior(x.reportingSenior, e.reportingSenior)),
  );
}

export interface SummaryGroupStats {
  /** Reports in the group, the report itself included. */
  size: number;
  /** summaryGroupAverage() of the group, or null if no trait is graded. */
  average: number | null;
}

/**
 * Summary group average: every graded trait mark in the group (NOB excluded)
 * summed and divided by the number of graded marks, as BUPERSINST 1610.10H
 * exhibit 1-7 has it figured; not the mean of the member trait averages.
 */
export function summaryGroupAverage(group: readonly Evaluation[]): number | null {
  const marks = group.flatMap(gradedTraitScores);
  return marks.length ? marks.reduce((a, b) => a + b, 0) / marks.length : null;
}

/** Size and average of `e`'s summary group, or null when `e` is in none (NOB): its form leaves them blank. */
export function summaryGroupStats(e: Evaluation, all: readonly Evaluation[], options: SummaryGroupOptions = {}): SummaryGroupStats | null {
  const group = summaryGroupOf(e, all, options);
  if (group.length === 0) return null;
  return { size: group.length, average: summaryGroupAverage(group) };
}

// MARK: - Every summary group in a document

/** Block 43 fields, in the order the forms print them. */
export const SUMMARY_COUNT_FIELDS = [
  ["summarySP", "Significant Problems"],
  ["summaryProg", "Progressing"],
  ["summaryProm", "Promotable"],
  ["summaryMP", "Must Promote"],
  ["summaryEP", "Early Promote"],
] as const satisfies readonly (readonly [keyof Evaluation, IndividualRecommendation])[];

export type SummaryCountField = (typeof SUMMARY_COUNT_FIELDS)[number][0];
export type SummaryCounts = Record<SummaryCountField, number>;

export interface SummaryGroup {
  /** Stable for the same reports, for selecting a group across edits. */
  key: string;
  reportType: Evaluation["reportType"];
  reportingSenior: Evaluation["reportingSenior"];
  paygrade: string;
  promotionStatus: string;
  periodEnd: Evaluation["periodEnd"];
  /** Block 5 as grouped (officers by box; enlisted ACT and FTS together). */
  dutyStatus: string;
  /** Officers: competitive category. Enlisted: UIC (block 6). */
  categoryOrUic: string;
  /** Blocks 17–19: regular, concurrent or ops cdr. */
  reportKind: ReturnType<typeof evalTypeOf>;
  billetSubcategory: string;
  /** Reports in the group, highest member trait average first (ungraded last). */
  reports: Evaluation[];
  stats: SummaryGroupStats;
  /** Block 42 recommendations of the group's reports, NOB excluded: what block 43 should show. */
  counts: SummaryCounts;
  /** Early Promote / Must Promote limits and any breach; null where none apply. */
  quota: QuotaCheck | null;
}

/** Block 43 counts tallied from the group's block 42 recommendations. NOB reports don't count. */
export function summaryCountsFor(group: readonly Evaluation[]): SummaryCounts {
  const counts = Object.fromEntries(SUMMARY_COUNT_FIELDS.map(([f]) => [f, 0])) as SummaryCounts;
  for (const e of group) {
    if (!inSummaryGroup(e)) continue;
    const field = SUMMARY_COUNT_FIELDS.find(([, rec]) => rec === e.individualRecommendation)?.[0];
    if (field) counts[field] += 1;
  }
  return counts;
}

/** Block 43 as entered on a report, as numbers (blank counts as 0); null where an entry isn't a whole number. */
export function enteredSummaryCounts(e: Evaluation): Record<SummaryCountField, number | null> {
  return Object.fromEntries(
    SUMMARY_COUNT_FIELDS.map(([f]) => {
      const raw = (e[f] ?? "").trim();
      return [f, raw === "" ? 0 : /^\d+$/.test(raw) ? Number(raw) : null];
    }),
  ) as Record<SummaryCountField, number | null>;
}

/** Whether a report's block 43 differs from the counts its group's recommendations give. NOB reports never do. */
export function summaryCountsDiffer(e: Evaluation, counts: SummaryCounts): boolean {
  if (!inSummaryGroup(e)) return false;
  const entered = enteredSummaryCounts(e);
  return SUMMARY_COUNT_FIELDS.some(([f]) => entered[f] !== counts[f]);
}

/** Writes the group's tallied counts into block 43 of a report; NOB reports are left blank. */
export function withSummaryCounts(e: Evaluation, counts: SummaryCounts): Evaluation {
  if (!inSummaryGroup(e)) return e;
  const next = { ...e };
  for (const [f] of SUMMARY_COUNT_FIELDS) next[f] = String(counts[f]);
  return next;
}

/** Reports in no summary group: those with an NOB promotion recommendation. */
export function reportsOutsideSummaryGroups(all: readonly Evaluation[]): Evaluation[] {
  return all.filter((e) => !inSummaryGroup(e));
}

/**
 * Every summary group in `all`, each report with a promotion recommendation in
 * exactly one. Groups are those of summaryGroupOf(); a report with no reporting
 * senior is a group of its own. NOB reports are in none.
 * Sorted by period end (latest first), then form, paygrade and reporting senior.
 */
export function summaryGroups(all: readonly Evaluation[], options: SummaryGroupOptions = {}): SummaryGroup[] {
  const lookups = options.lookups ?? DTE_LOOKUPS;
  const assigned = new Set<string>();
  const groups: SummaryGroup[] = [];
  for (const e of all) {
    if (assigned.has(e.id) || !inSummaryGroup(e)) continue;
    const members = summaryGroupOf(e, all, options).filter((x) => !assigned.has(x.id));
    for (const x of members) assigned.add(x.id);
    const avg = new Map(members.map((x) => [x.id, memberTraitAverage(x)]));
    const reports = [...members].sort(
      (a, b) =>
        (avg.get(b.id) ?? -1) - (avg.get(a.id) ?? -1) ||
        a.member.lastName.localeCompare(b.member.lastName) ||
        a.member.firstName.localeCompare(b.member.firstName),
    );
    const rate = e.member.rate.trim();
    groups.push({
      key: members.map((x) => x.id).sort().join(","),
      reportType: e.reportType,
      reportingSenior: e.reportingSenior,
      paygrade: paygradeForRate(rate, lookups) ?? rate.toUpperCase(),
      promotionStatus: (e.promotionStatus ?? "").trim().toUpperCase(),
      periodEnd: e.periodEnd,
      dutyStatus: dutyStatusGroup(e),
      categoryOrUic:
        e.reportType === "FitRep"
          ? competitiveCategory(e)
          : groupsAcrossUICs(e, options.reportingSeniors)
            ? "All UICs"
            : norm(e.member.uic) || "No UIC",
      reportKind: evalTypeOf(e),
      billetSubcategory: norm(e.billetSubcategory) || "NA",
      reports,
      stats: summaryGroupStats(e, members, options)!,
      counts: summaryCountsFor(members),
      quota: checkPromotionQuota(members, lookups),
    });
  }
  return groups.sort(
    (a, b) =>
      (b.periodEnd ?? "").localeCompare(a.periodEnd ?? "") ||
      a.reportType.localeCompare(b.reportType) ||
      a.paygrade.localeCompare(b.paygrade) ||
      (a.reportingSenior?.last ?? "").localeCompare(b.reportingSenior?.last ?? ""),
  );
}

// MARK: - Early Promote / Must Promote limits

// BUPERSINST 1610.10H, encl (2), ch 1, "Upper Limits on Early Promote and
// Must Promote Recommendations" and table 1-2.

/** Early Promote + Must Promote combined, percent of the summary group; null = no limit. */
function combinedLimitPercent(paygrade: string, ldo: boolean): number | null | undefined {
  const m = /^([EWO])(\d)$/.exec(paygrade.trim().toUpperCase());
  if (!m) return undefined;
  const [, kind, digit] = m;
  const n = Number(digit);
  if (kind === "E") return n <= 4 ? null : n <= 6 ? 60 : n <= 9 ? 50 : undefined;
  if (kind === "W") return n <= 2 ? null : n <= 5 ? 50 : undefined;
  if (n <= 2) return ldo ? null : 0;
  return n === 3 ? 60 : n === 4 ? 50 : n <= 6 ? 40 : undefined;
}

export interface PromotionLimits {
  /** Observed (not NOB) reports in the group: the size the limits are figured on. */
  observed: number;
  /** Most Early Promote recommendations allowed. */
  earlyPromote: number;
  /** Most Must Promote recommendations allowed with every Early Promote used; null = no limit. */
  mustPromote: number | null;
  /** How the limits were figured, for showing beside them. */
  basis: string;
}

/**
 * Early Promote and Must Promote maximums for a summary group of `observed`
 * reports in `paygrade` (E1–E9, W1–W5, O1–O6), or null where the instruction
 * sets none (unknown grade, flag officers). `ldo`: an O1/O2 LDO (6xxx designator).
 */
export function promotionLimits(paygrade: string, observed: number, ldo = false): PromotionLimits | null {
  const pct = combinedLimitPercent(paygrade, ldo);
  if (pct === undefined) return null;
  const grade = paygrade.trim().toUpperCase();
  if (pct === 0) {
    return { observed, earlyPromote: 0, mustPromote: 0, basis: `Non-LDO ${grade}: Promotable is the highest recommendation allowed` };
  }
  // Integer percent so that, e.g., 15 × 20% is exactly 3, not 3.0000000000000004.
  const ceilPct = (p: number) => Math.ceil((observed * p) / 100);
  let earlyPromote = ceilPct(20);
  let mustPromote = pct === null ? null : ceilPct(pct) - earlyPromote;
  if (observed === 2) {
    earlyPromote = 1;
    if (mustPromote !== null) mustPromote = Math.max(mustPromote, 1);
  }
  const basis =
    pct === null
      ? `${ldo ? "LDO " : ""}${grade}: Early Promote 20%, no combined limit`
      : `${grade}: Early Promote 20%, Early + Must Promote ${pct}%`;
  return { observed, earlyPromote, mustPromote, basis };
}

export interface QuotaCheck {
  limits: PromotionLimits;
  earlyPromote: number;
  mustPromote: number;
  /** Must Promote allowed with this many Early Promotes used (unused EP add to MP); null = no limit. */
  mustPromoteAllowed: number | null;
  /** Plain-language problems; empty when within limits. */
  problems: string[];
}

/** Checks a summary group's block 42 recommendations against the limits, or null where none apply. */
export function checkPromotionQuota(group: readonly Evaluation[], lookups: LookupCatalog = DTE_LOOKUPS): QuotaCheck | null {
  const observed = group.filter(inSummaryGroup);
  const first = group[0];
  if (!first) return null;
  const rate = first.member.rate.trim();
  const paygrade = paygradeForRate(rate, lookups) ?? rate.toUpperCase();
  // O1/O2 limits differ for LDOs (6xxx). Officer summary groups are split by competitive category, so one report decides.
  const ldo = observed.length > 0 && observed.every((e) => (e.member.designator ?? "").trim().startsWith("6"));
  const limits = promotionLimits(paygrade, observed.length, ldo);
  if (!limits) return null;
  const counts = summaryCountsFor(group);
  const ep = counts.summaryEP;
  const mp = counts.summaryMP;
  const mustPromoteAllowed = limits.mustPromote === null ? null : limits.mustPromote + Math.max(0, limits.earlyPromote - ep);
  const problems: string[] = [];
  const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? "" : "s"}`;
  if (ep > limits.earlyPromote) {
    problems.push(
      limits.earlyPromote === 0
        ? `Early Promote isn't allowed here; ${plural(ep, "report")} have it.`
        : `${plural(ep, "Early Promote")}; at most ${limits.earlyPromote} allowed in a group of ${limits.observed}.`,
    );
  }
  if (mustPromoteAllowed !== null && mp > mustPromoteAllowed) {
    problems.push(
      mustPromoteAllowed === 0 && limits.mustPromote === 0 && limits.earlyPromote === 0
        ? `Must Promote isn't allowed here; ${plural(mp, "report")} have it.`
        : `${plural(mp, "Must Promote")}; at most ${mustPromoteAllowed} allowed with ${plural(Math.min(ep, limits.earlyPromote), "Early Promote")} used.`,
    );
  }
  return { limits, earlyPromote: ep, mustPromote: mp, mustPromoteAllowed, problems };
}
