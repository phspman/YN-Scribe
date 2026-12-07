# AccDB import tools

Clean-room dump of NAVFIT98A `.accdb` files to JSON for the Apple app and its tests.

## Setup

```bash
cd <repository root>
python3 -m venv .venv
.venv/bin/pip install -r tools/accdb_import/requirements.txt
```

## Dump one database

```bash
.venv/bin/python tools/accdb_import/dump_accdb.py samples/accdb/chief-test.accdb \
  -o /tmp/chief-test.json
```

DTE lookups (also write compact app catalog):

```bash
.venv/bin/python tools/accdb_import/dump_accdb.py samples/accdb/NF98A_Dte.accdb \
  -o packages/schema/nf98a-dte.json \
  --lookups-out apps/ynscribe-apple/YNScribe/Resources/Lookups/dte-lookups.json
```

## Dump all pinned fixtures

```bash
tools/accdb_import/dump_all.sh
```

Writes:

- `apps/ynscribe-apple/Legacy/Fixtures/*.json` — user DBs
- `apps/ynscribe-apple/YNScribe/Resources/Lookups/dte-lookups.json` — picker seed data
- `packages/schema/*.json` — column lists + full DTE dump

## Known gap

`PerformanceTraits` in `NF98A_Dte.accdb` fails with `access-parser` (memo overflow). Trait titles by report type remain incomplete; FITREP trait keys are hard-coded from observed AccDB columns + NSTC block map.
