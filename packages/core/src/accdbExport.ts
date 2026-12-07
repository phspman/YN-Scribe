// YN Scribe reports → a NAVFIT98A database (.accdb), the reverse of accdb.ts.
//
// The rows go into a copy of an empty NAVFIT98A database (the template), so
// the file has exactly the tables, columns and settings NAVFIT98A expects.

import { accessColumns, writeAccessTables, type AccessColumnInfo, type AccessRow } from "./accdbWriter";
import { INDIVIDUAL_RECOMMENDATIONS, TRAITS, TRAIT_ACCDB_COLUMN, type Evaluation, type ReportFolder, type ReportType } from "./model";

export interface AccDBExportResult {
  bytes: Uint8Array;
  reports: number;
  folders: number;
  /** Things that didn't carry over exactly, for the user to see. */
  notes: string[];
}

const REPORT_TYPE_ACCDB: Record<ReportType, string | null> = {
  FitRep: "FitRep",
  Eval: "Eval",
  ChiefEval: "Chief",
  Unknown: null,
};

/** NAVFIT98A's folder link in Reports.Parent: "a <FolderID>". */
export const accdbParent = (folderID: number) => `a ${folderID}`;

const ROOT_FOLDER_ID = 1;

/** "LAST, FIRST M": how NAVFIT98A combines a name. */
export function combinedName(last: string | null, first: string | null, middle: string | null): string | null {
  const l = (last ?? "").trim();
  const rest = [first, middle].map((s) => (s ?? "").trim()).filter(Boolean).join(" ");
  if (!l && !rest) return null;
  return rest ? `${l}, ${rest}` : l;
}

/** NAVFIT98A (an Access app) breaks lines with CR LF. */
const crlf = (s: string | null) => (s == null ? null : s.replace(/\r?\n/g, "\r\n"));

const blank = (s: string | null | undefined) => (s == null || s.trim() === "" ? null : s);

/** NAVFIT98A keeps SSNs, phone numbers, ZIP codes and DoD IDs as digits only. */
const digits = (s: string | null | undefined) => {
  const d = (s ?? "").replace(/\D/g, "");
  return d === "" ? blank(s) : d;
};

/** MI and RSMI hold 3 characters; a longer middle name lives only in the combined name, as in NAVFIT98A files. */
const initials = (s: string | null | undefined) => (s != null && s.trim().length <= 3 ? blank(s) : null);

/**
 * Folders for the file: Root (1), then each imported folder under a new ID.
 * Reports keep their folder when it came from the same source database.
 */
function planFolders(evaluations: readonly Evaluation[], folders: readonly ReportFolder[]) {
  const key = (source: string | null, id: number) => `${source ?? ""}\u0000${id}`;
  const rows: AccessRow[] = [{ FolderName: "Root", FolderID: ROOT_FOLDER_ID, Parent: 0 }];
  const ids = new Map<string, number>();
  const sources = new Set(evaluations.map((e) => e.sourceDatabase));
  // Root folders of every source become the one Root; keep the others, parents first.
  const kept = folders.filter((f) => sources.has(f.sourceDatabase) && f.folderID !== ROOT_FOLDER_ID && (f.parentFolderID ?? 0) !== 0);
  for (const f of folders) if (f.folderID === ROOT_FOLDER_ID || (f.parentFolderID ?? 0) === 0) ids.set(key(f.sourceDatabase, f.folderID), ROOT_FOLDER_ID);
  let next = ROOT_FOLDER_ID + 1;
  for (const f of kept) ids.set(key(f.sourceDatabase, f.folderID), next++);
  for (const f of kept) {
    rows.push({
      FolderName: f.folderName,
      FolderID: ids.get(key(f.sourceDatabase, f.folderID))!,
      Parent: ids.get(key(f.sourceDatabase, f.parentFolderID ?? ROOT_FOLDER_ID)) ?? ROOT_FOLDER_ID,
    });
  }
  const folderOf = (e: Evaluation) => (e.parentFolderID == null ? ROOT_FOLDER_ID : (ids.get(key(e.sourceDatabase, e.parentFolderID)) ?? ROOT_FOLDER_ID));
  return { rows, folderOf };
}

export function reportRow(e: Evaluation, reportID: number, folderID: number): AccessRow {
  const m = e.member;
  const rs = e.reportingSenior;
  // When the middle name won't fit MI, store the name only combined, as older NAVFIT98A files do.
  const splitName = m.middleInitial == null || initials(m.middleInitial) != null;
  const row: AccessRow = {
    Parent: accdbParent(folderID),
    ReportID: reportID,
    ReportType: REPORT_TYPE_ACCDB[e.reportType],
    // NAVFIT98A writes NMN (no middle name) when there's no middle initial.
    FullName: combinedName(m.lastName, m.firstName, blank(m.middleInitial) ?? (blank(m.firstName) ? "NMN" : null)),
    FirstName: splitName ? blank(m.firstName) : null,
    MI: splitName ? initials(m.middleInitial) : null,
    LastName: splitName ? blank(m.lastName) : null,
    Suffix: m.suffix,
    Rate: blank(m.rate),
    Desig: m.designator,
    SSN: digits(m.social),
    DoDID: digits(m.dodId),
    Active: m.atType === "ACT",
    TAR: m.atType === "TAR",
    Inactive: m.atType === "INACT",
    ATADSW: m.atType === "AT/ADSW/265",
    UIC: m.uic,
    ShipStation: e.command,
    PromotionStatus: e.promotionStatus,
    DateReported: e.dateReported,
    Periodic: e.periodic,
    DetInd: e.detInd,
    Frocking: e.frocking,
    Special: e.special,
    FromDate: e.periodStart,
    ToDate: e.periodEnd,
    NOB: e.nobFlag,
    Regular: e.regularFlag,
    Concurrent: e.concurrentFlag,
    OpsCdr: e.opsCdrFlag,
    PhysicalReadiness: e.physicalReadiness,
    PhysicalReadiness2: e.physicalReadiness2,
    PhysicalReadinessDt: e.physicalReadinessDate,
    BilletSubcat: e.billetSubcategory,
    RSLastName: blank(rs?.last),
    RSFI: rs?.first ?? null,
    RSMI: initials(rs?.middleInitial),
    ReportingSenior: rs ? combinedName(rs.last, rs.first, rs.middleInitial) : null,
    RSGrade: blank(rs?.rank),
    RSDesig: rs?.desig ?? null,
    RSTitle: rs?.title ?? null,
    RSUIC: rs?.uic ?? null,
    RSSSN: digits(rs?.ssn),
    RSAddress: crlf(rs?.address ?? null),
    RSAddress1: rs?.address1 ?? null,
    RSAddress2: rs?.address2 ?? null,
    RSCity: rs?.city ?? null,
    RSState: rs?.state ?? null,
    RSZipCd: digits(rs?.zipCode),
    RSPhone: digits(rs?.phone),
    RSDSN: digits(rs?.dsn),
    Achievements: crlf(e.commandEmploymentAchievements),
    PrimaryDuty: e.primaryDutyAbbrev,
    Duties: crlf(e.primaryCollateralDuties),
    DateCounseled: e.dateCounseled,
    Counseler: e.counselor,
    RecommendA: e.primaryRecommendation,
    RecommendB: e.secondaryRecommendation,
    Rater: e.rater,
    RaterDate: e.raterDate,
    CommentsPitch: e.commentsPitch,
    Comments: crlf(e.comments),
    Qualifications: crlf(e.qualifications),
    PromotionRecom: e.individualRecommendation == null ? null : INDIVIDUAL_RECOMMENDATIONS.indexOf(e.individualRecommendation),
    // NAVFIT98A's column defaults, which Access fills in when a report is saved.
    SummaryRank: e.summaryRank ?? 0,
    SummarySP: e.summarySP ?? "0",
    SummaryProg: e.summaryProg ?? "0",
    SummaryProm: e.summaryProm ?? "0",
    SummaryMP: e.summaryMP ?? "0",
    SummaryEP: e.summaryEP ?? "0",
    RSCA: e.rsca != null && Number.isFinite(Number(e.rsca)) ? Number(e.rsca) : 0,
    RetentionYes: e.retentionYes,
    RetentionNo: e.retentionNo,
    SeniorRater: e.seniorRater,
    SeniorRaterDate: e.seniorRaterDate,
    StatementYes: e.statementYes,
    StatementNo: e.statementNo,
    RRSFI: e.rrsFirstInitial,
    RRSMI: e.rrsMiddleInitial,
    RRSLastName: e.rrsLastName,
    RRSGrade: e.rrsGrade,
    RRSCommand: e.rrsCommand,
    RRSUIC: e.rrsUIC,
    UserComments: crlf(e.userComments),
    Standards: e.standards,
    IsValidated: e.isValidated,
  };
  for (const trait of TRAITS) row[TRAIT_ACCDB_COLUMN[trait]] = e.traitScores[trait] ?? null;
  return row;
}

/** Drops columns the template lacks and shortens text to fit, noting both. */
function fitRow(row: AccessRow, columns: readonly AccessColumnInfo[], label: string, notes: Set<string>, missing: Set<string>): AccessRow {
  const out: AccessRow = {};
  for (const [name, value] of Object.entries(row)) {
    const col = columns.find((c) => c.name === name);
    if (!col) {
      if (value != null && value !== false && value !== "") missing.add(name);
      continue;
    }
    if (typeof value === "string" && col.maxLength != null && value.length > col.maxLength) {
      out[name] = value.slice(0, col.maxLength);
      notes.add(`${label}: ${name} shortened to ${col.maxLength} characters.`);
    } else {
      out[name] = value;
    }
  }
  return out;
}

const reportLabel = (e: Evaluation) => combinedName(e.member.lastName, e.member.firstName, null) ?? "Unnamed report";

/**
 * Writes `evaluations` (and the folders they came from) into a copy of the
 * empty NAVFIT98A database `template`.
 */
export function exportAccDB(source: { evaluations: readonly Evaluation[]; folders: readonly ReportFolder[] }, template: Uint8Array): AccDBExportResult {
  const reportColumns = accessColumns(template, "Reports");
  const folderColumns = accessColumns(template, "Folders");
  const notes = new Set<string>();
  const missing = new Set<string>();
  const { rows: folderRows, folderOf } = planFolders(source.evaluations, source.folders);
  const reports = source.evaluations.map((e, i) => fitRow(reportRow(e, i + 1, folderOf(e)), reportColumns, reportLabel(e), notes, missing));
  const folders = folderRows.map((f) => fitRow(f, folderColumns, `Folder ${String(f.FolderName)}`, notes, missing));
  const { bytes } = writeAccessTables(template, { Reports: reports, Folders: folders });
  const out = [...notes];
  if (missing.size) out.push(`This NAVFIT98A database has no ${[...missing].sort().join(", ")} column, so those values were left out.`);
  if (source.evaluations.some((e) => e.raterComments)) out.push("NAVFIT98A has no place for rater comments, so they were left out.");
  return { bytes, reports: reports.length, folders: folders.length, notes: out };
}
