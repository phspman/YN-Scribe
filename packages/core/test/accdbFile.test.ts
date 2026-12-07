// Reads the real NAVFIT98A .accdb samples in JavaScript and checks the result
// matches the Python dumps the Swift app was built against.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { AccDBImportError, importAccDBDump, readAccDBFile, validateEvaluation, type Evaluation } from "../src";
import { loadFixture, loadGolden } from "./fixtures";

const SAMPLES = fileURLToPath(new URL("../../../samples/accdb/", import.meta.url));
const readSample = (name: string) => new Uint8Array(readFileSync(SAMPLES + name));

const PAIRS: [accdb: string, json: string][] = [
  ["folder-fitrep.accdb", "folder-fitrep.json"],
  ["fitrep-roster.accdb", "fitrep-roster.json"],
  ["placeholder-row.accdb", "placeholder-row.json"],
  ["fitrep-roster-converted.accdb", "fitrep-roster-converted.json"],
  ["chief-test.accdb", "chief-test.json"],
];

/** Drops the fields that differ on every import (fresh id and timestamp). */
const comparable = ({ id: _id, createdAt: _c, sourceDatabase: _s, ...rest }: Evaluation) => rest;
/** mdb-reader returns rows in physical order; the Python dump returned them sorted. */
const byReportID = (list: Evaluation[]) =>
  [...list].sort((a, b) => (a.reportID ?? -1) - (b.reportID ?? -1)).map(comparable);

/**
 * Known bug in the Python dumps (access-parser): in Access's compressed-Unicode
 * text, a character outside Latin-1 (’ “ ” • …) comes out as its low byte plus
 * a space, so "ship’s" became "ship\x19 s". mdb-reader decodes these correctly.
 * Reduce both sides the same way (wide characters to their low byte, then drop
 * control characters, non-ASCII and spacing); every other character must
 * still match exactly.
 */
const asciiOnly = (value: unknown): unknown => {
  if (typeof value === "string") {
    return [...value]
      .map((c) => String.fromCharCode(c.charCodeAt(0) & 0xff))
      .join("")
      .replace(/[^\x21-\x7e]/g, "");
  }
  if (Array.isArray(value)) return value.map(asciiOnly);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, asciiOnly(v)]));
  }
  return value;
};

describe.each(PAIRS)("readAccDBFile(%s)", (accdb, json) => {
  const fromFile = readAccDBFile(readSample(accdb), accdb);
  const fromDump = importAccDBDump(loadFixture(json));

  it("reads the same reports, folders and profiles as the Python dump", () => {
    expect(fromFile.gaps).toEqual([]);
    expect(fromFile.skippedReports).toBe(fromDump.skippedReports);
    expect(fromFile.folders.map((f) => ({ ...f, sourceDatabase: null }))).toEqual(
      fromDump.folders.map((f) => ({ ...f, sourceDatabase: null })),
    );
    expect(fromFile.summaryProfiles.length).toBe(fromDump.summaryProfiles.length);
    expect(asciiOnly(byReportID(fromFile.evaluations))).toEqual(asciiOnly(byReportID(fromDump.evaluations)));
  });

  it("validates the same way the first Swift app does", () => {
    const golden = loadGolden()[json]!;
    const actual = fromFile.evaluations
      .map((e) => ({
        reportID: e.reportID ?? -1,
        lastName: e.member.lastName,
        issues: validateEvaluation(e)
          .issues.map((i) => `${i.severity}:${i.id}`)
          .filter((i) => i !== "error:period.missing")
          .sort(),
      }))
      .sort((a, b) => a.reportID - b.reportID || a.lastName.localeCompare(b.lastName));
    expect(actual).toEqual(golden.reports);
  });
});

describe("text decoding", () => {
  it("keeps curly quotes, apostrophes and bullets that the Python dump garbled", () => {
    const result = readAccDBFile(readSample("fitrep-roster.accdb"), "fitrep-roster.accdb");
    const comments = result.evaluations.map((e) => e.comments ?? "").join("\n");
    expect(comments).toContain("ship\u2019s");
    expect(comments).toMatch(/\u201c[^\u201d]+\u201d/);
    expect(comments).not.toMatch(/[\u0000-\u0008\u000e-\u001f]/);
  });
});

describe("readAccDBFile errors", () => {
  it("explains when given the DTE lookup database", () => {
    expect(() => readAccDBFile(readSample("NF98A_Dte.accdb"), "NF98A_Dte.accdb")).toThrow(/lookup database/);
  });

  it("explains when given something that is not an Access file", () => {
    expect(() => readAccDBFile(new TextEncoder().encode("not a database"), "notes.txt")).toThrow(AccDBImportError);
  });

  it("reads an empty NAVFIT98A database", () => {
    const result = readAccDBFile(readSample("NF98A_empty.accdb"), "NF98A_empty.accdb");
    expect(result.evaluations).toEqual([]);
    expect(result.folders.length).toBe(1);
  });
});
