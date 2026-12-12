# b54check (Opus): check and fix B54 before its merge

Slug: `b54check`. Issue: B54 (assigned to `b54`; comment only as `b54check` if you must).

**The branch you check:** `fix/b54-copy-not-downloaded`, tip **ca7dd592b**, by b54.
**Your branch:** `fix/b54-copy-not-downloaded-check`: `git switch -c fix/b54-copy-not-downloaded-check ca7dd592b`.

## What b54 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/b54-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/b54.md`.
- **Cause:** `SyncFolderIO.run` sent every coordinated read and write to one shared utility-priority queue and blocked its caller at a higher priority (B39's inversion); on a busy simulator a write started after its 30-second limit had cancelled it, and every timeout was reported as `notDownloaded(device:)` naming the file's parent folder.
- **Fix** (`1de737fca`, `8386cb8c2`): each coordinated call runs on a serial queue of its own at its caller's priority; a body granted after its caller gave up never runs; a timeout is `SyncProblem.folderBusy`, said in the status line, the set-up refusal and a book's download in all 24 languages.
- **Proofs:** run 48955579634 (100 iterations: Mac 4400 passes, iPhone 6200, 0 failures); run 48956985179 with the fix undone (the two new `SyncFolderIOTests` failed 3 of 3 on each app). Its train at 8386cb8c2 is queued (result in `<main checkout>/build/orchestrator/train/results/b54.md`).

## Your task

1. **Review as a checker**, ranking each finding high, medium or low: one queue per call (threads, memory, a burst of calls); the late-body guard's race; every caller that used to treat `notDownloaded` from a timeout (sync set-up, join, the reader, the backup) and now gets `.folderBusy`; the sentence in every place it shows; lean code with sizes in lines.
2. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
3. **Wait for b54's train** with one background `python3 -I Scripts/agents/wait-for-result.py --agent b54`; a failure in its classes is yours to fix.
4. **The docs** b54 drafted: `docs/architecture/state/library-sync-store.md` ("SyncFolderIO and each platform's folder access") and `docs/user/syncing-your-library.md` ("The status line"). Write them on your branch, as `docs/agents/writing-docs.md` says.

## Verification, if you change code

`make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, `make typecheck-ios`; `make lint-tests`, `make lint-l10n`, `make lint-docs`, the tools tests; one train with b54's classes and yours (`--areas sync,phone`).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show B54 B39`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; each train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
