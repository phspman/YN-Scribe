// Reporting senior cumulative average (RSCA): the average of every member
// trait average a reporting senior has given in a paygrade, each report
// counting once (BUPERSINST 1610.10H). NAVPERSCOM keeps it by the reporting
// senior's SSN; YN Scribe only knows what the senior copies in from BUPERS Online,
// and projects what a summary group will do to it.

import { sameReportingSenior, newReportingSeniorProfile, type ReportingSeniorProfile, type RscaEntry } from "./editing";
import type { Evaluation, ReportingSenior } from "./model";
import { inSummaryGroup, memberTraitAverage } from "./summary";
import { DTE_LOOKUPS, type LookupCatalog } from "./lookups";
import { paygradeForRate } from "./validation";

const normGrade = (v: string) => v.trim().toUpperCase();

/** The saved RSCA of `senior` for `paygrade`, or null when none is saved. */
export function rscaFor(profiles: readonly ReportingSeniorProfile[], senior: ReportingSenior | null, paygrade: string): RscaEntry | null {
  if (!senior) return null;
  const profile = profiles.find((p) => sameReportingSenior(p.senior, senior));
  return profile?.rsca.find((r) => normGrade(r.paygrade) === normGrade(paygrade)) ?? null;
}

/**
 * Profiles with `senior`'s RSCA for the entry's paygrade replaced, or removed
 * when `entry` is null. A senior with no saved profile gets one.
 */
export function withRsca(
  profiles: readonly ReportingSeniorProfile[],
  senior: ReportingSenior,
  paygrade: string,
  entry: RscaEntry | null,
): ReportingSeniorProfile[] {
  const grade = normGrade(paygrade);
  const update = (p: ReportingSeniorProfile): ReportingSeniorProfile => ({
    ...p,
    rsca: [...p.rsca.filter((r) => normGrade(r.paygrade) !== grade), ...(entry ? [{ ...entry, paygrade: grade }] : [])].sort((a, b) =>
      a.paygrade.localeCompare(b.paygrade),
    ),
  });
  if (profiles.some((p) => sameReportingSenior(p.senior, senior))) {
    return profiles.map((p) => (sameReportingSenior(p.senior, senior) ? update(p) : p));
  }
  return entry ? [...profiles, update(newReportingSeniorProfile(senior))] : [...profiles];
}

export interface RscaMember {
  evaluationId: string;
  /** Member trait average. */
  average: number;
  /** Member trait average minus the RSCA before this group: above the RSCA when positive. */
  vsRsca: number;
}

export interface RscaPlan {
  /** The RSCA as entered. */
  before: RscaEntry;
  /** Reports that add to the RSCA: those with at least one graded trait. */
  members: RscaMember[];
  /** Mean of their member trait averages; null when none is graded. */
  groupMean: number | null;
  /** The post summary group (PSG) RSCA, with these reports added. */
  after: number;
  /** Reports the PSG RSCA is figured on. */
  afterReports: number;
}

/**
 * What adding `reports` (a summary group) does to the RSCA `before`. Every
 * report with a graded trait counts once, at its member trait average.
 */
export function planRsca(before: RscaEntry, reports: readonly Evaluation[]): RscaPlan {
  const members: RscaMember[] = [];
  for (const e of reports) {
    const average = memberTraitAverage(e);
    if (average != null) members.push({ evaluationId: e.id, average, vsRsca: average - before.average });
  }
  const sum = members.reduce((n, m) => n + m.average, 0);
  const afterReports = before.reports + members.length;
  return {
    before,
    members,
    groupMean: members.length ? sum / members.length : null,
    after: afterReports ? (before.average * before.reports + sum) / afterReports : before.average,
    afterReports,
  };
}

// MARK: - The cycle and the reports

/**
 * The summary groups that move the same RSCA as `group` in the same cycle:
 * the same reporting senior and paygrade, ending the same day. `group` is included.
 */
export function rscaCycleGroups<G extends { reportingSenior: ReportingSenior | null; paygrade: string; periodEnd: string | null }>(group: G, groups: readonly G[]): G[] {
  const rs = group.reportingSenior;
  if (!rs) return [group];
  return groups.filter(
    (g) =>
      g === group ||
      (g.reportingSenior != null &&
        sameReportingSenior(g.reportingSenior, rs) &&
        normGrade(g.paygrade) === normGrade(group.paygrade) &&
        g.periodEnd === group.periodEnd),
  );
}

/**
 * Reports in no summary group (an NOB promotion recommendation) that still add
 * to the RSCA because they grade some traits (BUPERSINST 1610.10H, encl (2),
 * 6-3): same reporting senior, paygrade and end date as `group`.
 */
export function rscaReportsOutsideGroups(
  group: { reportingSenior: ReportingSenior | null; paygrade: string; periodEnd: string | null },
  all: readonly Evaluation[],
  lookups: LookupCatalog = DTE_LOOKUPS,
): Evaluation[] {
  const rs = group.reportingSenior;
  if (!rs) return [];
  return all.filter((e) => {
    if (inSummaryGroup(e) || memberTraitAverage(e) == null || e.periodEnd !== group.periodEnd) return false;
    if (!e.reportingSenior || !sameReportingSenior(e.reportingSenior, rs)) return false;
    const rate = e.member.rate.trim();
    return normGrade(paygradeForRate(rate, lookups) ?? rate) === normGrade(group.paygrade);
  });
}

/** The line E5 and E6 EVALs end their comments with (BUPERSINST 1610.10H, encl (2), ch 13). */
export function rscaCommentLine(rsca: number): string {
  return `PSG RSCA: ${rsca.toFixed(2)}`;
}

const RSCA_LINE = /^\s*(?:PSG\s+)?RSCA\s*:?\s*\d*(?:\.\d*)?\s*$/i;

/** Comments with the PSG RSCA as the last line, replacing an RSCA line already there. */
export function withRscaComment(comments: string | null, rsca: number): string {
  const lines = (comments ?? "").replace(/\r\n?/g, "\n").replace(/\s+$/, "").split("\n");
  if (lines.length && RSCA_LINE.test(lines[lines.length - 1]!)) lines.pop();
  while (lines.length && lines[lines.length - 1]!.trim() === "") lines.pop();
  return [...lines, rscaCommentLine(rsca)].join("\n");
}

/** Where a report takes the RSCA: CHIEFEVAL block 44, the last comment line of E5/E6 EVALs, or nowhere. */
export function rscaPlacement(e: Evaluation, paygrade: string): "box" | "comments" | null {
  if (e.reportType === "ChiefEval") return "box";
  const grade = normGrade(paygrade);
  return e.reportType === "Eval" && (grade === "E5" || grade === "E6") ? "comments" : null;
}

/** Whether a report already shows `rsca` where its form takes it. */
export function showsRsca(e: Evaluation, paygrade: string, rsca: number): boolean {
  const place = rscaPlacement(e, paygrade);
  if (place === "box") return (e.rsca ?? "").trim() === rsca.toFixed(2);
  if (place === "comments") return (e.comments ?? "").replace(/\s+$/, "").split(/\r?\n/).pop() === rscaCommentLine(rsca);
  return true;
}

/** The report with `rsca` put where its form takes it. */
export function withRscaOnReport(e: Evaluation, paygrade: string, rsca: number): Evaluation {
  const place = rscaPlacement(e, paygrade);
  if (place === "box") return { ...e, rsca: rsca.toFixed(2) };
  if (place === "comments") return { ...e, comments: withRscaComment(e.comments, rsca) };
  return e;
}
