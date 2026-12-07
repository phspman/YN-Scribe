#!/usr/bin/env bash
# Dump pinned AccDB fixtures to JSON for the Apple app and its tests.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PY="${ROOT}/.venv/bin/python"
DUMP="${ROOT}/tools/accdb_import/dump_accdb.py"
OUT_FIXTURES="${ROOT}/apps/ynscribe-apple/Legacy/Fixtures"
OUT_LOOKUPS="${ROOT}/apps/ynscribe-apple/YNScribe/Resources/Lookups"
OUT_SCHEMA="${ROOT}/packages/schema"
mkdir -p "$OUT_FIXTURES" "$OUT_LOOKUPS" "$OUT_SCHEMA"

"$PY" "$DUMP" "$ROOT/samples/accdb/NF98A_Dte.accdb" \
  -o "$OUT_SCHEMA/nf98a-dte.json" \
  --lookups-out "$OUT_LOOKUPS/dte-lookups.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/NF98A_empty.accdb" \
  -o "$OUT_SCHEMA/nf98a-empty.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/folder-fitrep.accdb" \
  -o "$OUT_FIXTURES/folder-fitrep.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/fitrep-roster.accdb" \
  -o "$OUT_FIXTURES/fitrep-roster.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/placeholder-row.accdb" \
  -o "$OUT_FIXTURES/placeholder-row.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/fitrep-roster-converted.accdb" \
  -o "$OUT_FIXTURES/fitrep-roster-converted.json"

"$PY" "$DUMP" "$ROOT/samples/accdb/chief-test.accdb" \
  -o "$OUT_FIXTURES/chief-test.json"

# Field lists for shared schema docs
ROOT="$ROOT" "$PY" - <<'PY'
import json
import os
from pathlib import Path
root = Path(os.environ["ROOT"])
empty = json.loads((root / "packages/schema/nf98a-empty.json").read_text())
schema = {
    "Reports": empty["tables"]["Reports"]["columns"],
    "Folders": empty["tables"]["Folders"]["columns"],
    "Summary": empty["tables"]["Summary"]["columns"],
}
(root / "packages/schema/accdb-columns.json").write_text(json.dumps(schema, indent=2) + "\n")
print("wrote packages/schema/accdb-columns.json")
PY

echo "Done."
