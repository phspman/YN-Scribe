// The `.ynscribe` file: one JSON document holding every report, folder and
// summary profile, like NAVFIT98A's .accdb but readable and diffable. Files
// saved before the YN Scribe rename end in `.navfit` with format "navfit";
// they still open, and are saved back in the current format.
// The user keeps it wherever they like; the app never stores it on a server.

import type { AccDBImportResult } from "./accdb";
import { addReportingSeniorsFrom, type ReportingSeniorProfile } from "./editing";
import {
  REPORT_TYPES,
  emptyMember,
  emptyReportingSenior,
  newEvaluation,
  type Evaluation,
  type ReportFolder,
  type SummaryProfile,
} from "./model";

export const YNSCRIBE_FORMAT = "ynscribe";
export const YNSCRIBE_VERSION = 1;
export const YNSCRIBE_EXTENSION = ".ynscribe";
export const YNSCRIBE_MIME = "application/x-ynscribe+json";
/** The format and extension of files saved before the rename, which still open. */
export const LEGACY_FORMATS: readonly string[] = ["navfit"];
export const LEGACY_EXTENSIONS: readonly string[] = [".navfit"];

export interface ImportRecord {
  sourceName: string;
  importedAt: string;
  reports: number;
}

export interface YNScribeDocument {
  format: typeof YNSCRIBE_FORMAT;
  version: number;
  savedAt: string | null;
  evaluations: Evaluation[];
  folders: ReportFolder[];
  summaryProfiles: SummaryProfile[];
  /** Saved reporting seniors (blocks 22–27, 44) to fill new reports from. */
  reportingSeniors: ReportingSeniorProfile[];
  imports: ImportRecord[];
}

export class YNScribeDocumentError extends Error {}

export function newDocument(): YNScribeDocument {
  return {
    format: YNSCRIBE_FORMAT,
    version: YNSCRIBE_VERSION,
    savedAt: null,
    evaluations: [],
    folders: [],
    summaryProfiles: [],
    reportingSeniors: [],
    imports: [],
  };
}

/** JSON text for saving. Stamps `savedAt`; the input is not modified. */
export function serializeDocument(doc: YNScribeDocument, now: Date = new Date()): string {
  const out: YNScribeDocument = { ...doc, format: YNSCRIBE_FORMAT, version: YNSCRIBE_VERSION, savedAt: now.toISOString() };
  return JSON.stringify(out, null, 2) + "\n";
}

/**
 * Reads a `.ynscribe` (or older `.navfit`) file. Fields missing from older or hand-edited files get
 * their defaults, so adding a field later never breaks an existing file.
 */
export function parseDocument(text: string): YNScribeDocument {
  let raw: unknown;
  try {
    raw = JSON.parse(text);
  } catch {
    throw new YNScribeDocumentError("This file is not a YN Scribe file (it is not valid JSON).");
  }
  if (typeof raw !== "object" || raw === null || !isKnownFormat((raw as { format?: unknown }).format)) {
    throw new YNScribeDocumentError("This file is not a YN Scribe file.");
  }
  const r = raw as Partial<Record<keyof YNScribeDocument, unknown>>;
  const version = typeof r.version === "number" ? r.version : 0;
  if (version > YNSCRIBE_VERSION) {
    throw new YNScribeDocumentError(
      `This file was saved by a newer version of YN Scribe (file version ${version}, this app reads up to ${YNSCRIBE_VERSION}). Use a newer copy of the app.`,
    );
  }

  const list = (v: unknown): Record<string, unknown>[] =>
    Array.isArray(v) ? v.filter((x): x is Record<string, unknown> => typeof x === "object" && x !== null) : [];

  return {
    format: YNSCRIBE_FORMAT,
    version: YNSCRIBE_VERSION,
    savedAt: typeof r.savedAt === "string" ? r.savedAt : null,
    evaluations: list(r.evaluations).map(normalizeEvaluation),
    folders: list(r.folders).map((f) => ({
      folderID: typeof f.folderID === "number" ? f.folderID : 0,
      parentFolderID: typeof f.parentFolderID === "number" ? f.parentFolderID : null,
      folderName: typeof f.folderName === "string" ? f.folderName : "Folder",
      sourceDatabase: typeof f.sourceDatabase === "string" ? f.sourceDatabase : null,
    })),
    summaryProfiles: list(r.summaryProfiles).map((p) => ({
      profileName: typeof p.profileName === "string" ? p.profileName : "Summary",
      onTimeYes: p.onTimeYes === true,
      onTimeNo: p.onTimeNo === true,
      isicAddress: typeof p.isicAddress === "string" ? p.isicAddress : null,
      isicUic: typeof p.isicUic === "string" ? p.isicUic : null,
      email: typeof p.email === "string" ? p.email : null,
      phone: typeof p.phone === "string" ? p.phone : null,
      sourceDatabase: typeof p.sourceDatabase === "string" ? p.sourceDatabase : null,
    })),
    reportingSeniors: list(r.reportingSeniors).map((p) => ({
      id: typeof p.id === "string" && p.id !== "" ? p.id : newEvaluation().id,
      senior: { ...emptyReportingSenior(), ...(isObject(p.senior) ? p.senior : {}) },
      groupEnlistedAcrossUICs: p.groupEnlistedAcrossUICs === true,
      rsca: list(p.rsca)
        .filter((x) => typeof x.paygrade === "string" && typeof x.average === "number" && typeof x.reports === "number")
        .map((x) => ({
          paygrade: String(x.paygrade),
          average: Number(x.average),
          reports: Math.max(0, Math.round(Number(x.reports))),
          asOf: typeof x.asOf === "string" ? x.asOf : null,
        })),
    })),
    imports: list(r.imports).map((i) => ({
      sourceName: String(i.sourceName ?? ""),
      importedAt: String(i.importedAt ?? ""),
      reports: typeof i.reports === "number" ? i.reports : 0,
    })),
  };
}

function isKnownFormat(format: unknown): boolean {
  return format === YNSCRIBE_FORMAT || (typeof format === "string" && LEGACY_FORMATS.includes(format));
}

function normalizeEvaluation(raw: Record<string, unknown>): Evaluation {
  const base = newEvaluation();
  const merged = { ...base, ...raw } as Evaluation;
  merged.member = { ...emptyMember(), ...(isObject(raw.member) ? raw.member : {}) };
  merged.reportingSenior = isObject(raw.reportingSenior)
    ? { ...emptyReportingSenior(), ...raw.reportingSenior }
    : null;
  merged.traitScores = isObject(raw.traitScores) ? { ...(raw.traitScores as Evaluation["traitScores"]) } : {};
  if (typeof raw.id !== "string" || raw.id === "") merged.id = base.id;
  if (!(REPORT_TYPES as readonly unknown[]).includes(merged.reportType)) merged.reportType = "Unknown";
  return merged;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

export interface MergeOptions {
  /** Drop reports, folders and profiles previously imported from the same source file (the Apple app's default). */
  replaceExistingFromSameSource?: boolean;
  now?: Date;
}

/**
 * Adds an AccDB import to a document, returning a new document. Reporting
 * seniors on the imported reports are added to the profile list.
 */
export function mergeImport(doc: YNScribeDocument, result: AccDBImportResult, options: MergeOptions = {}): YNScribeDocument {
  const replace = options.replaceExistingFromSameSource ?? true;
  const keep = <T extends { sourceDatabase: string | null }>(items: T[]) =>
    replace ? items.filter((i) => i.sourceDatabase !== result.sourceName) : items;
  return {
    ...doc,
    evaluations: [...keep(doc.evaluations), ...result.evaluations],
    folders: [...keep(doc.folders), ...result.folders],
    summaryProfiles: [...keep(doc.summaryProfiles), ...result.summaryProfiles],
    reportingSeniors: addReportingSeniorsFrom(doc.reportingSeniors, result.evaluations),
    imports: [
      ...doc.imports,
      {
        sourceName: result.sourceName,
        importedAt: (options.now ?? new Date()).toISOString(),
        reports: result.evaluations.length,
      },
    ],
  };
}
