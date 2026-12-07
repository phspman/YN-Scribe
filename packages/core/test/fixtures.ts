import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const FIXTURE_DIR = fileURLToPath(new URL("../../../apps/ynscribe-apple/Legacy/Fixtures/", import.meta.url));

export const FIXTURE_FILES = [
  "folder-fitrep.json",
  "fitrep-roster.json",
  "placeholder-row.json",
  "fitrep-roster-converted.json",
  "chief-test.json",
] as const;

export function loadFixture(name: string): unknown {
  return JSON.parse(readFileSync(FIXTURE_DIR + name, "utf8"));
}

export function loadGolden(): Record<string, { imported: number; skipped: number; reports: { reportID: number; lastName: string; issues: string[] }[] }> {
  return JSON.parse(readFileSync(fileURLToPath(new URL("./golden/legacy-swift-validation.json", import.meta.url)), "utf8"));
}
