import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { PDFDict, PDFDocument, PDFName, StandardFonts } from "pdf-lib";
import { describe, expect, it } from "vitest";
import {
  addressLines,
  commentsPitch,
  formatSSN,
  importAccDBDump,
  memberTraitAverage,
  newEvaluation,
  renderEvaluationPdf,
  renderEvaluationsPdf,
  summaryGroupStats,
  traitsForReportType,
  wrapText,
  type Evaluation,
  type FormTemplates,
  type ReportType,
} from "../src";
import { FIXTURE_FILES, loadFixture } from "./fixtures";

const formsDir = fileURLToPath(new URL("../forms/", import.meta.url));
const templates: FormTemplates = {
  fitrep: readFileSync(formsDir + "fitrep.pdf"),
  eval: readFileSync(formsDir + "eval.pdf"),
  chiefeval: readFileSync(formsDir + "chiefeval.pdf"),
};

/** The system's Courier New (Windows or macOS), when this machine has one. */
const courierNewPath = ["C:/Windows/Fonts/cour.ttf", "/System/Library/Fonts/Supplemental/Courier New.ttf", "/Library/Fonts/Courier New.ttf"].find((p) => existsSync(p));
const courierNew = courierNewPath ? readFileSync(courierNewPath) : null;

/** BaseFont names of every font in a rendered PDF. */
async function fontNames(bytes: Uint8Array): Promise<string[]> {
  const doc = await PDFDocument.load(bytes);
  const names = new Set<string>();
  for (const [, obj] of doc.context.enumerateIndirectObjects()) {
    if (obj instanceof PDFDict && obj.get(PDFName.of("Type")) === PDFName.of("Font")) {
      const base = obj.get(PDFName.of("BaseFont"));
      if (base instanceof PDFName) names.add(base.decodeText().replace(/^[A-Z]{6}\+/, ""));
    }
  }
  return [...names].sort();
}

/** Set YNSCRIBE_PDF_OUT to a folder to keep the rendered PDFs for a visual check. */
const outDir = process.env.YNSCRIBE_PDF_OUT;
function keep(name: string, bytes: Uint8Array) {
  if (!outDir) return;
  mkdirSync(outDir, { recursive: true });
  writeFileSync(`${outDir}/${name}.pdf`, bytes);
}

const LOREM =
  "Sailor of the Quarter. Led a 12-person division through a demanding deployment workup, qualifying every watchstander ahead of schedule. Directly responsible for 100% inspection pass rate. ";

/** A made-up report with every printed field filled, for layout checks. */
function sampleReport(reportType: ReportType, overrides: Partial<Evaluation> = {}): Evaluation {
  const traits = traitsForReportType(reportType);
  const scores = Object.fromEntries(traits.map((t, i) => [t, [5, 4, 3, 2, 1, 0, 5][i]!]));
  return newEvaluation({
    reportType,
    member: {
      dodId: "",
      lastName: "SAMPLE",
      firstName: "JORDAN",
      middleInitial: "Q",
      suffix: "JR",
      rate: reportType === "FitRep" ? "LCDR" : reportType === "Eval" ? "BM1" : "BMC",
      designator: reportType === "FitRep" ? "1110" : null,
      social: "123456789",
      uic: "12345",
      warfareQuals: null,
      atType: "TAR",
    },
    reportingSenior: {
      last: "SENIOR",
      first: "A",
      middleInitial: "B",
      rank: "CAPT",
      desig: "1110",
      title: "COMMANDING OFFICER",
      uic: "54321",
      ssn: "987654321",
      address: null,
      address1: "COMMANDING OFFICER",
      address2: "USS EXAMPLE (DDG 999)",
      city: "FPO",
      state: "AE",
      zipCode: "09999-1234",
      phone: "555-123-4567",
      dsn: "315-555-1234",
    },
    command: "USS EXAMPLE (DDG 999)",
    promotionStatus: "REGULAR",
    dateReported: "2023-06-15",
    periodStart: "2024-11-01",
    periodEnd: "2025-10-31",
    periodic: true,
    regularFlag: true,
    physicalReadiness: "P",
    billetSubcategory: "NA",
    commandEmploymentAchievements: "Completed COMPTUEX and a seven-month deployment to 5th and 6th Fleets. " + LOREM,
    primaryDutyAbbrev: "DIVO",
    primaryCollateralDuties: "DIVISION OFFICER, 24 SAILORS, $2.1M EQUIPMENT; COLLATERAL: SAFETY OFFICER, DRUG AND ALCOHOL PROGRAM ADVISOR; WATCH: OOD UNDERWAY, TAO.",
    dateCounseled: "25APR15",
    counselor: "SENIOR, A B",
    traitScores: scores,
    primaryRecommendation: "DEPT HEAD",
    secondaryRecommendation: "XO",
    comments: Array.from({ length: 5 }, (_, i) => `- ${i + 1}. ${LOREM}`).join("\n"),
    commentsPitch: "10 POINT",
    qualifications: "Surface Warfare Qualified; Bachelor of Science, Systems Engineering; Navy and Marine Corps Achievement Medal (2).",
    individualRecommendation: "Must Promote",
    summarySP: "0",
    summaryProg: "0",
    summaryProm: "1",
    summaryMP: "2",
    summaryEP: "1",
    summaryRank: 2,
    rsca: "3.85",
    rater: "CHIEF, R A, BMC",
    raterDate: "2025-10-20",
    seniorRater: "OFFICER, S R, LT",
    seniorRaterDate: "2025-10-22",
    retentionYes: true,
    statementNo: true,
    rrsLastName: "REGULAR",
    rrsFirstInitial: "R",
    rrsMiddleInitial: "S",
    rrsGrade: "CDR",
    rrsCommand: "USS OTHER (DDG 998)",
    rrsUIC: "11111",
    ...overrides,
  });
}

async function pageText(bytes: Uint8Array): Promise<number> {
  const doc = await PDFDocument.load(bytes);
  return doc.getPageCount();
}

describe("renderEvaluationPdf", () => {
  for (const type of ["FitRep", "Eval", "ChiefEval"] as const) {
    it(`fills a ${type} with every block`, async () => {
      // CHIEFEVAL block 40 holds about seven lines; the other forms' comment blocks hold 16–18.
      const e = sampleReport(type, type === "ChiefEval" ? { comments: `${LOREM}\n${LOREM}` } : {});
      const { bytes, overflow } = await renderEvaluationPdf(e, templates, { summaryGroup: { size: 4, average: 3.62 } });
      keep(`sample-${type}`, bytes);
      expect(await pageText(bytes)).toBe(2);
      expect(overflow).toEqual([]);
      const doc = await PDFDocument.load(bytes);
      expect(doc.getTitle()).toBe(`${type === "FitRep" ? "FITREP" : type === "Eval" ? "EVAL" : "CHIEFEVAL"} SAMPLE, JORDAN Q JR`);
    });
  }

  it("reports blocks that overflow instead of failing", async () => {
    const e = sampleReport("FitRep", { comments: LOREM.repeat(40), commentsPitch: "12 POINT" });
    const { overflow } = await renderEvaluationPdf(e, templates);
    expect(overflow).toEqual(["Block 41 (comments)"]);
  });

  it("refuses reports of unknown type, missing templates and empty batches", async () => {
    await expect(renderEvaluationsPdf([], templates)).rejects.toThrow(/no reports/);
    await expect(renderEvaluationPdf(sampleReport("Unknown"), templates)).rejects.toThrow(/form type/);
    await expect(renderEvaluationPdf(sampleReport("Eval"), { fitrep: templates.fitrep })).rejects.toThrow(/eval form template/);
  });

  it("prints text outside WinAnsi without throwing", async () => {
    const e = sampleReport("Eval", { comments: "Curly “quotes”, an em—dash, a tab\there, and an emoji 🚢." });
    const { bytes } = await renderEvaluationPdf(e, templates);
    expect(bytes.length).toBeGreaterThan(1000);
  });

  it("renders every imported fixture report", async () => {
    for (const file of FIXTURE_FILES) {
      const { evaluations } = importAccDBDump(loadFixture(file));
      const printable = evaluations.filter((e) => e.reportType !== "Unknown");
      if (printable.length === 0) continue;
      const { bytes } = await renderEvaluationsPdf(printable, templates, (e) => ({ maskSSN: true, summaryGroup: summaryGroupStats(e, printable) }));
      keep(`fixture-${file.replace(/\.json$/, "")}`, bytes);
      expect(await pageText(bytes)).toBe(printable.length * 2);
    }
  });
});

describe("helpers", () => {
  it("formats and masks SSNs", () => {
    expect(formatSSN("123456789")).toBe("123-45-6789");
    expect(formatSSN("123-45-6789", true)).toBe("***-**-6789");
    expect(formatSSN("  ")).toBe("");
    expect(formatSSN("12-34")).toBe("12-34");
  });

  it("wraps on words, keeps line breaks and splits long words", async () => {
    const doc = await PDFDocument.create();
    const font = await doc.embedFont(StandardFonts.Courier);
    // Courier 10pt is 6pt per character: 60pt holds 10 characters.
    expect(wrapText("one two three four", font, 10, 60)).toEqual(["one two", "three four"]);
    expect(wrapText("a\n\nb", font, 10, 60)).toEqual(["a", "", "b"]);
    expect(wrapText("abcdefghijklmnop", font, 10, 60)).toEqual(["abcdefghij", "klmnop"]);
    expect(wrapText("aaa bbb", font, 10, 60, 18)).toEqual(["aaa", "bbb"]);
  });

  it("builds address lines from parts or the legacy one-field address", () => {
    const rs = sampleReport("FitRep").reportingSenior!;
    expect(addressLines(rs)).toEqual(["COMMANDING OFFICER", "USS EXAMPLE (DDG 999)", "FPO, AE 09999-1234", "Phone: 555-123-4567", "DSN: 315-555-1234"]);
    expect(addressLines({ ...rs, address1: null, address2: null, address: "LINE 1\r\nLINE 2" }, false)).toEqual(["LINE 1", "LINE 2"]);
  });

  it("averages graded traits and summary groups", () => {
    const a = sampleReport("FitRep"); // 5,4,3,2,1,NOB,5 → 20/6
    expect(memberTraitAverage(a)).toBeCloseTo(20 / 6);
    const b = sampleReport("FitRep", { traitScores: { professionalKnowledge: 4, leadership: 4 } });
    const otherGrade = sampleReport("FitRep", { member: { ...a.member, rate: "LT" } });
    const nob = sampleReport("FitRep", { nobFlag: true, traitScores: {} });
    // NOB reports are in no summary group, so they don't count and print no group size or average.
    // The average is every graded mark summed over the number of graded marks (exhibit 1-7).
    const stats = summaryGroupStats(a, [a, b, otherGrade, nob])!;
    expect(stats.size).toBe(2);
    expect(stats.average).toBeCloseTo((20 + 4 + 4) / (6 + 2));
    expect(summaryGroupStats(nob, [a, b, otherGrade, nob])).toBeNull();
  });
});

describe("fonts", () => {
  it("print values in the standard Courier when given no Courier New", async () => {
    const { bytes } = await renderEvaluationPdf(sampleReport("FitRep"), templates);
    expect(await fontNames(bytes)).toContain("Courier");
  });

  it.skipIf(!courierNew)("print values in Courier New, embedded once for every report, when given it", async () => {
    const e = sampleReport("FitRep");
    const { bytes, overflow } = await renderEvaluationsPdf([e, sampleReport("Eval")], templates, () => ({}), { courierNew });
    keep("courier-new", bytes);
    expect(overflow).toEqual([]);
    const names = await fontNames(bytes);
    // One subset (pdf-lib tags its name, e.g. CourierNewPSMT-6660) for both reports.
    expect(names.filter((n) => n.startsWith("CourierNew"))).toEqual([expect.stringMatching(/^CourierNewPSMT\b/)]);
    expect(names).not.toContain("Courier");
    // Subset: far smaller than embedding the whole 680 KB font.
    expect(bytes.length).toBeLessThan((await renderEvaluationsPdf([e, sampleReport("Eval")], templates)).bytes.length + 150_000);
  });

  it.skipIf(!courierNew)("fit the same 18 lines of 92 characters in Courier New", async () => {
    const lineOf92 = "x".repeat(91) + ".";
    const fits = sampleReport("FitRep", { comments: Array.from({ length: 18 }, () => lineOf92).join("\n") });
    expect((await renderEvaluationPdf(fits, templates, {}, { courierNew })).overflow).toEqual([]);
    const tooLong = sampleReport("FitRep", { comments: Array.from({ length: 19 }, () => lineOf92).join("\n") });
    expect((await renderEvaluationPdf(tooLong, templates, {}, { courierNew })).overflow).toEqual(["Block 41 (comments)"]);
  });
});

describe("comments", () => {
  it("set 92 columns at 10 POINT (the default) and 77 at 12 POINT", () => {
    expect(commentsPitch(null)).toEqual({ size: 10, columns: 92 });
    expect(commentsPitch("10 POINT")).toEqual({ size: 10, columns: 92 });
    expect(commentsPitch("12 POINT")).toEqual({ size: 12, columns: 77 });
  });

  it("fit NAVFIT98A's 18 lines of 92 characters on a FITREP", async () => {
    const lineOf92 = "x".repeat(91) + ".";
    const e = sampleReport("FitRep", { comments: Array.from({ length: 18 }, () => lineOf92).join("\n") });
    expect((await renderEvaluationPdf(e, templates)).overflow).toEqual([]);
    const tooLong = sampleReport("FitRep", { comments: Array.from({ length: 19 }, () => lineOf92).join("\n") });
    expect((await renderEvaluationPdf(tooLong, templates)).overflow).toEqual(["Block 41 (comments)"]);
  });

  it("fit every report NAVFIT98A printed in the fixtures", async () => {
    for (const file of FIXTURE_FILES) {
      for (const e of importAccDBDump(loadFixture(file)).evaluations.filter((x) => x.reportType !== "Unknown")) {
        expect((await renderEvaluationPdf(e, templates)).overflow, `${file} report ${e.reportID}`).toEqual([]);
      }
    }
  });
});
