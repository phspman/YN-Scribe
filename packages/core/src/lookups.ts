// DTE lookup catalog (promotion, PFA, billet, rank, trait standards, periodic dates, states).
//
// Ported from apps/ynscribe-apple/Legacy/LookupCatalog.swift. The data comes from
// packages/schema/dte-lookups.json, a reshaped dump of NF98A_Dte.accdb.

import rawDte from "../../schema/dte-lookups.json";
import { TRAIT_ACCDB_COLUMN, traitStandardId, type ReportType, type Trait } from "./model";

export interface PromotionRecommendationRow {
  promotionID: number;
  promotionDn: string;
  /** Numeric PromotionVal (0–5). */
  value: number;
}
export interface PromotionStatusRow {
  promotionID: number;
  promotionStatusDn: string;
}
export interface PhysicalReadinessRow {
  physicalReadinessID: number;
  physicalReadinessDn: string;
}
export interface TraitPerformanceRow {
  performID: number;
  perFormGd: string;
  /** Numeric PerformVal (0 = NOB, 1–5). */
  score: number;
}
export interface TraitStandardRow {
  id: number;
  performID: number;
  traitID: number;
  description: string | null;
}
export interface BilletSubcategoryRow {
  bscid: number;
  billetSubCatDn: string;
}
export interface RankRatingRow {
  id: number;
  offEnlCd: string;
  rankRate: string;
  grade: string;
}
export interface OtherRankRow {
  othRnkID: number;
  offEnlCd: string;
  othRank: string;
  othRankDN: string;
  grade: string;
}
export interface PeriodicDateRow {
  perCLASS: string;
  perGRADE: string;
  perDATE: string;
}
export interface StateRow {
  stateID: number;
  stateCd: string;
  stateDn: string;
}
export interface TraitIdGuess {
  traitId: number;
  column: string;
  block: number | null;
  key: string;
}
export interface Gap {
  table: string;
  status: string;
  detail: string;
}

export interface LookupCatalog {
  promotionRecommendations: PromotionRecommendationRow[];
  promotionStatuses: PromotionStatusRow[];
  physicalReadiness: PhysicalReadinessRow[];
  traitPerformance: TraitPerformanceRow[];
  traitStandards: TraitStandardRow[];
  billetSubcategories: BilletSubcategoryRow[];
  ranks: RankRatingRow[];
  otherRanks: OtherRankRow[];
  periodicDates: PeriodicDateRow[];
  states: StateRow[];
  traitIdGuess: TraitIdGuess[];
  gaps: Gap[];
}

/** Common block 20 letter codes seen in AccDB user data (not always in the DTE Dn list). */
export const PHYSICAL_READINESS_CODES: readonly string[] = ["P", "F", "M", "N", "W", "XS", "XX"];

export const EMPTY_LOOKUPS: LookupCatalog = {
  promotionRecommendations: [],
  promotionStatuses: [],
  physicalReadiness: [],
  traitPerformance: [],
  traitStandards: [],
  billetSubcategories: [],
  ranks: [],
  otherRanks: [],
  periodicDates: [],
  states: [],
  traitIdGuess: [],
  gaps: [],
};

const num = (v: unknown): number => {
  const n = typeof v === "number" ? v : Number.parseFloat(String(v ?? ""));
  return Number.isFinite(n) ? Math.trunc(n) : 0;
};
const str = (v: unknown): string => (v == null ? "" : String(v));
type Row = Record<string, unknown>;
const rows = (v: unknown): Row[] => (Array.isArray(v) ? (v as Row[]) : []);

/** Builds a catalog from the PascalCase AccDB dump shape used by dte-lookups.json. */
export function decodeLookups(payload: unknown): LookupCatalog {
  const p = (payload ?? {}) as Record<string, unknown>;
  return {
    promotionRecommendations: rows(p.promotionRecommendations).map((r) => ({
      promotionID: num(r.PromotionID),
      promotionDn: str(r.PromotionDn),
      value: num(r.PromotionVal),
    })),
    promotionStatuses: rows(p.promotionStatuses).map((r) => ({
      promotionID: num(r.PromotionID),
      promotionStatusDn: str(r.PromotionStatusDn),
    })),
    physicalReadiness: rows(p.physicalReadiness).map((r) => ({
      physicalReadinessID: num(r.PhysicalReadinessID),
      physicalReadinessDn: str(r.PhysicalReadinessDn),
    })),
    traitPerformance: rows(p.traitPerformance).map((r) => ({
      performID: num(r.PerformID),
      perFormGd: str(r.PerFormGd),
      score: num(r.PerformVal),
    })),
    traitStandards: rows(p.traitStandards).map((r) => ({
      id: num(r.ID),
      performID: num(r.PerformID),
      traitID: num(r.TraitID),
      description: r.Description == null ? null : str(r.Description),
    })),
    billetSubcategories: rows(p.billetSubcategories).map((r) => ({
      bscid: num(r.BSCID),
      billetSubCatDn: str(r.BilletSubCatDn),
    })),
    ranks: rows(p.ranks).map((r) => ({
      id: num(r.ID),
      offEnlCd: str(r.OffEnlCd),
      rankRate: str(r.RankRate).trim(),
      grade: str(r.Grade).trim(),
    })),
    otherRanks: rows(p.otherRanks).map((r) => ({
      othRnkID: num(r.OthRnkID),
      offEnlCd: str(r.OffEnlCd),
      othRank: str(r.OthRank),
      othRankDN: str(r.OthRankDN),
      grade: str(r.Grade),
    })),
    periodicDates: rows(p.periodicDates).map((r) => ({
      perCLASS: str(r.PerCLASS),
      perGRADE: str(r.PerGRADE),
      perDATE: str(r.PerDATE),
    })),
    states: rows(p.states).map((r) => ({
      stateID: num(r.StateID),
      stateCd: str(r.StateCd),
      stateDn: str(r.StateDn),
    })),
    traitIdGuess: rows(p.traitIdGuess).map((r) => ({
      traitId: num(r.traitId),
      column: str(r.column),
      block: r.block == null ? null : num(r.block),
      key: str(r.key),
    })),
    gaps: rows(p.gaps).map((r) => ({ table: str(r.table), status: str(r.status), detail: str(r.detail) })),
  };
}

/** The bundled DTE catalog from NF98A_Dte.accdb. */
export const DTE_LOOKUPS: LookupCatalog = decodeLookups(rawDte);

export function officerRanks(lookups: LookupCatalog): RankRatingRow[] {
  return lookups.ranks.filter((r) => r.offEnlCd === "O").sort((a, b) => (a.rankRate < b.rankRate ? -1 : a.rankRate > b.rankRate ? 1 : 0));
}

export function enlistedRanks(lookups: LookupCatalog): RankRatingRow[] {
  return lookups.ranks.filter((r) => r.offEnlCd === "E");
}

/** Block 20 choices: the AccDB letter codes first, then any extra DTE descriptions. */
export function physicalReadinessPickerValues(lookups: LookupCatalog): string[] {
  const values = [...PHYSICAL_READINESS_CODES];
  for (const item of lookups.physicalReadiness) {
    if (!values.includes(item.physicalReadinessDn)) values.push(item.physicalReadinessDn);
  }
  return values;
}

/** DTE standards text for a trait mark (score 0 = NOB … 5), or null if the DTE has none. */
export function standardsText(
  lookups: LookupCatalog,
  trait: Trait,
  score: number,
  reportType: ReportType = "FitRep",
): string | null {
  const traitID =
    traitStandardId(trait, reportType) ??
    lookups.traitIdGuess.find((g) => g.key === trait || g.column === TRAIT_ACCDB_COLUMN[trait])?.traitId;
  if (traitID == null) return null;
  const performID = score + 1; // PerformID 1 = NOB(0), 2 = 1.0, … 6 = 5.0
  return lookups.traitStandards.find((s) => s.traitID === traitID && s.performID === performID)?.description ?? null;
}
