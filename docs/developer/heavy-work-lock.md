# The heavy-work lock
<!-- id: heavy-work-lock; keys: heavy_lock.py, run_locked.py, lock folder, build train, 8 GB memory, run_suite.py, free disk, resource_guard.py; src: Scripts/agents/heavy_lock.py, Scripts/agents/resource_guard.py, Scripts/agents/run_locked.py, Scripts/agents/build-train.py, Scripts/agents/run_suite.py, Scripts/ios/typecheck.py -->

Part of [TextMouth's documentation](../../README.md).

How this Mac runs one heavy job at a time, waits for free disk and memory, and stops a job that runs short.

**The heavy-work lock.**
The Mac has 8 GB of memory, and several builds at once freeze it, so one heavy job runs on it at a time.
The type-checks and local build train take the same lock (`Scripts/agents/heavy_lock.py`), a folder made with `mkdir` at `build/orchestrator/heavy-lock` in the main checkout, holding its owner's process ID, name and start time.
A job that finds it held says its place in line and whom it waits for, and waits, a type-check by default up to three hours.
The waiting jobs are served first come, first served: each takes a ticket (a JSON file in `heavy-lock-line/` beside the lock), and takes the lock only when no live older ticket remains; a ticket whose process ended or whose wait ran out counts for nothing.
`python3 -I -B Scripts/agents/heavy_lock.py status` prints the holder, the first-in-line mark, and the line, and changes nothing.
A lock whose owner has ended, from a crash or a killed agent, is taken over.
A type-check waits for a local train to finish building, and the reverse.
The local train never runs without the lock and marks itself first in line, so jobs that see the mark wait even if the lock is free.

**Free disk and memory.**
A type-check that ran with about 8 GB of disk free let swap fill the disk, so memory ran out and the watchdog reset the Mac (TL30).
So a job that has the lock still waits, within the same wait, while the Mac has under 10 GB of free disk or a memory level (`sysctl kern.memorystatus_level`, the percent of memory available) under 34.
Both lines come from measurements on this 8 GB Mac (TL47).

- No type-check took more than 1.8 GB of memory or 0.35 GB of disk, the commit of that freeze included.
  That freeze came from the Mac's state just after it woke, with 3 GB of swap already used.
- A Debug build of the app and its tests from an empty DerivedData took 2.9 GB of memory and 2.5 GB of disk, and lowered the memory level by 19 points.
- `make check`'s Release build (`-Osize`, the whole app in one compiler) took 2.7 GB of memory and 1.8 GB of disk, and lowered the memory level by 23 points, from 53 to 30.
  That was before the light build generated each module's code as one unit, which takes the compiler more memory ([The light build](building-release.md#the-light-build)); it is not measured again here yet.
- Each line is its stop line (below), plus the most a job was measured to need, plus a margin.

When the wait ends first, the lock goes back and the job is refused with a sentence naming the line it crossed.
While a type-check's build or a `run_locked.py` command runs, `Scripts/agents/resource_guard.py` looks every second and stops the job's whole process group, within about 3 seconds, when the memory level falls under 10 or free disk under 5 GB: exit status 4, "stopped to protect the Mac".
A reading that cannot be had counts as short at the start, and stops a running job after three looks in a row.
When free disk measures below the start line, a type-check holding the lock removes unused work folders directly under `build/typecheck/` one at a time, reporting each folder's size and stopping as soon as the reading meets the line.
It starts with interrupted removals (`.removing-*`), then tries the other platform's folders, then its own, saving the folders it needs for packages and the build for last.
Only `ios` and `macos` folders, with or without `-tests`, `-tests-census` or `-strings`, and `.removing-*` folders qualify.
It skips `results/`, files, symbolic links and folders whose `.in-use` names a running process.
A stale or unreadable mark gives no protection.
If disk is short, `--no-lock` only lists work folders, while a refusal lists what remains after any cleanup.
A remote train or suite skips the heavy-work lock but still waits for [its turn to push](testing-github.md#what-runs-where).
`python3 -I -B Scripts/agents/resource_guard.py` prints the readings and any line crossed; the `TEXTMOUTH_GUARD_*` variables move the lines, and 0 turns one off.

## Testing the heavy-work lock
<!-- id: testing-heavy-work-lock; keys: test discovery, temporary locks; src: Scripts/agents/tests/test_heavy_lock.py, Scripts/agents/tests/test_run_locked.py, Scripts/agents/tests/test_resource_guard.py, Scripts/agents/tests/heavy_lock_case.py, Makefile -->

`Scripts/agents/tests` holds the tests of the lock, the train, `run_locked.py`, `run_suite.py`, `copy_phases.py`, and `regenerate-project.py`: `make tools-tests`, or one file with `python3 -I -B -m unittest discover -s Scripts/agents/tests -p` and its name.
They use temporary locks and folders, a fake command for the suite, and a stand-in for xcodegen, so none runs xcodebuild or touches the real lock.
Lock tests import `heavy_lock_case` to turn the guard off by default even when run alone, and need a separate run because `make check-selftest` selects only `test_*_paths.py` here.
The tests of the GitHub runs add a fake `gh`, a bare throwaway repository as the push target, and a pretend clock, so none reaches GitHub or waits.
