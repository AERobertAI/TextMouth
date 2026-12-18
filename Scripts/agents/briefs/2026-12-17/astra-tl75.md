# TL75 and TL76: one ticket queue for the heavy-work lock and the TestBuild push lock (GPT-6.3 Astra)

Slug: `astra-tl75`. Issues: TL75 and TL76 (`issuelib show TL75`, `issuelib show TL76`), both assigned to you.
Branch: `fix/tl75-lock-tickets-astra`, made for you from local `main` after TL63's merge (e3b1f0ae9).

You built TL63's push tickets (`Scripts/agents/github_run.py`, `_push_ticket` and `_push_ahead`). Its checker moved their clock to `time.clock_gettime_ns(time.CLOCK_MONOTONIC)`, because Apple's Python 3.9 counts `time.monotonic_ns()` from each process's own start. Read the merged code first: it is the base.

`Scripts/agents/heavy_lock.py` keeps the Mac's one-compile-at-a-time lock: a folder made with `mkdir` (`LOCK`), an owner record inside it, and a line of tickets (`heavy-lock-line`, files named by `time.time_ns()` and the process id). It judges the owner and every ticket by `kill(pid, 0)` alone.

## Items (one commit each, with its tests)

1. **One ticket queue, shared.** Move the push tickets into one small module beside them, used by both the push lock and the heavy-work lock, so there is no second copy. A ticket is locked with `flock` before it is published, so the kernel lets go when its process ends. It is named by the monotonic clock above. It holds its owner's description and its own deadline.
2. **The heavy-work lock judges its owner by a lock the kernel drops (TL75, medium).** A new holder keeps an `flock` on a file in the lock folder, and a waiter that can take that `flock` knows the holder is gone, whatever process now has its id. A holder with no such file (an old copy of this script, below) is still judged by its id, but also by that process's start time: a process that started after the lock folder was made is not its owner.
3. **No race at a stale lock (TL75, low).** Two waiters that both find a stale lock must never let one remove the other's fresh lock. Re-check what you remove, under a lock of its own, so only one waiter breaks a stale lock at a time.
4. **The heavy-work line uses the shared tickets (TL75, low).** A waiter killed in line drops out when its process ends, even if a new process takes its id. A step of the wall clock can't reorder the line.
5. **TL76.** The push queue's waiting message names the run, for example "Test build: train 1217-1800", taken from `run_remotely`'s description, not the commit. A waiter that is alive but past its own deadline stops counting, so a frozen sender holds up no one past its limit.

## The transition: old copies keep running for days

The heavy-work lock and the push lock are taken all night, by the train loop and by type-checks run from every agent's worktree. Each runs the copy of these scripts on its own branch, so older copies will take these locks next to yours until every branch has merged main. Whatever you change:

- **Never two holders.** An old-copy holder keeps a new waiter out, and a new holder keeps an old-copy waiter out. The `mkdir` folder stays the heavy-work lock that both copies see, and the push lock's `flock` stays the push lock.
- An old copy that takes no ticket may go ahead of the line, as it does today. That is acceptable; a lock held twice is not.
- Write a test that runs main's copy of `heavy_lock.py` (`git show main:Scripts/agents/heavy_lock.py`, written to a temporary folder) against yours, in one temporary lock folder, both ways round.

## Never touch the live locks

Every test uses a temporary folder for the lock, the line and the git common folder, with an injectable clock and sleep. No test may sleep for real beyond a few milliseconds. Nothing you run may take, wait for, read as a waiter, or remove the real heavy-work lock or line (the main checkout's `build/orchestrator/heavy-lock*`), or the real push lock or tickets (the main checkout's git common folder). Nothing may push, call `gh`, or use the network. Kill only processes your own tests start. Every `rm` uses a literal or relative path.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL75`; `issuelib show TL76`; `heavy_lock.py` whole; `github_run.py`'s push lock and its callers; `docs/agents/heavy-work-lock.md`; the tests beside both.

## Stop

Python only, so no train. Run `python3 -I -B -m unittest discover -s Scripts/agents/tests` (about 15 to 25 minutes; give its counts; never under `run_locked.py`), and each test file alone with `python3 -I -B -m unittest discover -s Scripts/agents/tests -p <file>`. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown), and say how an old copy and a new copy share each lock.
