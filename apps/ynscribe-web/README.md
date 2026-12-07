# YN Scribe (web)

Offline browser app for Navy FITREPs and EVALs. The build is one self-contained
file, `dist/YNScribe.html`. Copy it anywhere (local disk, share drive) and open it in
Edge or Chrome. Nothing to install, no server.

## What works so far

- **Import NAVFIT98A** `.accdb` databases directly in the browser (mdb-reader),
  including the curly quotes and bullets the old Python dump garbled.
- **Open / Save / Save As** a `.ynscribe` file (older `.navfit` files open too). In Edge and Chrome, Save
  writes back to the opened file. Other browsers download a copy instead.
- Drag and drop a `.ynscribe`, `.navfit` or `.accdb` file onto the page.
- **Report editor** for FITREP, EVAL and CHIEFEVAL (blocks 1–44): two panes, with a
  searchable report list on the left and the form on the right. Labels and block numbers
  follow the selected form, and trait standards text from the DTE appears under each mark.
- **Validation as you type.** Problems show next to the field they concern. The
  summary at the top links to each one, and the list shows each report's status.
- **Reporting seniors**: saved profiles fill blocks 22–27 and 44 in one step. Importing
  a NAVFIT98A database adds the reporting seniors it uses.
- New report, Duplicate and Delete. SSNs are masked on screen until you click Show.
- **Print / PDF** (Ctrl/⌘+P): the report, or all reports, filled in on the official
  NAVPERS forms, with a preview, Print and Download PDF. "Mask SSNs" makes a working
  copy. Blocks whose text doesn't fit are listed so you can shorten them.
- Warns before closing with unsaved changes. Ctrl/⌘+S saves, Ctrl/⌘+O opens.

## Privacy

The built page has a Content-Security-Policy with `connect-src 'none'`, so the
browser blocks every network request it could make. Report data leaves only in
files the user saves. Nothing is kept in browser storage.

## Shipping YNScribe.html

`npm run build` writes `dist/YNScribe.html` and `dist/YNScribe.html.sha256`. The build
fails unless the page is one self-contained file with the offline policy and
no network calls (`scripts/verify-dist.mjs`). The footer shows the version
(`package.json`) and build date, so users can tell which copy they have.

Hand out `YNScribe.html` as is (share drive, email, CAC-signed download). Users
open it by double-clicking. It runs from `file://` in Edge or Chrome with nothing
to install. To check a copy is unmodified, run this on Windows:

```
certutil -hashfile YNScribe.html SHA256
```

and compare the result with the `.sha256` file.

### The user zip and releases

`npm run package -w ynscribe-web` builds the page, then writes
`release-out/YN-Scribe-<version>.zip`. The zip holds a `YN-Scribe` folder with
`YNScribe.html`, `YNScribe.html.sha256` and `Start Here.html`, a plain guide to setup on
Windows and Mac (`release/Start Here.html`, no scripts). This zip is what to hand
to users.

To publish a version:

1. Set `version` in `apps/ynscribe-web/package.json`.
2. Push a matching tag, for example `git tag v0.1.0 && git push origin v0.1.0`.

`.github/workflows/release.yml` then tests, builds and packages it, and attaches the
zip and its SHA-256 to a GitHub Release. A tag that doesn't match the version fails.

### What has been tested

`npm run test:edge` builds the page and drives the real file from `file://` in
Microsoft Edge (`BROWSER=chrome` for Chrome) with `e2e/edge.mjs`. It covers:

- the offline policy and secure context, with zero network requests and no console errors
- import of the sample `.accdb` files, including CHIEFEVAL
- Save choosing a file, then Save writing back to the same file without asking, and reopening it
- the PDF preview and download
- the unsaved-changes warning
- the fallback for browsers without the File System Access API: a file input and Save as a download

The native open/save dialogs can't be automated, so the test swaps them for
in-memory file handles. Last run: Edge 158 and Chrome 157 on macOS.

### Checks still to do by hand on Windows (Edge)

1. Copy `YNScribe.html` to the desktop and to a network share; double-click each.
   The footer shows the expected version.
2. **Import…** a NAVFIT98A `.accdb` from disk and from the share.
3. **Save** to a new `.ynscribe`, edit, then **Save** again. There should be no dialog
   the second time, and File Explorer shows the new modified time. Allow Edge's
   "Let site edit files?" prompt when it appears. Repeat on the share.
4. Close the tab, reopen `YNScribe.html`, then **Open…** the `.ynscribe` and check the edit is there.
5. **Print / PDF**: preview, **Print…** to a printer or "Microsoft Print to PDF",
   and **Download PDF**. Compare one page with a NAVFIT98A printout.
6. Try a copy that arrived by email or download (it carries Windows'
   "Mark of the Web"). It should open the same way.

## Development

```bash
npm install          # repo root
npm run dev          # Vite dev server
npm run build        # dist/YNScribe.html (+ .sha256), checked to be offline and self-contained
npm run test:edge    # build, then end-to-end checks in Edge from file://
```

`npm run build:e2e` builds the same page without the network policy, so a
browser test can load sample files over a local server.

Build notes (see `vite.config.ts`):

- mdb-reader's browser build bundles AES/hash libraries just to open
  password-protected databases. NAVFIT98A files aren't encrypted, so
  `src/mdbEnvironment.ts` replaces that module and refuses encrypted files with
  a clear message.
- `vite-plugin-singlefile` inlines all scripts and styles, so the page works from
  `file://`.
- The blank forms from `@ynscribe/core/forms` are imported with `?base64`
  (a small plugin), so they are built into the page too. The network policy allows
  `blob:` frames for the PDF preview.
