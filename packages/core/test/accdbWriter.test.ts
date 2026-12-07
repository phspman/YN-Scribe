// The .accdb writer, checked by reading what it writes back with mdb-reader
// and by walking the primary-key index it builds. (During development it was
// also checked with Jackcess, which reads through the index and adds rows.)
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { Buffer } from "buffer";
import MDBReader from "mdb-reader";
import { describe, expect, it } from "vitest";
import { AccessWriteError, PAGE_SIZE, oleDate, writeAccessTables, type AccessRow } from "../src";

const SAMPLES = fileURLToPath(new URL("../../../samples/accdb/", import.meta.url));
const readSample = (name: string) => new Uint8Array(readFileSync(SAMPLES + name));
const open = (bytes: Uint8Array) => new MDBReader(Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength) as never);

const report = (i: number, extra: AccessRow = {}): AccessRow => ({
  ReportID: i,
  Parent: "Root",
  ReportType: "FitRep",
  LastName: `DOE${i}`,
  FirstName: "JOHN",
  FromDate: "2025-02-01",
  ToDate: "2026-01-31",
  Active: true,
  TAR: false,
  RSCA: 3.91,
  Comments: i % 3 === 0 ? "Long comment. ".repeat(150) : `Comment ${i}`,
  ...extra,
});
const ROOT: AccessRow = { FolderName: "Root", FolderID: 1, Parent: 0 };

/** Walks a table's first index from its root, returning [key, page, row] in index order. */
function walkIndex(bytes: Uint8Array, table: string): { keys: number[]; pointers: number[] } {
  const r = open(bytes);
  const objects = r.getTable("MSysObjects").getData({ columns: ["Name", "Id", "Type"] }) as { Name: string; Id: number; Type: number }[];
  const tdef = objects.find((o) => o.Name === table && o.Type === 1)!.Id & 0xffffff;
  const view = new DataView(bytes.buffer, bytes.byteOffset);
  // First real index definition: after the 12-byte headers, columns and names.
  const page = (n: number) => bytes.subarray(n * PAGE_SIZE, (n + 1) * PAGE_SIZE);
  const parts: Uint8Array[] = [];
  for (let n = tdef; n; n = view.getUint32(n * PAGE_SIZE + 4, true)) parts.push(parts.length ? page(n).subarray(8) : page(n));
  const t = new Uint8Array(parts.reduce((s, p) => s + p.length, 0));
  parts.reduce((at, p) => (t.set(p, at), at + p.length), 0);
  const tv = new DataView(t.buffer);
  const cols = tv.getUint16(45, true);
  const real = tv.getUint32(51, true);
  let off = 63 + real * 12 + cols * 25;
  for (let i = 0; i < cols; i++) off += 2 + tv.getUint16(off, true);
  let n = tv.getUint32(off + 38, true);
  // Down the left edge to the first leaf, then along the leaves.
  while (page(n)[0] === 0x03) n = new DataView(page(n).buffer, page(n).byteOffset).getUint32(0x1e0 + 9, false);
  const keys: number[] = [];
  const pointers: number[] = [];
  for (; n; n = view.getUint32(n * PAGE_SIZE + 16, true)) {
    const p = page(n);
    expect(p[0]).toBe(0x04);
    const used = PAGE_SIZE - 0x1e0 - new DataView(p.buffer, p.byteOffset).getUint16(2, true);
    for (let at = 0; at < used; at += 9) {
      const e = p.subarray(0x1e0 + at, 0x1e0 + at + 9);
      expect(e[0]).toBe(0x7f);
      keys.push((((e[1]! ^ 0x80) << 24) | (e[2]! << 16) | (e[3]! << 8) | e[4]!) | 0);
      pointers.push((e[5]! << 16) | (e[6]! << 8) | e[7]!);
    }
  }
  return { keys, pointers };
}

describe("writeAccessTables", () => {
  for (const template of ["NF98A_empty.accdb", "chief-test.accdb"]) {
    it(`writes rows mdb-reader reads back (${template})`, () => {
      const rows = [1, 2, 3].map((i) => report(i));
      const out = writeAccessTables(readSample(template), { Reports: rows, Folders: [ROOT] });
      expect(out.rows).toEqual({ Reports: 3, Folders: 1 });
      const r = open(out.bytes);
      const data = r.getTable("Reports").getData() as Record<string, unknown>[];
      expect(data.map((d) => d.ReportID)).toEqual([1, 2, 3]);
      const first = data[0]!;
      expect(first.LastName).toBe("DOE1");
      expect(first.Active).toBe(true);
      expect(first.TAR).toBe(false);
      expect(first.RSCA).toBe("3.91");
      expect((first.FromDate as Date).toISOString()).toBe("2025-02-01T00:00:00.000Z");
      expect(first.Comments).toBe("Comment 1");
      expect(data[2]!.Comments).toBe("Long comment. ".repeat(150));
      expect(first.Qualifications).toBeNull();
      expect(r.getTable("Folders").getData()).toHaveLength(1);
      // The other table is untouched.
      expect(r.getTable("Summary").rowCount).toBe(open(readSample(template)).getTable("Summary").rowCount);
    });
  }

  it("builds a two-level index past one index page, and the free page map past 512 pages", () => {
    const rows = Array.from({ length: 1000 }, (_, i) => report(1000 - i, { LastName: `N${i}` }));
    const out = writeAccessTables(readSample("NF98A_empty.accdb"), { Reports: rows, Folders: [ROOT] });
    expect(out.bytes.length / PAGE_SIZE).toBeGreaterThan(512);
    expect(open(out.bytes).getTable("Reports").rowCount).toBe(1000);
    const { keys } = walkIndex(out.bytes, "Reports");
    expect(keys).toEqual(Array.from({ length: 1000 }, (_, i) => i + 1));
  });

  it("points each index entry at its row", () => {
    const out = writeAccessTables(readSample("NF98A_empty.accdb"), { Reports: [report(7), report(3)], Folders: [ROOT] });
    const { keys, pointers } = walkIndex(out.bytes, "Reports");
    expect(keys).toEqual([3, 7]);
    const r = open(out.bytes).getTable("Reports").getData({ columns: ["ReportID"] }) as { ReportID: number }[];
    expect(r.map((x) => x.ReportID)).toEqual([7, 3]); // physical order
    expect(new Set(pointers).size).toBe(1); // both on one data page
  });

  it("refuses values that don't fit", () => {
    const tpl = readSample("NF98A_empty.accdb");
    expect(() => writeAccessTables(tpl, { Reports: [report(1, { MI: "TOO LONG" })] })).toThrow(AccessWriteError);
    expect(() => writeAccessTables(tpl, { Reports: [report(1, { NoSuchColumn: "x" })] })).toThrow(/no column NoSuchColumn/);
    expect(() => writeAccessTables(tpl, { Nope: [] })).toThrow(/no table Nope/);
  });

  it("stores text that isn't Latin-1 uncompressed", () => {
    const out = writeAccessTables(readSample("NF98A_empty.accdb"), { Reports: [report(1, { Comments: "Sailor’s “best” • 100%" })], Folders: [ROOT] });
    expect(open(out.bytes).getTable("Reports").getData()[0]!.Comments).toBe("Sailor’s “best” • 100%");
  });

  it("converts dates to OLE days", () => {
    expect(oleDate("1899-12-31")).toBe(1);
    expect(oleDate("2026-01-31T12:00")).toBe(46053.5);
  });
});
