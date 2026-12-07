// Packs the built page for users: release/YN-Scribe-<version>.zip holding a
// YN-Scribe folder with YNScribe.html, its SHA-256 and "Start Here.html".
// Run `npm run build` first (`npm run package` does both).
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const app = fileURLToPath(new URL("../", import.meta.url));
const { version } = JSON.parse(readFileSync(app + "package.json", "utf8"));
const tag = process.env.RELEASE_TAG;
if (tag && tag !== `v${version}`) {
  console.error(`Tag ${tag} doesn't match package.json version ${version}. Bump apps/ynscribe-web/package.json or tag v${version}.`);
  process.exit(1);
}

const dist = app + "dist/";
for (const f of ["YNScribe.html", "YNScribe.html.sha256"]) {
  if (!existsSync(dist + f)) {
    console.error(`dist/${f} is missing: run npm run build first.`);
    process.exit(1);
  }
}

const out = app + "release-out/";
const folder = "YN-Scribe";
const zipName = `YN-Scribe-${version}.zip`;
rmSync(out, { recursive: true, force: true });
mkdirSync(out + folder, { recursive: true });
copyFileSync(dist + "YNScribe.html", `${out}${folder}/YNScribe.html`);
copyFileSync(dist + "YNScribe.html.sha256", `${out}${folder}/YNScribe.html.sha256`);
copyFileSync(app + "release/Start Here.html", `${out}${folder}/Start Here.html`);

// -X leaves out macOS extra attributes, so Windows sees only the three files.
execFileSync("zip", ["-q", "-r", "-X", zipName, folder], { cwd: out, stdio: "inherit" });
const sha = createHash("sha256").update(readFileSync(out + zipName)).digest("hex");
writeFileSync(`${out}${zipName}.sha256`, `${sha}  ${zipName}\n`);
console.log(`release-out/${zipName}: SHA-256 ${sha}`);
