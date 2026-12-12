# fu53check (Opus): check and fix FU53, the iPhone's page file copied under its book's name

Slug: `fu53check`. Issue: FU53 (P2, iPhone; it holds 0.6.8 under the user's parity rule).
**Your branch:** `git switch -c fix/fu53-apnx-case-check 836cf451e` (fu53's tip on `fix/fu53-apnx-case`). If fu53 adds commits after its train reports, merge them into your branch with `--no-ff`.

## What fu53 built

`Scripts/agents/briefs/2026-12-11/fu53.md` is its brief. Its own commits: `25f7b3f9e` (the fix and its tests), `d101d2e61` and `77b35c510` (docs), `25454413b` (a test import), `836cf451e` (FU53's comment). `88cfe7da0` merges main.
- `PhoneImportCopyPlan.copyNames(forItemsNamed:)` (`TextMouth/Phone/PhoneImportCopy.swift`, beside `folderSharing(forItemsNamed:)`) names the first page file picked with a Kindle book `<book's name>.apnx`.
- A second page file for the same book keeps its own name, or gets a number (`Harbour 2.apnx`) if its name would meet an earlier copy's, ignoring case. The numbering is fu53's own decision.
- Five new tests in `TextMouthProductionTests/PhoneImportCopyTests.swift`. One of them, `testARunCopiesAPageFileWhereItsBookFindsIt`, runs the real copy in temporary folders.

## Your task

Review fu53's own commits, then fix what you find on your branch, with tests. Look at least at:
1. **Names.**
   - Do the copy names come from the same names `folderSharing` pairs? Check an item iCloud hasn't downloaded: is its `name` the real name or a placeholder's?
   - Can a number fall on another item's name (the person picked `Harbour 2.apnx` too)?
   - What happens to a book name with more dots (`Harbour.v2.azw3`), a page file with no stem (`.apnx`), and names in other Unicode forms (an `é` written as one character or as two) or scripts whose lowercasing differs?
   - Does a book still keep its own name everywhere?
2. **The copy.** Where `copyItem(at:)` uses the name: can two copies still meet in one folder, can a failed copy leave a name taken, and does Cancel or a stall behave as before?
3. **Tests.** Would each new test fail if its rule broke? Prove it by reading, since GitHub's test branch is busy with trains all afternoon. Do they run in both test bundles, with temporary folders only?
4. **Lean code.** `copyNames` and `folderSharing` both pair the names: can one pass serve both? Report duplication with its size.
5. **Docs.** `docs/user/adding-books.md` and `docs/architecture/state/imports-kindle.md` against the code; `doclib affected` for anything missed.
6. **fu53's numbering decision:** keep it or change it, and say which in your report.

## Checks

- `make typecheck-tests`, `make typecheck-ios-tests` and `make typecheck-ios`; `make lint-tests` and `make lint-docs`; `doclib lint --against main` and `doclib check`.
- **Train.** One train, after your fixes: `python3 -I Scripts/agents/build-train.py request --agent fu53check --branch fix/fu53-apnx-case-check --areas import,phone --classes PhoneImportCopyTests,KindlePageFileTests --note "FU53 check"`.
  - Requests made before the orchestrator's merge train leaves (about 12:50) wait in `build/orchestrator/train/held/` and then ride the train after it.
- Comment FU53 with what you found and fixed (`issuelib comment`). The orchestrator closes it at the merge.

## Read first

- `AGENTS.md`.
- `Scripts/agents/briefs/2026-12-11/common.md`. Its usage paragraph was for last night: the weekly window reset at 07:00 on December 12, so work at a normal pace.
- `Issues/FU53.md`.
- fu53's brief.
- `docs/agents/writing-docs.md`.

## Report

At most 25 lines:
- each finding with its severity, and whether it is fixed (commit) or listed;
- the break-proofs;
- the train's exact "Executed" lines for both apps;
- the checks' results;
- the docs changed;
- what is left for the merge, with any decision of yours marked as yours.
