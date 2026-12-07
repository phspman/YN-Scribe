// NAVFIT98A AccDB row → model mapping.
//
// Ported from apps/ynscribe-apple/Legacy/AccDBImporter.swift. The mapping takes plain
// `{ column: value }` rows, so it serves both the Python JSON dumps
// (tools/accdb_import) and, later, rows read straight from a .accdb file in the
// browser.

import { coerceISODate } from "./dates";
import {
  TRAITS,
  TRAIT_ACCDB_COLUMN,
  atTypeFromAccDBFlags,
  newEvaluation,
  recommendationFromAccDBValue,
  reportTypeFromAccDB,
  type Evaluation,
  type Member,
  type ReportFolder,
  type ReportingSenior,
  type SummaryProfile,
  type TraitScores,
} from "./model";

export type AccDBRow = Record<string, unknown>;

export interface AccDBTables {
  Folders?: AccDBRow[];
  Reports?: AccDBRow[];
  Summary?: AccDBRow[];
}

export interface AccDBImportResult {
  sourceName: string;
  evaluations: Evaluation[];
  folders: ReportFolder[];
  summaryProfiles: SummaryProfile[];
  skippedReports: number;
  gaps: string[];
  messages: string[];
}

export class AccDBImportError extends Error {}

// MARK: - Value coercion (mirrors the Swift JSONValue helpers)

/** Trimmed string, or null for blank/missing. Integral numbers drop their `.0`. */
export function stringValue(value: unknown): string | null {
  if (value == null) return null;
  if (typeof value === "string") {
    const t = value.trim();
    return t === "" ? null : t;
  }
  if (typeof value === "number") return Number.isFinite(value) ? String(value) : null;
  if (typeof value === "boolean") return value ? "true" : "false";
  return null;
}

export function intValue(value: unknown): number | null {
  if (value == null) return null;
  if (typeof value === "number") return Number.isFinite(value) ? Math.trunc(value) : null;
  if (typeof value === "boolean") return value ? 1 : 0;
  if (typeof value === "string") {
    const t = value.trim();
    if (t === "") return null;
    const n = Number(t);
    return Number.isFinite(n) ? Math.trunc(n) : null;
  }
  return null;
}

export function boolValue(value: unknown): boolean {
  if (typeof value === "boolean") return value;
  if (typeof value === "number") return value !== 0;
  if (typeof value === "string") return ["true", "yes", "y", "1"].includes(value.trim().toLowerCase());
  return false;
}

/**
 * Fixed-point text for Access decimal columns (e.g. RSCA "3.85"). Readers
 * disagree on the type (Python gives a float, mdb-reader a "0.00" string), so
 * normalise to the form's two decimals.
 */
export function decimalString(value: unknown, places = 2): string | null {
  const s = stringValue(value);
  if (s == null) return null;
  const n = Number(s);
  return Number.isFinite(n) ? n.toFixed(places) : s;
}

/** "LAST, FIRST M" or "LAST FIRST M". */
export function parseFullName(full: string): { last: string; first: string; middle: string | null } {
  const trimmed = full.trim();
  const comma = trimmed.indexOf(",");
  if (comma < 0) {
    const tokens = trimmed.split(" ").filter(Boolean);
    return {
      last: tokens[0] ?? trimmed,
      first: tokens[1] ?? "",
      middle: tokens.length > 2 ? (tokens[tokens.length - 1] ?? null) : null,
    };
  }
  const last = trimmed.slice(0, comma).trim();
  const rest = trimmed.slice(comma + 1).trim().split(" ").filter(Boolean);
  return {
    last,
    first: rest[0] ?? "",
    middle: rest.length > 1 ? rest.slice(1).join(" ") : null,
  };
}

/** AccDB `Parent` usually looks like "a 2"; take the trailing number. */
export function parseParentFolderID(value: unknown): number | null {
  if (typeof value === "number") return Math.trunc(value);
  if (typeof value !== "string") return null;
  const t = value.trim();
  if (/^-?\d+$/.test(t)) return Number(t);
  const nums = t.split(" ").filter((s) => /^-?\d+$/.test(s));
  const lastNum = nums[nums.length - 1];
  return lastNum === undefined ? null : Number(lastNum);
}

// MARK: - Row mapping

export function memberFromRow(row: AccDBRow): Member {
  let last = stringValue(row.LastName) ?? "";
  let first = stringValue(row.FirstName) ?? "";
  let mi = stringValue(row.MI);
  const full = stringValue(row.FullName);
  if ((last === "" || first === "") && full) {
    const parsed = parseFullName(full);
    if (last === "") last = parsed.last;
    if (first === "") first = parsed.first;
    if (mi == null) mi = parsed.middle;
  }
  return {
    dodId: stringValue(row.DoDID) ?? "",
    lastName: last,
    firstName: first,
    middleInitial: mi,
    suffix: stringValue(row.Suffix),
    rate: stringValue(row.Rate) ?? "",
    designator: stringValue(row.Desig),
    social: stringValue(row.SSN),
    uic: stringValue(row.UIC),
    warfareQuals: null,
    atType: atTypeFromAccDBFlags({
      active: boolValue(row.Active),
      tar: boolValue(row.TAR),
      inactive: boolValue(row.Inactive),
      atadsw: boolValue(row.ATADSW),
    }),
  };
}

export function reportingSeniorFromRow(row: AccDBRow): ReportingSenior | null {
  const last = stringValue(row.RSLastName);
  const grade = stringValue(row.RSGrade);
  const combined = stringValue(row.ReportingSenior);
  if (last == null && grade == null && combined == null) return null;

  let parsedLast = last ?? "";
  let parsedFirst = stringValue(row.RSFI);
  let parsedMI = stringValue(row.RSMI);
  if (parsedLast === "" && combined) {
    const parts = parseFullName(combined);
    parsedLast = parts.last;
    if (parsedFirst == null) parsedFirst = parts.first === "" ? null : parts.first.slice(0, 1);
    if (parsedMI == null) parsedMI = parts.middle;
  }

  return {
    last: parsedLast,
    first: parsedFirst,
    middleInitial: parsedMI,
    rank: grade ?? "",
    desig: stringValue(row.RSDesig),
    title: stringValue(row.RSTitle),
    uic: stringValue(row.RSUIC),
    ssn: stringValue(row.RSSSN),
    address: stringValue(row.RSAddress),
    address1: stringValue(row.RSAddress1),
    address2: stringValue(row.RSAddress2),
    city: stringValue(row.RSCity),
    state: stringValue(row.RSState),
    zipCode: stringValue(row.RSZipCd),
    phone: stringValue(row.RSPhone),
    dsn: stringValue(row.RSDSN),
  };
}

export function traitScoresFromRow(row: AccDBRow): TraitScores {
  const scores: TraitScores = {};
  for (const trait of TRAITS) {
    const raw = intValue(row[TRAIT_ACCDB_COLUMN[trait]]);
    if (raw != null) scores[trait] = raw;
  }
  return scores;
}

/** True for the placeholder rows NAVFIT98A leaves in `Reports` (no type and no name). */
export function isEmptyReportRow(row: AccDBRow): boolean {
  return stringValue(row.ReportType) == null && stringValue(row.FullName) == null && stringValue(row.LastName) == null;
}

export function evaluationFromRow(row: AccDBRow, sourceName: string | null = null): Evaluation {
  const periodStart = coerceISODate(row.FromDate);
  const rawType = stringValue(row.ReportType);
  return newEvaluation({
    reportType: rawType ? reportTypeFromAccDB(rawType) : "FitRep",
    dateReported: coerceISODate(row.DateReported) ?? periodStart,
    periodStart,
    periodEnd: coerceISODate(row.ToDate),
    member: memberFromRow(row),
    reportingSenior: reportingSeniorFromRow(row),
    sourceDatabase: sourceName,
    reportID: intValue(row.ReportID),
    parentFolderID: parseParentFolderID(row.Parent),
    command: stringValue(row.ShipStation),
    billetSubcategory: stringValue(row.BilletSubcat),
    physicalReadiness: stringValue(row.PhysicalReadiness),
    physicalReadiness2: stringValue(row.PhysicalReadiness2),
    physicalReadinessDate: coerceISODate(row.PhysicalReadinessDt),
    promotionStatus: stringValue(row.PromotionStatus),
    primaryDutyAbbrev: stringValue(row.PrimaryDuty),
    primaryCollateralDuties: stringValue(row.Duties),
    commandEmploymentAchievements: stringValue(row.Achievements),
    comments: stringValue(row.Comments),
    commentsPitch: stringValue(row.CommentsPitch),
    qualifications: stringValue(row.Qualifications),
    userComments: stringValue(row.UserComments),
    primaryRecommendation: stringValue(row.RecommendA),
    secondaryRecommendation: stringValue(row.RecommendB),
    individualRecommendation: recommendationFromAccDBValue(intValue(row.PromotionRecom)),
    periodic: boolValue(row.Periodic),
    detInd: boolValue(row.DetInd),
    frocking: boolValue(row.Frocking),
    special: boolValue(row.Special),
    nobFlag: boolValue(row.NOB),
    regularFlag: boolValue(row.Regular),
    concurrentFlag: boolValue(row.Concurrent),
    opsCdrFlag: boolValue(row.OpsCdr),
    isValidated: boolValue(row.IsValidated),
    dateCounseled: stringValue(row.DateCounseled),
    counselor: stringValue(row.Counseler) ?? stringValue(row.Counselor),
    rater: stringValue(row.Rater),
    raterDate: coerceISODate(row.RaterDate),
    seniorRater: stringValue(row.SeniorRater),
    seniorRaterDate: coerceISODate(row.SeniorRaterDate),
    retentionYes: boolValue(row.RetentionYes),
    retentionNo: boolValue(row.RetentionNo),
    statementYes: boolValue(row.StatementYes),
    statementNo: boolValue(row.StatementNo),
    summarySP: stringValue(row.SummarySP),
    summaryProg: stringValue(row.SummaryProg),
    summaryProm: stringValue(row.SummaryProm),
    summaryMP: stringValue(row.SummaryMP),
    summaryEP: stringValue(row.SummaryEP),
    summaryRank: intValue(row.SummaryRank),
    rsca: decimalString(row.RSCA),
    standards: stringValue(row.Standards),
    rrsFirstInitial: stringValue(row.RRSFI),
    rrsMiddleInitial: stringValue(row.RRSMI),
    rrsLastName: stringValue(row.RRSLastName),
    rrsGrade: stringValue(row.RRSGrade),
    rrsCommand: stringValue(row.RRSCommand),
    rrsUIC: stringValue(row.RRSUIC),
    traitScores: traitScoresFromRow(row),
  });
}

export function folderFromRow(row: AccDBRow, sourceName: string | null = null): ReportFolder {
  return {
    folderID: intValue(row.FolderID) ?? 0,
    parentFolderID: intValue(row.Parent),
    folderName: stringValue(row.FolderName) ?? "Folder",
    sourceDatabase: sourceName,
  };
}

export function summaryProfileFromRow(row: AccDBRow, sourceName: string | null = null): SummaryProfile {
  return {
    profileName: stringValue(row.ProfileName) ?? "Summary",
    onTimeYes: boolValue(row.OnTimeYes),
    onTimeNo: boolValue(row.OnTimeNo),
    isicAddress: stringValue(row.ISICAddress),
    isicUic: null,
    email: stringValue(row.EMail),
    phone: stringValue(row.Phone),
    sourceDatabase: sourceName,
  };
}

// MARK: - Whole-database import

/** Maps the three NAVFIT98A user tables into model records. */
export function importAccDBTables(tables: AccDBTables, sourceName: string, gaps: string[] = []): AccDBImportResult {
  const folders = (tables.Folders ?? []).map((r) => folderFromRow(r, sourceName));
  const summaryProfiles = (tables.Summary ?? []).map((r) => summaryProfileFromRow(r, sourceName));
  const evaluations: Evaluation[] = [];
  let skippedReports = 0;
  for (const row of tables.Reports ?? []) {
    if (isEmptyReportRow(row)) {
      skippedReports += 1;
      continue;
    }
    evaluations.push(evaluationFromRow(row, sourceName));
  }

  const messages = [
    `Imported ${evaluations.length} report(s), ${folders.length} folder(s), ${summaryProfiles.length} summary profile(s)`,
  ];
  if (skippedReports > 0) messages.push(`Skipped ${skippedReports} empty/null report row(s)`);
  return { sourceName, evaluations, folders, summaryProfiles, skippedReports, gaps, messages };
}

/** Imports a `tools/accdb_import` JSON dump of a NAVFIT98A user database. */
export function importAccDBDump(dump: unknown): AccDBImportResult {
  const d = (dump ?? {}) as {
    sourceName?: unknown;
    kind?: unknown;
    tables?: Record<string, { rows?: AccDBRow[] } | undefined>;
    gaps?: { table?: unknown; status?: unknown; detail?: unknown }[];
  };
  if (d.kind !== "user") {
    throw new AccDBImportError(
      `JSON kind '${String(d.kind)}' is not a user AccDB dump (expected Reports/Folders/Summary).`,
    );
  }
  const sourceName = typeof d.sourceName === "string" ? d.sourceName : "Unknown";
  const gaps = (d.gaps ?? []).map((g) => `${String(g.table)}: ${String(g.status)} — ${String(g.detail)}`);
  const tables: AccDBTables = {};
  if (d.tables?.Folders?.rows) tables.Folders = d.tables.Folders.rows;
  if (d.tables?.Reports?.rows) tables.Reports = d.tables.Reports.rows;
  if (d.tables?.Summary?.rows) tables.Summary = d.tables.Summary.rows;
  return importAccDBTables(tables, sourceName, gaps);
}
