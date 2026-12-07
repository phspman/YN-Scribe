import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { parseDocument, validateEvaluation, type ReportType } from "../src";

// samples/ynscribe/Example.ynscribe, made by tools/example_db/make_example.sh.
const EXAMPLE = fileURLToPath(new URL("../../../samples/ynscribe/Example.ynscribe", import.meta.url));
const doc = parseDocument(readFileSync(EXAMPLE, "utf8"));
const draftsFolder = doc.folders.find((f) => f.folderName === "Drafts")!.folderID;
const finished = doc.evaluations.filter((e) => e.parentFolderID !== draftsFolder);
const drafts = doc.evaluations.filter((e) => e.parentFolderID === draftsFolder);

describe("example database", () => {
  it("has every form, reporting senior and folder", () => {
    const types = new Set<ReportType>(doc.evaluations.map((e) => e.reportType));
    expect([...types].sort()).toEqual(["ChiefEval", "Eval", "FitRep"]);
    expect(doc.reportingSeniors).toHaveLength(2);
    for (const e of doc.evaluations) {
      expect(doc.folders.some((f) => f.folderID === e.parentFolderID)).toBe(true);
    }
  });

  it("finished reports have no validation errors", () => {
    for (const e of finished) {
      const errors = validateEvaluation(e).errors.map((i) => i.id);
      expect(errors, `${e.member.rate} ${e.member.lastName}`).toEqual([]);
    }
  });

  it("the draft shows validation errors", () => {
    expect(drafts.length).toBeGreaterThan(0);
    for (const e of drafts) expect(validateEvaluation(e).isValid).toBe(false);
  });

  it("uses only fictional SSNs", () => {
    for (const e of doc.evaluations) {
      for (const ssn of [e.member.social, e.reportingSenior?.ssn]) {
        if (ssn) expect(ssn).toMatch(/^000-/);
      }
    }
  });
});
