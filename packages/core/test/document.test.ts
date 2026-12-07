import { describe, expect, it } from "vitest";
import {
  YNScribeDocumentError,
  importAccDBDump,
  mergeImport,
  newDocument,
  newEvaluation,
  parseDocument,
  serializeDocument,
} from "../src";
import { loadFixture } from "./fixtures";

describe(".ynscribe documents", () => {
  it("round-trips through save and open", () => {
    const doc = mergeImport(newDocument(), importAccDBDump(loadFixture("fitrep-roster.json")));
    const text = serializeDocument(doc, new Date("2026-12-06T12:00:00Z"));
    const reopened = parseDocument(text);
    expect(reopened.savedAt).toBe("2026-12-06T12:00:00.000Z");
    expect(reopened.evaluations).toEqual(doc.evaluations);
    expect(reopened.folders).toEqual(doc.folders);
    expect(reopened.imports).toEqual(doc.imports);
  });

  it("fills in fields missing from older files", () => {
    const e = newEvaluation({ comments: "kept" });
    const stripped: Record<string, unknown> = { ...e, member: { lastName: "DOE" } };
    delete stripped.rsca;
    delete stripped.traitScores;
    const doc = parseDocument(JSON.stringify({ format: "navfit", version: 1, evaluations: [stripped] }));
    const back = doc.evaluations[0]!;
    expect(back.comments).toBe("kept");
    expect(back.rsca).toBeNull();
    expect(back.traitScores).toEqual({});
    expect(back.member.lastName).toBe("DOE");
    expect(back.member.rate).toBe("");
    expect(back.id).toBe(e.id);
  });

  it("keeps a reporting senior's choice to group enlisted across UICs, off for older files", () => {
    const doc = mergeImport(newDocument(), importAccDBDump(loadFixture("fitrep-roster.json")));
    expect(doc.reportingSeniors.length).toBeGreaterThan(0);
    expect(doc.reportingSeniors.every((p) => p.groupEnlistedAcrossUICs === false)).toBe(true);
    const on = { ...doc, reportingSeniors: doc.reportingSeniors.map((p, i) => ({ ...p, groupEnlistedAcrossUICs: i === 0 })) };
    expect(parseDocument(serializeDocument(on)).reportingSeniors).toEqual(on.reportingSeniors);

    const older = JSON.stringify({ format: "navfit", version: 1, reportingSeniors: [{ id: "rs1", senior: { last: "SENIOR" } }] });
    expect(parseDocument(older).reportingSeniors[0]!.groupEnlistedAcrossUICs).toBe(false);
  });

  it("rejects files that are not YN Scribe files", () => {
    expect(() => parseDocument("not json")).toThrow(YNScribeDocumentError);
    expect(() => parseDocument(JSON.stringify({ hello: "world" }))).toThrow(/not a YN Scribe file/);
  });

  it("refuses files from a newer version instead of losing data", () => {
    expect(() => parseDocument(JSON.stringify({ format: "navfit", version: 99 }))).toThrow(/newer version/);
  });

  it("replaces an earlier import of the same file but keeps other sources", () => {
    const roster = importAccDBDump(loadFixture("fitrep-roster.json"));
    const sample = importAccDBDump(loadFixture("folder-fitrep.json"));
    let doc = mergeImport(newDocument(), roster);
    doc = mergeImport(doc, sample);
    doc = mergeImport(doc, importAccDBDump(loadFixture("fitrep-roster.json")));
    expect(doc.evaluations.length).toBe(roster.evaluations.length + sample.evaluations.length);
    expect(doc.imports.map((i) => i.sourceName)).toEqual([roster.sourceName, sample.sourceName, roster.sourceName]);

    const both = mergeImport(doc, roster, { replaceExistingFromSameSource: false });
    expect(both.evaluations.length).toBe(doc.evaluations.length + roster.evaluations.length);
  });

  it("opens files saved before the rename and saves them in the current format", () => {
    const old = parseDocument(JSON.stringify({ format: "navfit", version: 1, evaluations: [] }));
    expect(old.format).toBe("ynscribe");
    expect(JSON.parse(serializeDocument(old)).format).toBe("ynscribe");
  });
});
