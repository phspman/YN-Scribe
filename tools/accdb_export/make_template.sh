#!/bin/sh
# Rebuilds packages/core/forms/navfit98a-empty.accdb.gz from make_template.ts.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_JS="${TMPDIR:-/tmp}/ynscribe-make-template.mjs"
"$ROOT/node_modules/.bin/esbuild" "$ROOT/tools/accdb_export/make_template.ts" \
  --bundle --platform=node --format=esm --log-level=warning --outfile="$OUT_JS"
cd "$ROOT"
node "$OUT_JS" "$@"
rm -f "$OUT_JS"
