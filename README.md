# YN Scribe

YN Scribe writes and checks Navy fitness reports and evaluations (FITREP, EVAL and
CHIEFEVAL). It is built to replace day-to-day use of NAVFIT98A: it reads and writes
NAVFIT98A databases, checks every report against the BUPERSINST 1610.10 rules as you
type, and prints the official NAVPERS forms and summary letters.

It comes in two versions that share one file format:

- **Web**: one offline HTML file. Copy it to a desktop or a share drive and open it in
  Edge or Chrome. Nothing to install, no server, no network access.
- **Apple**: a native app for iPhone and iPad, which also runs on Apple silicon Macs.
  It adds the Block 41 Composer and YN1, an on-device writing assistant.

> YN Scribe is an independent project. It is not an official Navy product and is not
> affiliated with or endorsed by the U.S. Navy or the Department of Defense.

## Get YN Scribe

**Web.** Download `YN-Scribe-<version>.zip` from the
[Releases](https://github.com/phspman/YN-Scribe/releases) page, extract it, and open
**Start Here.html** for setup on Windows and Mac. The zip holds `YNScribe.html` and its
SHA-256 checksum, so you can check a copy is unmodified.

**Apple.** Not on the App Store yet. Build it from source with Xcode (see
[Development](#development)). It needs iOS 26, iPadOS 26 or macOS 26 or later.

## What it does

Both versions:

- **Import and export NAVFIT98A** `.accdb` databases, so you can move work in and out
  of NAVFIT98A.
- **Edit FITREPs, EVALs and CHIEFEVALs** (blocks 1–44). Labels and block numbers follow
  the form, and the trait standards text appears under each mark.
- **Check as you type.** Problems appear next to the field they concern, and the
  report list shows each report's status.
- **Summary groups.** Breakouts, the summary group average and the Early Promote /
  Must Promote limits, with a one-step fix when block 43 doesn't match.
- **Reporting seniors.** Saved profiles fill blocks 22–27 and 44 in one step, and the
  reporting senior's cumulative average shows what a summary group does to it.
- **Print / PDF** on the official NAVPERS forms, one report or all of them, with
  an option to mask SSNs on a working copy. Blocks whose text doesn't fit are listed.
- **Summary letters** (NAVPERS 1610/1), with saved letter details.

Apple only:

- **Block 41 Composer and YN1.** On a blank block, YN1 asks about the breakout, the
  period's accomplishments, leadership, GRGB for O-5/O-6 FITREPs and the closing,
  then drafts comments from the answers. On a block that already has text, it audits
  the comments: the breakout, the closing, measurable results, leadership for O-4 and
  above, GRGB, the substantiation the marks require, and prohibited comments. The
  audit works on any device. Chat and drafting need Apple Intelligence, and everything
  stays on the device. YN1 flags any number it can't trace to your answers. Drafts are
  suggestions: check every line before you use one.

## Files and privacy

Both versions save `.ynscribe` files, and either can open a file the other saved.
Files from before the rename end in `.navfit`; both versions still open them and save
them as `.ynscribe`.

Report data stays in the files you save. The web version blocks every network request
(its Content-Security-Policy has `connect-src 'none'`) and keeps nothing in browser
storage. The Apple version makes no network requests, and YN1 runs on the device.

## Development

The repository is an npm workspace for the web version plus an Xcode project for the
Apple version. Both run the same rules: `packages/core` is the TypeScript source, and
the Apple app's `YNScribe/Core` is a line-for-line Swift port of it.

### Web (Node 20+)

```bash
npm install
npm test             # core unit tests
npm run typecheck
npm run dev          # dev server
npm run build        # apps/ynscribe-web/dist/YNScribe.html, checked to be offline and self-contained
npm run test:edge -w ynscribe-web   # build, then end-to-end checks in Edge from file://
```

See [apps/ynscribe-web/README.md](apps/ynscribe-web/README.md) for shipping, the
release zip and the checks still done by hand on Windows.

### Apple (Xcode 26+)

```bash
open apps/ynscribe-apple/YNScribe.xcodeproj
```

Run the `YNScribe` scheme on an iPhone or iPad simulator, or on "My Mac (Designed for
iPad)". To try it, open `samples/ynscribe/Example.ynscribe`, a made-up file with
FITREPs, EVALs, CHIEFEVALs and a draft.

### Keeping the two versions in step

- `packages/core/test` checks the TypeScript rules against fixtures and against golden
  results from the first Swift app (`tools/swift_parity`, macOS only).
- A file saved by either version is byte-identical to the same file saved by the
  other, and the PDFs match.
- When you change a rule in `packages/core`, make the same change in
  `apps/ynscribe-apple/YNScribe/Core`.

## Repository layout

| Path | What's there |
|------|--------------|
| `apps/ynscribe-web/` | The web app (React + Vite, built into one HTML file) |
| `apps/ynscribe-apple/` | The Apple app: `YNScribe/Core` (the Swift port of `packages/core`), `YNScribe/UI` (SwiftUI), and `Legacy/` (the first Swift app's importer and validator, used by `tools/swift_parity`) |
| `packages/core/` | Data model, DTE lookups, `.accdb` reader and writer, the `.ynscribe` format, validation, summary groups, RSCA, form PDFs and summary letters |
| `packages/schema/` | NAVFIT98A column lists and DTE lookup snapshots |
| `samples/` | Pinned `.accdb` fixtures, NAVPERS reference prints and the example `.ynscribe` file |
| `tools/accdb_import/` | Dumps `.accdb` files to JSON (Python) for fixtures and lookups |
| `tools/accdb_export/` | Builds the empty NAVFIT98A database that **Export .accdb** writes into |
| `tools/form_templates/` | Makes the blank NAVPERS form PDFs in `packages/core/forms` |
| `tools/example_db/` | Rebuilds `samples/ynscribe/Example.ynscribe` |
| `tools/swift_parity/` | Runs the first Swift app's validator to produce the golden results |
| `tools/app_icon/` | Draws the app icon |
| `docs/` | BUPERSINST 1610.10H, for reference |

## CI and releases

`.github/workflows/ci.yml` runs on every pull request and every push to `main`:

- **Ubuntu:** typecheck, unit tests and the build. The build fails unless
  `YNScribe.html` is one self-contained offline file; the file and its checksum are
  kept as a run artifact.
- **Windows:** the end-to-end tests in Microsoft Edge, run against the built file from
  `file://`.

The Apple app and the Swift parity harness need macOS and aren't run in CI.

To publish a web release, set `version` in `apps/ynscribe-web/package.json` and push a
matching tag (for example `v0.2.0`). `.github/workflows/release.yml` tests, builds and
packages it, and attaches the zip and its checksum to a GitHub Release.
