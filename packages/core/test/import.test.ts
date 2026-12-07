import { describe, expect, it } from "vitest";
import {
  AccDBImportError,
  boolValue,
  coerceISODate,
  decimalString,
  importAccDBDump,
  intValue,
  parseFullName,
  parseParentFolderID,
  reportTypeFromAccDB,
  stringValue,
} from "../src";
import { loadFixture } from "./fixtures";

describe("AccDB value coercion", () => {
  it("trims strings and treats blanks as missing", () => {
    expect(stringValue("  P ")).toBe("P");
    expect(stringValue("   ")).toBeNull();
    expect(stringValue(5)).toBe("5");
    expect(stringValue(null)).toBeNull();
  });

  it("reads integers from numbers, numeric strings and booleans", () => {
    expect(intValue(4)).toBe(4);
    expect(intValue("4.0")).toBe(4);
    expect(intValue(" 3 ")).toBe(3);
    expect(intValue(true)).toBe(1);
    expect(intValue("")).toBeNull();
    expect(intValue("abc")).toBeNull();
  });

  it("reads Access-style booleans", () => {
    expect(boolValue(true)).toBe(true);
    expect(boolValue(-1)).toBe(true);
    expect(boolValue("Yes")).toBe(true);
    expect(boolValue("0")).toBe(false);
    expect(boolValue(null)).toBe(false);
  });

  it("keeps only the calendar date of AccDB timestamps", () => {
    expect(coerceISODate("2024-10-01 10:35:13")).toBe("2024-10-01");
    expect(coerceISODate("2024-10-01T23:59:00Z")).toBe("2024-10-01");
    expect(coerceISODate(new Date(Date.UTC(2025, 8, 30)))).toBe("2025-09-30");
    expect(coerceISODate("2025-02-30")).toBeNull();
    expect(coerceISODate(null)).toBeNull();
  });

  it("formats decimal columns with two places", () => {
    expect(decimalString(0)).toBe("0.00");
    expect(decimalString("3.849")).toBe("3.85");
    expect(decimalString(null)).toBeNull();
  });

  it("parses names, folder parents and report types", () => {
    expect(parseFullName("DOE, JANE Q")).toEqual({ last: "DOE", first: "JANE", middle: "Q" });
    expect(parseFullName("DOE JANE")).toEqual({ last: "DOE", first: "JANE", middle: null });
    expect(parseParentFolderID("a 2")).toBe(2);
    expect(parseParentFolderID("7")).toBe(7);
    expect(parseParentFolderID("root")).toBeNull();
    expect(reportTypeFromAccDB("Chief")).toBe("ChiefEval");
    expect(reportTypeFromAccDB("fit rep")).toBe("FitRep");
    expect(reportTypeFromAccDB("Eval")).toBe("Eval");
    expect(reportTypeFromAccDB("other")).toBe("Unknown");
  });
});

describe("importAccDBDump", () => {
  it("rejects dumps that are not user databases", () => {
    expect(() => importAccDBDump({ kind: "dte", sourceName: "NF98A_Dte.accdb", tables: {} })).toThrow(AccDBImportError);
  });

  it("maps a FITREP row onto the model", () => {
    const result = importAccDBDump(loadFixture("folder-fitrep.json"));
    expect(result.folders).toHaveLength(2);
    expect(result.evaluations).toHaveLength(1);
    const e = result.evaluations[0]!;
    expect(e.reportType).toBe("FitRep");
    expect(e.periodStart).toBe("2024-10-01");
    expect(e.periodEnd).toBe("2025-09-30");
    expect(e.dateReported).toBe("2022-10-01");
    expect(e.member.lastName).toBe("SAMPLE");
    expect(e.member.firstName).not.toBe(""); // filled from FullName
    expect(e.member.rate).toBe("LCDR");
    expect(e.command).toBe("SAMPLE TRAINING UN");
    expect(e.parentFolderID).toBe(2);
    expect(e.detInd).toBe(true);
    expect(e.periodic).toBe(false);
    expect(e.individualRecommendation).toBe("Early Promote");
    expect(e.traitScores).toEqual({
      professionalKnowledge: 4,
      equalOpportunity: 4,
      militaryBearing: 4,
      teamwork: 4,
      missionAccomplishment: 5,
      leadership: 5,
      tacticalPerformance: 0,
    });
    expect(e.reportingSenior?.rank).toBe("LT");
    expect(e.reportingSenior?.title).toBe("OIC");
  });

  it("maps a Chief row and skips NAVFIT98A's placeholder rows", () => {
    const result = importAccDBDump(loadFixture("chief-test.json"));
    expect(result.skippedReports).toBe(1);
    expect(result.messages).toContain("Skipped 1 empty/null report row(s)");
    const e = result.evaluations[0]!;
    expect(e.reportType).toBe("ChiefEval");
    expect(e.individualRecommendation).toBe("NOB");
    expect(e.periodStart).toBeNull();
    expect(e.traitScores.qualityOfWork).toBeUndefined();
    expect(e.traitScores.leadership).toBe(4);
  });

  it("produces plain JSON that round-trips unchanged", () => {
    const result = importAccDBDump(loadFixture("fitrep-roster.json"));
    expect(JSON.parse(JSON.stringify(result.evaluations))).toEqual(result.evaluations);
  });
});
