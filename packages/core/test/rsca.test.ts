import { describe, expect, it } from "vitest";
import {
  emptyMember,
  emptyReportingSenior,
  newEvaluation,
  newReportingSeniorProfile,
  parseDocument,
  planRsca,
  rscaCycleGroups,
  rscaReportsOutsideGroups,
  rscaFor,
  showsRsca,
  withRscaComment,
  withRscaOnReport,
  serializeDocument,
  newDocument,
  withRsca,
} from "../src";

const RS = { ...emptyReportingSenior(), last: "SENIOR", first: "A", rank: "CDR", uic: "12345" };
const report = (last: string, scores: Record<string, number>) =>
  newEvaluation({ reportType: "Eval", member: { ...emptyMember(), lastName: last, rate: "BM1" }, reportingSenior: RS, traitScores: scores });

describe("reporting senior cumulative average", () => {
  it("projects the post summary group RSCA, each report counting once", () => {
    const before = { paygrade: "E6", average: 3.6, reports: 8, asOf: null };
    const plan = planRsca(before, [
      report("A", { professionalKnowledge: 5, qualityOfWork: 4 }), // 4.5
      report("B", { professionalKnowledge: 3 }), // 3.0
      report("NOB", { professionalKnowledge: 0 }), // nothing graded: doesn't count
    ]);
    expect(plan.members.map((m) => m.average)).toEqual([4.5, 3]);
    expect(plan.members[0]!.vsRsca).toBeCloseTo(0.9);
    expect(plan.members[1]!.vsRsca).toBeCloseTo(-0.6);
    expect(plan.groupMean).toBeCloseTo(3.75);
    expect(plan.afterReports).toBe(10);
    expect(plan.after).toBeCloseTo((3.6 * 8 + 4.5 + 3) / 10);
  });

  it("starts from the group when the senior has no reports yet", () => {
    const plan = planRsca({ paygrade: "E6", average: 0, reports: 0, asOf: null }, [report("A", { leadership: 4 })]);
    expect(plan.after).toBe(4);
  });

  it("saves an RSCA per paygrade on the reporting senior, adding them if needed", () => {
    const entry = { paygrade: "e6", average: 3.85, reports: 12, asOf: "2026-11-30" };
    const added = withRsca([], RS, "e6", entry);
    expect(added).toHaveLength(1);
    expect(rscaFor(added, RS, "E6")).toEqual({ ...entry, paygrade: "E6" });
    expect(rscaFor(added, RS, "E5")).toBeNull();

    const replaced = withRsca(added, RS, "E6", { ...entry, average: 3.9 });
    expect(replaced[0]!.rsca).toHaveLength(1);
    expect(rscaFor(replaced, RS, "E6")!.average).toBe(3.9);
    expect(withRsca(replaced, RS, "E6", null)[0]!.rsca).toEqual([]);
    expect(withRsca([], RS, "E6", null)).toEqual([]);
  });

  it("keeps RSCAs in the .ynscribe file, none for older files", () => {
    const doc = { ...newDocument(), reportingSeniors: withRsca([newReportingSeniorProfile(RS)], RS, "O3", { paygrade: "O3", average: 4.12, reports: 30, asOf: null }) };
    expect(parseDocument(serializeDocument(doc)).reportingSeniors).toEqual(doc.reportingSeniors);
    const older = JSON.stringify({ format: "navfit", version: 1, reportingSeniors: [{ id: "rs1", senior: { last: "SENIOR" } }] });
    expect(parseDocument(older).reportingSeniors[0]!.rsca).toEqual([]);
  });
});

describe("putting the RSCA on reports", () => {
  it("ends E5/E6 comments with the PSG RSCA, replacing an old RSCA line", () => {
    expect(withRscaComment("Top performer.", 3.856)).toBe("Top performer.\nPSG RSCA: 3.86");
    expect(withRscaComment("Top performer.\n\nPSG RSCA: 3.70\n", 3.9)).toBe("Top performer.\nPSG RSCA: 3.90");
    expect(withRscaComment("Top performer.\nRSCA 3.7", 3.9)).toBe("Top performer.\nPSG RSCA: 3.90");
    expect(withRscaComment(null, 4)).toBe("PSG RSCA: 4.00");
  });

  it("puts it in the CHIEFEVAL box, E5/E6 comments, and nowhere else", () => {
    const chief = newEvaluation({ reportType: "ChiefEval" });
    const e6 = newEvaluation({ reportType: "Eval", comments: "Solid." });
    const e4 = newEvaluation({ reportType: "Eval", comments: "Solid." });
    const fitrep = newEvaluation({ reportType: "FitRep" });
    expect(withRscaOnReport(chief, "E7", 4.1).rsca).toBe("4.10");
    expect(withRscaOnReport(e6, "E6", 4.1).comments).toBe("Solid.\nPSG RSCA: 4.10");
    expect(withRscaOnReport(e4, "E4", 4.1)).toBe(e4);
    expect(withRscaOnReport(fitrep, "O3", 4.1)).toBe(fitrep);
    expect(showsRsca(withRscaOnReport(e6, "E6", 4.1), "E6", 4.1)).toBe(true);
    expect(showsRsca(e6, "E6", 4.1)).toBe(false);
    expect(showsRsca(fitrep, "O3", 4.1)).toBe(true);
  });

  it("finds the groups of the same senior, paygrade and end date", () => {
    const g = (paygrade: string, periodEnd: string, senior = RS) => ({ reportingSenior: senior, paygrade, periodEnd });
    const a = g("E6", "2026-11-15");
    const b = g("E6", "2026-11-15"); // another billet subcategory, say
    const all = [a, b, g("E5", "2026-11-15"), g("E6", "2026-05-15"), g("E6", "2026-11-15", { ...RS, last: "OTHER" })];
    expect(rscaCycleGroups(a, all)).toEqual([a, b]);
  });
});

describe("reports outside summary groups", () => {
  it("counts NOB-recommendation reports that grade traits, for the same senior, paygrade and end date", () => {
    const base = { reportingSenior: RS, periodEnd: "2026-11-15" };
    const nobGraded = newEvaluation({ ...base, reportType: "Eval", member: { ...emptyMember(), lastName: "A", rate: "BM1" }, individualRecommendation: "NOB", traitScores: { leadership: 3 } });
    const nobBlank = newEvaluation({ ...base, reportType: "Eval", member: { ...emptyMember(), lastName: "B", rate: "BM1" }, individualRecommendation: "NOB", traitScores: {} });
    const grouped = newEvaluation({ ...base, reportType: "Eval", member: { ...emptyMember(), lastName: "C", rate: "BM1" }, individualRecommendation: "Promotable", traitScores: { leadership: 4 } });
    const otherGrade = { ...nobGraded, id: "e5", member: { ...nobGraded.member, rate: "BM2" } };
    const otherEnd = { ...nobGraded, id: "late", periodEnd: "2027-11-15" };
    const found = rscaReportsOutsideGroups({ ...base, paygrade: "E6" }, [nobGraded, nobBlank, grouped, otherGrade, otherEnd]);
    expect(found.map((e) => e.member.lastName)).toEqual(["A"]);
  });
});
