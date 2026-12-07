// Exporting to NAVFIT98A: every sample database, imported, exported and
// imported again, gives the same reports.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { gunzipSync } from "node:zlib";
import { describe, expect, it } from "vitest";
import { combinedName, emptyReportingSenior, exportAccDB, newEvaluation, readAccDBFile, type Evaluation } from "../src";

const SAMPLES = fileURLToPath(new URL("../../../samples/accdb/", import.meta.url));
const readSample = (name: string) => new Uint8Array(readFileSync(SAMPLES + name));
/** The template the app ships (tools/accdb_export/make_template.sh). */
const TEMPLATE = new Uint8Array(gunzipSync(readFileSync(fileURLToPath(new URL("../forms/navfit98a-empty.accdb.gz", import.meta.url)))));

/** What the round trip can't keep: identity, where it came from, and its place in the old file. */
const comparable = ({ id: _i, createdAt: _c, sourceDatabase: _s, reportID: _r, parentFolderID: _p, ...rest }: Evaluation) => rest;

describe("exportAccDB", () => {
  for (const name of [
    "folder-fitrep.accdb",
    "fitrep-roster.accdb",
    "fitrep-roster-converted.accdb",
    "placeholder-row.accdb",
    "chief-test.accdb",
  ]) {
    it(`round-trips ${name}`, () => {
      const imported = readAccDBFile(readSample(name), name);
      const out = exportAccDB(imported, TEMPLATE);
      expect(out.reports).toBe(imported.evaluations.length);
      const again = readAccDBFile(out.bytes, "export.accdb");
      expect(again.evaluations.map(comparable)).toEqual(imported.evaluations.map(comparable));
      // Folders survive by name and nesting.
      const names = (r: typeof imported) => r.folders.map((f) => f.folderName).sort();
      expect(names(again)).toEqual(names(imported));
    });
  }

  it("keeps each report in its folder", () => {
    const imported = readAccDBFile(readSample("folder-fitrep.accdb"), "a.accdb");
    const again = readAccDBFile(exportAccDB(imported, TEMPLATE).bytes, "b.accdb");
    const folderName = (r: typeof imported, e: Evaluation) => r.folders.find((f) => f.folderID === e.parentFolderID)?.folderName;
    expect(again.evaluations.map((e) => folderName(again, e))).toEqual(imported.evaluations.map((e) => folderName(imported, e)));
  });

  it("puts reports made in YN Scribe in Root, and shortens text that doesn't fit", () => {
    const e = newEvaluation({ reportType: "Eval", comments: "Line one\nLine two" });
    e.member.lastName = "VERYLONGLASTNAMETHATKEEPSGOINGANDGOING";
    e.member.firstName = "JO";
    const out = exportAccDB({ evaluations: [e], folders: [] }, TEMPLATE);
    const again = readAccDBFile(out.bytes, "x.accdb");
    expect(again.folders.map((f) => f.folderName)).toEqual(["Root"]);
    expect(again.evaluations[0]!.comments).toBe("Line one\r\nLine two");
    expect(again.evaluations[0]!.member.lastName).toHaveLength(27);
    expect(out.notes.join(" ")).toMatch(/LastName shortened to 27/);
  });

  it("ships a template with NAVFIT98A's tables and no reports", () => {
    const empty = readAccDBFile(TEMPLATE, "template.accdb");
    expect(empty.evaluations).toEqual([]);
    expect(empty.folders.map((f) => f.folderName)).toEqual(["Root"]);
  });

  it("writes SSNs and phone numbers as digits, as NAVFIT98A keeps them", () => {
    const e = newEvaluation();
    e.member.lastName = "DOE";
    e.member.social = "000-12-3456";
    e.reportingSenior = { ...emptyReportingSenior(), last: "ROE", rank: "CDR", ssn: "000 98 7654", phone: "(555) 010-0100", zipCode: "23511-1234" };
    const out = exportAccDB({ evaluations: [e], folders: [] }, TEMPLATE);
    expect(out.notes).toEqual([]);
    const again = readAccDBFile(out.bytes, "x.accdb").evaluations[0]!;
    expect([again.member.social, again.reportingSenior?.ssn, again.reportingSenior?.phone, again.reportingSenior?.zipCode]).toEqual(["000123456", "000987654", "5550100100", "235111234"]);
  });

  it("names people the way NAVFIT98A does", () => {
    expect(combinedName("DOE", "JOHN", "Q")).toBe("DOE, JOHN Q");
    expect(combinedName("DOE", null, null)).toBe("DOE");
    expect(combinedName(null, null, null)).toBeNull();
  });
});
