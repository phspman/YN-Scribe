import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import {
  TRAITS,
  TRAIT_ACCDB_COLUMN,
  addReportingSeniorsFrom,
  applyEvalType,
  applyReportingSeniorProfile,
  emptyReportingSenior,
  sameReportingSenior,
  duplicateEvaluation,
  formLabels,
  importAccDBDump,
  issueField,
  issuesByField,
  mergeImport,
  newDocument,
  newEvaluation,
  parseDocument,
  periodEndHint,
  serializeDocument,
  setTraitScore,
} from "../src";
import { loadFixture } from "./fixtures";

describe("applyEvalType", () => {
  it("keeps the four type flags mutually exclusive", () => {
    const e = applyEvalType(newEvaluation(), "concurrent");
    expect([e.regularFlag, e.concurrentFlag, e.nobFlag, e.opsCdrFlag]).toEqual([false, true, false, false]);
  });

  it("choosing NOB sets promotion NOB and a blank billet to NA", () => {
    const e = applyEvalType(newEvaluation({ individualRecommendation: "Promotable" }), "notObserved");
    expect(e.individualRecommendation).toBe("NOB");
    expect(e.billetSubcategory).toBe("NA");
    const keepsBillet = applyEvalType(newEvaluation({ billetSubcategory: "BASIC" }), "notObserved");
    expect(keepsBillet.billetSubcategory).toBe("BASIC");
  });

  it("does not modify the original report", () => {
    const original = newEvaluation();
    applyEvalType(original, "opsCdr");
    expect(original.regularFlag).toBe(true);
  });
});

describe("setTraitScore / duplicateEvaluation", () => {
  it("sets and clears trait marks", () => {
    let e = setTraitScore(newEvaluation(), "leadership", 4);
    expect(e.traitScores.leadership).toBe(4);
    e = setTraitScore(e, "leadership", null);
    expect("leadership" in e.traitScores).toBe(false);
  });

  it("duplicates with a new identity and an independent copy", () => {
    const original = newEvaluation({ reportID: 7, sourceDatabase: "x.accdb", isValidated: true, traitScores: { teamwork: 5 } });
    const copy = duplicateEvaluation(original);
    expect(copy.id).not.toBe(original.id);
    expect(copy.reportID).toBeNull();
    expect(copy.sourceDatabase).toBeNull();
    expect(copy.isValidated).toBe(false);
    copy.traitScores.teamwork = 1;
    expect(original.traitScores.teamwork).toBe(5);
  });
});

describe("issueField", () => {
  it("maps every validation issue id to a form field", () => {
    const source = readFileSync(fileURLToPath(new URL("../src/validation.ts", import.meta.url)), "utf8");
    const ids = new Set([...source.matchAll(/add\(\s*"([a-zA-Z0-9.]+)"/g)].map((m) => m[1]!));
    expect(ids.size).toBeGreaterThan(40);
    const unmapped = [...ids].filter((id) => issueField({ id }) == null);
    expect(unmapped).toEqual([]);
  });

  it("maps per-trait issues to that trait", () => {
    for (const trait of TRAITS) {
      const col = TRAIT_ACCDB_COLUMN[trait];
      for (const prefix of ["vocab.trait", "trait.range", "trait.missing", "nob.trait"]) {
        expect(issueField({ id: `${prefix}.${col}` })).toBe(`traits.${trait}`);
      }
    }
  });

  it("groups issues by field", () => {
    const grouped = issuesByField([
      { id: "req.lastName", severity: "error", field: "Block 1", message: "" },
      { id: "req.firstName", severity: "error", field: "Block 1", message: "" },
      { id: "made.up", severity: "warning", field: "", message: "" },
    ]);
    expect(grouped.get("member.lastName")?.length).toBe(1);
    expect(grouped.get("")?.length).toBe(1);
  });
});

describe("formLabels", () => {
  it("uses each form's block numbers", () => {
    expect(formLabels("FitRep").comments).toContain("Block 41");
    expect(formLabels("Eval").comments).toContain("Block 43");
    expect(formLabels("ChiefEval").comments).toContain("Block 40");
    expect(formLabels("Eval").qualificationsBlock).toContain("Block 44");
    expect(formLabels("FitRep").qualificationsBlock).toBeNull();
  });
});

describe("periodEndHint", () => {
  it("finds the periodic end for a grade", () => {
    const e = newEvaluation();
    e.member.rate = "LCDR";
    expect(periodEndHint(e)).toBe("OCT31");
  });
});

describe("reporting senior profiles", () => {
  it("collects each distinct reporting senior once on import", () => {
    const result = importAccDBDump(loadFixture("fitrep-roster.json"));
    const doc = mergeImport(newDocument(), result);
    expect(doc.reportingSeniors.length).toBeGreaterThan(0);
    expect(doc.reportingSeniors.length).toBeLessThan(result.evaluations.length);
    // Importing again adds no duplicates.
    expect(mergeImport(doc, result).reportingSeniors.length).toBe(doc.reportingSeniors.length);
  });

  it("skips blank reporting seniors", () => {
    expect(addReportingSeniorsFrom([], [newEvaluation()])).toEqual([]);
  });

  it("fills a report from a profile without sharing the object", () => {
    const doc = mergeImport(newDocument(), importAccDBDump(loadFixture("folder-fitrep.json")));
    const profile = doc.reportingSeniors[0]!;
    const e = applyReportingSeniorProfile(newEvaluation(), profile);
    expect(e.reportingSenior).toEqual(profile.senior);
    expect(e.reportingSenior).not.toBe(profile.senior);
  });

  it("are saved in the .ynscribe file", () => {
    const doc = mergeImport(newDocument(), importAccDBDump(loadFixture("folder-fitrep.json")));
    const reopened = parseDocument(serializeDocument(doc));
    expect(reopened.reportingSeniors).toEqual(doc.reportingSeniors);
    expect(parseDocument(JSON.stringify({ format: "navfit", version: 1 })).reportingSeniors).toEqual([]);
  });
});

describe("sameReportingSenior", () => {
  const rs = { ...emptyReportingSenior(), last: "SENIOR", first: "A", rank: "CDR", uic: "12345" };
  it("matches by SSN when both have one, so a promotion or a corrected name keeps the same senior", () => {
    const a = { ...rs, ssn: "123-45-6789" };
    expect(sameReportingSenior(a, { ...rs, rank: "CAPT", last: "SENIORR", ssn: "123456789" })).toBe(true);
    expect(sameReportingSenior(a, { ...rs, ssn: "987654321" })).toBe(false);
  });
  it("matches by name, grade and UIC when either SSN is missing", () => {
    expect(sameReportingSenior({ ...rs, ssn: "123456789" }, { ...rs, ssn: null })).toBe(true);
    expect(sameReportingSenior({ ...rs, ssn: "123456789" }, { ...rs, rank: "CAPT", ssn: null })).toBe(false);
  });
});
