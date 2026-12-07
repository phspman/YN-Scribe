// Writes rows into the tables of an Access 2007+ (.accdb, ACE) database that
// already exists, such as an empty NAVFIT98A database. Pure TypeScript on
// Uint8Array, so it runs in the browser.
//
// What it does to each table it is given:
// - drops the rows the template has (their data and index pages go back to
//   the database's free pages);
// - writes the new rows on fresh data pages, with long text (memo) on LVAL pages;
// - rebuilds the table's index as leaf pages, plus a node page when one leaf
//   isn't enough;
// - updates the table's usage maps, the database's free page map (page 1),
//   and the row count, autonumber and index pointers in the table definition.
//
// The page layouts follow the Jet4/ACE notes in mdbtools' HACKING.md and what
// Access itself wrote in the NAVFIT98A sample databases. Only the column
// types and indexes NAVFIT98A uses are supported; anything else throws.

export const PAGE_SIZE = 4096;

/** A value to write. Dates are ISO strings ("2026-01-31" or "2026-01-31T13:45:00"), read as wall-clock time. */
export type AccessValue = string | number | boolean | null | undefined;
export type AccessRow = Record<string, AccessValue>;

export class AccessWriteError extends Error {}

// MARK: - Column types (Jet4)

const T_BOOL = 0x01;
const T_BYTE = 0x02;
const T_INT = 0x03;
const T_LONG = 0x04;
const T_MONEY = 0x05;
const T_FLOAT = 0x06;
const T_DOUBLE = 0x07;
const T_DATETIME = 0x08;
const T_TEXT = 0x0a;
const T_MEMO = 0x0c;
const T_NUMERIC = 0x10;

const FIXED_FLAG = 0x01;
const COMPRESSED_UNICODE = 0x01;

const MAX_ROWS_PER_PAGE = 255;
const DATA_PAGE_HEADER = 14;
const LVAL_ROW_MAX = PAGE_SIZE - DATA_PAGE_HEADER - 2;
/** Room for data in one row of a multi-page long value: the row also starts with the next row's pointer. */
const LVAL_CHAIN_PIECE = LVAL_ROW_MAX - 4;
/** Long values up to this many bytes stay in the row. */
const MAX_INLINE_LONG_VALUE = 64;
/** Access stores memo text longer than this uncompressed (HACKING.md). */
const MAX_COMPRESSED_MEMO_CHARS = 1024;

const INDEX_ENTRY_START = 0x1e0;
const INDEX_MASK_START = 0x1b;
const USAGE_MAP_ROW = 69;
const INLINE_MAP_PAGES = (USAGE_MAP_ROW - 5) * 8;
const REFERENCE_MAP_PAGES = (PAGE_SIZE - 4) * 8;
const MAX_REFERENCE_MAP_PAGES = (USAGE_MAP_ROW - 1) / 4;

/** How long to keep a data page on the table's free-space map: room for at least this much more. */
const FREE_SPACE_LISTED = 128;

interface Column {
  name: string;
  type: number;
  number: number;
  varIndex: number;
  flags: number;
  miscFlags: number;
  fixedOffset: number;
  size: number;
  precision: number;
  scale: number;
}

interface RealIndex {
  /** Offset of its 52-byte definition in the table definition. */
  offset: number;
  /** Offset of its 12-byte header (entry count). */
  headerOffset: number;
  columns: { column: Column; ascending: boolean }[];
  usageMap: number;
  firstPage: number;
}

interface TableDef {
  name: string;
  pages: number[];
  bytes: Uint8Array;
  maxColumns: number;
  columns: Column[];
  usedPagesMap: number;
  freePagesMap: number;
  indexes: RealIndex[];
}

// MARK: - Little helpers

const u16 = (b: Uint8Array, o: number) => b[o]! | (b[o + 1]! << 8);
const u32 = (b: Uint8Array, o: number) => (b[o]! | (b[o + 1]! << 8) | (b[o + 2]! << 16) | (b[o + 3]! << 24)) >>> 0;
const put16 = (b: Uint8Array, o: number, v: number) => {
  b[o] = v & 0xff;
  b[o + 1] = (v >>> 8) & 0xff;
};
const put32 = (b: Uint8Array, o: number, v: number) => {
  b[o] = v & 0xff;
  b[o + 1] = (v >>> 8) & 0xff;
  b[o + 2] = (v >>> 16) & 0xff;
  b[o + 3] = (v >>> 24) & 0xff;
};
const ucs2 = (b: Uint8Array, start: number, length: number) => {
  let s = "";
  for (let i = 0; i + 1 < length; i += 2) s += String.fromCharCode(u16(b, start + i));
  return s;
};

/** A row pointer as Access stores it: page in the upper three bytes, row in the low byte. */
const rowPointer = (page: number, row: number) => ((page << 8) | row) >>> 0;

class PageFile {
  bytes: Uint8Array;
  count: number;
  /** Pages added past the template's end. */
  readonly firstNewPage: number;

  constructor(template: Uint8Array) {
    if (template.length % PAGE_SIZE !== 0 || template.length < PAGE_SIZE * 2) throw new AccessWriteError("Not an Access database: the size isn't a whole number of 4 KB pages.");
    if (template[0] !== 0x00 || template[1] !== 0x01) throw new AccessWriteError("Not an Access database: page 0 isn't a database definition page.");
    const version = template[0x14];
    if (version === undefined || version < 2) throw new AccessWriteError("Only Access 2007 or later (.accdb) databases can be written.");
    this.bytes = new Uint8Array(template.length * 2);
    this.bytes.set(template);
    this.count = template.length / PAGE_SIZE;
    this.firstNewPage = this.count;
  }

  page(n: number): Uint8Array {
    if (n <= 0 || n >= this.count) throw new AccessWriteError(`Page ${n} is outside the database.`);
    return this.bytes.subarray(n * PAGE_SIZE, (n + 1) * PAGE_SIZE);
  }

  allocate(): number {
    if ((this.count + 1) * PAGE_SIZE > this.bytes.length) {
      const grown = new Uint8Array(this.bytes.length * 2);
      grown.set(this.bytes);
      this.bytes = grown;
    }
    return this.count++;
  }

  result(): Uint8Array {
    return this.bytes.slice(0, this.count * PAGE_SIZE);
  }
}

// MARK: - Reading the template's definitions

/** Finds a user table's definition page through MSysObjects (table definition on page 2). */
function tableDefinitionPages(file: PageFile): Map<string, number> {
  const catalog = readTableDef(file, 2, "MSysObjects");
  const nameCol = catalog.columns.find((c) => c.name === "Name");
  const idCol = catalog.columns.find((c) => c.name === "Id");
  const typeCol = catalog.columns.find((c) => c.name === "Type");
  if (!nameCol || !idCol || !typeCol) throw new AccessWriteError("The database catalog (MSysObjects) is missing columns.");
  const found = new Map<string, number>();
  for (const page of usageMapPages(file, catalog.usedPagesMap)) {
    const p = file.page(page);
    if (p[0] !== 0x01) continue;
    for (const row of dataRows(p)) {
      const values = readRowValues(row, catalog, [nameCol, idCol, typeCol]);
      if (values.get("Type") === 1 && typeof values.get("Name") === "string") {
        found.set(values.get("Name") as string, (values.get("Id") as number) & 0x00ffffff);
      }
    }
  }
  return found;
}

function readTableDef(file: PageFile, firstPage: number, name: string): TableDef {
  const pages: number[] = [];
  const parts: Uint8Array[] = [];
  for (let n = firstPage; n !== 0; ) {
    if (pages.includes(n)) throw new AccessWriteError(`The definition of ${name} loops.`);
    const p = file.page(n);
    if (p[0] !== 0x02) throw new AccessWriteError(`Page ${n} isn't a table definition for ${name}.`);
    pages.push(n);
    parts.push(pages.length === 1 ? p : p.subarray(8));
    n = u32(p, 4);
  }
  const bytes = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    bytes.set(p, at);
    at += p.length;
  }

  const maxColumns = u16(bytes, 41);
  const columnCount = u16(bytes, 45);
  const logicalIndexCount = u32(bytes, 47);
  const realIndexCount = u32(bytes, 51);
  let off = 63;
  const headerOffsets: number[] = [];
  for (let i = 0; i < realIndexCount; i++, off += 12) headerOffsets.push(off);
  const columns: Column[] = [];
  for (let i = 0; i < columnCount; i++, off += 25) {
    columns.push({
      name: "",
      type: bytes[off]!,
      number: u16(bytes, off + 5),
      varIndex: u16(bytes, off + 7),
      precision: bytes[off + 11]!,
      scale: bytes[off + 12]!,
      flags: bytes[off + 15]!,
      miscFlags: bytes[off + 16]!,
      fixedOffset: u16(bytes, off + 21),
      size: u16(bytes, off + 23),
    });
  }
  for (const c of columns) {
    const len = u16(bytes, off);
    c.name = ucs2(bytes, off + 2, len);
    off += 2 + len;
  }
  const indexes: RealIndex[] = [];
  for (let i = 0; i < realIndexCount; i++, off += 52) {
    const cols: RealIndex["columns"] = [];
    for (let k = 0; k < 10; k++) {
      const num = u16(bytes, off + 4 + k * 3);
      if (num === 0xffff) continue;
      const column = columns.find((c) => c.number === num);
      if (!column) throw new AccessWriteError(`An index of ${name} names a column that doesn't exist.`);
      cols.push({ column, ascending: bytes[off + 6 + k * 3] === 1 });
    }
    indexes.push({ offset: off, headerOffset: headerOffsets[i]!, columns: cols, usageMap: u32(bytes, off + 34), firstPage: u32(bytes, off + 38) });
  }
  void logicalIndexCount;
  return { name, pages, bytes, maxColumns, columns, usedPagesMap: u32(bytes, 55), freePagesMap: u32(bytes, 59), indexes };
}

function writeTableDef(file: PageFile, def: TableDef): void {
  let at = 0;
  def.pages.forEach((n, i) => {
    const p = file.page(n);
    if (i === 0) {
      const len = Math.min(PAGE_SIZE, def.bytes.length);
      p.set(def.bytes.subarray(0, len));
      at = len;
    } else {
      const len = Math.min(PAGE_SIZE - 8, def.bytes.length - at);
      p.set(def.bytes.subarray(at, at + len), 8);
      at += len;
    }
  });
}

/** The rows on a data page: [start, end) in the page, skipping deleted and moved rows. */
function dataRows(p: Uint8Array): Uint8Array[] {
  const rows: Uint8Array[] = [];
  const count = u16(p, 12);
  for (let i = 0; i < count; i++) {
    const raw = u16(p, 14 + i * 2);
    const end = i === 0 ? PAGE_SIZE : u16(p, 12 + i * 2) & 0x1fff;
    if (raw & 0xc000) continue;
    rows.push(p.subarray(raw & 0x1fff, end));
  }
  return rows;
}

/** The bytes of row `row` on page `page`. */
function rowBytes(file: PageFile, pointer: number): Uint8Array {
  const page = pointer >>> 8;
  const row = pointer & 0xff;
  const p = file.page(page);
  if (row >= u16(p, 12)) throw new AccessWriteError(`Row ${row} of page ${page} doesn't exist.`);
  const start = u16(p, 14 + row * 2) & 0x1fff;
  const end = row === 0 ? PAGE_SIZE : u16(p, 12 + row * 2) & 0x1fff;
  return p.subarray(start, end);
}

/** Reads the few column values the catalog lookup needs: text, long and integer. */
function readRowValues(row: Uint8Array, def: TableDef, wanted: Column[]): Map<string, unknown> {
  const out = new Map<string, unknown>();
  const columnCount = u16(row, 0);
  const nullBytes = (columnCount + 7) >> 3;
  const nullMask = row.subarray(row.length - nullBytes);
  const varCount = u16(row, row.length - nullBytes - 2);
  const varStart = (i: number) => u16(row, row.length - nullBytes - 4 - i * 2);
  for (const c of wanted) {
    const present = c.number < columnCount && (nullMask[c.number >> 3]! & (1 << (c.number & 7))) !== 0;
    if (!present) continue;
    if (c.flags & FIXED_FLAG) {
      const o = 2 + c.fixedOffset;
      if (c.type === T_LONG) out.set(c.name, u32(row, o) | 0);
      else if (c.type === T_INT) out.set(c.name, (u16(row, o) << 16) >> 16);
    } else if (c.varIndex < varCount && c.type === T_TEXT) {
      const s = varStart(c.varIndex);
      const e = varStart(c.varIndex + 1);
      out.set(c.name, decodeText(row.subarray(s, e)));
    }
  }
  void def;
  return out;
}

function decodeText(b: Uint8Array): string {
  if (b.length < 2 || b[0] !== 0xff || b[1] !== 0xfe) return ucs2(b, 0, b.length);
  let s = "";
  let compressed = true;
  for (let i = 2; i < b.length; ) {
    if (b[i] === 0) {
      compressed = !compressed;
      i++;
    } else if (compressed) {
      s += String.fromCharCode(b[i++]!);
    } else {
      s += String.fromCharCode(u16(b, i));
      i += 2;
    }
  }
  return s;
}

// MARK: - Usage maps

function usageMapPages(file: PageFile, pointer: number): number[] {
  const row = rowBytes(file, pointer);
  const pages: number[] = [];
  if (row[0] === 0) {
    const start = u32(row, 1);
    for (let i = 0; i < (row.length - 5) * 8; i++) if (row[5 + (i >> 3)]! & (1 << (i & 7))) pages.push(start + i);
  } else if (row[0] === 1) {
    for (let k = 0; k * 4 + 1 + 4 <= row.length; k++) {
      const mapPage = u32(row, 1 + k * 4);
      if (mapPage === 0) continue;
      const m = file.page(mapPage);
      for (let i = 0; i < (PAGE_SIZE - 4) * 8; i++) if (m[4 + (i >> 3)]! & (1 << (i & 7))) pages.push(k * REFERENCE_MAP_PAGES + i);
    }
  } else {
    throw new AccessWriteError(`Unknown usage map type ${row[0]}.`);
  }
  return pages;
}

/**
 * Rewrites a usage map so exactly `pages` are set. An inline map covers 512
 * pages from its start page; more than that takes a reference map, whose
 * bitmap pages are added to `mapPages`. `outOfRangeSet` marks every page past
 * the end of the file too, as Access does on the free page map.
 */
function writeUsageMap(file: PageFile, pointer: number, pages: readonly number[], options: { outOfRangeSet?: boolean; mapPages?: number[] } = {}): void {
  const row = rowBytes(file, pointer);
  if (row.length !== USAGE_MAP_ROW) throw new AccessWriteError(`A usage map row is ${row.length} bytes, not ${USAGE_MAP_ROW}.`);
  const sorted = [...pages].sort((a, b) => a - b);
  const min = sorted[0] ?? 0;
  const max = sorted[sorted.length - 1] ?? 0;
  row.fill(0);
  if (!options.outOfRangeSet && max - min < INLINE_MAP_PAGES) {
    // Access starts inline maps at page 0 when they fit there.
    const start = max < INLINE_MAP_PAGES ? 0 : min;
    put32(row, 1, start);
    for (const p of sorted) row[5 + ((p - start) >> 3)]! |= 1 << ((p - start) & 7);
    return;
  }
  if (options.outOfRangeSet && file.count <= INLINE_MAP_PAGES) {
    put32(row, 1, 0);
    for (const p of sorted) row[5 + (p >> 3)]! |= 1 << (p & 7);
    for (let p = file.count; p < INLINE_MAP_PAGES; p++) row[5 + (p >> 3)]! |= 1 << (p & 7);
    return;
  }
  row[0] = 1;
  const reach = options.outOfRangeSet ? Math.max(max, file.count) : max;
  const needed = Math.floor(reach / REFERENCE_MAP_PAGES) + 1;
  if (needed > MAX_REFERENCE_MAP_PAGES) throw new AccessWriteError("The database is too large for its usage maps.");
  const bitmaps: Uint8Array[] = [];
  for (let k = 0; k < needed; k++) {
    const n = file.allocate();
    options.mapPages?.push(n);
    put32(row, 1 + k * 4, n);
    const m = file.page(n);
    m.fill(0);
    m[0] = 0x05;
    m[1] = 0x01;
    bitmaps.push(m);
  }
  for (const p of sorted) bitmaps[Math.floor(p / REFERENCE_MAP_PAGES)]![4 + ((p % REFERENCE_MAP_PAGES) >> 3)]! |= 1 << (p % REFERENCE_MAP_PAGES & 7);
  if (options.outOfRangeSet) {
    for (let p = file.count; p < needed * REFERENCE_MAP_PAGES; p++) bitmaps[Math.floor(p / REFERENCE_MAP_PAGES)]![4 + ((p % REFERENCE_MAP_PAGES) >> 3)]! |= 1 << (p % REFERENCE_MAP_PAGES & 7);
  }
}

// MARK: - Encoding values

function encodeText(value: string, column: Column, allowCompression: boolean): Uint8Array {
  const compressible = allowCompression && (column.miscFlags & COMPRESSED_UNICODE) !== 0 && value.length > 0 && [...value].every((ch) => {
    const code = ch.charCodeAt(0);
    return ch.length === 1 && code > 0 && code < 0x100;
  });
  if (compressible && value.length + 2 < value.length * 2) {
    const out = new Uint8Array(value.length + 2);
    out[0] = 0xff;
    out[1] = 0xfe;
    for (let i = 0; i < value.length; i++) out[i + 2] = value.charCodeAt(i);
    return out;
  }
  const out = new Uint8Array(value.length * 2);
  for (let i = 0; i < value.length; i++) put16(out, i * 2, value.charCodeAt(i));
  return out;
}

const OLE_EPOCH = Date.UTC(1899, 11, 30);

/** An ISO date or date-time, read as wall-clock time, in OLE automation days. */
export function oleDate(value: string): number {
  const m = /^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?$/.exec(value.trim());
  if (!m) throw new AccessWriteError(`"${value}" isn't a date.`);
  const ms = Date.UTC(+m[1]!, +m[2]! - 1, +m[3]!, +(m[4] ?? 0), +(m[5] ?? 0), +(m[6] ?? 0));
  return (ms - OLE_EPOCH) / 86_400_000;
}

function encodeNumeric(value: number, column: Column): Uint8Array {
  const out = new Uint8Array(17);
  let n = BigInt(Math.round(Math.abs(value) * 10 ** column.scale));
  if (value < 0 && n !== 0n) out[0] = 0x80;
  // 128-bit integer as four little-endian 32-bit words, most significant word first.
  const words = [0, 0, 0, 0].map(() => {
    const w = Number(n & 0xffffffffn);
    n >>= 32n;
    return w;
  });
  if (n !== 0n) throw new AccessWriteError(`${value} doesn't fit ${column.name}.`);
  for (let k = 0; k < 4; k++) put32(out, 1 + 4 * k, words[3 - k]!);
  return out;
}

function fixedBytes(value: Exclude<AccessValue, null | undefined>, column: Column): Uint8Array {
  const out = new Uint8Array(column.size);
  const view = new DataView(out.buffer);
  const num = () => {
    if (typeof value !== "number" || !Number.isFinite(value)) throw new AccessWriteError(`${column.name} needs a number, not ${JSON.stringify(value)}.`);
    return value;
  };
  switch (column.type) {
    case T_BYTE:
      view.setUint8(0, num());
      break;
    case T_INT:
      view.setInt16(0, num(), true);
      break;
    case T_LONG:
      view.setInt32(0, num(), true);
      break;
    case T_FLOAT:
      view.setFloat32(0, num(), true);
      break;
    case T_DOUBLE:
      view.setFloat64(0, num(), true);
      break;
    case T_MONEY:
      view.setBigInt64(0, BigInt(Math.round(num() * 10000)), true);
      break;
    case T_DATETIME:
      view.setFloat64(0, typeof value === "number" ? value : oleDate(String(value)), true);
      break;
    case T_NUMERIC:
      return encodeNumeric(num(), column);
    default:
      throw new AccessWriteError(`${column.name} has a column type (${column.type}) that can't be written.`);
  }
  return out;
}

// MARK: - Long values (memo)

/** Packs long-value rows onto LVAL pages. */
class LongValueWriter {
  private current: { page: number; rows: Uint8Array[]; used: number } | null = null;
  readonly pages: number[] = [];

  constructor(private readonly file: PageFile) {}

  /** Stores `data` and returns the 12-byte header that goes in the row, followed by inline data when small. */
  write(data: Uint8Array): Uint8Array {
    if (data.length > 0x3fffffff) throw new AccessWriteError("A long value is too large.");
    if (data.length <= MAX_INLINE_LONG_VALUE) {
      const out = new Uint8Array(12 + data.length);
      put32(out, 0, (data.length | 0x80000000) >>> 0);
      out.set(data, 12);
      return out;
    }
    const out = new Uint8Array(12);
    if (data.length <= LVAL_ROW_MAX) {
      put32(out, 0, (data.length | 0x40000000) >>> 0);
      put32(out, 4, this.addRow(data));
      return out;
    }
    // A chain of rows, each on its own page, each starting with the next row's pointer.
    const pieces: Uint8Array[] = [];
    for (let at = 0; at < data.length; at += LVAL_CHAIN_PIECE) pieces.push(data.subarray(at, at + LVAL_CHAIN_PIECE));
    let next = 0;
    for (let i = pieces.length - 1; i >= 0; i--) {
      const row = new Uint8Array(4 + pieces[i]!.length);
      put32(row, 0, next);
      row.set(pieces[i]!, 4);
      next = this.addRowOnNewPage(row);
    }
    put32(out, 0, data.length);
    put32(out, 4, next);
    return out;
  }

  private addRow(row: Uint8Array): number {
    const c = this.current;
    if (c && c.rows.length < MAX_ROWS_PER_PAGE && c.used + row.length + 2 <= PAGE_SIZE - DATA_PAGE_HEADER) {
      c.rows.push(row);
      c.used += row.length + 2;
      this.flush();
      return rowPointer(c.page, c.rows.length - 1);
    }
    return this.addRowOnNewPage(row);
  }

  private addRowOnNewPage(row: Uint8Array): number {
    const page = this.file.allocate();
    this.pages.push(page);
    this.current = { page, rows: [row], used: row.length + 2 };
    this.flush();
    return rowPointer(page, 0);
  }

  private flush(): void {
    const c = this.current!;
    writeDataPage(this.file.page(c.page), LVAL_MARK, c.rows);
  }
}

/** "LVAL" where a data page names its table. */
const LVAL_MARK = 0x4c41564c;

function writeDataPage(p: Uint8Array, owner: number, rows: readonly Uint8Array[]): number {
  p.fill(0);
  p[0] = 0x01;
  p[1] = 0x01;
  put32(p, 4, owner);
  put16(p, 12, rows.length);
  let end = PAGE_SIZE;
  rows.forEach((r, i) => {
    end -= r.length;
    p.set(r, end);
    put16(p, 14 + i * 2, end);
  });
  const free = end - (DATA_PAGE_HEADER + rows.length * 2);
  if (free < 0) throw new AccessWriteError("A data page overflowed.");
  put16(p, 2, free);
  return free;
}

// MARK: - Rows

function encodeRow(def: TableDef, values: AccessRow, longValues: LongValueWriter): Uint8Array {
  for (const key of Object.keys(values)) {
    if (!def.columns.some((c) => c.name === key)) throw new AccessWriteError(`${def.name} has no column ${key}.`);
  }
  const fixed = def.columns.filter((c) => c.flags & FIXED_FLAG && c.type !== T_BOOL);
  const variable = def.columns.filter((c) => !(c.flags & FIXED_FLAG)).sort((a, b) => a.varIndex - b.varIndex);
  const fixedLength = fixed.reduce((n, c) => Math.max(n, c.fixedOffset + c.size), 0);
  const columnCount = Math.max(def.maxColumns, ...def.columns.map((c) => c.number + 1));
  const nullBytes = (columnCount + 7) >> 3;
  const nullMask = new Uint8Array(nullBytes);
  const setPresent = (c: Column) => (nullMask[c.number >> 3]! |= 1 << (c.number & 7));

  const fixedArea = new Uint8Array(fixedLength);
  for (const c of def.columns) {
    const v = values[c.name];
    if (c.type === T_BOOL) {
      if (v === true) setPresent(c);
      else if (v !== false && v != null) throw new AccessWriteError(`${c.name} needs true or false.`);
      continue;
    }
    if (!(c.flags & FIXED_FLAG) || v == null) continue;
    fixedArea.set(fixedBytes(v, c), c.fixedOffset);
    setPresent(c);
  }

  const varCount = variable.reduce((n, c) => Math.max(n, c.varIndex + 1), 0);
  const varData: (Uint8Array | null)[] = new Array(varCount).fill(null);
  for (const c of variable) {
    const v = values[c.name];
    if (v == null) continue;
    let bytes: Uint8Array;
    if (c.type === T_TEXT) {
      const s = String(v);
      if (s.length * 2 > c.size) throw new AccessWriteError(`${c.name} holds ${c.size / 2} characters; "${s}" is ${s.length}.`);
      bytes = encodeText(s, c, true);
    } else if (c.type === T_MEMO) {
      const s = String(v);
      bytes = longValues.write(encodeText(s, c, s.length <= MAX_COMPRESSED_MEMO_CHARS));
    } else if (c.type === T_NUMERIC) {
      if (typeof v !== "number") throw new AccessWriteError(`${c.name} needs a number.`);
      bytes = encodeNumeric(v, c);
    } else {
      throw new AccessWriteError(`${c.name} has a column type (${c.type}) that can't be written.`);
    }
    varData[c.varIndex] = bytes;
    setPresent(c);
  }

  const varLength = varData.reduce((n, b) => n + (b?.length ?? 0), 0);
  const size = 2 + fixedLength + varLength + 2 + varCount * 2 + 2 + nullBytes;
  if (size > LVAL_ROW_MAX) throw new AccessWriteError(`A ${def.name} row is ${size} bytes, more than a page holds.`);
  const row = new Uint8Array(size);
  put16(row, 0, columnCount);
  row.set(fixedArea, 2);
  let at = 2 + fixedLength;
  const tail = size - nullBytes;
  put16(row, tail - 2, varCount);
  varData.forEach((b, i) => {
    put16(row, tail - 4 - i * 2, at);
    if (b) {
      row.set(b, at);
      at += b.length;
    }
  });
  put16(row, tail - 4 - varCount * 2, at); // end of data
  row.set(nullMask, tail);
  return row;
}

// MARK: - Indexes

function indexKey(index: RealIndex, values: AccessRow, table: string): Uint8Array {
  const parts: number[] = [];
  for (const { column, ascending } of index.columns) {
    if (!ascending) throw new AccessWriteError(`${table} has a descending index, which can't be written.`);
    const v = values[column.name];
    if (v == null) {
      parts.push(0x00);
      continue;
    }
    if (column.type !== T_LONG || typeof v !== "number") throw new AccessWriteError(`${table} is indexed on ${column.name}, which can't be written yet.`);
    parts.push(0x7f, ((v >>> 24) & 0xff) ^ 0x80, (v >>> 16) & 0xff, (v >>> 8) & 0xff, v & 0xff);
  }
  return Uint8Array.from(parts);
}

function compareBytes(a: Uint8Array, b: Uint8Array): number {
  for (let i = 0; i < Math.min(a.length, b.length); i++) if (a[i] !== b[i]) return a[i]! - b[i]!;
  return a.length - b.length;
}

interface IndexEntry {
  key: Uint8Array;
  pointer: number;
}

function entryBytes(e: IndexEntry, child?: number): Uint8Array {
  const out = new Uint8Array(e.key.length + 4 + (child === undefined ? 0 : 4));
  out.set(e.key);
  const page = e.pointer >>> 8;
  out[e.key.length] = (page >>> 16) & 0xff;
  out[e.key.length + 1] = (page >>> 8) & 0xff;
  out[e.key.length + 2] = page & 0xff;
  out[e.key.length + 3] = e.pointer & 0xff;
  if (child !== undefined) {
    const o = e.key.length + 4;
    out[o] = (child >>> 24) & 0xff;
    out[o + 1] = (child >>> 16) & 0xff;
    out[o + 2] = (child >>> 8) & 0xff;
    out[o + 3] = child & 0xff;
  }
  return out;
}

function writeIndexPage(p: Uint8Array, type: 3 | 4, tdefPage: number, level: number, entries: Uint8Array[], links: { prev: number; next: number; tail: number }): void {
  p.fill(0);
  p[0] = type;
  p[1] = 0x01;
  put32(p, 4, tdefPage);
  put32(p, 12, links.prev);
  put32(p, 16, links.next);
  put32(p, 20, links.tail);
  p[26] = level;
  let at = 0;
  for (const e of entries) {
    p.set(e, INDEX_ENTRY_START + at);
    at += e.length;
    p[INDEX_MASK_START + (at >> 3)]! |= 1 << (at & 7);
  }
  put16(p, 2, PAGE_SIZE - INDEX_ENTRY_START - at);
}

/** Splits entries into pages that fit. */
function pack(entries: Uint8Array[]): Uint8Array[][] {
  const pages: Uint8Array[][] = [[]];
  let used = 0;
  for (const e of entries) {
    if (used + e.length > PAGE_SIZE - INDEX_ENTRY_START && pages[pages.length - 1]!.length > 0) {
      pages.push([]);
      used = 0;
    }
    pages[pages.length - 1]!.push(e);
    used += e.length;
  }
  return pages;
}

/** Writes the index pages; returns the root page and every page used. */
function buildIndex(file: PageFile, def: TableDef, index: RealIndex, entries: IndexEntry[], tdefPage: number): { root: number; pages: number[] } {
  entries.sort((a, b) => compareBytes(a.key, b.key) || a.pointer - b.pointer);
  const leafGroups = pack(entries.map((e) => entryBytes(e)));
  const leafPages = leafGroups.map(() => file.allocate());
  // Entries per leaf, for the node page: each node entry is the last entry of its child.
  const lastOfLeaf: IndexEntry[] = [];
  let k = 0;
  leafGroups.forEach((group, i) => {
    k += group.length;
    if (group.length) lastOfLeaf.push(entries[k - 1]!);
    writeIndexPage(file.page(leafPages[i]!), 4, tdefPage, 0, group, {
      prev: leafPages[i - 1] ?? 0,
      next: leafPages[i + 1] ?? 0,
      tail: 0,
    });
  });
  if (leafPages.length === 1) return { root: leafPages[0]!, pages: leafPages };
  const nodeEntries = lastOfLeaf.map((e, i) => entryBytes(e, leafPages[i]!));
  const nodeGroups = pack(nodeEntries);
  if (nodeGroups.length > 1) throw new AccessWriteError(`${def.name} has too many rows for its index.`);
  const root = file.allocate();
  writeIndexPage(file.page(root), 3, tdefPage, 1, nodeGroups[0]!, { prev: 0, next: 0, tail: leafPages[leafPages.length - 1]! });
  void index;
  return { root, pages: [...leafPages, root] };
}

// MARK: - The whole write

export interface AccessColumnInfo {
  name: string;
  /** "text", "memo", "boolean", "number" or "date". */
  kind: "text" | "memo" | "boolean" | "number" | "date" | "other";
  /** Most characters a text column holds. */
  maxLength: number | null;
}

/** The columns of a table in `template`, for fitting values before writing. */
export function accessColumns(template: Uint8Array, table: string): AccessColumnInfo[] {
  const file = new PageFile(template);
  const page = tableDefinitionPages(file).get(table);
  if (page === undefined) throw new AccessWriteError(`The database has no table ${table}.`);
  return readTableDef(file, page, table).columns.map((c) => ({
    name: c.name,
    kind:
      c.type === T_TEXT ? "text"
      : c.type === T_MEMO ? "memo"
      : c.type === T_BOOL ? "boolean"
      : c.type === T_DATETIME ? "date"
      : [T_BYTE, T_INT, T_LONG, T_FLOAT, T_DOUBLE, T_MONEY, T_NUMERIC].includes(c.type) ? "number"
      : "other",
    maxLength: c.type === T_TEXT ? c.size / 2 : null,
  }));
}

export interface AccessWriteResult {
  bytes: Uint8Array;
  /** Rows written per table. */
  rows: Record<string, number>;
}

/**
 * Replaces the rows of the named tables in `template` with `tables`. Tables
 * not named keep their rows. Throws AccessWriteError when a value doesn't fit
 * its column or the database uses something this writer doesn't handle.
 */
export function writeAccessTables(template: Uint8Array, tables: Record<string, readonly AccessRow[]>): AccessWriteResult {
  const file = new PageFile(template);
  const defPages = tableDefinitionPages(file);
  const freed: number[] = [];
  const used: number[] = [];
  const longValues = new LongValueWriter(file);
  const counts: Record<string, number> = {};

  for (const [name, rows] of Object.entries(tables)) {
    const tdefPage = defPages.get(name);
    if (tdefPage === undefined) throw new AccessWriteError(`The database has no table ${name}.`);
    const def = readTableDef(file, tdefPage, name);

    // The template's rows go: their pages return to the database.
    for (const p of usageMapPages(file, def.usedPagesMap)) freed.push(p);
    for (const ix of def.indexes) for (const p of usageMapPages(file, ix.usageMap)) freed.push(p);

    // Rows onto data pages.
    const dataPages: { page: number; free: number }[] = [];
    const pointers: number[] = [];
    let pending: Uint8Array[] = [];
    let pendingSize = 0;
    let page = 0;
    const flush = () => {
      if (!pending.length) return;
      dataPages.push({ page, free: writeDataPage(file.page(page), tdefPage, pending) });
      pending = [];
      pendingSize = 0;
    };
    for (const values of rows) {
      const row = encodeRow(def, values, longValues);
      if (!pending.length || pending.length >= MAX_ROWS_PER_PAGE || pendingSize + row.length + 2 > PAGE_SIZE - DATA_PAGE_HEADER) {
        flush();
        page = file.allocate();
      }
      pending.push(row);
      pendingSize += row.length + 2;
      pointers.push(rowPointer(page, pending.length - 1));
    }
    flush();

    // Indexes.
    for (const ix of def.indexes) {
      const entries = rows.map((values, i) => ({ key: indexKey(ix, values, name), pointer: pointers[i]! }));
      const built = buildIndex(file, def, ix, entries, tdefPage);
      used.push(...built.pages);
      writeUsageMap(file, ix.usageMap, built.pages, { mapPages: used });
      put32(def.bytes, ix.offset + 38, built.root);
      put32(def.bytes, ix.headerOffset + 4, rows.length);
    }

    used.push(...dataPages.map((d) => d.page));
    writeUsageMap(file, def.usedPagesMap, dataPages.map((d) => d.page), { mapPages: used });
    writeUsageMap(file, def.freePagesMap, dataPages.filter((d) => d.free >= FREE_SPACE_LISTED).map((d) => d.page), { mapPages: used });

    // Row count and autonumber.
    put32(def.bytes, 16, rows.length);
    const auto = def.columns.find((c) => c.type === T_LONG && c.flags & 0x04);
    if (auto) {
      const highest = rows.reduce((n, r) => (typeof r[auto.name] === "number" ? Math.max(n, r[auto.name] as number) : n), 0);
      put32(def.bytes, 20, Math.max(highest, 0));
    }
    writeTableDef(file, def);
    counts[name] = rows.length;
  }

  // Free page map: pages freed above, less any reused; new pages are in use.
  for (const p of freed) file.page(p).fill(0);
  const globalMap = rowPointer(1, 0);
  const free = new Set([...usageMapPages(file, globalMap).filter((p) => p < file.firstNewPage), ...freed]);
  for (const p of [...used, ...longValues.pages]) free.delete(p);
  writeUsageMap(file, globalMap, [...free], { outOfRangeSet: true, mapPages: used });
  return { bytes: file.result(), rows: counts };
}
