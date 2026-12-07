// Checks the built page is one self-contained, offline file, then writes its
// SHA-256 next to it so copies passed around (share drive, email) can be checked.
// Runs after `vite build`; exits non-zero on any problem.
import { createHash } from "node:crypto";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const dist = fileURLToPath(new URL("../dist/", import.meta.url));
const name = "YNScribe.html";
const problems = [];

const files = readdirSync(dist).filter((f) => !f.endsWith(".sha256"));
if (files.length !== 1 || files[0] !== name) problems.push(`dist should hold only ${name}, found: ${files.join(", ")}`);

const html = readFileSync(dist + name, "utf8");
const e2e = process.argv.includes("--e2e");

// Only the page's own tags matter: library code contains "<script" in strings.
const tags = html.match(/<(script|link|img|iframe|object|embed|source|audio|video)\b[^>]*>/gi) ?? [];
for (const tag of tags.slice(0, 40)) {
  const url = /\b(?:src|href)\s*=\s*"([^"]*)"/i.exec(tag)?.[1];
  if (url && !/^(data:|blob:|#)/.test(url)) problems.push(`external reference: ${tag}`);
}
if (/<link\b[^>]*rel="?(stylesheet|modulepreload|preload|icon)/i.test(html.slice(0, 4000))) problems.push("page links a separate file");
if (/sourceMappingURL=(?!data:)/.test(html)) problems.push("page points at a source map file");
if (/\bfetch\(|new XMLHttpRequest|navigator\.sendBeacon|new WebSocket|new EventSource/.test(html)) problems.push("page contains a network call");
if (!e2e && !html.includes("connect-src 'none'")) problems.push("Content-Security-Policy is missing");

if (problems.length) {
  console.error(`${name} failed the offline checks:\n- ${problems.join("\n- ")}`);
  process.exit(1);
}
const sha = createHash("sha256").update(readFileSync(dist + name)).digest("hex");
writeFileSync(`${dist}${name}.sha256`, `${sha}  ${name}\n`);
console.log(`${name}: ${(html.length / 1024 / 1024).toFixed(2)} MB, self-contained${e2e ? " (e2e build, no CSP)" : ", offline policy set"}. SHA-256 ${sha}`);
