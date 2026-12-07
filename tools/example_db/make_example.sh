#!/bin/sh
# Rebuilds samples/ynscribe/Example.ynscribe from make_example.ts.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_JS="${TMPDIR:-/tmp}/ynscribe-make-example.mjs"
"$ROOT/node_modules/.bin/esbuild" "$ROOT/tools/example_db/make_example.ts" \
  --bundle --platform=node --format=esm --log-level=warning --outfile="$OUT_JS"
cd "$ROOT"
node "$OUT_JS" "${1:-samples/ynscribe/Example.ynscribe}"
rm -f "$OUT_JS"
