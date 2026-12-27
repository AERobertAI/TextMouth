# Tests on GitHub Actions: time
<!-- id: tests-github-actions-time; keys: how long, minutes, slow runs, faster; src: Scripts/agents/class-times.json, Scripts/agents/ios-class-times.json -->

Part of [TextMouth's documentation](../../README.md).
How a run goes is in [Tests on GitHub Actions](testing-github.md).

## Time
<!-- id: time; keys: duration, how long, speed, performance, cache, bootstatus, simctl, minutes; src: TextMouthiOSUITests/TextMouthUITestCase.swift, .github/workflows/tests.yml, Scripts/agents/class-times.json, Scripts/agents/run-ios-ui-tests.py -->

Measured on the `macos-26` runner (Xcode 26.0.1), not yet on `xcode-27`.
The runs are listed in the report of the `cisuite` branch (`ci/suite-clean`).

- **Build:** about 8 minutes from nothing, and about 2 minutes on a Mac job with the last run's products restored (the 640 MB cache restores in 15 to 20 seconds); the iPhone app builds in 3.5.
  Package resolution takes about 20 seconds, a rebuild with no change 8 to 11, and a one-file edit 40 to 45.
  The runner has 3 cores (M1) and 7 GB, and a free account runs 5 macOS jobs at once.
- **A few areas:** 8 to 10 minutes from the push to the downloaded results on a cold cache; a request for a few classes takes 3 to 4 minutes on a warm one.
- **The full suite:** 12,468 tests took 26.3 minutes from the push to the downloaded results (run 43696270961, no failure): 3 Mac shards of 12.9, 13.8, and 14.9 minutes, and the iPhone job of 25.4.
  A train of 3 classes took 8.9 minutes (the Mac 3.6, the iPhone job 7.8).
  - A machine is ready 2 to 5 seconds after the job is queued, and setup (Xcode, XcodeGen, the cache) takes about 30 seconds.
  - **A cached build compiles only the files whose text changed.**
    `Scripts/agents/restore_mtimes.py` gives every tracked file a modification time taken from its own git blob hash, so the same text has the same time in every run, whichever run built the cached products.
    Before that, an unchanged file got one fixed time and a changed file kept its checkout time, which the cached build recorded and no later run could give back: a tree with nothing new recompiled 154 files, and a day's changes 1,562 (387 s).
    With 7 files changed, 4 compiled and the build took 109 s, and the full-suite iPhone build fell from 7.3 to 3.5 minutes.
    Putting the time back to one fixed value fails `test_the_same_text_has_the_same_time_whichever_run_it_is_checked_out_in`.
  - The shards are dealt out by the times in `class-times.json`, one shard per 600 seconds of tests.
    A whole suite's recorded times add up to 54 minutes, so it takes the four shards allowed.
    In two parts of a [shared list](testing-github-list.md) it took 32.8 and 34.7 minutes a part, the build included (run 51969473564).
  - **Building once and sharing the products** would not help: a build is now 2 to 3 minutes, and uploading and downloading the products would cost as much.
- **The iPhone job** (beside the shards): the build takes 3.5 minutes and the simulator's set-up 5.8 (its first boot about 5.7), so it is on the longest path whenever it runs the interface tests.
  - **Three cuts** after run 43716590818, whose two jobs spent 11.6 and 8.2 minutes building and 3.6 and 3.4 setting up the simulator.
    The build names one architecture, since 1,086 files had been compiled twice; the keyboard settings are no longer written (the typing tests dismiss its first-use page).
    `Scripts/agents/ios-class-times.json` held measured times, so the full suite stayed two iPhone jobs of about 26 minutes (its tests have grown tenfold since: [five jobs](testing-iphone-jobs.md#how-many-iphone-jobs)).
  - **The interface tests add the most.**
    A launch of the app takes 10 to 15 seconds on the runner's three slow cores, and the tests wait for screens.
    In a whole suite they take most of the iPhone jobs' time.
    By the recorded times they take 118 minutes over all jobs, and the unit tests 14.
    So the interface tests, not the unit tests, are what to split, and the iPhone job is the longest of a full run.
  - **Two cuts that were tried.**
    Looking with `exists` before a wait (`XCUIElement.appears(within:)`), the keyboard's one-time page checked with `exists`, and the timer test waiting for its value to change cost nothing and saved time.
    Starting the simulator while the app builds was tried and taken out: the runs that did it found `bootstatus` still waiting after 300 seconds, so did one with the change undone, and the next booted in 2.5 minutes; the cause is not known.
    A boot that never finishes stopped the interface tests of four runs (42976557216, 42979000712, 42982618359 and 43005173856), `bootstatus` printing "Waiting on BackBoard" for the whole 300 seconds.
    So the first boot is waited for 180 seconds; a device that has not booted by then is shut down, a new one is made and booted (300 seconds); and a boot that still does not finish is a failure whose message holds what `simctl` had printed and the booted devices.
  - **So a request for the phone area or a full suite waits for the iPhone job**, not for the shards.
    A request that names no interface test class and no phone area pays nothing.
- **What this Mac spends:** a merge, a push, and a wait.
  No build, no test host, no heavy-work lock.
