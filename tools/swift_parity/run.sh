#!/usr/bin/env bash
# Runs the first Swift app's importer + validator over the AccDB fixtures and writes
# the results as the golden file the TypeScript core is tested against.
#   tools/swift_parity/run.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/apps/ynscribe-apple/YNScribe"
LEGACY="$ROOT/apps/ynscribe-apple/Legacy"
FIX="$LEGACY/Fixtures"
OUT="$ROOT/packages/core/test/golden/legacy-swift-validation.json"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

swiftc -parse-as-library -o "$BUILD/parity" "$ROOT/tools/swift_parity/main.swift" \
  "$LEGACY/Models.swift" "$LEGACY/FitrepValidation.swift" "$LEGACY/LookupCatalog.swift" "$LEGACY/AccDBImporter.swift" \
  2> >(grep -v warning >&2 || true)

"$BUILD/parity" "$APP/Resources/Lookups/dte-lookups.json" \
  "$FIX/folder-fitrep.json" \
  "$FIX/fitrep-roster.json" \
  "$FIX/placeholder-row.json" \
  "$FIX/fitrep-roster-converted.json" \
  "$FIX/chief-test.json" > "$OUT"
echo "Wrote $OUT"
