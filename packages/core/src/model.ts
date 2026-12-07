// Core domain model for Navy FITREP / EVAL / CHIEFEVAL reports.
//
// Ported from apps/ynscribe-apple/Legacy/Models.swift. Everything here is plain,
// JSON-serializable data so a whole database can be saved as one `.ynscribe` file.
// AccDB column names are noted beside each field for import/export honesty.

/** Calendar date with no time or zone, `YYYY-MM-DD`. */
export type ISODate = string;

// MARK: - Report type

export const REPORT_TYPES = ["FitRep", "Eval", "ChiefEval", "Unknown"] as const;
export type ReportType = (typeof REPORT_TYPES)[number];

/** Values offered in the editor picker (excludes `Unknown`). */
export const EDITABLE_REPORT_TYPES: readonly ReportType[] = ["FitRep", "Eval", "ChiefEval"];

export const REPORT_TYPE_INFO: Record<ReportType, { displayName: string; formTitle: string; formEdition: string }> = {
  FitRep: {
    displayName: "FITREP",
    formTitle: "FITNESS REPORT & COUNSELING RECORD (W2-O6)",
    formEdition: "NAVPERS 1610/2 (REV 05-2025)",
  },
  Eval: {
    displayName: "EVAL",
    formTitle: "EVALUATION REPORT & COUNSELING RECORD (E1-E6)",
    formEdition: "NAVPERS 1616/26 (REV 05-2025)",
  },
  ChiefEval: {
    displayName: "CHIEFEVAL",
    formTitle: "EVALUATION & COUNSELING RECORD (E7-E9)",
    formEdition: "NAVPERS 1616/27 (REV 05-2025)",
  },
  Unknown: {
    displayName: "Unknown",
    formTitle: "PERFORMANCE EVALUATION",
    formEdition: "NAVPERS (working copy)",
  },
};

/** AccDB `ReportType` values observed in user DBs (`Chief`, `Eval`, `FitRep`). */
export function reportTypeFromAccDB(raw: string | null | undefined): ReportType {
  if (raw == null) return "Unknown";
  const trimmed = raw.trim();
  switch (trimmed.toLowerCase()) {
    case "fitrep":
    case "fit rep":
    case "fit-rep":
      return "FitRep";
    case "eval":
    case "evaluation":
      return "Eval";
    case "chief":
    case "chiefeval":
    case "chief eval":
    case "chief-eval":
      return "ChiefEval";
    default:
      return (REPORT_TYPES as readonly string[]).includes(trimmed) ? (trimmed as ReportType) : "Unknown";
  }
}

// MARK: - Eval type (block 16/17)

export const EVAL_TYPES = ["regular", "concurrent", "notObserved", "opsCdr"] as const;
export type EvalType = (typeof EVAL_TYPES)[number];

export const EVAL_TYPE_DISPLAY: Record<EvalType, string> = {
  regular: "Regular",
  concurrent: "Concurrent",
  notObserved: "NOB",
  opsCdr: "Ops Cdr",
};

// MARK: - Traits (blocks 33–39)

export const TRAITS = [
  "professionalKnowledge",
  "qualityOfWork",
  "equalOpportunity",
  "militaryBearing",
  "personalJobAccomplishment",
  "teamwork",
  "missionAccomplishment",
  "leadership",
  "tacticalPerformance",
] as const;
export type Trait = (typeof TRAITS)[number];

/** AccDB `Reports` column holding each trait's score. */
export const TRAIT_ACCDB_COLUMN: Record<Trait, string> = {
  professionalKnowledge: "PROF",
  qualityOfWork: "QUAL",
  equalOpportunity: "EO",
  militaryBearing: "MIL",
  personalJobAccomplishment: "PA",
  teamwork: "TEAM",
  missionAccomplishment: "MIS",
  leadership: "LEAD",
  tacticalPerformance: "TAC",
};

export function traitFromAccDBColumn(column: string): Trait | undefined {
  return TRAITS.find((t) => TRAIT_ACCDB_COLUMN[t] === column);
}

const FITREP_TRAIT_NAMES: Record<Trait, string> = {
  professionalKnowledge: "PROFESSIONAL EXPERTISE",
  qualityOfWork: "QUALITY OF WORK",
  equalOpportunity: "COMMAND OR ORGANIZATIONAL CLIMATE",
  militaryBearing: "MILITARY BEARING/CHARACTER",
  personalJobAccomplishment: "PERSONAL / JOB ACCOMPLISHMENT",
  teamwork: "TEAMWORK",
  missionAccomplishment: "MISSION ACCOMPLISHMENT AND INITIATIVE",
  leadership: "LEADERSHIP",
  tacticalPerformance: "TACTICAL PERFORMANCE",
};

const EVAL_TRAIT_NAMES: Partial<Record<Trait, string>> = {
  professionalKnowledge: "PROFESSIONAL KNOWLEDGE",
  qualityOfWork: "QUALITY OF WORK",
  equalOpportunity: "COMMAND OR ORGANIZATIONAL CLIMATE",
  militaryBearing: "MILITARY BEARING/CHARACTER",
  personalJobAccomplishment: "PERSONAL JOB ACCOMPLISHMENT / INITIATIVE",
  teamwork: "TEAMWORK",
  leadership: "LEADERSHIP",
};

const CHIEF_TRAIT_NAMES: Partial<Record<Trait, string>> = {
  professionalKnowledge: "TECHNICAL MASTERY",
  equalOpportunity: "INSTITUTIONAL EXPERTISE",
  militaryBearing: "PROFESSIONALISM",
  teamwork: "INTEGRITY",
  missionAccomplishment: "ACCOUNTABILITY",
  leadership: "DECKPLATE LEADERSHIP",
  tacticalPerformance: "TEAM EFFECTIVENESS",
};

/** Report-type-specific trait titles from the NAVPERS forms. */
export function traitDisplayName(trait: Trait, reportType: ReportType = "FitRep"): string {
  switch (reportType) {
    case "Eval":
      return EVAL_TRAIT_NAMES[trait] ?? FITREP_TRAIT_NAMES[trait];
    case "ChiefEval":
      return CHIEF_TRAIT_NAMES[trait] ?? FITREP_TRAIT_NAMES[trait];
    default:
      return FITREP_TRAIT_NAMES[trait];
  }
}

/** FITREP blocks 33–39 (PROF/EO/MIL/TEAM/MIS/LEAD/TAC). */
export const FITREP_TRAITS: readonly Trait[] = [
  "professionalKnowledge",
  "equalOpportunity",
  "militaryBearing",
  "teamwork",
  "missionAccomplishment",
  "leadership",
  "tacticalPerformance",
];

/** EVAL blocks 33–39 (PROF/QUAL/EO/MIL/PA/TEAM/LEAD): QUAL + PA replace MIS/TAC. */
export const EVAL_TRAITS: readonly Trait[] = [
  "professionalKnowledge",
  "qualityOfWork",
  "equalOpportunity",
  "militaryBearing",
  "personalJobAccomplishment",
  "teamwork",
  "leadership",
];

/** CHIEFEVAL blocks 33–39 reuse the FITREP AccDB columns with Chief-specific titles. */
export const CHIEF_EVAL_TRAITS: readonly Trait[] = FITREP_TRAITS;

export function traitsForReportType(reportType: ReportType): readonly Trait[] {
  switch (reportType) {
    case "Eval":
      return EVAL_TRAITS;
    case "ChiefEval":
      return CHIEF_EVAL_TRAITS;
    default:
      return FITREP_TRAITS;
  }
}

const TRAIT_STANDARD_IDS: Record<"FitRep" | "Eval" | "ChiefEval", Partial<Record<Trait, number>>> = {
  Eval: {
    professionalKnowledge: 1,
    qualityOfWork: 2,
    equalOpportunity: 3,
    militaryBearing: 4,
    personalJobAccomplishment: 5,
    teamwork: 6,
    leadership: 7,
  },
  // TraitIDs 15–21 carry Chief-specific standards text in TraitPerfRel.
  ChiefEval: {
    professionalKnowledge: 20,
    equalOpportunity: 21,
    militaryBearing: 15,
    teamwork: 19,
    missionAccomplishment: 16,
    leadership: 18,
    tacticalPerformance: 17,
  },
  FitRep: {
    professionalKnowledge: 8,
    equalOpportunity: 9,
    militaryBearing: 10,
    teamwork: 11,
    missionAccomplishment: 12,
    leadership: 13,
    tacticalPerformance: 14,
  },
};

/** DTE `TraitPerfRel.TraitID` for a trait on a given form (PerformanceTraits table is unreadable). */
export function traitStandardId(trait: Trait, reportType: ReportType): number | undefined {
  const key = reportType === "Unknown" ? "FitRep" : reportType;
  return TRAIT_STANDARD_IDS[key][trait];
}

// MARK: - Duty status (block 5)

export const AT_TYPES = ["ACT", "TAR", "INACT", "AT/ADSW/265"] as const;
export type AtType = (typeof AT_TYPES)[number];

export function atTypeFromAccDBFlags(flags: { active: boolean; tar: boolean; inactive: boolean; atadsw: boolean }): AtType {
  if (flags.active) return "ACT";
  if (flags.tar) return "TAR";
  if (flags.inactive) return "INACT";
  if (flags.atadsw) return "AT/ADSW/265";
  return "ACT";
}

// MARK: - Promotion recommendation (block 42)

export const INDIVIDUAL_RECOMMENDATIONS = [
  "NOB",
  "Significant Problems",
  "Progressing",
  "Promotable",
  "Must Promote",
  "Early Promote",
] as const;
export type IndividualRecommendation = (typeof INDIVIDUAL_RECOMMENDATIONS)[number];

/** AccDB `PromotionRecom` / DTE `PromotionVal` (0–5): the index into the list above. */
export function recommendationAccDBValue(rec: IndividualRecommendation): number {
  return INDIVIDUAL_RECOMMENDATIONS.indexOf(rec);
}

export function recommendationFromAccDBValue(value: number | null | undefined): IndividualRecommendation | null {
  if (value == null) return null;
  return INDIVIDUAL_RECOMMENDATIONS[value] ?? null;
}

// MARK: - Records

export interface Member {
  dodId: string;
  lastName: string;
  firstName: string;
  middleInitial: string | null;
  suffix: string | null;
  /** AccDB: Rate (block 2) */
  rate: string;
  /** AccDB: Desig (block 3) */
  designator: string | null;
  /** AccDB: SSN (block 4). Sensitive. */
  social: string | null;
  /** AccDB: UIC (block 6) */
  uic: string | null;
  warfareQuals: string | null;
  /** Derived from AccDB Active/TAR/Inactive/ATADSW (block 5) */
  atType: AtType | null;
}

export interface ReportingSenior {
  /** AccDB: RSLastName */
  last: string | null;
  /** AccDB: RSFI */
  first: string | null;
  /** AccDB: RSMI */
  middleInitial: string | null;
  /** AccDB: RSGrade */
  rank: string;
  desig: string | null;
  title: string | null;
  uic: string | null;
  /** AccDB: RSSSN. Sensitive. */
  ssn: string | null;
  address: string | null;
  address1: string | null;
  address2: string | null;
  city: string | null;
  state: string | null;
  zipCode: string | null;
  phone: string | null;
  dsn: string | null;
}

export interface ReportFolder {
  folderID: number;
  parentFolderID: number | null;
  folderName: string;
  sourceDatabase: string | null;
}

export interface SummaryProfile {
  profileName: string;
  onTimeYes: boolean;
  onTimeNo: boolean;
  isicAddress: string | null;
  /** ISIC UIC for the summary letter. Not in NAVFIT98A's Summary table. */
  isicUic: string | null;
  email: string | null;
  phone: string | null;
  sourceDatabase: string | null;
}

/** Trait marks: 0 = NOB, 1–5 = standards scale. A missing key means "not marked". */
export type TraitScores = Partial<Record<Trait, number>>;

export interface Evaluation {
  /** Stable id within a `.ynscribe` file. */
  id: string;
  createdAt: string;
  reportType: ReportType;

  dateReported: ISODate | null;
  /** Block 14 */
  periodStart: ISODate | null;
  /** Block 15 */
  periodEnd: ISODate | null;

  member: Member;
  reportingSenior: ReportingSenior | null;

  billetSubcategory: string | null; // BilletSubcat
  command: string | null; // ShipStation
  physicalReadiness: string | null;
  physicalReadiness2: string | null;
  physicalReadinessDate: ISODate | null;
  primaryDutyAbbrev: string | null; // PrimaryDuty
  primaryCollateralDuties: string | null; // Duties
  commandEmploymentAchievements: string | null; // Achievements
  comments: string | null;
  commentsPitch: string | null;
  raterComments: string | null;
  qualifications: string | null;
  userComments: string | null;
  primaryRecommendation: string | null; // RecommendA
  secondaryRecommendation: string | null; // RecommendB
  individualRecommendation: IndividualRecommendation | null; // PromotionRecom
  promotionStatus: string | null;

  // Occasion (blocks 10–13)
  periodic: boolean;
  detInd: boolean;
  frocking: boolean;
  special: boolean;
  // Type (blocks 16–17)
  nobFlag: boolean;
  regularFlag: boolean;
  concurrentFlag: boolean;
  opsCdrFlag: boolean;

  traitScores: TraitScores;

  // AccDB identity / process
  reportID: number | null;
  parentFolderID: number | null;
  sourceDatabase: string | null;
  isValidated: boolean;
  dateCounseled: string | null;
  counselor: string | null;
  rater: string | null;
  raterDate: ISODate | null;
  seniorRater: string | null;
  seniorRaterDate: ISODate | null;
  retentionYes: boolean;
  retentionNo: boolean;
  statementYes: boolean;
  statementNo: boolean;
  summarySP: string | null;
  summaryProg: string | null;
  summaryProm: string | null;
  summaryMP: string | null;
  summaryEP: string | null;
  summaryRank: number | null;
  rsca: string | null;
  standards: string | null;

  // Regular reporting senior (block 44 area)
  rrsFirstInitial: string | null;
  rrsMiddleInitial: string | null;
  rrsLastName: string | null;
  rrsGrade: string | null;
  rrsCommand: string | null;
  rrsUIC: string | null;
}

/** Block 16/17 type as a single value, derived from the AccDB flags (NOB wins, then Concurrent, then Ops Cdr). */
export function evalTypeOf(e: Pick<Evaluation, "nobFlag" | "concurrentFlag" | "opsCdrFlag">): EvalType {
  if (e.nobFlag) return "notObserved";
  if (e.concurrentFlag) return "concurrent";
  if (e.opsCdrFlag) return "opsCdr";
  return "regular";
}

export function activeTraits(e: Pick<Evaluation, "reportType">): readonly Trait[] {
  return traitsForReportType(e.reportType);
}

export function emptyMember(): Member {
  return {
    dodId: "",
    lastName: "",
    firstName: "",
    middleInitial: null,
    suffix: null,
    rate: "",
    designator: null,
    social: null,
    uic: null,
    warfareQuals: null,
    atType: null,
  };
}

export function emptyReportingSenior(): ReportingSenior {
  return {
    last: null,
    first: null,
    middleInitial: null,
    rank: "",
    desig: null,
    title: null,
    uic: null,
    ssn: null,
    address: null,
    address1: null,
    address2: null,
    city: null,
    state: null,
    zipCode: null,
    phone: null,
    dsn: null,
  };
}

let idCounter = 0;
function newId(): string {
  const c = (globalThis as { crypto?: { randomUUID?: () => string } }).crypto;
  if (c?.randomUUID) return c.randomUUID();
  idCounter += 1;
  return `eval-${Date.now().toString(36)}-${idCounter}`;
}

/** A blank report with NAVFIT98A's defaults (Regular type, nothing else set). */
export function newEvaluation(overrides: Partial<Evaluation> = {}): Evaluation {
  return {
    id: newId(),
    createdAt: new Date().toISOString(),
    reportType: "FitRep",
    dateReported: null,
    periodStart: null,
    periodEnd: null,
    member: emptyMember(),
    reportingSenior: null,
    billetSubcategory: null,
    command: null,
    physicalReadiness: null,
    physicalReadiness2: null,
    physicalReadinessDate: null,
    primaryDutyAbbrev: null,
    primaryCollateralDuties: null,
    commandEmploymentAchievements: null,
    comments: null,
    commentsPitch: null,
    raterComments: null,
    qualifications: null,
    userComments: null,
    primaryRecommendation: null,
    secondaryRecommendation: null,
    individualRecommendation: null,
    promotionStatus: null,
    periodic: false,
    detInd: false,
    frocking: false,
    special: false,
    nobFlag: false,
    regularFlag: true,
    concurrentFlag: false,
    opsCdrFlag: false,
    traitScores: {},
    reportID: null,
    parentFolderID: null,
    sourceDatabase: null,
    isValidated: false,
    dateCounseled: null,
    counselor: null,
    rater: null,
    raterDate: null,
    seniorRater: null,
    seniorRaterDate: null,
    retentionYes: false,
    retentionNo: false,
    statementYes: false,
    statementNo: false,
    summarySP: null,
    summaryProg: null,
    summaryProm: null,
    summaryMP: null,
    summaryEP: null,
    summaryRank: null,
    rsca: null,
    standards: null,
    rrsFirstInitial: null,
    rrsMiddleInitial: null,
    rrsLastName: null,
    rrsGrade: null,
    rrsCommand: null,
    rrsUIC: null,
    ...overrides,
  };
}
