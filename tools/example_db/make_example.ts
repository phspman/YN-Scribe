// Builds samples/ynscribe/Example.ynscribe: a made-up command's reports for demos,
// screenshots and manual testing. Every name, SSN, DoD ID and UIC is fictional
// (SSNs start with 000, which is never issued).
//
//   tools/example_db/make_example.sh
//
// Output is deterministic (fixed ids and timestamps), so re-running it after a
// change shows a clean diff.

import { writeFileSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";
import {
  centerLine,
  commentsPitch,
  emptyMember,
  emptyReportingSenior,
  newDocument,
  newEvaluation,
  serializeDocument,
  type Evaluation,
  type IndividualRecommendation,
  type Member,
  type ReportingSenior,
  type ReportType,
  type TraitScores,
} from "../../packages/core/src/index";

const OUT = process.argv[2] ?? "samples/ynscribe/Example.ynscribe";
const SOURCE = "Example.ynscribe";
const STAMP = "2026-12-06T12:00:00.000Z";
const COLS = commentsPitch("10 POINT").columns;

// MARK: - Reporting seniors

const CO: ReportingSenior = {
  ...emptyReportingSenior(),
  last: "EXAMPLE",
  first: "J",
  middleInitial: "A",
  rank: "CDR",
  desig: "1110",
  title: "CO",
  uic: "99990",
  ssn: "000-00-0001",
  address: "USS EXAMPLE (DDG 990)\nFPO AP 96699-0001",
  phone: "(555) 010-0100",
};

const COMMODORE: ReportingSenior = {
  ...emptyReportingSenior(),
  last: "SAMPLE",
  first: "M",
  middleInitial: "R",
  rank: "CAPT",
  desig: "1110",
  title: "COMMODORE",
  uic: "99980",
  ssn: "000-00-0002",
  address: "DESTROYER SQUADRON NINETY-NINE\nFPO AP 96699-0002",
  phone: "(555) 010-0200",
};

// MARK: - Folders

const FOLDERS = [
  { folderID: 1, parentFolderID: 0, folderName: "Root" },
  { folderID: 2, parentFolderID: 1, folderName: "Wardroom" },
  { folderID: 3, parentFolderID: 1, folderName: "Chiefs Mess" },
  { folderID: 4, parentFolderID: 1, folderName: "Crew" },
  { folderID: 5, parentFolderID: 1, folderName: "Drafts" },
] as const;
type FolderName = (typeof FOLDERS)[number]["folderName"];
const folderId = (name: FolderName) => FOLDERS.find((f) => f.folderName === name)!.folderID;

// MARK: - Builder

let seq = 0;

interface Spec {
  type: ReportType;
  folder: FolderName;
  member: Partial<Member> & Pick<Member, "lastName" | "firstName" | "rate">;
  rs?: ReportingSenior;
  start: string;
  end: string;
  occasion?: "periodic" | "detInd" | "special";
  nob?: boolean;
  billet?: string;
  duty: string;
  duties: string;
  scores?: number[];
  promo?: IndividualRecommendation;
  /** SP, Prog, Prom, MP, EP counts for block 43 (block 45 on EVALs). */
  summary?: [number, number, number, number, number];
  rsca?: string;
  career?: [string, string];
  comments: string[];
  counseled?: string;
}

const ACHIEVEMENTS =
  "USS EXAMPLE (DDG 990) completed a 7-month Western Pacific deployment, 41 underway replenishments, " +
  "two multinational exercises and a Board of Inspection and Survey material inspection with zero major discrepancies.";

const FITREP_TRAITS = ["professionalKnowledge", "equalOpportunity", "militaryBearing", "teamwork", "missionAccomplishment", "leadership", "tacticalPerformance"] as const;
const EVAL_TRAITS = ["professionalKnowledge", "qualityOfWork", "equalOpportunity", "militaryBearing", "personalJobAccomplishment", "teamwork", "leadership"] as const;

/**
 * Comment paragraphs, one per entry; the form wraps them. An entry starting with `^`
 * is centered, as NAVFIT98A users do for opening and closing lines.
 */
function comments(lines: string[]): string {
  return lines.map((l) => (l.startsWith("^") ? centerLine(l.slice(1), COLS) : l)).join("\n");
}

function report(s: Spec): Evaluation {
  seq += 1;
  const traits = s.type === "Eval" ? EVAL_TRAITS : FITREP_TRAITS;
  const traitScores: TraitScores = {};
  if (!s.nob && s.scores) traits.forEach((t, i) => (traitScores[t] = s.scores![i]));
  const [sp, prog, prom, mp, ep] = (s.summary ?? [0, 0, 0, 0, 0]).map(String);
  const occasion = s.occasion ?? "periodic";

  return newEvaluation({
    id: `example-${String(seq).padStart(3, "0")}`,
    createdAt: STAMP,
    reportType: s.type,
    dateReported: null,
    periodStart: s.start,
    periodEnd: s.end,
    member: {
      ...emptyMember(),
      dodId: `00000000${String(seq).padStart(2, "0")}`,
      social: `000-00-${String(1000 + seq)}`,
      uic: "99990",
      atType: "ACT",
      ...s.member,
    },
    reportingSenior: { ...(s.rs ?? CO) },
    billetSubcategory: s.nob ? "NA" : (s.billet ?? "NA"),
    command: "USS EXAMPLE",
    physicalReadiness: "P",
    primaryDutyAbbrev: s.duty,
    primaryCollateralDuties: s.duties,
    commandEmploymentAchievements: ACHIEVEMENTS,
    comments: comments(s.comments),
    commentsPitch: "10 POINT",
    primaryRecommendation: s.career?.[0] ?? null,
    secondaryRecommendation: s.career?.[1] ?? null,
    individualRecommendation: s.nob ? "NOB" : (s.promo ?? null),
    promotionStatus: "REGULAR",
    periodic: occasion === "periodic",
    detInd: occasion === "detInd",
    special: occasion === "special",
    nobFlag: !!s.nob,
    regularFlag: !s.nob,
    traitScores,
    reportID: seq,
    parentFolderID: folderId(s.folder),
    sourceDatabase: SOURCE,
    dateCounseled: s.nob ? "NOT REQ" : (s.counseled ?? null),
    counselor: s.nob ? null : "LCDR R. TESTER",
    statementNo: true,
    summarySP: s.nob ? null : sp,
    summaryProg: s.nob ? null : prog,
    summaryProm: s.nob ? null : prom,
    summaryMP: s.nob ? null : mp,
    summaryEP: s.nob ? null : ep,
    summaryRank: 0,
    rsca: s.nob ? null : (s.rsca ?? null),
  });
}

// MARK: - Reports

const evaluations: Evaluation[] = [
  // --- Wardroom: LT summary group of three (periodic JAN31) ---
  report({
    type: "FitRep", folder: "Wardroom",
    member: { lastName: "CARTER", firstName: "AVERY", middleInitial: "J", rate: "LT", designator: "1160", warfareQuals: "SWO" },
    start: "2025-02-01", end: "2026-01-31", billet: "NA",
    duty: "CHENG", duties: "CHIEF ENGINEER; DAMAGE CONTROL ASSISTANT (ACTING); ENGINEERING TRAINING OFFICER",
    scores: [5, 5, 5, 5, 5, 4, 5], promo: "Early Promote", summary: [0, 0, 1, 1, 1], rsca: "4.12",
    career: ["DEPT HEAD", "XO AFLOAT"], counseled: "15AUG25",
    comments: [
      "^*** MY #1 OF 3 SUPERB LIEUTENANTS - THE FINEST ENGINEER I HAVE SERVED WITH ***",
      "- ENGINEERING EXCELLENCE. Led 64 Sailors through a 7-month deployment with zero lost underway days. Restored a failed lube oil pump at sea, keeping the ship on task in a multinational exercise.",
      "- INSPECTION READY. Drove the department to a flawless material inspection: 0 major discrepancies, best in the squadron.",
      "- PEOPLE FIRST. Qualified 11 Engineering Officers of the Watch; 4 Sailors advanced, 2 selected for commissioning programs.",
      "^*** PROMOTE AHEAD OF PEERS; DEPARTMENT HEAD AT SEA NOW, XO TO FOLLOW ***",
    ],
  }),
  report({
    type: "FitRep", folder: "Wardroom",
    member: { lastName: "NGUYEN", firstName: "TAYLOR", middleInitial: "M", rate: "LT", designator: "1110", warfareQuals: "SWO" },
    start: "2025-02-01", end: "2026-01-31", billet: "NA",
    duty: "OPS", duties: "OPERATIONS OFFICER; COMBAT SYSTEMS TRAINING TEAM LEADER; ANTI-TERRORISM OFFICER",
    scores: [4, 5, 4, 5, 4, 4, 4], promo: "Must Promote", summary: [0, 0, 1, 1, 1], rsca: "4.12",
    career: ["DEPT HEAD", "JOINT STAFF"], counseled: "15AUG25",
    comments: [
      "^*** #2 OF 3 LIEUTENANTS - A TACTICIAN WHO MAKES THE WHOLE SHIP BETTER ***",
      "- WARFIGHTING. Planned and executed 3 live-fire events and 2 coalition exercises, earning the squadron's Battle Efficiency recommendation for the Operations Department.",
      "- TRAINING. Rebuilt the Combat Systems Training Team; first-time pass on all graded events.",
      "- LEADERSHIP. Mentored 5 junior officers to Surface Warfare qualification.",
      "^*** MUST PROMOTE; READY FOR DEPARTMENT HEAD ***",
    ],
  }),
  report({
    type: "FitRep", folder: "Wardroom",
    member: { lastName: "OKAFOR", firstName: "JORDAN", middleInitial: null, rate: "LT", designator: "1110", warfareQuals: "SWO" },
    start: "2025-02-01", end: "2026-01-31", billet: "NA",
    duty: "WEPS", duties: "WEAPONS OFFICER; ORDNANCE HANDLING OFFICER; SMALL ARMS OFFICER",
    scores: [4, 4, 4, 4, 3, 3, 4], promo: "Promotable", summary: [0, 0, 1, 1, 1], rsca: "4.12",
    career: ["DEPT HEAD", "SHORE STAFF"], counseled: "15AUG25",
    comments: [
      "^*** #3 OF 3 LIEUTENANTS - A STEADY, CAPABLE WEAPONS OFFICER ***",
      "- ORDNANCE SAFETY. Managed 1,200+ rounds of onload and offload with zero mishaps.",
      "- QUALIFICATIONS. Completed Tactical Action Officer qualification ahead of schedule.",
      "- GROWTH. Continue to develop long-range planning; ready for greater responsibility.",
      "^*** PROMOTABLE ***",
    ],
  }),

  // --- Wardroom: LTJG periodic (FEB28), group of one ---
  report({
    type: "FitRep", folder: "Wardroom",
    member: { lastName: "BRENNAN", firstName: "CASEY", middleInitial: "L", rate: "LTJG", designator: "1160" },
    start: "2025-03-01", end: "2026-02-28", billet: "NA",
    duty: "DCA", duties: "DAMAGE CONTROL ASSISTANT; FIRE MARSHAL; ENVIRONMENTAL PROTECTION OFFICER",
    scores: [4, 5, 5, 4, 4, 4, 3], promo: "Promotable", summary: [0, 0, 1, 0, 0], rsca: "4.05",
    career: ["DIVO SECOND TOUR", "DEPT HEAD"], counseled: "01SEP25",
    comments: [
      "^*** MY TOP LTJG - A NATURAL LEADER ON THE DECKPLATES ***",
      "- DAMAGE CONTROL. Trained 300+ crew members; ship earned the squadron's highest DC readiness score.",
      "- QUALIFIED. Earned Surface Warfare Officer pin in 14 months.",
      "^*** PROMOTABLE ***",
    ],
  }),

  // --- Wardroom: LT wholly NOB (school), special occasion ---
  report({
    type: "FitRep", folder: "Wardroom",
    member: { lastName: "PATEL", firstName: "MORGAN", middleInitial: "K", rate: "LT", designator: "1110", warfareQuals: "SWO" },
    start: "2026-06-01", end: "2026-08-15", occasion: "detInd", nob: true,
    duty: "STUDENT", duties: "PROSPECTIVE DEPARTMENT HEAD STUDENT (TEMADD)",
    comments: [
      "Member was TEMADD to Surface Warfare Officers School, Department Head course, for the entire reporting period. Not observed by the reporting senior.",
    ],
  }),

  // --- Commodore's FITREP on the CO (periodic APR30) ---
  report({
    type: "FitRep", folder: "Wardroom", rs: COMMODORE,
    member: { lastName: "EXAMPLE", firstName: "JORDAN", middleInitial: "A", rate: "CDR", designator: "1110", warfareQuals: "SWO", uic: "99990" },
    start: "2025-05-01", end: "2026-04-30", billet: "CO AFLOAT",
    duty: "CO", duties: "COMMANDING OFFICER, USS EXAMPLE (DDG 990)",
    scores: [5, 5, 5, 5, 5, 5, 5], promo: "Early Promote", summary: [0, 0, 1, 2, 1], rsca: "4.20",
    career: ["MAJOR CMD", "DESRON CDR"], counseled: "NOT REQ",
    comments: [
      "^*** MY #1 OF 4 DESTROYER COMMANDING OFFICERS ***",
      "- WARFIGHTER. Led USS EXAMPLE through a demanding deployment; first in the squadron in every graded tactical event.",
      "- STEWARD. Ship completed its material inspection with zero major discrepancies and retained 96% of first-term Sailors.",
      "^*** SELECT FOR CAPTAIN AND MAJOR COMMAND NOW ***",
    ],
  }),

  // --- Chiefs Mess: E7 group of two, E8 group of one (periodic SEP15) ---
  report({
    type: "ChiefEval", folder: "Chiefs Mess",
    member: { lastName: "REYES", firstName: "SAM", middleInitial: "D", rate: "GMC", warfareQuals: "ESWS" },
    start: "2025-09-16", end: "2026-09-15", billet: "NA",
    duty: "WEPS LCPO", duties: "WEAPONS DEPARTMENT LCPO; GUNNERY SUPERVISOR; CPO 365 COORDINATOR",
    scores: [5, 5, 5, 5, 5, 4, 5], promo: "Early Promote", summary: [0, 0, 0, 1, 1], rsca: "4.30",
    career: ["SCPO", "CMDCM"], counseled: "15MAR26",
    comments: [
      "^*** MY #1 OF 2 CHIEFS - THE MOST VALUABLE CPO ON THE WATERFRONT ***",
      "- DECKPLATE LEADER. Led 38 Sailors in 4 live-fire events with 100% safety and accuracy.",
      "- MENTOR. Ran CPO 365 Phase II for 9 selectees; all pinned on time.",
      "^*** PROMOTE TO SENIOR CHIEF NOW ***",
    ],
  }),
  report({
    type: "ChiefEval", folder: "Chiefs Mess",
    member: { lastName: "LINDQVIST", firstName: "RILEY", middleInitial: null, rate: "ENC", warfareQuals: "ESWS" },
    start: "2025-09-16", end: "2026-09-15", billet: "NA",
    duty: "MPA LCPO", duties: "MAIN PROPULSION DIVISION LCPO; ENGINEERING WATCH SUPERVISOR",
    scores: [5, 4, 4, 4, 4, 4, 4], promo: "Must Promote", summary: [0, 0, 0, 1, 1], rsca: "4.30",
    career: ["SCPO", "INSTRUCTOR"], counseled: "15MAR26",
    comments: [
      "^*** #2 OF 2 CHIEFS - TECHNICAL EXPERT AND RELIABLE LEADER ***",
      "- PLANT EXPERT. Kept 4 gas turbines on line for 210 days underway.",
      "- TRAINER. Qualified 14 Sailors as Propulsion Plant Watch Supervisor.",
      "^*** MUST PROMOTE ***",
    ],
  }),
  report({
    type: "ChiefEval", folder: "Chiefs Mess",
    member: { lastName: "MORGAN", firstName: "DREW", middleInitial: "T", rate: "ETCS", warfareQuals: "ESWS" },
    start: "2025-09-16", end: "2026-09-15", billet: "NA",
    duty: "CSO LCPO", duties: "COMBAT SYSTEMS DEPARTMENT LCPO; 3M COORDINATOR",
    scores: [5, 5, 5, 5, 5, 5, 5], promo: "Early Promote", summary: [0, 0, 0, 0, 1], rsca: "4.30",
    career: ["MCPO", "CMDCM"], counseled: "15MAR26",
    comments: [
      "^*** MY TOP SENIOR CHIEF - COMMAND MASTER CHIEF MATERIAL ***",
      "- READINESS. Combat systems 98% operational availability across the deployment.",
      "^*** PROMOTE TO MASTER CHIEF ***",
    ],
  }),

  // --- Crew: E6 group of three (NOV15), E5 group of two (MAR15), E4 (JUN15) ---
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "HAYES", firstName: "QUINN", middleInitial: "R", rate: "GM1", warfareQuals: "ESWS" },
    start: "2024-11-16", end: "2025-11-15", billet: "NA",
    duty: "LPO", duties: "GUNNERS MATE LPO; MOUNT CAPTAIN; SMALL ARMS INSTRUCTOR",
    scores: [5, 5, 4, 5, 5, 5, 5], promo: "Early Promote", summary: [0, 0, 1, 1, 1], rsca: "3.95",
    career: ["CPO", "INSTRUCTOR"], counseled: "15MAY25",
    comments: [
      "^*** MY #1 OF 3 FIRST CLASS PETTY OFFICERS ***",
      "- LPO. Led 12 Sailors through 4 live-fire events; zero misfires.",
      "- INSTRUCTOR. Qualified 85 crew members on small arms.",
      "^*** PROMOTE TO CHIEF NOW ***",
    ],
  }),
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "DUBOIS", firstName: "ALEX", middleInitial: "P", rate: "BM1", warfareQuals: "ESWS" },
    start: "2024-11-16", end: "2025-11-15", billet: "NA",
    duty: "DECK LPO", duties: "FIRST DIVISION LPO; BOATSWAIN'S MATE OF THE WATCH; RHIB COXSWAIN",
    scores: [4, 4, 4, 5, 4, 5, 4], promo: "Must Promote", summary: [0, 0, 1, 1, 1], rsca: "3.95",
    career: ["CPO", "RECRUITER"], counseled: "15MAY25",
    comments: [
      "^*** #2 OF 3 FIRST CLASS PETTY OFFICERS ***",
      "- SEAMANSHIP. Ran 41 underway replenishments without a safety incident.",
      "^*** MUST PROMOTE ***",
    ],
  }),
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "KOWALSKI", firstName: "JESSE", middleInitial: null, rate: "ET1" },
    start: "2024-11-16", end: "2025-11-15", billet: "NA",
    duty: "WC SUP", duties: "WORK CENTER SUPERVISOR; RADAR TECHNICIAN",
    scores: [4, 4, 3, 4, 3, 4, 3], promo: "Promotable", summary: [0, 0, 1, 1, 1], rsca: "3.95",
    career: ["CPO", "SHORE"], counseled: "15MAY25",
    comments: [
      "^*** #3 OF 3 FIRST CLASS PETTY OFFICERS ***",
      "- MAINTENANCE. Restored the air search radar twice at sea.",
      "^*** PROMOTABLE ***",
    ],
  }),
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "TANAKA", firstName: "ROBIN", middleInitial: "S", rate: "OS2" },
    start: "2025-03-16", end: "2026-03-15", billet: "NA",
    duty: "CIC WS", duties: "CIC WATCH SUPERVISOR; AIR INTERCEPT CONTROLLER",
    scores: [5, 4, 4, 4, 5, 4, 4], promo: "Early Promote", summary: [0, 0, 0, 1, 1], rsca: "3.90",
    career: ["LPO", "INSTRUCTOR"], counseled: "15SEP25",
    comments: [
      "^*** MY #1 OF 2 SECOND CLASS PETTY OFFICERS ***",
      "- WATCHSTANDER. Controlled 120 air intercepts during coalition exercises.",
      "^*** EARLY PROMOTE ***",
    ],
  }),
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "FOSTER", firstName: "PARKER", middleInitial: "L", rate: "IT2" },
    start: "2025-03-16", end: "2026-03-15", billet: "NA",
    duty: "NETWORK ADMIN", duties: "NETWORK ADMINISTRATOR; INFORMATION SYSTEMS SECURITY OFFICER (ASST)",
    scores: [4, 4, 4, 4, 4, 4, 3], promo: "Must Promote", summary: [0, 0, 0, 1, 1], rsca: "3.90",
    career: ["LPO", "SHORE"], counseled: "15SEP25",
    comments: [
      "^*** #2 OF 2 SECOND CLASS PETTY OFFICERS ***",
      "- NETWORKS. 99.8% network availability across the deployment.",
      "^*** MUST PROMOTE ***",
    ],
  }),
  report({
    type: "Eval", folder: "Crew",
    member: { lastName: "WELLS", firstName: "JAMIE", middleInitial: "C", rate: "BM3" },
    start: "2025-06-16", end: "2026-06-15", billet: "NA",
    duty: "DECK SEAMAN", duties: "DECK SEAMAN; HELM SAFETY OBSERVER",
    scores: [3, 2, 3, 3, 3, 3, 2], promo: "Progressing", summary: [0, 1, 0, 0, 0], rsca: "3.20",
    counseled: "15DEC25",
    comments: [
      "- Petty Officer Wells is a dependable watchstander who is still developing as a leader.",
      "- Needs to complete Basic Damage Control PQS and improve attention to detail in maintenance.",
      "- With continued focus, ready for greater responsibility next period.",
    ],
  }),
];

// --- Drafts: an unfinished report, so the validation panel has something to show ---
const draft = newEvaluation({
  id: "example-draft-001",
  createdAt: STAMP,
  reportType: "Eval",
  member: { ...emptyMember(), lastName: "ROWE", firstName: "KAI", rate: "HM3", uic: "99990", atType: "ACT" },
  reportingSenior: { ...CO },
  command: "USS EXAMPLE",
  periodStart: "2026-06-16",
  traitScores: { professionalKnowledge: 4, qualityOfWork: 4 },
  reportID: 99,
  parentFolderID: folderId("Drafts"),
  sourceDatabase: SOURCE,
  comments: "Draft: period end, occasion, promotion status and the remaining traits still to fill in.",
  commentsPitch: "10 POINT",
});
evaluations.push(draft);

// MARK: - Document

const doc = {
  ...newDocument(),
  evaluations,
  folders: FOLDERS.map((f) => ({ ...f, sourceDatabase: SOURCE })),
  summaryProfiles: [
    {
      profileName: "USS EXAMPLE",
      onTimeYes: true,
      onTimeNo: false,
      isicAddress: "COMMANDER, DESTROYER SQUADRON NINETY-NINE",
      email: "admin@example.invalid",
      phone: "(555) 010-0100",
      sourceDatabase: SOURCE,
    },
  ],
  reportingSeniors: [
    { id: "example-rs-co", senior: { ...CO } },
    { id: "example-rs-commodore", senior: { ...COMMODORE } },
  ],
  imports: [],
};

mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, serializeDocument(doc, new Date(STAMP)));
console.log(`Wrote ${OUT}: ${evaluations.length} reports`);
