import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { PDFDocument } from "pdf-lib";
import { describe, expect, it } from "vitest";
import {
  emptyMember,
  emptyReportingSenior,
  letterPageCount,
  newEvaluation,
  newReportingSeniorProfile,
  nobLetters,
  renderSummaryLettersPdf,
  summaryLetters,
  type Evaluation,
  type IndividualRecommendation,
} from "../src";

const RS = { ...emptyReportingSenior(), last: "SENIOR", first: "A", rank: "CAPT", uic: "12345", ssn: "123456789", address1: "1 Main St", city: "Norfolk", state: "VA", zipCode: "23511" };
const template = readFileSync(fileURLToPath(new URL("../forms/summary-letter.pdf", import.meta.url)));

function fitrep(last: string, rec: IndividualRecommendation | null, overrides: Partial<Evaluation> = {}): Evaluation {
  return newEvaluation({
    reportType: "FitRep",
    member: { ...emptyMember(), lastName: last, rate: "LT", designator: "1110", atType: "ACT", social: "111223333" },
    reportingSenior: RS,
    periodEnd: "2026-01-31",
    promotionStatus: "REGULAR",
    individualRecommendation: rec,
    regularFlag: true,
    traitScores: { professionalKnowledge: 4, leadership: 3 },
    ...overrides,
  });
}

describe("summary letters", () => {
  it("makes one letter per summary group, members in alphabetical order", () => {
    const a = fitrep("ZULU", "Early Promote", { traitScores: { professionalKnowledge: 5, leadership: 5 } });
    const b = fitrep("ALPHA", "Promotable", { member: { ...a.member, lastName: "ALPHA", social: "999887777", designator: "1310" } });
    const [letter, ...rest] = summaryLetters([a, b]);
    expect(rest).toHaveLength(0);
    expect(letter!.kind).toBe("group");
    expect(letter!.members.map((m) => [m.lastName, m.ssnLast4, m.traitAverage])).toEqual([
      ["ALPHA", "7777", "3.50"],
      ["ZULU", "3333", "5.00"],
    ]);
    expect(letter!.breakout).toMatchObject({ summaryProm: 1, summaryEP: 1, summaryMP: 0 });
    expect(letter!.average).toBeCloseTo((5 + 5 + 4 + 3) / 4);
    expect(letter!).toMatchObject({ paygrade: "O3", promotionStatus: "REGULAR", dutyStatus: "ACT", reportType: "REGULAR", memberUic: "" });
    // URL spans designators, so block 7 stays blank even when they match.
    expect(letter!.designator).toBe("");
  });

  it("prints the designator for a single-designator category", () => {
    const a = fitrep("A", "Promotable", { member: { ...emptyMember(), lastName: "A", rate: "LT", designator: "3100", atType: "ACT" } });
    expect(summaryLetters([a])[0]!.designator).toBe("3100");
  });

  it("puts NOB recommendations on their own letter per reporting senior and end date", () => {
    const observed = fitrep("OBS", "Promotable");
    const nob1 = fitrep("NOBB", "NOB", { traitScores: {} });
    const nob2 = fitrep("NOBA", "NOB", { traitScores: {}, member: { ...emptyMember(), lastName: "NOBA", rate: "LCDR", designator: "1110" } });
    const otherEnd = fitrep("LATER", "NOB", { traitScores: {}, periodEnd: "2026-04-30" });
    const letters = summaryLetters([observed, nob1, nob2, otherEnd]);
    expect(letters.map((l) => l.kind)).toEqual(["group", "nob", "nob"]);
    const nob = letters.find((l) => l.kind === "nob" && l.periodEnd === "2026-01-31")!;
    expect(nob.members.map((m) => [m.lastName, m.traitAverage])).toEqual([
      ["NOBA", "NOB"],
      ["NOBB", "NOB"],
    ]);
    expect(nob.breakout).toBeNull();
    expect(nob.average).toBeNull();
    expect(nob.paygrade).toBe(""); // O3 and O4 differ
    expect(nob.promotionStatus).toBe("REGULAR");
    // nobLetters gives the same NOB letters on their own, latest first.
    expect(nobLetters([observed, nob1, nob2, otherEnd]).map((l) => l.key)).toEqual(letters.filter((l) => l.kind === "nob").map((l) => l.key));
    expect(nobLetters([observed, nob1, nob2, otherEnd])[0]!.periodEnd).toBe("2026-04-30");
  });

  it("gives enlisted letters the member UIC, or the senior's when grouping across UICs", () => {
    const e = (last: string, uic: string) =>
      fitrep(last, "Promotable", { reportType: "Eval", member: { ...emptyMember(), lastName: last, rate: "BM1", uic, atType: "ACT" } });
    const tar = { ...e("TAR", "11111"), member: { ...emptyMember(), lastName: "TAR", rate: "BM1", uic: "11111", atType: "TAR" as const } };
    expect(summaryLetters([e("A", "11111"), tar])[0]).toMatchObject({ memberUic: "11111", dutyStatus: "ACT/TAR", designator: "" });
    const profile = { ...newReportingSeniorProfile(RS), groupEnlistedAcrossUICs: true };
    const across = summaryLetters([e("A", "11111"), e("B", "22222")], { reportingSeniors: [profile] });
    expect(across).toHaveLength(1);
    expect(across[0]!.memberUic).toBe("12345");
  });

  it("counts pages: 46 members on the first, 98 on each continuation sheet", () => {
    expect(letterPageCount(0)).toBe(1);
    expect(letterPageCount(46)).toBe(1);
    expect(letterPageCount(47)).toBe(2);
    expect(letterPageCount(144)).toBe(2);
    expect(letterPageCount(145)).toBe(3);
  });

  it("renders a letter and its continuation sheets", async () => {
    const many = Array.from({ length: 50 }, (_, i) => fitrep(`MEMBER${String(i).padStart(2, "0")}`, "Promotable"));
    const letters = summaryLetters([...many, fitrep("NOB", "NOB", { traitScores: {} })]);
    const { bytes, overflow } = await renderSummaryLettersPdf(letters, template, {
      onTime: true,
      isicAddress: "Commander\nNaval Surface Force Atlantic\nNorfolk VA 23511",
      isicUic: "53824",
      email: "senior@example.navy.mil",
      phone: "757-555-0100",
    }, { created: "2026-12-06" });
    expect(overflow).toEqual([]);
    const pdf = await PDFDocument.load(bytes);
    expect(pdf.getPageCount()).toBe(3); // 50 members: 2 pages; NOB letter: 1
  });
});
