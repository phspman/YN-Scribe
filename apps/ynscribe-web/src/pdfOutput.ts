// Turns reports into PDFs on the NAVPERS forms, entirely in the page.

import fitrep from "@ynscribe/core/forms/fitrep.pdf?base64";
import evalForm from "@ynscribe/core/forms/eval.pdf?base64";
import chiefeval from "@ynscribe/core/forms/chiefeval.pdf?base64";
import summaryLetter from "@ynscribe/core/forms/summary-letter.pdf?base64";
import {
  REPORT_TYPE_INFO,
  formKindFor,
  formatNavyDate,
  renderEvaluationsPdf,
  renderSummaryLettersPdf,
  summaryGroupStats,
  type Evaluation,
  type FormTemplates,
  type ReportingSeniorProfile,
  type SummaryLetter,
  type SummaryLetterDetails,
} from "@ynscribe/core";

const fromBase64 = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));

let templates: FormTemplates | null = null;
function formTemplates(): FormTemplates {
  templates ??= { fitrep: fromBase64(fitrep), eval: fromBase64(evalForm), chiefeval: fromBase64(chiefeval) };
  return templates;
}

export const canPrint = (e: Evaluation) => formKindFor(e.reportType) != null;

/** NAVFIT98A prints values in Courier New; the standard Courier stands in when the browser can't give it. */
export type PdfFont = "Courier New" | "Courier";

export interface PdfOutput {
  blob: Blob;
  overflow: string[];
  font: PdfFont;
}

// Local Font Access (Edge and Chrome; not yet in the DOM typings).
interface LocalFont {
  postscriptName: string;
  blob(): Promise<Blob>;
}
type QueryLocalFonts = (options?: { postscriptNames?: string[] }) => Promise<LocalFont[]>;

let courierNew: Promise<Uint8Array | null> | null = null;

/**
 * The computer's own Courier New, read through the browser's Local Font Access
 * API. Courier New can't be shipped inside YNScribe.html (its license doesn't
 * allow redistributing it), but it may be embedded in documents, so the PDF
 * carries the characters it uses. The browser asks once for permission to use
 * local fonts; that needs a click, so call this from one or just after it.
 * Null when the browser has no such API, the user declines, or the font isn't
 * installed. Looking fonts up can take seconds, so one lookup is shared by
 * every caller; only a success is kept, so a later click can try again.
 */
export function loadCourierNew(): Promise<Uint8Array | null> {
  courierNew ??= queryCourierNew().then((font) => {
    if (!font) courierNew = null;
    return font;
  });
  return courierNew;
}

async function queryCourierNew(): Promise<Uint8Array | null> {
  const query = (globalThis as { queryLocalFonts?: QueryLocalFonts }).queryLocalFonts;
  if (!query) return null;
  try {
    const font = (await query({ postscriptNames: ["CourierNewPSMT"] })).find((f) => f.postscriptName === "CourierNewPSMT");
    return font ? new Uint8Array(await (await font.blob()).arrayBuffer()) : null;
  } catch {
    return null;
  }
}

/** Whether this browser can be asked for local fonts at all. */
export const canLoadLocalFonts = () => "queryLocalFonts" in globalThis;

/** Renders the reports in order; `all` is every report in the file and `reportingSeniors` the saved ones, for summary group size and average. */
export async function makePdf(
  reports: readonly Evaluation[],
  all: readonly Evaluation[],
  reportingSeniors: readonly ReportingSeniorProfile[],
  maskSSN: boolean,
): Promise<PdfOutput> {
  const font = await loadCourierNew();
  const { bytes, overflow } = await renderEvaluationsPdf(
    reports.filter(canPrint),
    formTemplates(),
    (e) => ({ maskSSN, summaryGroup: summaryGroupStats(e, all, { reportingSeniors }) }),
    { courierNew: font },
  );
  return { blob: new Blob([bytes as BlobPart], { type: "application/pdf" }), overflow, font: font ? "Courier New" : "Courier" };
}

let letterTemplate: Uint8Array | null = null;

/** Prints summary letters (NAVPERS 1610/1), each with its continuation sheets. */
export async function makeLetterPdf(letters: readonly SummaryLetter[], details: SummaryLetterDetails, maskSSN: boolean): Promise<PdfOutput> {
  const font = await loadCourierNew();
  letterTemplate ??= fromBase64(summaryLetter);
  const { bytes, overflow } = await renderSummaryLettersPdf(letters, letterTemplate, details, { maskSSN }, { courierNew: font });
  return { blob: new Blob([bytes as BlobPart], { type: "application/pdf" }), overflow, font: font ? "Courier New" : "Courier" };
}

/** FITREP_DOE_25OCT31.pdf for one report; the document's file name for several. */
export function pdfFileName(reports: readonly Evaluation[], docName: string): string {
  const safe = (s: string) => s.replace(/[^A-Za-z0-9_-]+/g, "_").replace(/^_+|_+$/g, "");
  if (reports.length === 1) {
    const e = reports[0]!;
    const parts = [REPORT_TYPE_INFO[e.reportType].displayName, e.member.lastName, formatNavyDate(e.periodEnd)].map(safe).filter(Boolean);
    return `${parts.join("_") || "report"}.pdf`;
  }
  return `${safe(docName.replace(/\.(ynscribe|navfit)$/i, "")) || "reports"}.pdf`;
}

/** Summary_Letter_E6_26JAN31.pdf for one letter; Summary_Letters_<file>.pdf for several. */
export function letterFileName(letters: readonly SummaryLetter[], docName: string): string {
  const safe = (s: string) => s.replace(/[^A-Za-z0-9_-]+/g, "_").replace(/^_+|_+$/g, "");
  if (letters.length === 1) {
    const l = letters[0]!;
    return `${["Summary_Letter", l.kind === "nob" ? "NOB" : l.paygrade, formatNavyDate(l.periodEnd)].map(safe).filter(Boolean).join("_")}.pdf`;
  }
  return `Summary_Letters_${safe(docName.replace(/\.(ynscribe|navfit)$/i, "")) || "reports"}.pdf`;
}
