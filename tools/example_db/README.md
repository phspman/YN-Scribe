# Example database

`make_example.ts` writes `samples/ynscribe/Example.ynscribe`, a YN Scribe file for
a made-up ship, USS EXAMPLE (DDG 990). Open it in YN Scribe to demo or test the app
without real records.

```bash
tools/example_db/make_example.sh            # writes samples/ynscribe/Example.ynscribe
tools/example_db/make_example.sh out.navfit # or somewhere else
```

What's in it:

| Folder | Reports |
|--------|---------|
| Wardroom | 3 LT FITREPs in one summary group (EP / MP / P), an LTJG FITREP, an LT wholly NOB FITREP (school), and the Commodore's FITREP on the CO |
| Chiefs Mess | 2 E7 CHIEFEVALs in one summary group, 1 E8 CHIEFEVAL |
| Crew | 3 E6 EVALs (EP / MP / P), 2 E5 EVALs, 1 E4 "Progressing" EVAL |
| Drafts | An unfinished EVAL, so the validation list has something to show |

Two reporting senior profiles (the CO and the Commodore) and one summary profile are included.

Every name, DoD ID, UIC and address is fictional. SSNs all start with `000`, which
is never issued. Periodic end dates follow the DTE `PerDates` table for each grade.

`packages/core/test/example.test.ts` checks that every report outside Drafts passes
validation with no errors.
