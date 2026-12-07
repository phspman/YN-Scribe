// Builds packages/core/forms/navfit98a-empty.accdb.gz: the empty NAVFIT98A
// database that "Export .accdb" writes reports into.
//
//   tools/accdb_export/make_template.sh [source.accdb]
//
// The source is a database saved by the current NAVFIT98A (by default
// samples/accdb/chief-test.accdb, which has the DoDID columns). Its reports are
// removed and its folders reset to Root, so only NAVFIT98A's tables and
// settings carry over. Gzip keeps it small (about 22 KB) in the web page.

import { readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { writeAccessTables } from "../../packages/core/src/accdbWriter";

const source = process.argv[2] ?? "samples/accdb/chief-test.accdb";
const out = process.argv[3] ?? "packages/core/forms/navfit98a-empty.accdb.gz";
const { bytes } = writeAccessTables(new Uint8Array(readFileSync(source)), {
  Reports: [],
  Folders: [{ FolderName: "Root", FolderID: 1, Parent: 0 }],
});
// mtime 0, so rebuilding from the same source gives the same file.
writeFileSync(out, gzipSync(bytes, { level: 9 }));
console.log(`${out}: ${bytes.length} bytes from ${source}`);
