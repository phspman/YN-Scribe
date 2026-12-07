// Fills the official NAVPERS forms (FITREP 1610/2, EVAL 1616/26, CHIEFEVAL
// 1616/27, REV 05-2025). The blank forms in packages/core/forms are made from
// the reference prints by tools/form_templates/make_blank.mjs; values are drawn
// over them in Courier New, as NAVFIT98A prints them (Courier when the caller
// has no Courier New to give; both set every character 0.6em wide, so the
// layout is the same). Coordinates are PDF points
// from the bottom-left of a US Letter page, measured from the form's own rules
// and boxes (tools/form_templates/extract_lines.mjs).

import fontkit from "@pdf-lib/fontkit";
import { PDFDocument, StandardFonts, rgb, type PDFFont, type PDFPage } from "pdf-lib";
import { COMMENTS_LEADING, commentsFit, printable } from "./comments";
import { formatNavyDate } from "./dates";
import { DTE_LOOKUPS, standardsText, type LookupCatalog } from "./lookups";
import { traitsForReportType, type Evaluation, type ReportType, type ReportingSenior, type Trait } from "./model";
import { formatAverage, memberTraitAverage, type SummaryGroupStats } from "./summary";

export type FormKind = "fitrep" | "eval" | "chiefeval";

/** Which blank form a report prints on, or null for reports of unknown type. */
export function formKindFor(reportType: ReportType): FormKind | null {
  switch (reportType) {
    case "FitRep":
      return "fitrep";
    case "Eval":
      return "eval";
    case "ChiefEval":
      return "chiefeval";
    default:
      return null;
  }
}

export type FormTemplates = Partial<Record<FormKind, Uint8Array | ArrayBuffer>>;

export interface PdfOptions {
  /** Print SSNs as ***-**-1234 (working copies). Default false: the form needs the full SSN. */
  maskSSN?: boolean;
  /** Summary group size and average, from summaryGroupStats(). Left blank when absent. */
  summaryGroup?: SummaryGroupStats | null;
  lookups?: LookupCatalog;
}

/**
 * Fonts the caller supplies. Courier New is not freely redistributable, so it
 * isn't bundled: pass the bytes of the user's installed copy (its license
 * allows embedding it in a document) and only the characters used are
 * embedded. Without it values print in the PDF standard Courier.
 */
export interface PdfFonts {
  courierNew?: Uint8Array | ArrayBuffer | null;
}

export interface PdfResult {
  bytes: Uint8Array;
  /** Blocks whose text did not fit and was cut off, e.g. "Block 41 (comments)". */
  overflow: string[];
}

/** Renders one report on its form. */
export async function renderEvaluationPdf(e: Evaluation, templates: FormTemplates, options: PdfOptions = {}, fonts: PdfFonts = {}): Promise<PdfResult> {
  const doc = await PDFDocument.create();
  const overflow = await appendEvaluation(doc, e, templates, options, await embedFonts(doc, fonts));
  setMetadata(doc, e);
  return { bytes: await doc.save(), overflow };
}

/** Renders several reports into one PDF, in the order given. Overflow entries are prefixed with the member's name. */
export async function renderEvaluationsPdf(
  evaluations: readonly Evaluation[],
  templates: FormTemplates,
  options: (e: Evaluation) => PdfOptions = () => ({}),
  fonts: PdfFonts = {},
): Promise<PdfResult> {
  if (evaluations.length === 0) throw new Error("There are no reports to print.");
  const doc = await PDFDocument.create();
  const embedded = await embedFonts(doc, fonts);
  const overflow: string[] = [];
  for (const e of evaluations) {
    for (const o of await appendEvaluation(doc, e, templates, options(e), embedded)) overflow.push(`${memberName(e) || "(no name)"}: ${o}`);
  }
  if (evaluations.length === 1) setMetadata(doc, evaluations[0]!);
  else {
    doc.setTitle("YN Scribe reports");
    doc.setProducer("YN Scribe");
    doc.setCreator("YN Scribe");
  }
  return { bytes: await doc.save(), overflow };
}

function setMetadata(doc: PDFDocument, e: Evaluation) {
  // The title shows in viewers' window bars and tabs: name only, never the SSN.
  doc.setTitle(`${formLabel(e.reportType)} ${memberName(e)}`.trim());
  doc.setProducer("YN Scribe");
  doc.setCreator("YN Scribe");
}

function formLabel(t: ReportType) {
  return t === "FitRep" ? "FITREP" : t === "Eval" ? "EVAL" : t === "ChiefEval" ? "CHIEFEVAL" : "Report";
}

export interface DocFonts {
  mono: PDFFont;
  serif: PDFFont;
  serifBold: PDFFont;
}

/** Embeds the fonts once for the whole document. */
export async function embedFonts(doc: PDFDocument, fonts: PdfFonts): Promise<DocFonts> {
  let mono: PDFFont;
  if (fonts.courierNew) {
    doc.registerFontkit(fontkit);
    mono = await doc.embedFont(fonts.courierNew, { subset: true });
  } else {
    mono = await doc.embedFont(StandardFonts.Courier);
  }
  return {
    mono,
    serif: await doc.embedFont(StandardFonts.TimesRoman),
    serifBold: await doc.embedFont(StandardFonts.TimesRomanBold),
  };
}

async function appendEvaluation(doc: PDFDocument, e: Evaluation, templates: FormTemplates, options: PdfOptions, fonts: DocFonts): Promise<string[]> {
  const kind = formKindFor(e.reportType);
  if (!kind) throw new Error("This report has no form type (FITREP, EVAL or CHIEFEVAL), so it can't be printed.");
  const template = templates[kind];
  if (!template) throw new Error(`The ${kind} form template is missing.`);
  const blank = await PDFDocument.load(template);
  const pages = await doc.copyPages(blank, blank.getPageIndices());
  for (const p of pages) doc.addPage(p);
  const ctx: Ctx = {
    p1: pages[0]!,
    p2: pages[1]!,
    ...fonts,
    overflow: [],
    e,
    options,
    lookups: options.lookups ?? DTE_LOOKUPS,
  };
  fillHeader(ctx, ctx.p1);
  fillHeader(ctx, ctx.p2);
  fillPage1(ctx, kind);
  if (kind === "chiefeval") fillChiefTraits(ctx);
  else fillTraitBoxes(ctx, kind);
  if (kind === "fitrep") fillFitrepPage2(ctx);
  else if (kind === "eval") fillEvalPage2(ctx);
  else fillChiefPage2(ctx);
  return ctx.overflow;
}

// MARK: - Drawing

interface Ctx {
  p1: PDFPage;
  p2: PDFPage;
  mono: PDFFont;
  serif: PDFFont;
  serifBold: PDFFont;
  overflow: string[];
  e: Evaluation;
  options: PdfOptions;
  lookups: LookupCatalog;
}

const INK = rgb(0, 0, 0);
const VALUE_SIZE = 12;
const MIN_SIZE = 6;

/**
 * One line of text starting at x, shrunk to fit before `right` (down to
 * MIN_SIZE), then cut off with the block recorded as overflowing.
 */
function line(ctx: Ctx, page: PDFPage, value: string | null | undefined, x: number, y: number, right: number, block: string, size = VALUE_SIZE, font = ctx.mono) {
  let text = printable((value ?? "").replace(/\s*\n\s*/g, " ").trim());
  if (!text) return;
  const width = right - x;
  let s = size;
  while (s > MIN_SIZE && font.widthOfTextAtSize(text, s) > width) s -= 0.5;
  if (font.widthOfTextAtSize(text, s) > width) {
    while (text && font.widthOfTextAtSize(text, s) > width) text = text.slice(0, -1);
    ctx.overflow.push(block);
  }
  page.drawText(text, { x, y, size: s, font, color: INK });
}

/** Text centred on cx. */
function centered(ctx: Ctx, page: PDFPage, value: string | null | undefined, cx: number, y: number, size = VALUE_SIZE, font = ctx.mono) {
  const text = printable((value ?? "").trim());
  if (!text) return;
  page.drawText(text, { x: cx - font.widthOfTextAtSize(text, size) / 2, y, size, font, color: INK });
}

interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** Text centred in a box, shrunk to fit its width. */
function inBox(ctx: Ctx, page: PDFPage, value: string | null | undefined, b: Box, size = VALUE_SIZE) {
  const text = printable((value ?? "").trim());
  if (!text) return;
  let s = size;
  while (s > MIN_SIZE && ctx.mono.widthOfTextAtSize(text, s) > b.w - 2) s -= 0.5;
  const capHeight = s * 0.57; // Courier and Courier New alike
  centered(ctx, page, text, b.x + b.w / 2, b.y + (b.h - capHeight) / 2, s);
}

/** An X in a check box. */
function check(ctx: Ctx, page: PDFPage, on: boolean, b: Box) {
  if (on) inBox(ctx, page, "X", b, 12);
}

interface Area {
  x: number;
  /** Baseline of the first line. */
  top: number;
  right: number;
  /** Lowest baseline allowed. */
  bottom: number;
  /** x of the first line, when it starts beside something (block 29's duty box). */
  firstX?: number;
}

/** Word-wraps text into lines that fit `width`; explicit line breaks are kept. */
export function wrapText(text: string, font: PDFFont, size: number, width: number, firstWidth = width): string[] {
  const out: string[] = [];
  const fits = (s: string) => font.widthOfTextAtSize(s, size) <= (out.length === 0 ? firstWidth : width);
  for (const para of printable(text.replace(/\r\n?/g, "\n")).split("\n")) {
    let current = "";
    for (const word of para.split(/ +/)) {
      const candidate = current ? `${current} ${word}` : word;
      if (fits(candidate)) {
        current = candidate;
        continue;
      }
      if (current) out.push(current);
      current = word;
      // A single word longer than the line is broken by characters.
      while (current && !fits(current)) {
        let n = current.length - 1;
        while (n > 1 && !fits(current.slice(0, n))) n--;
        out.push(current.slice(0, n));
        current = current.slice(n);
      }
    }
    out.push(current);
  }
  while (out.length && out[out.length - 1] === "") out.pop();
  return out;
}

/**
 * A wrapped text block. With `sizes` of more than one entry the first size
 * whose lines all fit is used; text still left over is cut and reported.
 */
function paragraph(ctx: Ctx, page: PDFPage, value: string | null | undefined, area: Area, block: string, sizes: readonly number[], leading?: (size: number) => number, font = ctx.mono) {
  const text = (value ?? "").replace(/\s+$/, "");
  if (!text.trim()) return;
  const width = area.right - area.x;
  const firstWidth = area.right - (area.firstX ?? area.x);
  let chosen: { size: number; lines: string[]; step: number } | null = null;
  for (const size of sizes) {
    const step = leading ? leading(size) : size;
    const lines = wrapText(text, font, size, width, firstWidth);
    const capacity = Math.floor((area.top - area.bottom) / step) + 1;
    chosen = { size, lines, step };
    if (lines.length <= capacity) break;
  }
  if (!chosen) return;
  const capacity = Math.floor((area.top - area.bottom) / chosen.step) + 1;
  if (chosen.lines.length > capacity) ctx.overflow.push(block);
  chosen.lines.slice(0, capacity).forEach((l, i) => {
    page.drawText(l, { x: i === 0 ? (area.firstX ?? area.x) : area.x, y: area.top - i * chosen!.step, size: chosen!.size, font, color: INK });
  });
}

// MARK: - Values

function memberName(e: Evaluation): string {
  const m = e.member;
  const given = [m.firstName, m.middleInitial, m.suffix].map((s) => (s ?? "").trim()).filter(Boolean).join(" ");
  return [m.lastName.trim(), given].filter(Boolean).join(", ");
}

/** 123-45-6789, or ***-**-6789 when masking. Anything that isn't nine digits prints as entered. */
export function formatSSN(raw: string | null | undefined, mask = false): string {
  const value = (raw ?? "").trim();
  if (!value) return "";
  const digits = value.replace(/\D/g, "");
  if (digits.length !== 9) return mask ? (digits.length >= 4 ? `***-**-${digits.slice(-4)}` : "***") : value;
  return mask ? `***-**-${digits.slice(5)}` : `${digits.slice(0, 3)}-${digits.slice(3, 5)}-${digits.slice(5)}`;
}

/** Block 22: LAST, F M. */
export function seniorName(rs: ReportingSenior | null): string {
  if (!rs) return "";
  const initials = [rs.first, rs.middleInitial].map((s) => (s ?? "").trim()).filter(Boolean).join(" ");
  return [(rs.last ?? "").trim(), initials].filter(Boolean).join(", ");
}

/** Block 44/48/51 address lines. The legacy one-field address wins, as in NAVFIT98A. */
export function addressLines(rs: ReportingSenior | null, withPhone = true): string[] {
  if (!rs) return [];
  const lines: string[] = [];
  if (rs.address?.trim() && !rs.address1?.trim()) {
    lines.push(...rs.address.replace(/\r\n?/g, "\n").split("\n").map((l) => l.trim()).filter(Boolean));
  } else {
    for (const l of [rs.address1, rs.address2]) if (l?.trim()) lines.push(l.trim());
    const cityState = [rs.city?.trim(), rs.state?.trim()].filter(Boolean).join(", ");
    const last = [cityState, rs.zipCode?.trim()].filter(Boolean).join(" ");
    if (last) lines.push(last);
  }
  if (withPhone) {
    if (rs.phone?.trim()) lines.push(`Phone: ${rs.phone.trim()}`);
    if (rs.dsn?.trim()) lines.push(`DSN: ${rs.dsn.trim()}`);
  }
  return lines;
}

function regularSeniorLine(e: Evaluation): string {
  const name = [e.rrsLastName?.trim(), [e.rrsFirstInitial, e.rrsMiddleInitial].map((s) => (s ?? "").trim()).filter(Boolean).join(" ")]
    .filter(Boolean)
    .join(", ");
  return [name, e.rrsGrade, e.rrsCommand, e.rrsUIC].map((s) => (s ?? "").trim()).filter(Boolean).join(", ");
}

const markText = (score: number | undefined) => (score == null ? "" : score === 0 ? "NOB" : score.toFixed(1));

// MARK: - Shared page layout

/** Row 1 (blocks 1–4), on both pages of every form. */
function fillHeader(ctx: Ctx, page: PDFPage) {
  const { e } = ctx;
  const y = 748.9;
  line(ctx, page, memberName(e), 22.5, y, 287, "Block 1 (name)");
  line(ctx, page, e.member.rate, 292.5, y, 353, "Block 2 (rate)");
  line(ctx, page, e.member.designator, 358, y, 454, "Block 3 (designator)");
  line(ctx, page, formatSSN(e.member.social, ctx.options.maskSSN), 459, y, 563, "Block 4 (SSN)");
}

const BOX = { w: 14.4, h: 12.2 };

/** Page 1 above the traits: blocks 5–32. */
function fillPage1(ctx: Ctx, kind: FormKind) {
  const { e, p1 } = ctx;

  // Block 5: ACT / TAR / INACT / AT-ADSW-265
  const at = e.member.atType;
  [30.2, 59.8, 88.6, 116.6].forEach((x, i) => check(ctx, p1, at != null && ["ACT", "TAR", "INACT", "AT/ADSW/265"].indexOf(at) === i, { x, y: 725, ...BOX }));

  const row2 = 726.5;
  line(ctx, p1, e.member.uic, 169.5, row2, 216, "Block 6 (UIC)");
  line(ctx, p1, e.command, 220.5, row2, 412, "Block 7 (ship/station)");
  line(ctx, p1, e.promotionStatus, 416.5, row2, 491, "Block 8 (promotion status)");
  line(ctx, p1, formatNavyDate(e.dateReported), 495.5, row2, 564, "Block 9 (date reported)");

  // Blocks 10–13 occasion, 16–19 type
  const occasion = kind === "chiefeval" ? [111.6, 187.2, 277.2, 334.8] : [73.4, 153.4, 247.7, 326.2];
  [e.periodic, e.detInd, e.frocking, e.special].forEach((on, i) => check(ctx, p1, on, { x: occasion[i]!, y: 701.3, ...BOX }));
  const type = kind === "chiefeval" ? [79.2, 153.4, 222.5, 290.2] : kind === "eval" ? [73.4, 153.4, 247.7] : [73.4, 153.4, 247.7, 326.2];
  [e.nobFlag, e.regularFlag, e.concurrentFlag, e.opsCdrFlag].forEach((on, i) => {
    const x = type[i];
    if (x != null) check(ctx, p1, on, { x, y: 676.8, ...BOX });
  });

  // Blocks 14–15 period
  line(ctx, p1, formatNavyDate(e.periodStart), 395, 702, 466, "Block 14 (from)");
  line(ctx, p1, formatNavyDate(e.periodEnd), 494, 702, 564, "Block 15 (to)");

  // Blocks 20–21
  const row4 = 677.5;
  const prLeft = kind === "chiefeval" ? 320 : 359.5;
  line(ctx, p1, [e.physicalReadiness, e.physicalReadiness2].map((s) => (s ?? "").trim()).filter(Boolean).join(" "), prLeft, row4, 454, "Block 20 (physical readiness)");
  line(ctx, p1, e.billetSubcategory, 459, row4, 564, "Block 21 (billet subcategory)");

  // Blocks 22–27 reporting senior
  const rs = e.reportingSenior;
  const row5 = 653.5;
  line(ctx, p1, seniorName(rs), 22.5, row5, 166.5, "Block 22 (reporting senior)");
  line(ctx, p1, rs?.rank, 171, row5, 217, "Block 23 (grade)");
  line(ctx, p1, rs?.desig, 221.5, row5, 268, "Block 24 (designator)");
  line(ctx, p1, rs?.title, 272.5, row5, 400, "Block 25 (title)");
  line(ctx, p1, rs?.uic, 404, row5, 454.5, "Block 26 (UIC)");
  line(ctx, p1, formatSSN(rs?.ssn, ctx.options.maskSSN), 459, row5, 563, "Block 27 (SSN)");

  // Block 28 command employment and achievements
  paragraph(ctx, p1, e.commandEmploymentAchievements, { x: 22, top: 628.5, right: 562, bottom: 605 }, "Block 28 (command employment)", [10, 9, 8, 7]);

  // Block 29 primary duty (in its box) and duties (beside and below it)
  const dutyBox = { x: kind === "chiefeval" ? 18.7 : 25.2, y: 578.2, w: 115.9, h: 12.2 };
  line(ctx, p1, e.primaryDutyAbbrev, dutyBox.x + 3, 581, dutyBox.x + dutyBox.w - 2, "Block 29 (primary duty)", 10);
  paragraph(
    ctx,
    p1,
    e.primaryCollateralDuties,
    { x: 22, firstX: dutyBox.x + dutyBox.w + 5, top: 581, right: 562, bottom: 542 },
    "Block 29 (duties)",
    [10, 9, 8, 7],
  );

  // Blocks 30–31
  line(ctx, p1, e.dateCounseled, 200, 520.5, 273.5, "Block 30 (date counseled)", 10);
  line(ctx, p1, e.counselor, 278.5, 520.5, 411, "Block 31 (counselor)", 10);
}

// MARK: - Traits (FITREP and EVAL check boxes)

const TRAIT_COLUMNS = [73.4, 202.3, 238.3, 374.4, 411.1, 548.6];

function fillTraitBoxes(ctx: Ctx, kind: "fitrep" | "eval") {
  const traits = traitsForReportType(ctx.e.reportType);
  const page1Rows = [386.6, 303.1, 218.2, 133.9, 50.4];
  const page2Rows = kind === "fitrep" ? [603.4, 507.6] : [665.3, 543.6];
  const page2Meets = kind === "fitrep" ? 375.1 : 375.8;
  traits.forEach((trait, i) => {
    const score = ctx.e.traitScores[trait];
    if (score == null || score < 0 || score > 5) return;
    const onPage1 = i < page1Rows.length;
    const y = onPage1 ? page1Rows[i]! : page2Rows[i - page1Rows.length];
    if (y == null) return;
    let x = TRAIT_COLUMNS[score]!;
    if (!onPage1 && score === 3) x = page2Meets;
    check(ctx, onPage1 ? ctx.p1 : ctx.p2, true, { x, y, ...BOX });
  });
}

// MARK: - CHIEFEVAL traits (grade, standards text and mark per block)

function fillChiefTraits(ctx: Ctx) {
  const rows: { page: PDFPage; top: number; bottom: number }[] = [
    { page: ctx.p1, top: 491.8, bottom: 380.9 },
    { page: ctx.p1, top: 380.9, bottom: 270 },
    { page: ctx.p1, top: 270, bottom: 159.1 },
    { page: ctx.p1, top: 159.1, bottom: 46.8 },
    { page: ctx.p2, top: 722.2, bottom: 611.3 },
    { page: ctx.p2, top: 611.3, bottom: 500.4 },
    { page: ctx.p2, top: 500.4, bottom: 389.5 },
  ];
  traitsForReportType("ChiefEval").forEach((trait: Trait, i) => {
    const row = rows[i];
    const score = ctx.e.traitScores[trait];
    if (!row || score == null || score < 0 || score > 5) return;
    const grade = ctx.lookups.traitPerformance.find((p) => p.score === score)?.perFormGd ?? markText(score);
    const block = `Block ${33 + i} (standards)`;
    line(ctx, row.page, grade, 128, row.top - 13.1, 243, block, 8, ctx.serifBold);
    if (score > 0) {
      const text = standardsText(ctx.lookups, trait, score, "ChiefEval");
      paragraph(ctx, row.page, text, { x: 127.7, top: row.top - 22, right: 243, bottom: row.bottom + 21 }, block, [6, 5.5, 5], (s) => s * 1.15, ctx.serif);
    }
    inBox(ctx, row.page, markText(score), { x: 219.6, y: row.bottom, w: 25.2, h: 18 }, 9.9);
  });
}

// MARK: - Page 2

function fillPromotionTable(ctx: Ctx, individualY: number, summaryY: number) {
  const { e, p2 } = ctx;
  const columns = [80.6, 131.8, 182.2, 233.3, 284.4, 334.8, 385.2];
  const centre = (i: number) => (columns[i]! + columns[i + 1]!) / 2;
  const rec = e.individualRecommendation;
  const index = rec ? ["NOB", "Significant Problems", "Progressing", "Promotable", "Must Promote", "Early Promote"].indexOf(rec) : -1;
  if (index >= 0) centered(ctx, p2, "X", centre(index), individualY);
  [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].forEach((v, i) => centered(ctx, p2, v, centre(i + 1), summaryY));
}

/**
 * Performance comments on NAVFIT98A's grid: 92 columns at "10 POINT" (77 at
 * "12 POINT"), 6 lines per inch, wrapped by wrapComments() so the editor's
 * line count is what prints. Spaces print as typed, so indented and centered
 * lines keep their place. 92 Courier columns are a little wider than the
 * form's box, so the type is scaled down a hair to fit, as on a printout.
 */
function comments(ctx: Ctx, page: PDFPage) {
  const fit = commentsFit(ctx.e.reportType, ctx.e.commentsPitch, ctx.e.comments);
  if (!fit || fit.lines.length === 0) return;
  const { layout } = fit;
  const x = 20;
  const advance = ctx.mono.widthOfTextAtSize("M", 1);
  const size = Math.min(layout.size, (563.5 - x) / (layout.columns * advance));
  if (fit.overflow > 0) ctx.overflow.push(`${layout.block} (comments)`);
  fit.lines.slice(0, layout.lines).forEach((l, i) => {
    if (l.trim()) page.drawText(l, { x, y: layout.top - i * COMMENTS_LEADING, size, font: ctx.mono, color: INK });
  });
}

function fillFitrepPage2(ctx: Ctx) {
  const { e, p2 } = ctx;
  line(ctx, p2, e.primaryRecommendation, 460, 492, 563, "Block 40 (career recommendation)", 10);
  line(ctx, p2, e.secondaryRecommendation, 460, 478, 563, "Block 40 (career recommendation)", 10);
  comments(ctx, p2);
  fillPromotionTable(ctx, 186.6, 160);
  paragraph(ctx, p2, addressLines(e.reportingSenior).join("\n"), { x: 389, top: 205, right: 563, bottom: 157 }, "Block 44 (reporting senior address)", [10, 9, 8, 7]);
  check(ctx, p2, e.statementYes, { x: 387.4, y: 124.6, w: 24.4, h: 10.8 });
  check(ctx, p2, e.statementNo, { x: 538.6, y: 124.6, w: 24.4, h: 10.8 });
  line(ctx, p2, formatAverage(memberTraitAverage(e)), 105, 97.3, 141, "Member trait average");
  if (ctx.options.summaryGroup) line(ctx, p2, formatAverage(ctx.options.summaryGroup.average), 239, 97.3, 283, "Summary group average");
  line(ctx, p2, regularSeniorLine(e), 21, 68, 460, "Block 47 (regular reporting senior)", 10);
}

function fillEvalPage2(ctx: Ctx) {
  const { e, p2 } = ctx;
  inBox(ctx, p2, formatAverage(memberTraitAverage(e)), { x: 43.2, y: 485.3, w: 36, h: 12.9 });
  line(ctx, p2, e.primaryRecommendation, 113, 487, 214.5, "Block 41 (career recommendation)", 10);
  line(ctx, p2, e.secondaryRecommendation, 219, 487, 318, "Block 41 (career recommendation)", 10);
  line(ctx, p2, e.rater, 323, 505, 563, "Block 42 (rater)", 10);
  line(ctx, p2, formatNavyDate(e.raterDate), 499, 496.1, 563, "Block 42 (rater date)", 10);
  comments(ctx, p2);
  paragraph(ctx, p2, e.qualifications, { x: 21, top: 248, right: 563, bottom: 229 }, "Block 44 (qualifications)", [10, 9, 8], (s) => s);
  fillPromotionTable(ctx, 186.6, 160);
  check(ctx, p2, e.retentionNo, { x: 456.5, y: 205.9, w: 14.4, h: 12.3 });
  check(ctx, p2, e.retentionYes, { x: 536.4, y: 205.9, w: 14.4, h: 12.3 });
  paragraph(ctx, p2, addressLines(e.reportingSenior).join("\n"), { x: 389, top: 183, right: 563, bottom: 154.5 }, "Block 48 (reporting senior address)", [9, 8, 7]);
  line(ctx, p2, e.seniorRater, 22, 126, 302, "Block 49 (senior rater)", 10);
  line(ctx, p2, formatNavyDate(e.seniorRaterDate), 242, 120.2, 303, "Block 49 (senior rater date)", 10);
  if (ctx.options.summaryGroup) line(ctx, p2, formatAverage(ctx.options.summaryGroup.average), 412.4, 111, 447, "Summary group average");
  check(ctx, p2, e.statementYes, { x: 120.2, y: 74.9, w: 24.5, h: 12.2 });
  check(ctx, p2, e.statementNo, { x: 272.2, y: 74.9, w: 24.4, h: 12.2 });
  paragraph(ctx, p2, regularSeniorLine(e), { x: 310, top: 76, right: 563, bottom: 67 }, "Block 52 (regular reporting senior)", [10, 9, 8], (s) => s);
}

function fillChiefPage2(ctx: Ctx) {
  const { e, p2 } = ctx;
  comments(ctx, p2);
  const rec = e.individualRecommendation;
  line(ctx, p2, rec ? rec.toUpperCase() : null, 82, 243, 196, "Block 41 (individual recommendation)", 9.9);
  if (e.summaryRank != null && e.summaryRank > 0) inBox(ctx, p2, String(e.summaryRank), { x: 95, y: 223.2, w: 28.8, h: 12.2 }, 9.9);
  if (ctx.options.summaryGroup) inBox(ctx, p2, String(ctx.options.summaryGroup.size), { x: 163.4, y: 223.2, w: 28.8, h: 12.2 }, 9.9);
  inBox(ctx, p2, formatAverage(memberTraitAverage(e)), { x: 223.2, y: 222.5, w: 36, h: 21.6 });
  inBox(ctx, p2, e.rsca, { x: 350.6, y: 241.2, w: 28.8, h: 12.2 }, 9.9);
  if (ctx.options.summaryGroup) inBox(ctx, p2, formatAverage(ctx.options.summaryGroup.average), { x: 350.6, y: 223.2, w: 28.8, h: 12.2 }, 9.9);
  line(ctx, p2, e.primaryRecommendation, 434, 243, 563, "Block 46 (first recommendation)", 9);
  line(ctx, p2, e.secondaryRecommendation, 434, 225, 563, "Block 47 (second recommendation)", 9);
  [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].forEach((v, i) =>
    inBox(ctx, p2, v, { x: [128.2, 185.8, 236.2, 288, 341.3][i]!, y: 190.8, w: 28.8, h: 14.4 }, 9.9),
  );
  check(ctx, p2, e.statementYes, { x: 234, y: 162, w: 14.4, h: 12.2 });
  check(ctx, p2, e.statementNo, { x: 313.2, y: 162, w: 14.4, h: 12.2 });
  // Block 51: the form prints its own "Phone:" and "DSN:" labels.
  paragraph(ctx, p2, addressLines(e.reportingSenior, false).join("\n"), { x: 363, top: 128, right: 563, bottom: 92 }, "Block 51 (reporting senior address)", [9.9, 9, 8, 7]);
  line(ctx, p2, e.reportingSenior?.phone, 404, 81.7, 563, "Block 51 (phone)", 9.9);
  line(ctx, p2, e.reportingSenior?.dsn, 390, 67.3, 563, "Block 51 (DSN)", 9.9);
  paragraph(ctx, p2, regularSeniorLine(e), { x: 21, top: 88, right: 356, bottom: 76 }, "Block 52 (regular reporting senior)", [10, 9, 8], (s) => s);
}
