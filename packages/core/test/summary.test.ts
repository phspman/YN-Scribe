import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import {
  checkPromotionQuota,
  competitiveCategory,
  dutyStatusGroup,
  reportsOutsideSummaryGroups,
  summaryGroupOf,
  summaryGroupStats,
  emptyMember,
  emptyReportingSenior,
  newEvaluation,
  newReportingSeniorProfile,
  parseDocument,
  promotionLimits,
  summaryCountsDiffer,
  summaryGroups,
  withSummaryCounts,
  type Evaluation,
  type IndividualRecommendation,
} from "../src";

const RS = { ...emptyReportingSenior(), last: "SENIOR", first: "A", rank: "CAPT", uic: "12345" };

function report(last: string, rec: IndividualRecommendation | null, overrides: Partial<Evaluation> = {}): Evaluation {
  return newEvaluation({
    reportType: "FitRep",
    member: { ...emptyMember(), lastName: last, rate: "LT" },
    reportingSenior: RS,
    periodEnd: "2026-01-31",
    promotionStatus: "REGULAR",
    individualRecommendation: rec,
    traitScores: { professionalKnowledge: 4, leadership: 4 },
    ...overrides,
  });
}

describe("summary group membership (BUPERSINST 1610.10H tables 1-3 and 1-4)", () => {
  const base = report("BASE", "Must Promote", { member: { ...emptyMember(), lastName: "BASE", rate: "LT", designator: "1110", atType: "ACT" } });
  const sameGroup = (other: Partial<Evaluation>) => summaryGroupOf(base, [base, { ...base, id: "other", ...other }]).length === 2;

  it("splits officers by duty status, competitive category, report type and billet subcategory", () => {
    expect(sameGroup({ individualRecommendation: "Promotable" })).toBe(true);
    expect(sameGroup({ member: { ...base.member, designator: "1310" } })).toBe(true); // both URL
    expect(sameGroup({ member: { ...base.member, designator: "1115" } })).toBe(true); // URL, reserve digit
    expect(sameGroup({ member: { ...base.member, designator: "3100" } })).toBe(false); // Supply Corps
    expect(sameGroup({ member: { ...base.member, atType: "TAR" } })).toBe(false);
    expect(sameGroup({ concurrentFlag: true })).toBe(false);
    expect(sameGroup({ billetSubcategory: "CO AFLOAT" })).toBe(false);
    expect(sameGroup({ member: { ...base.member, uic: "99999" } })).toBe(true); // UIC doesn't split officers
  });

  it("splits enlisted by UIC, with ACT and FTS together", () => {
    const e6 = report("E6", "Must Promote", { reportType: "Eval", member: { ...emptyMember(), lastName: "E6", rate: "BM1", uic: "12345", atType: "ACT" } });
    const same = (other: Partial<Evaluation>) => summaryGroupOf(e6, [e6, { ...e6, id: "other", ...other }]).length === 2;
    expect(same({ member: { ...e6.member, rate: "GM1" } })).toBe(true); // pay grade, regardless of rating
    expect(same({ member: { ...e6.member, atType: "TAR" } })).toBe(true);
    expect(same({ member: { ...e6.member, atType: "INACT" } })).toBe(false);
    expect(same({ member: { ...e6.member, uic: "54321" } })).toBe(false);
    expect(dutyStatusGroup({ ...e6, member: { ...e6.member, atType: "AT/ADSW/265" } })).toBe("AT/ADSW/265");
  });

  it("groups a reporting senior's enlisted reports across UICs when they choose to", () => {
    const e5 = (last: string, uic: string) =>
      report(last, "Must Promote", { reportType: "Eval", member: { ...emptyMember(), lastName: last, rate: "BM2", uic, atType: "ACT" } });
    const reports = [e5("A", "11111"), e5("B", "22222"), e5("C", "22222")];
    const fitrep = report("O", "Must Promote", { member: { ...emptyMember(), lastName: "O", rate: "LT", designator: "1110", uic: "11111" } });
    const otherRs = { ...e5("D", "33333"), reportingSenior: { ...RS, last: "OTHER" } };
    const all = [...reports, fitrep, otherRs];
    expect(summaryGroups(all).map((g) => g.stats.size).sort()).toEqual([1, 1, 1, 2]);

    const combined = { ...newReportingSeniorProfile(RS), groupEnlistedAcrossUICs: true };
    const groups = summaryGroups(all, { reportingSeniors: [combined] });
    const enlisted = groups.find((g) => g.reports.some((r) => r.member.lastName === "A"))!;
    expect(enlisted.reports.map((r) => r.member.lastName).sort()).toEqual(["A", "B", "C"]);
    expect(enlisted.categoryOrUic).toBe("All UICs");
    // Another reporting senior's reports, and officers, are unaffected.
    expect(groups.find((g) => g.reports.includes(otherRs))!.reports).toEqual([otherRs]);
    expect(groups.find((g) => g.reports.includes(fitrep))!.categoryOrUic).toBe("Unrestricted Line");
    expect(summaryGroupStats(reports[0]!, all, { reportingSeniors: [combined] })!.size).toBe(3);
    expect(summaryGroupStats(reports[0]!, all)!.size).toBe(1);
  });

  it("names competitive categories, with separate LDO/CWO categories for active and reserve", () => {
    const officer = (designator: string, atType: Evaluation["member"]["atType"] = "ACT") => ({ ...base, member: { ...base.member, designator, atType } });
    expect(competitiveCategory(officer("1110"))).toBe("Unrestricted Line");
    expect(competitiveCategory(officer("1230"))).toBe("Special Duty (Permanent Military Professor)");
    expect(competitiveCategory(officer("1200"))).toBe("Special Duty (Human Resources)");
    expect(competitiveCategory(officer("1820"))).toBe("Information Warfare Information Professional");
    expect(competitiveCategory(officer("1830"))).toBe("Information Warfare Intelligence");
    expect(competitiveCategory(officer("1280"))).toBe("Special Duty (Permanent Professional Recruiter)");
    expect(competitiveCategory(officer("7371"))).toBe("CWO Unmanned Aerial Vehicle");
    expect(competitiveCategory(officer("7310"))).toBe("CWO Aviation");
    expect(competitiveCategory(officer("7510"))).toBe("CWO General Staff");
    expect(competitiveCategory(officer("7910"))).toBe("CWO Executive Support Technician");
    expect(competitiveCategory(officer("6110"))).toBe("LDO Surface");
    expect(competitiveCategory(officer("6110", "INACT"))).toBe("Limited Duty Officer (Line)");
    expect(competitiveCategory(officer("7401"))).toBe("CWO Submarine/Nuclear");
    expect(competitiveCategory(officer("7410"))).toBe("CWO General Line");
    expect(competitiveCategory(officer("7410", "INACT"))).toBe("Chief Warrant Officer");
    expect(competitiveCategory(officer("1050"))).toBe("Designator 105x");
  });
});

describe("summary groups", () => {
  const a = report("ALPHA", "Early Promote", { traitScores: { professionalKnowledge: 5, leadership: 5 } });
  const b = report("BRAVO", "Must Promote");
  const c = report("CHARLIE", "Must Promote", { traitScores: { professionalKnowledge: 3, leadership: 4 } });
  const nob = report("DELTA", "NOB", { nobFlag: true, traitScores: {} });
  const otherGrade = report("ECHO", "Promotable", { member: { ...emptyMember(), lastName: "ECHO", rate: "LCDR" } });
  const otherSenior = report("FOXTROT", "Promotable", { reportingSenior: { ...RS, last: "OTHER" } });
  const noSenior = report("GOLF", "Promotable", { reportingSenior: null });
  const all = [c, nob, otherGrade, a, otherSenior, b, noSenior];

  it("puts every report with a recommendation in exactly one group, and NOB reports in none", () => {
    const groups = summaryGroups(all);
    const grouped = all.filter((r) => r !== nob);
    expect(groups.flatMap((g) => g.reports.map((r) => r.id)).sort()).toEqual(grouped.map((r) => r.id).sort());
    expect(groups).toHaveLength(4);
    expect(reportsOutsideSummaryGroups(all)).toEqual([nob]);
    expect(summaryGroupOf(nob, all)).toEqual([]);
  });

  it("ranks a group by member trait average and tallies block 42", () => {
    const g = summaryGroups(all).find((x) => x.reports.some((r) => r.id === a.id))!;
    expect(g.paygrade).toBe("O3");
    expect(g.reports.map((r) => r.member.lastName)).toEqual(["ALPHA", "BRAVO", "CHARLIE"]);
    expect(g.stats.size).toBe(3);
    expect(g.stats.average).toBeCloseTo((5 + 4 + 3.5) / 3);
    expect(g.counts).toEqual({ summarySP: 0, summaryProg: 0, summaryProm: 0, summaryMP: 2, summaryEP: 1 });
  });

  it("finds and fixes block 43 that disagrees with the group", () => {
    const g = summaryGroups(all).find((x) => x.reports.some((r) => r.id === a.id))!;
    expect(summaryCountsDiffer(a, g.counts)).toBe(true);
    const filled = withSummaryCounts(a, g.counts);
    expect([filled.summarySP, filled.summaryProg, filled.summaryProm, filled.summaryMP, filled.summaryEP]).toEqual(["0", "0", "0", "2", "1"]);
    expect(summaryCountsDiffer(filled, g.counts)).toBe(false);
    // Blank and zero are the same count; wholly NOB reports keep block 43 blank.
    expect(summaryCountsDiffer({ ...filled, summarySP: null }, g.counts)).toBe(false);
    expect(summaryCountsDiffer(nob, g.counts)).toBe(false);
    expect(withSummaryCounts(nob, g.counts)).toBe(nob);
  });

  it("match block 43 in the example database, except a report whose group-mates aren't in it", () => {
    const path = fileURLToPath(new URL("../../../samples/ynscribe/Example.ynscribe", import.meta.url));
    const doc = parseDocument(readFileSync(path, "utf8"));
    const differ = summaryGroups(doc.evaluations).flatMap((g) => g.reports.filter((r) => summaryCountsDiffer(r, g.counts)));
    expect(differ.map((r) => `${r.member.rate} ${r.member.lastName}`)).toEqual(["CDR EXAMPLE"]);
  });
});

// BUPERSINST 1610.10H, table 1-2, rows for summary groups of 1–30. A blank cell is 0.
const TABLE_1_2 = {
  earlyPromote: [1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 5, 5, 5, 5, 5, 6, 6, 6, 6, 6],
  // Must Promote, by combined limit: E5–E6 and O3 (60%), E7–E9, W3–W5 and O4 (50%), O5–O6 (40%).
  mp60: [0, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4, 5, 5, 6, 6, 6, 7, 7, 8, 8, 8, 9, 9, 10, 10, 10, 11, 11, 12, 12],
  mp50: [0, 1, 1, 1, 2, 1, 2, 2, 3, 3, 3, 3, 4, 4, 5, 4, 5, 5, 6, 6, 6, 6, 7, 7, 8, 7, 8, 8, 9, 9],
  mp40: [0, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 5, 5, 5, 5, 5, 6, 6, 6],
};

describe("Early Promote / Must Promote limits", () => {
  it("match table 1-2 for every group size it lists", () => {
    for (let n = 1; n <= 30; n++) {
      const at = (grade: string) => promotionLimits(grade, n)!;
      for (const grade of ["E5", "E6", "O3"]) expect([n, grade, at(grade).mustPromote]).toEqual([n, grade, TABLE_1_2.mp60[n - 1]]);
      for (const grade of ["E7", "E9", "W3", "W5", "O4"]) expect([n, grade, at(grade).mustPromote]).toEqual([n, grade, TABLE_1_2.mp50[n - 1]]);
      for (const grade of ["O5", "O6"]) expect([n, grade, at(grade).mustPromote]).toEqual([n, grade, TABLE_1_2.mp40[n - 1]]);
      for (const grade of ["E1", "E4", "E6", "W2", "O3", "O6"]) expect([n, grade, at(grade).earlyPromote]).toEqual([n, grade, TABLE_1_2.earlyPromote[n - 1]]);
      for (const grade of ["E1", "E4", "W1", "W2"]) expect(at(grade).mustPromote).toBeNull();
      expect(promotionLimits("O2", n, true)!.mustPromote).toBeNull();
    }
  });

  it("follow the worked example for groups over 30", () => {
    // 42 E6s: EP + MP = 26, EP = 9, MP = 17.
    expect(promotionLimits("E6", 42)).toMatchObject({ earlyPromote: 9, mustPromote: 17 });
  });

  it("allow nothing above Promotable for non-LDO O1 and O2, and set no limits for flag officers", () => {
    expect(promotionLimits("O1", 5)).toMatchObject({ earlyPromote: 0, mustPromote: 0 });
    expect(promotionLimits("O7", 5)).toBeNull();
    expect(promotionLimits("XX", 5)).toBeNull();
  });

  it("let unused Early Promotes go to Must Promote, and leave NOB reports out of the group size", () => {
    // 6 observed O4s: EP 2, MP 1. With 1 EP used, MP may be 2.
    const recs: IndividualRecommendation[] = ["Early Promote", "Must Promote", "Must Promote", "Promotable", "Promotable", "Promotable"];
    const o4 = (rec: IndividualRecommendation, i: number) => report(`M${i}`, rec, { member: { ...emptyMember(), lastName: `M${i}`, rate: "LCDR" } });
    const group = [...recs.map(o4), report("NOB", "NOB", { nobFlag: true, member: { ...emptyMember(), rate: "LCDR" } })];
    const ok = checkPromotionQuota(group)!;
    expect(ok.limits).toMatchObject({ observed: 6, earlyPromote: 2, mustPromote: 1 });
    expect(ok.mustPromoteAllowed).toBe(2);
    expect(ok.problems).toEqual([]);

    const over = checkPromotionQuota([...group, o4("Must Promote", 9)].filter((r) => r.individualRecommendation !== "Promotable" || r.member.lastName !== "M5"))!;
    expect(over.problems).toEqual(["3 Must Promotes; at most 2 allowed with 1 Early Promote used."]);

    const tooManyEP = checkPromotionQuota(["Early Promote", "Early Promote", "Early Promote", "Promotable", "Promotable", "Promotable"].map((r, i) => o4(r as IndividualRecommendation, i)))!;
    expect(tooManyEP.problems).toEqual(["3 Early Promotes; at most 2 allowed in a group of 6."]);
  });

  it("flag Early or Must Promote on non-LDO ensigns and LTJGs, but not on LDOs", () => {
    const ens = (rec: IndividualRecommendation, desig: string) =>
      report("E", rec, { member: { ...emptyMember(), lastName: "E", rate: "ENS", designator: desig } });
    expect(checkPromotionQuota([ens("Must Promote", "1110"), ens("Promotable", "1110")])!.problems).toEqual([
      "Must Promote isn't allowed here; 1 report have it.",
    ]);
    expect(checkPromotionQuota([ens("Early Promote", "6180"), ens("Must Promote", "6180")])!.problems).toEqual([]);
  });

  it("are within limits for every group in the example database", () => {
    const path = fileURLToPath(new URL("../../../samples/ynscribe/Example.ynscribe", import.meta.url));
    const doc = parseDocument(readFileSync(path, "utf8"));
    for (const g of summaryGroups(doc.evaluations)) expect(g.quota?.problems ?? []).toEqual([]);
  });
});
