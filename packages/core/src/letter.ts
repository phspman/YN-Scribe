// The FITREP/EVAL Summary Letter (NAVPERS 1610/1, REV 09-2024), one per
// summary group, sent with the group's reports (BUPERSINST 1610.10H, encl (2)
// ch 1). Reports with an NOB promotion recommendation are in no summary group;
// they go on a letter of their own for each reporting senior and end date,
// with "NOB" for their trait average and the breakout left blank.
//
// The blank form (packages/core/forms/summary-letter.pdf) is made from a
// NAVFIT98A print by tools/form_templates/make_blank.mjs; page 2 is its
// continuation sheet. Coordinates are PDF points from the bottom-left,
// measured with tools/form_templates/extract_lines.mjs.

import { PDFDocument, rgb, type PDFFont, type PDFPage } from "pdf-lib";
import { printable } from "./comments";
import { formatNavyDate } from "./dates";
import { sameReportingSenior } from "./editing";
import { AT_TYPES, EVAL_TYPE_DISPLAY, evalTypeOf, type Evaluation, type ISODate, type ReportingSenior } from "./model";
import { addressLines, embedFonts, formatSSN, seniorName, type PdfFonts, type PdfResult } from "./pdf";
import {
  SUMMARY_COUNT_FIELDS,
  categorySpansDesignators,
  formatAverage,
  groupsAcrossUICs,
  inSummaryGroup,
  memberTraitAverage,
  summaryGroups,
  type SummaryCounts,
  type SummaryGroup,
  type SummaryGroupOptions,
} from "./summary";
import { DTE_LOOKUPS } from "./lookups";
import { paygradeForRate } from "./validation";

export interface SummaryLetterMember {
  evaluationId: string;
  lastName: string;
  /** Last four digits of the member's SSN, or "" when there aren't four. */
  ssnLast4: string;
  /** Member trait average to two places, or "NOB" on an NOB letter. */
  traitAverage: string;
}

export interface SummaryLetter {
  /** The summary group's key, or "nob:…" for an NOB letter. Stable for the same reports. */
  key: string;
  /** "group": a summary group. "nob": reports with an NOB recommendation, which are in none. */
  kind: "group" | "nob";
  reportingSenior: ReportingSenior | null;
  /** Blocks 5–12. A value the reports don't all share is left blank. */
  paygrade: string;
  promotionStatus: string;
  /** Officers only, and only when the competitive category has a single designator that every report shares. */
  designator: string;
  dutyStatus: string;
  billetSubcategory: string;
  reportType: string;
  /** Enlisted only. */
  memberUic: string;
  periodEnd: ISODate | null;
  /** Block 13. Null on an NOB letter (left blank). */
  breakout: SummaryCounts | null;
  members: SummaryLetterMember[];
  /** Summary group average; null on an NOB letter or when nothing is graded. */
  average: number | null;
  /** The summary group, for "group" letters. */
  group: SummaryGroup | null;
  /** The reports the letter covers, in member order. */
  reports: Evaluation[];
}

const trim = (v: string | null | undefined) => (v ?? "").trim();

/** The value every report shares, or "" when they differ or none has one. */
function common(values: readonly string[]): string {
  const set = new Set(values.map((v) => v.trim()));
  return set.size === 1 ? [...set][0]! : "";
}

function ssnLast4(raw: string | null | undefined): string {
  const digits = trim(raw).replace(/\D/g, "");
  return digits.length >= 4 ? digits.slice(-4) : "";
}

const byName = (a: Evaluation, b: Evaluation) =>
  trim(a.member.lastName).localeCompare(trim(b.member.lastName)) ||
  trim(a.member.firstName).localeCompare(trim(b.member.firstName)) ||
  ssnLast4(a.member.social).localeCompare(ssnLast4(b.member.social));

/** Block 5 codes of the reports, in form order: "ACT", or "ACT/TAR" for an enlisted group with both. */
function dutyStatusText(reports: readonly Evaluation[]): string {
  const present = new Set(reports.map((e) => e.member.atType ?? "ACT"));
  return AT_TYPES.filter((t) => present.has(t)).join("/");
}

function letterFor(
  kind: SummaryLetter["kind"],
  key: string,
  reports: readonly Evaluation[],
  options: SummaryGroupOptions,
  group: SummaryGroup | null,
): SummaryLetter {
  const lookups = options.lookups ?? DTE_LOOKUPS;
  const sorted = [...reports].sort(byName);
  const officers = reports.every((e) => e.reportType === "FitRep");
  const enlisted = reports.every((e) => e.reportType !== "FitRep");
  const across = enlisted && reports.some((e) => groupsAcrossUICs(e, options.reportingSeniors));
  const rs = reports[0]?.reportingSenior ?? null;
  return {
    key,
    kind,
    reportingSenior: rs,
    paygrade: group?.paygrade ?? common(reports.map((e) => paygradeForRate(trim(e.member.rate), lookups) ?? trim(e.member.rate).toUpperCase())),
    promotionStatus: group?.promotionStatus ?? common(reports.map((e) => trim(e.promotionStatus).toUpperCase())),
    designator: officers && !reports.some(categorySpansDesignators) ? common(reports.map((e) => trim(e.member.designator))) : "",
    dutyStatus: kind === "group" || new Set(reports.map((e) => e.member.atType ?? "ACT")).size === 1 ? dutyStatusText(reports) : "",
    billetSubcategory: group?.billetSubcategory ?? (common(reports.map((e) => trim(e.billetSubcategory).toUpperCase() || "NA")) || ""),
    reportType: common(reports.map((e) => EVAL_TYPE_DISPLAY[evalTypeOf(e)].toUpperCase())),
    memberUic: enlisted ? common(reports.map((e) => trim(e.member.uic).toUpperCase())) || (across ? trim(rs?.uic).toUpperCase() : "") : "",
    periodEnd: reports[0]?.periodEnd ?? null,
    breakout: group?.counts ?? null,
    members: sorted.map((e) => ({
      evaluationId: e.id,
      lastName: trim(e.member.lastName).toUpperCase(),
      ssnLast4: ssnLast4(e.member.social),
      traitAverage: kind === "nob" ? "NOB" : formatAverage(memberTraitAverage(e)),
    })),
    average: group?.stats.average ?? null,
    group,
    reports: sorted,
  };
}

/**
 * Every summary letter for `all`: one per summary group, then one per
 * reporting senior and end date for the reports with an NOB recommendation.
 */
export function summaryLetters(all: readonly Evaluation[], options: SummaryGroupOptions = {}): SummaryLetter[] {
  return [...summaryGroups(all, options).map((g) => letterFor("group", g.key, g.reports, options, g)), ...nobLetters(all, options)];
}

/**
 * Letters for reports with an NOB recommendation, which are in no summary
 * group: one per reporting senior and end date, latest first.
 */
export function nobLetters(all: readonly Evaluation[], options: SummaryGroupOptions = {}): SummaryLetter[] {
  const letters: SummaryLetter[] = [];
  const nob: Evaluation[][] = [];
  for (const e of all) {
    if (inSummaryGroup(e)) continue;
    const bucket = nob.find((b) => {
      const first = b[0]!;
      if (first.periodEnd !== e.periodEnd) return false;
      if (!first.reportingSenior || !e.reportingSenior) return first.reportingSenior === e.reportingSenior;
      return sameReportingSenior(first.reportingSenior, e.reportingSenior);
    });
    if (bucket) bucket.push(e);
    else nob.push([e]);
  }
  nob.sort((a, b) => (b[0]!.periodEnd ?? "").localeCompare(a[0]!.periodEnd ?? ""));
  for (const reports of nob) {
    letters.push(letterFor("nob", "nob:" + reports.map((e) => e.id).sort().join(","), reports, options, null));
  }
  return letters;
}

/** Breakout total: the observed reports in the group. */
export function breakoutTotal(counts: SummaryCounts): number {
  return SUMMARY_COUNT_FIELDS.reduce((n, [f]) => n + counts[f], 0);
}

// MARK: - Printing

/** What the reporting senior fills in once for a batch of letters (NAVFIT98A keeps these as "summary profiles"). */
export interface SummaryLetterDetails {
  /** Report submitted on time: true = YES, false = NO (a late letter must be attached), null = neither box. */
  onTime: boolean | null;
  isicAddress: string | null;
  isicUic: string | null;
  email: string | null;
  phone: string | null;
}

export interface SummaryLetterPdfOptions {
  /** Print the reporting senior's SSN as ***-**-1234 (working copies). */
  maskSSN?: boolean;
  /** Date printed after "Created:". Default today. */
  created?: ISODate;
}

/** Members on the first page (23 rows a side) and on each continuation sheet (49 a side). */
export const LETTER_ROWS = { first: 23, continuation: 49 } as const;

/** Pages a letter of `members` members takes. */
export function letterPageCount(members: number): number {
  const rest = Math.max(0, members - 2 * LETTER_ROWS.first);
  return 1 + Math.ceil(rest / (2 * LETTER_ROWS.continuation));
}

const INK = rgb(0, 0, 0);
const MIN_SIZE = 5;

/** Row rules of the member table, top of the first data row down to the bottom of the last. */
const FIRST_PAGE_ROWS = rowEdges(23);
const CONTINUATION_ROWS = rowEdges(49);

function rowEdges(rows: number): number[] {
  // Measured: rows are 10.8 pt apart, but the form's rows drift by about 0.7 pt every few rows.
  const measured = [
    599.8, 589, 578.2, 567.4, 556.6, 545.8, 535, 524.2, 513.4, 502.6, 491.8, 480.2, 468.7, 457.2, 445.7, 434.9, 424.1, 413.3, 402.5, 391.7,
    380.9, 370.1, 359.3, 348.5, 337.7, 326.9, 316.1, 304.6, 293.8, 282.2, 271.4, 260.6, 249.1, 238.3, 227.5, 216.7, 205.2, 194.4, 183.6,
    172.8, 162, 151.2, 139.7, 128.9, 117.4, 106.6, 95.8, 85, 73.4, 61.9,
  ];
  const edges = measured.slice(0, rows + 1);
  if (rows === 23) edges[23] = 347.8; // the first page's table ends above the lower section
  return edges;
}

/** Member table columns: name, SSN, average, for the left and right halves. */
const HALVES = [
  { name: [16.6, 137.5], ssn: [137.5, 213.8], avg: [213.8, 289.4] },
  { name: [296.6, 419.8], ssn: [419.8, 491], avg: [491, 571] },
] as const;

interface Draw {
  page: PDFPage;
  mono: PDFFont;
  overflow: string[];
}

function fitSize(font: PDFFont, text: string, size: number, width: number) {
  let s = size;
  while (s > MIN_SIZE && font.widthOfTextAtSize(text, s) > width) s -= 0.5;
  return s;
}

/** Text from x, shrunk to fit before `right`, then cut and reported. */
function text(d: Draw, value: string | null | undefined, x: number, y: number, right: number, block: string, size = 9) {
  let t = printable(trim(value).replace(/\s*\n\s*/g, " "));
  if (!t) return;
  const s = fitSize(d.mono, t, size, right - x);
  if (d.mono.widthOfTextAtSize(t, s) > right - x) {
    while (t && d.mono.widthOfTextAtSize(t, s) > right - x) t = t.slice(0, -1);
    d.overflow.push(block);
  }
  d.page.drawText(t, { x, y, size: s, font: d.mono, color: INK });
}

/** Text centred between left and right with its capitals centred between bottom and top. */
function cell(d: Draw, value: string | null | undefined, left: number, right: number, bottom: number, top: number, size = 9) {
  const t = printable(trim(value));
  if (!t) return;
  const s = fitSize(d.mono, t, size, right - left - 2);
  const w = d.mono.widthOfTextAtSize(t, s);
  d.page.drawText(t, { x: (left + right - w) / 2, y: bottom + (top - bottom - s * 0.57) / 2, size: s, font: d.mono, color: INK });
}

function lines(d: Draw, values: readonly string[], x: number, top: number, bottom: number, right: number, block: string, step = 9) {
  const room = Math.floor((top - bottom) / step) + 1;
  if (values.length > room) d.overflow.push(block);
  values.slice(0, room).forEach((v, i) => text(d, v, x, top - i * step, right, block, 8));
}

/** Rows 1–3 (blocks 1–12) and block 13, on every page of a letter. */
function fillHeader(d: Draw, l: SummaryLetter, options: SummaryLetterPdfOptions) {
  const rs = l.reportingSenior;
  const cols = [16.6, 182.2, 361.4, 457.2, 571];
  const rows: [number, (string | null | undefined)[]][] = [
    [727, [seniorName(rs), rs?.rank, formatSSN(rs?.ssn, options.maskSSN), trim(rs?.uic).toUpperCase()]],
    [703, [l.paygrade, l.promotionStatus, l.designator, l.dutyStatus]],
    [677.5, [l.billetSubcategory, l.reportType, l.memberUic, formatNavyDate(l.periodEnd)]],
  ];
  const names = [
    ["Block 1 (reporting senior)", "Block 2 (grade)", "Block 3 (SSN)", "Block 4 (UIC)"],
    ["Block 5 (paygrade)", "Block 6 (promotion status)", "Block 7 (designator)", "Block 8 (duty status)"],
    ["Block 9 (billet subcategory)", "Block 10 (report type)", "Block 11 (member UIC)", "Block 12 (end date)"],
  ];
  rows.forEach(([y, values], r) => values.forEach((v, c) => text(d, v, cols[c]! + 6, y, cols[c + 1]! - 3, names[r]![c]!, 10)));

  if (l.breakout) {
    const breakout = l.breakout;
    const xs = [162, 241.9, 324, 406.8, 489.6, 571];
    SUMMARY_COUNT_FIELDS.forEach(([f], i) => cell(d, String(breakout[f]), xs[i]!, xs[i + 1]!, 626.4, 658.1, 11));
    cell(d, String(breakoutTotal(breakout)), 16.6, 162, 626.4, 658.1, 11);
  }
}

function fillMembers(d: Draw, members: readonly SummaryLetterMember[], edges: readonly number[]) {
  const rows = edges.length - 1;
  members.forEach((m, i) => {
    const half = HALVES[Math.floor(i / rows)]!;
    const r = i % rows;
    const top = edges[r]!;
    const bottom = edges[r + 1]!;
    const y = bottom + (top - bottom - 8 * 0.57) / 2;
    text(d, m.lastName, half.name[0] + 3, y, half.name[1] - 2, `${m.lastName || "(no name)"}: last name`, 8);
    cell(d, m.ssnLast4, half.ssn[0], half.ssn[1], bottom, top, 8);
    cell(d, m.traitAverage, half.avg[0], half.avg[1], bottom, top, 8);
  });
}

function fillLowerSection(d: Draw, l: SummaryLetter, details: SummaryLetterDetails, created: ISODate, continued: boolean) {
  if (details.onTime === true) cell(d, "X", 180.3, 201.4, 324.7, 339.2, 11);
  if (details.onTime === false) cell(d, "X", 227.1, 248.5, 324.7, 339.2, 11);
  cell(d, String(l.members.length), 491, 571, 295.2, 319.3, 11);
  if (l.kind === "group") cell(d, formatAverage(l.average), 491, 571, 270.3, 295.2, 11);
  if (continued) cell(d, "X", 547.1, 570.7, 250.7, 264.9, 11);

  const isic = trim(details.isicAddress).replace(/\r\n?/g, "\n").split("\n").map((s) => s.trim()).filter(Boolean);
  lines(d, isic, 22, 195, 158, 230, "ISIC address");
  text(d, trim(details.isicUic).toUpperCase(), 204, 208.6, 236, "ISIC UIC", 8);
  lines(d, addressLines(l.reportingSenior, false), 22, 123, 84, 230, "Reporting senior address");
  text(d, details.email, 50, 62.4, 336, "E-mail", 8);
  text(d, details.phone, 50, 53.8, 336, "Phone", 8);
  text(d, formatNavyDate(created), 50, 45.1, 160, "Created", 8);
}

function pageNumber(d: Draw, n: number, of: number) {
  const t = `Page ${n} of ${of}`;
  d.page.drawText(t, { x: 571 - d.mono.widthOfTextAtSize(t, 8), y: 45.1, size: 8, font: d.mono, color: INK });
}

function todayISO(): ISODate {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}-${String(now.getDate()).padStart(2, "0")}`;
}

/** Prints letters on the NAVPERS 1610/1, each with its continuation sheets, in the order given. */
export async function renderSummaryLettersPdf(
  letters: readonly SummaryLetter[],
  template: Uint8Array | ArrayBuffer,
  details: SummaryLetterDetails,
  options: SummaryLetterPdfOptions = {},
  fonts: PdfFonts = {},
): Promise<PdfResult> {
  if (letters.length === 0) throw new Error("There are no summary letters to print.");
  const doc = await PDFDocument.create();
  const { mono } = await embedFonts(doc, fonts);
  const blank = await PDFDocument.load(template);
  const created = options.created ?? todayISO();
  const overflow: string[] = [];
  for (const l of letters) {
    const pageCount = letterPageCount(l.members.length);
    const label = `${seniorName(l.reportingSenior) || "(no reporting senior)"} ${l.paygrade} ${formatNavyDate(l.periodEnd)}`.trim();
    let start = 0;
    for (let n = 1; n <= pageCount; n++) {
      const [page] = await doc.copyPages(blank, [n === 1 ? 0 : 1]);
      doc.addPage(page!);
      const d: Draw = { page: page!, mono, overflow: [] };
      const edges = n === 1 ? FIRST_PAGE_ROWS : CONTINUATION_ROWS;
      const room = 2 * (edges.length - 1);
      fillHeader(d, l, options);
      fillMembers(d, l.members.slice(start, start + room), edges);
      start += room;
      if (n === 1) fillLowerSection(d, l, details, created, pageCount > 1);
      pageNumber(d, n, pageCount);
      for (const o of d.overflow) if (!overflow.includes(`${label}: ${o}`)) overflow.push(`${label}: ${o}`);
    }
  }
  doc.setTitle(letters.length === 1 ? "Summary letter" : "Summary letters");
  doc.setProducer("YN Scribe");
  doc.setCreator("YN Scribe");
  return { bytes: await doc.save(), overflow };
}
