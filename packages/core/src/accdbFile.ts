// Reads a NAVFIT98A .accdb file directly (in the browser or Node), with no
// Python step. Uses mdb-reader, a pure-JavaScript Access reader.

import { Buffer } from "buffer";
import MDBReader from "mdb-reader";
import { AccDBImportError, importAccDBTables, type AccDBRow, type AccDBTables, type AccDBImportResult } from "./accdb";

// mdb-reader's browser build reads the global `Buffer` (Node has it built in).
const g = globalThis as { Buffer?: typeof Buffer };
if (!g.Buffer) g.Buffer = Buffer;

const USER_TABLES = ["Folders", "Reports", "Summary"] as const;

/** Opens an Access file, turning parser failures into a readable error. */
function openAccess(bytes: Uint8Array): MDBReader {
  try {
    return new MDBReader(Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength));
  } catch (error) {
    const detail = error instanceof Error ? error.message : String(error);
    throw new AccDBImportError(`This file could not be read as an Access database (${detail}).`);
  }
}

/** Table rows as plain objects; Access dates arrive as JS Dates and are handled by the mapper. */
function readRows(reader: MDBReader, table: string): AccDBRow[] {
  return reader.getTable(table).getData() as AccDBRow[];
}

/** Imports a NAVFIT98A user database (.accdb) from its raw bytes. */
export function readAccDBFile(bytes: Uint8Array, sourceName: string): AccDBImportResult {
  const reader = openAccess(bytes);
  const names = new Set(reader.getTableNames());

  if (!names.has("Reports")) {
    if (names.has("RankRating") || names.has("TraitPerfRel")) {
      throw new AccDBImportError(
        `${sourceName} is the NAVFIT98A lookup database (NF98A_Dte), not a database of reports. Choose the .accdb that holds your reports.`,
      );
    }
    throw new AccDBImportError(`${sourceName} has no Reports table, so it is not a NAVFIT98A report database.`);
  }

  const tables: AccDBTables = {};
  const gaps: string[] = [];
  for (const table of USER_TABLES) {
    if (!names.has(table)) continue;
    try {
      tables[table] = readRows(reader, table);
    } catch (error) {
      gaps.push(`${table}: unreadable — ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  if (!tables.Reports) {
    throw new AccDBImportError(`The Reports table in ${sourceName} could not be read. ${gaps.join(" ")}`);
  }
  return importAccDBTables(tables, sourceName, gaps);
}
