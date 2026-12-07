// Checks the TypeScript port against the first Swift app: same fixtures in,
// same reports and the same validation issues out. Regenerate the golden file
// with tools/swift_parity/run.sh after changing the Swift rules.
import { describe, expect, it } from "vitest";
import { importAccDBDump, validateEvaluation } from "../src";
import { FIXTURE_FILES, loadFixture, loadGolden } from "./fixtures";

const golden = loadGolden();

describe.each(FIXTURE_FILES)("parity with the Swift app: %s", (file) => {
  const result = importAccDBDump(loadFixture(file));
  const expected = golden[file]!;

  it("imports the same number of reports", () => {
    expect(result.evaluations.length).toBe(expected.imported);
    expect(result.skippedReports).toBe(expected.skipped);
  });

  it("reports the same validation issues for every report", () => {
    const actual = result.evaluations
      .map((e) => {
        const issues = validateEvaluation(e).issues.map((i) => `${i.severity}:${i.id}`);
        // The Swift app treats a missing period date as "today"; the web core reports it instead.
        const missingDates = e.periodStart == null || e.periodEnd == null;
        expect(issues.includes("error:period.missing")).toBe(missingDates);
        return {
          reportID: e.reportID ?? -1,
          lastName: e.member.lastName,
          issues: issues.filter((i) => i !== "error:period.missing").sort(),
        };
      })
      .sort((a, b) => a.reportID - b.reportID || a.lastName.localeCompare(b.lastName));
    expect(actual).toEqual(expected.reports);
  });
});
