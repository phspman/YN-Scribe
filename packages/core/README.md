# @ynscribe/core

Platform-neutral core for the YN Scribe web app: the report data model, DTE lookup
catalog, NAVFIT98A AccDB row mapping, FITREP/EVAL/CHIEFEVAL validation, and the
filled-in NAVPERS forms as PDF.
No browser or Node APIs, so the same code runs in the offline browser app and in tests.

Ported from the first Swift app (now `apps/ynscribe-apple/Legacy`):

| Module | Swift source |
|--------|--------------|
| `src/model.ts` | `Models.swift` |
| `src/lookups.ts` | `LookupCatalog.swift` (data: `packages/schema/dte-lookups.json`) |
| `src/accdb.ts` | `AccDBImporter.swift` |
| `src/validation.ts` | `FitrepValidation.swift` (same issue ids) |
| `src/accdbFile.ts` | Reads a NAVFIT98A `.accdb` directly with mdb-reader (replaces the Python dump step) |
| `src/editing.ts` | Editing rules from `EvaluationDetailView.swift`: type flags, issue → field map, form-specific block labels, reporting senior profiles |
| `src/document.ts` | The `.ynscribe` file (and older `.navfit` files): save, open (with defaults for missing fields), merge imports |
| `src/summary.ts` | Member trait average and summary group size/average |
| `src/pdf.ts` | Fills the NAVPERS 1610/2, 1616/26 and 1616/27 (REV 05-2025) forms with pdf-lib. Replaces `PDFExport.swift`/`EnlistedPDFExport.swift`, which draw an approximate copy of the form |
| `src/dates.ts` | date helpers |

## Form PDFs

`forms/fitrep.pdf`, `forms/eval.pdf` and `forms/chiefeval.pdf` are the blank
official forms. `tools/form_templates/make_blank.mjs` makes them from the
reference prints in `samples/pdf` by deleting the sample values NAVFIT98A printed
on them (everything after each page's footer). `src/pdf.ts` draws values over
them in Courier, at positions measured from the forms' own rules and boxes
(`tools/form_templates/extract_lines.mjs`, `extract_text.mjs`).

- The caller passes the template bytes (`FormTemplates`), so core needs no file access.
- SSNs print in full by default, since the form needs them. `maskSSN` prints `***-**-1234` for working copies.
- Performance comments use NAVFIT98A's grid: 92 columns at 10 point (77 at 12),
  6 lines per inch. That gives 18 lines on a FITREP and 16 on an EVAL. Every report in the fixtures fits.
- Text that doesn't fit is cut off and listed in `overflow`, so the app can say which block to shorten.
- Not printed yet: the CHIEFEVAL per-trait performance comments (AccDB `PROFDN1`–`TACDN3`,
  empty in every sample) and signatures/signature dates, which are signed by hand.

Differences from the first Swift app (`apps/ynscribe-apple/Legacy`):

- Records are plain JSON. Dates are `YYYY-MM-DD` strings, not timestamps, so they can't shift a day between time zones.
- A missing period start/end date is reported as `period.missing` instead of being treated as today.

## Tests

```bash
npm test          # from the repo root or this folder
npm run typecheck
```

- `test/parity.test.ts` imports every AccDB fixture and checks that report counts
  and validation issues match the first Swift app exactly. The expected results in
  `test/golden/legacy-swift-validation.json` come from running the Swift code itself.
  Regenerate them after changing the Swift rules with `tools/swift_parity/run.sh`.
- `test/rules.test.ts` covers each validation rule directly.
- `test/import.test.ts` covers AccDB value coercion and field mapping.
- `test/accdbFile.test.ts` reads the real `samples/accdb` files and checks they match the
  Python dumps and the Swift golden results. The Python dumps garble characters outside
  Latin-1 (’ “ ” •) in some files; the test allows for that, and a separate test checks
  that mdb-reader keeps them.
- `test/document.test.ts` covers `.ynscribe` save/open and import merging.
- `test/editing.test.ts` covers the editing rules, and checks that every validation issue id maps to a form field.
- `test/pdf.test.ts` fills each form with a made-up report and renders every fixture report.
  Set `YNSCRIBE_PDF_OUT=/some/folder` to keep the PDFs for a visual check.
