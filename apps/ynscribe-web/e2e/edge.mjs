// End-to-end check of the built YNScribe.html, opened from file:// in Microsoft
// Edge (or Chrome) the way users will open it from a local or share drive.
//
//   npm run test:edge -w ynscribe-web           # builds, then runs this
//   BROWSER=chrome HEADED=1 node e2e/edge.mjs  # other browser / visible window
//
// The native open/save dialogs can't be automated, so the File System Access
// pickers are replaced with in-memory file handles. Everything else is the
// real page: the same file, CSP and code users get. Uses the sample databases
// in samples/accdb.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import { PDFDict, PDFDocument, PDFName } from "pdf-lib";
import { chromium } from "playwright-core";

const root = fileURLToPath(new URL("../../../", import.meta.url));
const pageUrl = pathToFileURL(fileURLToPath(new URL("../dist/YNScribe.html", import.meta.url))).href;
const sample = (name) => readFileSync(`${root}samples/accdb/${name}`);
const channel = process.env.BROWSER === "chrome" ? "chrome" : "msedge";

/** BaseFont names in a PDF, without subset tags. */
async function baseFonts(bytes) {
  const doc = await PDFDocument.load(bytes);
  const names = new Set();
  for (const [, obj] of doc.context.enumerateIndirectObjects()) {
    if (obj instanceof PDFDict && obj.get(PDFName.of("Type")) === PDFName.of("Font")) {
      const base = obj.get(PDFName.of("BaseFont"));
      if (base instanceof PDFName) names.add(base.decodeText().replace(/^[A-Z]{6}\+/, ""));
    }
  }
  return [...names];
}

/** In-page stand-ins for showOpenFilePicker/showSaveFilePicker backed by window.__fs. */
function installFakePickers() {
  const fs = (window.__fs = { files: new Map(), nextOpen: [], nextSave: [], calls: [], writes: [] });
  class Handle {
    kind = "file";
    constructor(name) {
      this.name = name;
    }
    async getFile() {
      const data = fs.files.get(this.name);
      if (!data) throw new DOMException("not found", "NotFoundError");
      return new File([data], this.name);
    }
    async createWritable() {
      const chunks = [];
      return {
        write: async (c) => void chunks.push(c),
        close: async () => {
          fs.files.set(this.name, new Uint8Array(await new Blob(chunks).arrayBuffer()));
          fs.writes.push(this.name);
        },
      };
    }
  }
  window.showOpenFilePicker = async (options) => {
    fs.calls.push({ kind: "open", accept: options.types.flatMap((t) => Object.values(t.accept).flat()) });
    const name = fs.nextOpen.shift();
    if (!name) throw new DOMException("The user aborted a request.", "AbortError");
    return [new Handle(name)];
  };
  window.showSaveFilePicker = async (options) => {
    fs.calls.push({ kind: "save", suggestedName: options.suggestedName });
    return new Handle(fs.nextSave.shift() ?? options.suggestedName);
  };
}

// Headless Edge on macOS never runs requestAnimationFrame, which Playwright's
// "element is stable" wait relies on; the page itself doesn't need it. Clicks
// inside the modal <dialog> (top layer) also miss without frames, so those are
// dispatched to the element directly.
const FORCE = { force: true };

const results = [];
async function step(name, fn) {
  try {
    await fn();
    results.push(`  ok  ${name}`);
  } catch (e) {
    results.push(`  FAIL ${name}\n       ${String(e?.message ?? e).split("\n").slice(0, 4).join("\n       ")}`);
    throw e;
  }
}

/** Opens the page with network and console watchers. */
async function openPage(browser, { fileSystemAccess }) {
  const context = await browser.newContext({ acceptDownloads: true, viewport: { width: 1366, height: 900 } });
  // As if the user allowed the page's one-time request for local fonts, so the PDF can embed Courier New.
  await context.grantPermissions(["local-fonts"]);
  const page = await context.newPage();
  const requests = [];
  const errors = [];
  page.on("request", (r) => {
    // chrome-extension: is the browser's built-in PDF viewer in the preview frame.
    if (!/^(file|blob|data|chrome-extension|edge):/.test(r.url())) requests.push(r.url());
  });
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(e.message));
  if (fileSystemAccess) await page.addInitScript(installFakePickers);
  else await page.addInitScript(() => {
    delete window.showOpenFilePicker;
    delete window.showSaveFilePicker;
  });
  await page.goto(pageUrl);
  return { context, page, requests, errors };
}

const notice = (page) => page.locator(".notice").innerText();

async function run() {
  const browser = await chromium.launch({ channel, headless: !process.env.HEADED });
  console.log(`${channel} ${browser.version()} — ${pageUrl}`);
  try {
    // ---- Edge/Chrome: File System Access, save in place ----
    const { context, page, requests, errors } = await openPage(browser, { fileSystemAccess: true });

    await step("loads from file:// with the offline policy, as a secure context", async () => {
      assert.equal(await page.title(), "Untitled.ynscribe — YN Scribe");
      const csp = await page.locator('meta[http-equiv="Content-Security-Policy"]').getAttribute("content");
      assert.match(csp, /connect-src 'none'/);
      assert.equal(await page.evaluate(() => isSecureContext), true);
      assert.match(await page.locator(".footer .version").innerText(), /^YN Scribe \d+\.\d+\.\d+ \(\d{4}-\d{2}-\d{2}\)$/);
    });

    await step("blocks network requests", async () => {
      const blocked = await page.evaluate(async () => {
        try {
          await fetch("https://example.com/");
          return false;
        } catch {
          return true;
        }
      });
      assert.equal(blocked, true, "fetch to the internet should be refused by the CSP");
      errors.length = 0; // the CSP violation itself is logged as a console error
    });

    // A name with a space, to check how it carries into the .ynscribe and PDF names.
    const roster = sample("fitrep-roster.accdb");
    await page.evaluate(([bytes]) => window.__fs.files.set("FITREP roster.accdb", new Uint8Array(bytes)), [[...roster]]);

    await step("imports a NAVFIT98A .accdb through the open picker", async () => {
      await page.evaluate(() => window.__fs.nextOpen.push("FITREP roster.accdb"));
      await page.getByRole("button", { name: "Import NAVFIT98A database (.accdb)" }).click(FORCE);
      await page.getByText(/Imported 12 report/).waitFor();
      const calls = await page.evaluate(() => window.__fs.calls);
      assert.deepEqual(calls[0].accept, [".accdb", ".mdb"]);
      assert.equal(await page.locator(".report-list li").count(), 12);
    });

    await step("Save on a new file asks where to save, then writes the .ynscribe", async () => {
      await page.keyboard.press("ControlOrMeta+s");
      await page.getByText("Saved FITREP roster.ynscribe.").waitFor();
      const fs = await page.evaluate(() => ({ calls: window.__fs.calls, writes: window.__fs.writes }));
      assert.deepEqual(fs.calls.at(-1), { kind: "save", suggestedName: "FITREP roster.ynscribe" });
      assert.deepEqual(fs.writes, ["FITREP roster.ynscribe"]);
      assert.equal(await page.title(), "FITREP roster.ynscribe — YN Scribe");
    });

    await step("Save after an edit writes back to the same file without asking", async () => {
      const ship = page.getByLabel(/Ship\/Station/);
      await ship.fill("USS E2E TEST");
      await page.locator(".dirty").waitFor();
      const before = await page.evaluate(() => window.__fs.calls.length);
      await page.keyboard.press("ControlOrMeta+s");
      await page.getByText("Saved FITREP roster.ynscribe.").waitFor();
      await page.locator(".dirty").waitFor({ state: "detached" });
      const fs = await page.evaluate(() => ({
        calls: window.__fs.calls.length,
        writes: window.__fs.writes,
        text: new TextDecoder().decode(window.__fs.files.get("FITREP roster.ynscribe")),
      }));
      assert.equal(fs.calls, before, "no picker for an in-place save");
      assert.deepEqual(fs.writes, ["FITREP roster.ynscribe", "FITREP roster.ynscribe"]);
      const saved = JSON.parse(fs.text);
      assert.equal(saved.format, "ynscribe");
      assert.equal(saved.evaluations.length, 12);
      assert.ok(saved.evaluations.some((e) => e.command === "USS E2E TEST"));
    });

    await step("opens the saved .ynscribe again", async () => {
      await page.getByRole("button", { name: "New", exact: true }).click(FORCE);
      await page.getByRole("heading", { name: "No reports yet" }).waitFor();
      await page.evaluate(() => window.__fs.nextOpen.push("FITREP roster.ynscribe"));
      await page.getByRole("button", { name: "Open YN Scribe file (.ynscribe)" }).click(FORCE);
      await page.getByText("Opened FITREP roster.ynscribe: 12 report(s).").waitFor();
      assert.deepEqual((await page.evaluate(() => window.__fs.calls)).at(-1).accept, [".ynscribe", ".navfit"]);
      // The list search covers ship/station: the edit survived the round trip.
      await page.getByRole("searchbox", { name: "Search reports" }).fill("E2E TEST");
      assert.equal(await page.locator(".report-list li[role=option]").count(), 1);
      await page.getByRole("searchbox", { name: "Search reports" }).fill("");
    });

    await step("previews and downloads the filled-in forms as PDF", async () => {
      await page.keyboard.press("ControlOrMeta+p");
      const dialog = page.locator("dialog.pdf-dialog");
      await dialog.waitFor();
      await dialog.getByText(/All reports \(12\)/).dispatchEvent("click");
      await dialog.locator('iframe[title="Preview of FITREP_roster.pdf"]').waitFor();
      await dialog.locator("button.primary:not([disabled])").waitFor();
      const [download] = await Promise.all([page.waitForEvent("download"), dialog.getByRole("button", { name: "Download PDF" }).dispatchEvent("click")]);
      assert.equal(download.suggestedFilename(), "FITREP_roster.pdf");
      const bytes = readFileSync(await download.path());
      assert.equal(bytes.subarray(0, 5).toString(), "%PDF-");
      assert.ok(bytes.length > 200_000, `PDF is ${bytes.length} bytes`);
      // Values print in the computer's Courier New, as NAVFIT98A prints them.
      const fonts = await baseFonts(bytes);
      assert.ok(fonts.some((f) => f.startsWith("CourierNewPSMT")), `PDF fonts: ${fonts}`);
      assert.ok(!fonts.includes("Courier"), `PDF fonts: ${fonts}`);
      assert.equal(await dialog.locator(".font-note").count(), 0);
      await page.keyboard.press("Escape");
      await dialog.waitFor({ state: "detached" });
    });

    await step("imports a CHIEFEVAL database and prints it", async () => {
      const chief = sample("chief-test.accdb");
      await page.evaluate(([bytes]) => {
        window.__fs.files.set("chief-test.accdb", new Uint8Array(bytes));
        window.__fs.nextOpen.push("chief-test.accdb");
      }, [[...chief]]);
      await page.getByRole("button", { name: "Import…" }).click(FORCE);
      await page.getByText(/^chief-test\.accdb: Imported/).waitFor();
      await page.getByRole("option", { name: /TEST, CHIEF/ }).click(FORCE);
      await page.getByRole("button", { name: /Print \/ PDF/ }).click(FORCE);
      const dialog = page.locator("dialog.pdf-dialog");
      await dialog.locator("iframe").waitFor();
      await dialog.locator("button.primary:not([disabled])").waitFor();
      const src = await dialog.locator("iframe").getAttribute("src");
      assert.match(src, /^blob:/);
      await dialog.getByRole("button", { name: "Close" }).dispatchEvent("click");
      await dialog.waitFor({ state: "detached" });
    });

    await step("warns before closing with unsaved changes", async () => {
      // The chief import above left the file unsaved.
      await page.locator(".dirty").waitFor();
      const asked = new Promise((resolve) =>
        page.once("dialog", async (d) => {
          resolve(d.type());
          await d.dismiss();
        }),
      );
      await page.close({ runBeforeUnload: true });
      assert.equal(await asked, "beforeunload");
    });

    await step("made no network requests and logged no errors", async () => {
      assert.deepEqual(requests, [], requests.join("\n"));
      assert.deepEqual(errors, [], errors.join("\n"));
    });
    await context.close();

    // ---- Browsers without File System Access: picker input and downloads ----
    const fallback = await openPage(browser, { fileSystemAccess: false });
    await step("without File System Access: imports through a file input and Save downloads", async () => {
      const p = fallback.page;
      await p.getByText("In this browser, Save downloads a copy.").waitFor();
      const [chooser] = await Promise.all([p.waitForEvent("filechooser"), p.getByRole("button", { name: "Import NAVFIT98A database (.accdb)" }).click(FORCE)]);
      await chooser.setFiles(`${root}samples/accdb/folder-fitrep.accdb`);
      await p.getByText(/Imported 1 report/).waitFor();
      const [download] = await Promise.all([p.waitForEvent("download"), p.keyboard.press("ControlOrMeta+s")]);
      assert.equal(download.suggestedFilename(), "folder-fitrep.ynscribe");
      const saved = JSON.parse(readFileSync(await download.path(), "utf8"));
      assert.equal(saved.evaluations.length, 1);
      await p.getByText(/Downloaded folder-fitrep\.ynscribe/).waitFor();
      assert.deepEqual(fallback.requests, []);
      assert.deepEqual(fallback.errors, []);
    });
    await fallback.context.close();
  } finally {
    await browser.close();
    console.log(results.join("\n"));
  }
}

run().then(
  () => console.log("All checks passed."),
  () => process.exit(1),
);
