# TL63: the TestBuild push lock serves its waiters in the order they came (GPT-6.3 Astra)

Slug: `astra-tl63`. Issue: TL63 (`issuelib show TL63`), assigned to you.
Branch: `fix/tl63-push-lock-queue-astra`, made for you from local `main`.

`Scripts/agents/github_run.py`'s `push_lock` (about line 284) guards TestBuild, the branch every GitHub run is pushed to. It polls an flock every `LOCK_POLL_SECONDS`, so when the holder lets go, whichever waiter polls next takes it, not the one that waited longest: on December 12 a train waited over an hour while three hand-sent runs that came after it took TestBuild in turn.

## Items (one commit each, with its test)

1. **Waiters go in the order they came.** A waiter takes a ticket (a numbered file beside the lock in the git common folder) and only the lowest live ticket may try the flock, which stays the actual lock. A ticket whose process has died is skipped and removed; a waiter that gives up at its limit, or is interrupted, removes its own ticket. `limit_seconds` and `progress` work as today, and `progress` names whom the waiter is behind.
2. **One ticket line, not two.** `Scripts/agents/heavy_lock.py` already keeps a numbered line that skips dead processes (`line()`, `first_in_line()`). Reuse its functions as they are, by import or through a small shared module, if they fit; don't edit `heavy_lock.py` (another branch changes it tonight). If they don't fit, say why in a comment and keep the new code short.
3. **Tests** in `Scripts/agents/tests/`, beside the push lock's existing tests: three waiters go in the order they came even when a later one polls first; a dead waiter's ticket is skipped; a waiter past its limit gives up and its ticket goes; the holder's release lets the next ticket in. Use a temporary folder as the git common folder and an injectable clock and sleep. No test may sleep for real beyond a few milliseconds.

**The live lock.** The train loop takes this lock all night with main's code. Nothing you run may take, read as a waiter, or touch the real lock or tickets (in the main checkout's git common folder), and nothing may push, call `gh`, or use the network.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL63`; `github_run.py`'s `push_lock` and its callers; `heavy_lock.py`'s line functions; the test file beside the push lock.

## Stop

Python only, so no train: run `python3 -I -B -m unittest discover -s Scripts/agents/tests` (about 15 minutes; give its counts; never under `run_locked.py`) and your file alone. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown).
