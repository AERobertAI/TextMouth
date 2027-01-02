# Tests on GitHub Actions
<!-- id: tests-github-actions; keys: CI, hosted runner, xcode-27, workflow, shared list; src: .github/workflows/test-build.yml, .github/workflows/tests.yml, Scripts/agents/github_run.py -->

Part of [TextMouth's documentation](../../README.md).

Agents' tests and the merged suite run on GitHub's Macs through [a shared list of parts](testing-github-list.md).
That page covers sending the list and reading each result.
[The release candidate](building-release.md#the-release-candidate-on-github) uses a list of its own at each version bump.
This page covers the common push queue, standalone runs and the limits of a runner.

## What runs where
<!-- id: what-runs-where; keys: CI, concurrency group, cancel-in-progress, queue, serialize pushes, typecheck; src: Scripts/agents/github_run.py, Scripts/agents/run_suite.py, .github/workflows/test-build.yml, .github/workflows/tests.yml, Scripts/agents/mac-list.py, Makefile -->

- **On this Mac** the sender checks the tree, pushes to `TestBuild` and brings the results back.
  Lists, `run_suite.py --remote` and other senders take turns in arrival order.
  All worktrees share the exclusive `flock` on `textmouth-testbuild-push.lock` in the git common folder.
  Senders take numbered tickets in `textmouth-testbuild-push.lock-line/` beside it and clear abandoned tickets.
  Only the first live sender tries the lock.
  `github_run.py` holds the lock while it waits for earlier runs to end (390-minute limit), pushes and waits for GitHub to list that commit's run (90-second limit, checked after each poll).
  Registration usually takes seconds, but if the lookup fails or times out, the lock is released and a push can cancel the unseen run.
  A sender watching a run keeps its place through any [re-run of lost jobs](#when-no-runner-took-a-job), then lets the next push go before downloading.
- **On GitHub** the jobs generate projects, build and test.
  Only GitHub runs the iPhone simulator.
- **Local checks** include the quick compile, lints and the orchestrator's `make check`.

## How a run goes
<!-- id: how-run-goes; keys: CI, matrix, workflow_call, build-for-testing, simulator, artifact, xcresult, xcodegen; src: Scripts/agents/run_suite.py, .github/workflows/tests.yml, .github/workflows/test-build.yml, .github/workflows/check.yml, Scripts/agents/class-times.json, Scripts/agents/plan_shards.py, Scripts/agents/run-on-runner.py, Scripts/agents/alert_sounds.py, Scripts/agents/test_command.py, Scripts/test/run-area.py -->

[Shared lists](testing-github-list.md#how-the-jobs-share-a-list) use the `list` job instead of the separate jobs below.

1. **The standalone request.**
   The sender adds `.github/test-request.json` to the tree under test.
   A standalone suite asks for four Mac shards, with the classes divided by their measured times (`Scripts/agents/class-times.json`).
2. **Plan** (Linux, seconds).
   `Scripts/agents/plan_shards.py` reads the request and decides how many test jobs to start, whether to build the iPhone app (`"ios": false` leaves it out) and whether to build from nothing (`"cold": true`).
   The job's summary and its log say in one sentence how many of the iPhone's classes the request runs ("4 of the iPhone's 419 test classes").
   The jobs are in `.github/workflows/tests.yml`, which `test-build.yml` (a push to `TestBuild`) and `check.yml` (the gate on main) both call.
3. **Test** (macOS, one job per shard).
   - Each job restores the latest available Mac build for its Xcode version from the daily cache unless the request is cold,
   - restarts the audio service,
   - generates the project, and
   - runs its share of the classes through `Scripts/agents/run-on-runner.py`, which uses `Scripts/agents/test_command.py`, sets a 2-minute limit per test and applies the skip list.

   The host-free tests run beside the hosted ones (`Scripts/agents/bundles_beside.py`), and the two kinds are dealt to the jobs apart, each evenly.
   In a job with both kinds, a class that was asked for and never ran fails the job, unless a test of it is left out by name.
   Each uploads its log and summary as `shard-results-N`.
   When the request has `"no_warnings": true`, as the standalone full suite (`run_suite.py --remote`) and `check.yml` send, a shard whose build shows a Swift warning fails by `make check`'s rule, though every test passed.
   At the end of a Mac job, `alert_sounds.py` checks `systemsoundserverd`'s log for the test host and fails the run naming the test if it beeped (`"alert_sound_probe": true` plays one beep on purpose to test it, TL105).
4. **Size** (macOS, beside the shards), when the request asks for `ios_size`, `mac_size`, or both: it measures each app asked for as it ships (see [the iPhone app's size](building-ios.md#the-iphone-apps-size) and [the Mac app's size](building-release.md#the-mac-apps-size-on-github)).
   A measurement that fails is one `Size: not measured:` line, never a failed job.
   It takes a macOS job from the Mac's shards, and is a full suite's sixth, which waits for a runner.

### The iPhone job
<!-- id: run-iphone-job; keys: build-for-testing, simulator, iPhone 17, iOS 27.2, xcodebuild, downloadPlatform, ios-ui-summary; src: Scripts/agents/run-ios-build.py, project.yml -->

5. **The iPhone app** (macOS, beside the shards).
   A standalone run can cache a finished Simulator build per commit so the next run starts with the most recent products.
   The device build runs in the size job, outside that cache.
   [Shared lists](testing-github-list.md#how-to-use-a-list) reuse products within a job.
   `Scripts/agents/run-ios-build.py` runs `xcodebuild build-for-testing` on the `TextMouthiOS` scheme for a generic iOS Simulator destination, naming the runner's own architecture (`ARCHS=arm64`).
   It compiles the app and its two test bundles, `TextMouthiOSTests` and `TextMouthiOSUITests`, without signing.
   The scheme's test action builds Debug.
   The [release candidate](building-release.md#the-release-candidate-on-github) builds the unit tests separately in Release.
   The `xcode-27` image has the iOS 27.2 runtime, so the platform download (`xcodebuild -downloadPlatform iOS`) should fetch nothing; it stays as a safety net.
   It uploads `ios-summary.txt`, `ios-errors.txt` (repository-relative `path:line:col: error: message` or `error: message`) and `ios.log`.
   A build that does not compile is a result, not a failure of the job.
   Before the build a stamp of the toolchain empties a restored module cache made on another runner image.
   A build that still fails with a cache error (a stale module, a missing module, or a missing dependency scan) is tried once more ([A cache made on another runner image](building-ios.md#a-cache-made-on-another-runner-image)).
   A `fatal error:` after an absolute path, line and column counts against that file (for example, a missing header) unless it matches one of those cache errors.

### The iPhone tests
<!-- id: run-iphone-tests; keys: ios-ui-summary, ios_ui_tests, counts_by_bundle, PARALLEL_WORKERS, result bundle, keyboard preferences, NOT ASKED; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/ios_ui_tests.py, TextMouthiOSUITests/ReaderUITests.swift, TextMouthiOSUITests/SearchUITests.swift, TextMouthiOSTests/PhoneValueRowTests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, project.yml -->

   - **The iPhone tests.**
     Then `Scripts/agents/run-ios-ui-tests.py` runs `TextMouthiOSTests` (the iPhone's own unit tests and those it shares with the Mac) and `TextMouthiOSUITests` (the interface tests) with `xcodebuild test-without-building`, in an iPhone 17 simulator on the image's iOS 27.2 runtime.
     The image has an iPhone 17 there, and the script makes one if it is missing.
     It does so when the request asks for them (`ios_ui_tests.py` decides):
     - every full suite,
     - a request for the area `phone` or `all`, or
     - a request that names a class of either bundle in `classes` (`ReaderUITests`, `SearchUITests`, `PhoneValueRowTests`, and so on; the Mac's runner moves those names aside, since `run-area.py` does not know them, and a request that names classes runs those classes alone, each in its own bundle).

     The unit tests run first, and the interface tests wait out [a new simulator's first minutes](testing-iphone-jobs.md#a-new-simulators-first-minutes).
     `"ios": false` leaves the whole iPhone job out, and `"ios_ui": false` only the tests.
     `"ios_ui": true` runs every iPhone class, but only when the request names none: with one named, it runs the named ones alone.
     The job restarts the audio service as the shards do.
     The tests run in one simulator: two clones (`PARALLEL_WORKERS`) took no less time on the runner's three cores, and xcodebuild printed no failure message for a failed test then.
   - **Its results** are `ios-ui-summary.txt` and `ios-ui.log`.
     The summary holds:
     - the first line `iOS UI tests: PASSED`, `FAILED`, `NOT RUN` or `NOT ASKED`, which keeps its name though it is the verdict of both bundles;
     - the Executed line;
     - a `Unit tests (TextMouthiOSTests): N ran, S skipped, F failed` line and an `Interface tests (TextMouthiOSUITests): ...` line, or `not asked` for a bundle no asked class is in;
     - the simulator;
     - the minutes;
     - `FAILED Class.test (Bundle) at file:line: message` for each failed test, as the Mac's runs print them with the bundle added;
     - `Skipped Class.test: why`; and
     - `Reason:`.

     A test that began and has no outcome line, because the host app crashed in it or the time limit stopped the run there, is named as failed, "started and never finished".
     A failed run also uploads both runs' result bundles (`ios-ui-result-bundle` and `ios-unit-result-bundle`, 3 days), with the screenshots and element trees the tests attached.
   - **A failed or missing iPhone test fails the iPhone job, and nothing else.**
     The script exits 1, the job turns red, and the later steps still run; the join keeps the Mac tests' verdict from `run-summary.txt`, which no iPhone test can change.
     A bundle that gives back fewer results than its asked classes hold (a unit test missing, or the whole unit bundle, though xcodebuild said it succeeded) fails the run too, with a reason that names the bundle.
     Each bundle's count is checked on its own, from the sources (`ios_ui_tests.counts_by_bundle`, which reads each folder's Swift files and subfolders as `project.yml` compiles them).
     Methods inside `#if DEBUG` count only for Debug runs.
     The counter follows test classes that inherit from a shared base and counts methods with attributes (`@MainActor func testA()`) or in an extension.
     A Python test fails if any `func test` in either folder is left uncounted.
     The run's page (`summary.md`) and `run_suite.py --remote` show `iOS UI tests: ...`, the Executed line with each bundle's count, each failed test, and each that passed on [a second try](testing-iphone-jobs.md#springboards-crash-and-the-second-try).

### Collecting and reading the results
<!-- id: run-collect-results; keys: merge_shards, test-build-results, run-summary, artifact, summary.md, Run on GitHub; src: Scripts/agents/merge_shards.py, Scripts/agents/run_suite.py, Scripts/agents/github_run.py, Scripts/agents/mac-list.py -->

6. **Collect** (Linux, seconds).
   `Scripts/agents/merge_shards.py` joins the shards (and the iPhone and size jobs' files) into one `test-build-results` artifact:
   - `run-summary.txt` (the form `summarize` reads: the Executed line, each FAILED and ERROR line, a last line of PASSED or FAILED),
   - `run.log` (the shards' logs one after another),
   - `summary.md`,
   - `request.json`,
   - `ios-summary.txt`,
   - `ios-errors.txt`,
   - `ios.log`,
   - `ios-ui-summary.txt`,
   - `ios-ui.log`, and
   - `mac-size-summary.txt` and `mac-size.log`.

   The run fails if any shard failed or reported nothing.
   The iPhone build never decides that: it is shown beside the verdict.
7. **On the Mac** `run_suite.py --remote` waits for that commit's run and downloads the joined artifact.
   It judges the Mac tests by the log, lists Swift warnings and reports iPhone errors by file, test failures by bundle and retries.

## Reading a run
<!-- id: reading-run; keys: troubleshooting, failed run, cancelled run, artifact, retry, gh CLI; src: Scripts/agents/run_suite.py, Scripts/agents/mac-list.py, .github/workflows/tests.yml -->

- **For a list**, use the [logs and recording of each part](testing-github-list.md#the-logs-and-the-recording).
- **For a standalone suite**, `run_suite.py --remote` writes the log to LOG and keeps each download in a new directory beside it, `LOG.remote-1`, `LOG.remote-2` and so on.
- **By hand:** `gh run list -R AERobertAI/TextMouth --branch TestBuild`, then `gh run view <id>` for the jobs and `gh run download <id> -n test-build-results -D <new empty folder>` for the files.
  A shard's own files are the artifacts `shard-results-1` to `-4`, kept for two days; the joined one is kept five.
  The run's page also shows `summary.md`.
- **Counts:** a run's tests are counted from the log's own `Test Case` lines.
  xcodebuild's closing `Executed` line counts only the test host's last launch, so restarts understate it (a shard that restarted 14 times said 967 tests for 2,882 results).
- **A standalone suite** returns 1 for a test failure.
  A failed push or a run that left no usable verdict returns 4.
  If the suite cannot write `LOG`, it returns 4 and names the downloaded log.
  An overlapping push can cancel a run, in which case the sender names the possible cause if it can.

### When no runner took a job
<!-- id: github-lost-jobs; keys: rerun_lost_jobs, runner shortage, TL39, overwrite, attempt; src: Scripts/agents/github_run.py, Scripts/agents/run_suite.py, .github/workflows/tests.yml, Scripts/agents/tests/test_github_run.py, Scripts/agents/tests/test_workflow.py -->

A [shared list](testing-github-list.md#how-to-use-a-list) asks for missing parts in a new run.
For a standalone suite, `github_run.rerun_lost_jobs` can ask GitHub once to try the lost jobs again in the same run.
Look for `job(s) never had a runner` and `re-running them once` in the sender's progress.
Older summaries called this “Jobs lost to GitHub's runner shortage and re-run once”.

GitHub either says no runner took the job or shows it cancelled before its first step.
A cancelled run stays cancelled.
If any job except the join started and failed, the sender names both sets of jobs and keeps the first verdict.
GitHub would repeat every failed job, so a second pass could hide a failure.
The join runs again because missing results alone can make it fail.

Jobs that passed keep their artifacts.
The sender checks that the join can replace `test-build-results` (`overwrite: true`) and that its place in line lasts long enough for a whole attempt.
To check the result, compare each repeated job's upload ID with the ID in the second join's download log.
The join also gives the combined result a new ID.

## What differs from this Mac
<!-- id: what-differs-from-this-mac; keys: coreaudiod, virtual machine, spindump, thread pool starvation, skip list, test timeout, no_skips; src: TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Services/VoiceCatalog.swift, TextMouthProductionTests/EpisodeDownloadContinuationTests.swift, TextMouthProductionTests/PreRenderedSpeechInvalidationTests.swift, TextMouthProductionTests/EndBehaviorMatrixTests.swift, TextMouth/Parsers/ParserUtilities.swift, TextMouthProductionTests/VoiceCatalogTests.swift, TextMouthProductionTests/ReadingListReaderTests.swift, TextMouthProductionTests/ImportProgressTests.swift, TextMouthProductionTests/RetainedPackageImportTests.swift, TextMouthProductionTests/PodcastChaptersHeadingsTests.swift, TextMouthProductionTests/PublishedFileProgressTests.swift, TextMouthProductionTests/ReaderAudioFailureTests.swift, Scripts/agents/run-on-runner.py, Scripts/agents/runner_settings.py, Scripts/agents/runner_diagnose.py, Scripts/agents/runner_audio_probe.py, Scripts/agents/runner_ax_probe.py, Scripts/agents/runner_goldens.py, .github/workflows/tests.yml -->

The runner is a virtual machine: macOS 27.0.1 on arm64 (this Mac runs 27.2.1), no display session, no sound hardware that works, and no Accessibility permission.
These limits and what follows were seen on the `macos-26` image (macOS 26.7.2), not yet on `xcode-27`.

- **Audio.**
  AudioQueue cannot start there ("_Start: Error (-4) getting reporterIDs"), though the machine lists an Apple Virtual Sound Device.
  The workflow's "Restart the audio service" step restarts `coreaudiod` before tests.
  Tests reading silent audio files took a minute with that step instead of reaching their 5-minute limits.
  In the reading-list area, 101 tests took 63 seconds, and without the restart each of its tests waited 300 seconds.
  A virtual device installed from Homebrew did no better than the restart alone.
  Tests that decode audio hung once: the spindump of one (run 42856695469) shows `AudioMediaProbe.decodesSamples` in `-[AVAssetReaderTrackOutput copyNextSampleBuffer]`.
  Now `AVAssetReader` decodes in 0.06 to 0.15 s (a probe, request key `audio_probe`), so the hang has not been seen again, and 87 audio tests left the skip list.
  With every skip off, the 24 audio classes ran 598 tests in 183 s, and only 2 `AudioEngineBehaviorTests` failed, since AudioQueue cannot start; their offline renders no longer start it (the engine builds its graph at the first play), so they run there now (Tests left out, below).
  The app still holds one thread for a hung read (see The audio-decoding hang under Rules the runner's failures led to).
- **A blocked call in the concurrency pool starves the app.**
  Swift's pool has one thread for each core, and the runner has 3 or 4.
  `AVSpeechSynthesisVoice.speechVoices()` waits on a semaphore with no limit that the runner's speech service never signals, so three listings in pool tasks hold all three threads, and every other task of the process (a download's, a reader's, a test's) waits behind them.
  The spindumps of `EpisodeDownloadContinuationTests.testACancelAfterTheListenerPlayedAgainSaysNothing` and `PreRenderedSpeechInvalidationTests.testChangingThePunctuationPausesNeverPlaysTheOldPauses` showed it.
  They show "Workqueue exceeded cooperative thread limit", three threads in `VoiceCatalog.installedVoices()`.
  So did the first reading-list hang.
  The listing runs on one dispatch queue (`VoiceCatalogTests.testListingsThatNeverComeBackLeaveTheConcurrencyPoolFree`).
  `ReadingListReaderTests`, `EpisodeDownloadContinuationTests`, `PreRenderedSpeechInvalidationTests`, `EndBehaviorMatrixTests`, `ImportProgressTests` and `RetainedPackageImportTests` all pass with no skips.
- **Keyboard navigation** is off on a runner, so the tests that press Tab through a hosted window skipped.
  On runners only, `Scripts/agents/runner_settings.py` turns it on with `defaults write NSGlobalDomain AppleKeyboardUIMode -int 2`, so 3 of the 4 skipped `BookmarkKeyboardAccessTests` run.
- **Probes** are request keys sent by hand with `github_run.py`; ordinary suites leave them unset, and nothing they print is a verdict.
  `diagnose` times the machine, package resolution, a build with no change, and a leaf and a hub edit, and names the files recompiled (`runner_diagnose.py`).
  `audio_probe` asks whether audio decodes (`runner_audio_probe.py`), `ax_probe` whether a process can be an accessibility client (`runner_ax_probe.py`), and `parallel_workers` (2 or 3) runs the tests in clones of the test host.
  `voiceover_probe` asks whether VoiceOver starts, moves, and speaks in a test ([VoiceOver tests on GitHub](testing-voiceover.md)).
  `flac_block_size_probe` lets `FLACEncoderTests` open files that end the test host if the app's guard against them fails (B331).
  `update_goldens` (with `no_skips`, as one shard) records `DocumentGoldenTests`' goldens on the runner and prints them into `run.log`, from which `runner_goldens.py extract` takes them ([Recording new goldens](testing-goldens.md)).
  It records, answers no question, and writes only into the runner's checkout.
  Parallel hosts ran 22 classes (553 tests) in 224 s against about 406 s in one, but their log is in Swift's "Test case 'X.y()' passed on 'My Mac (pid)'" form, which the log readers in the runner, the merge and `run-area.py` do not count ("Executed 0 tests"), so they are not used.
- **The 2-minute limit.**
  With `-test-timeouts-enabled`, xcodebuild rounds the allowance up to a whole minute, so the runner sets 120 seconds.
  A timeout fails the test and restarts the host so testing can continue.
  Unless the test logged an error first, the summary adds `at (no location):` and the log's `exceeded execution time allowance of 2 minutes` to `FAILED Class.test`.
  A hang costs about 2 minutes instead of 5 or more (the first full run spent 80 minutes on 214 tests).
  The slowest test on this Mac takes 21 seconds.

### Tests left out
<!-- id: tests-left-out; keys: runner-skips.conf, skip list, no_skips, Not run on GitHub, virtual machine; src: Scripts/agents/runner-skips.conf, Scripts/agents/runner_skips.py, Scripts/agents/run-on-runner.py, Scripts/agents/tests/test_run_on_runner.py, Scripts/agents/github_run.py, Scripts/agents/mac-list.py, Scripts/test/run-area.py -->

- **Tests left out.**
  `Scripts/agents/runner-skips.conf` lists 23 tests and one class the runner leaves out.
  Each is `Class.testName  # reason`, or `Class  # reason` for a whole class, and each reason says why the test cannot work on the runner and that it still runs on this Mac.
  The audio tests that once hung in `AVAssetReader` run again.
  `AudioEngineBehaviorTests`' two offline render tests of a refused chunk, `testARefusedRenderIsReportedAtOnce` and `testARenderHandsTheSynthesizerTheTextGuarded`, run there.
  They skip themselves, as `testARefusedRenderIsRenderedAgainStrictlyGuarded` does, since the runner's voice renders the raw chunk.
  This Mac's voice does too on macOS 27, so all three skip here as well; a scripted refusal checks the engine's side (each refusal logged, the retry strictly guarded) on both, in `SpeechWriteTraceTests.testARefusedRenderIsWrittenAgainOnAFreshWriter`.
  The families that stay out:
  - 17 tests of Vision's text recognition, which fails with no error on the runner's macOS 27.0.1 and reads correctly on 27.2.1;
  - `OggAfconvertTests` and `OggAudioConverterTests` (1 each): they pass Ogg to Apple's decoders, which once locked up a Mac, so no run is allowed to exercise them;
  - `BookmarkKeyboardAccessTests` (1): with Keyboard navigation on, the focus never settles in a session with no active window;
  - `FormattedTextAccessibilityTreeTests` (the class) and `FormattedTextScriptTests.testAnAccessibilityPressOnAParagraphPlaysFromIt` (FR78): they read WebKit's accessibility tree of the formatted text as an accessibility client.
    A page's web process answers a client only if it holds the Accessibility permission, which the runner's test host lacks: train 1207-1453 saw 7 elements and no web area (the cause is read from WebKit's sources, not measured).
    They skip on this Mac too unless its test host holds the permission; interface tests read the tree through `XCUIElement` (see [Tests of the formatted Book content](testing-formatted-text.md)).
  - One each from `IntegrationPersistenceTests` and `LibraryLaunchFilesTests`, described below.
  A request sent by hand with `"no_skips": true` runs the omitted tests to check which entries are still needed.
  Ordinary suites leave it unset.
  The file is read strictly: a line that does not parse stops the job, and `test_run_on_runner.py` checks that each entry names a test class, and a test of that class where it names one, that its reason says the Mac still runs it, and that version control keeps the file.
  A run's `summary.md` says how many entries it left out.
- **The Mac's actions for Shortcuts** (`AppActionsMacUITests`) have never run.
  Apple's AppIntentsTesting needs a macOS as new as its Xcode, which the runner's isn't, and one missing symbol keeps the whole test bundle from loading.
  So `runner_mac_ui.py` compiles the class only when a request names it.
- **Check the skip list** against the classes you requested.
  Report skipped tests as unverified, even when the part passed.
  A part in which all tests were skipped fails.
- **Accessibility tests run.**
  Every hosted test reads the window through the accessibility server, as VoiceOver does, so none skips for want of a client; only those that open a pop-up's menu run solely on the runner (see [Tests that skip](testing.md#tests-that-skip-in-an-ordinary-run)).
- A test must not pin a limit that depends on a machine's speed: a search time tuned on the runner, and AppKit's type-select wait (under 1.0 s on this Mac, 1.2 to 1.3 s on the runner), each failed on the other machine.
  Pin margins every Mac meets.

## Rules the runner's failures led to
<!-- id: runner-failure-rules; keys: cancellation, hang, timeScale, time scale, deadline, flaky, race; src: TextMouth/Services/VoiceCatalog.swift, TextMouthProductionTests/HostedTestIsolationSupport.swift, TextMouthProductionTests/EpisodeDownloadContinuationTests.swift, TextMouthProductionTests/PreRenderedSpeechInvalidationTests.swift, TextMouthProductionTests/ReadingListReaderTests.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/XMLInputGuard.swift, TextMouth/Parsers/PackageSAXParser.swift, TextMouthProductionTests/VoiceCatalogTests.swift, TextMouthProductionTests/OfficeXMLGuardTests.swift, TextMouthProductionTests/OwnReaderCancellationTests.swift, TextMouthProductionTests/XMLInputGuardTests.swift, TextMouthModuleTests/KF8HostileFileTests.swift, TextMouthModuleTests/MOBIHostileFileTests.swift, TextMouthProductionTests/SpeechBufferSynthesizerTests.swift, TextMouthProductionTests/AudioEngineBehaviorTests.swift, TextMouthProductionTests/AudioSectionSaveTests.swift, Scripts/agents/run-on-runner.py -->

- **Voice listings leave the concurrency pool free** (`VoiceCatalogTests.testListingsThatNeverComeBackLeaveTheConcurrencyPoolFree`).
  Each `VoiceCatalog` has a serial queue that skips replaced requests and starts each listing on a separate thread.
  After `listingDeadline` (10 seconds) the queue moves on even if that thread stays stuck, so `VoiceCatalog.shared` can refresh.
  `waitUntilListed(limit: 15)`, which only tests call, returns false if its wait expires.
  Book Settings waits for nothing: it opens at once and offers the voices as soon as they are listed.
  The Mac tests these paths in `testAListingCancelledWhileItWaitsOnTheQueueIsSkipped`, `testAListingThatNeverReturnsIsGivenUpOnAndTheNextOneIsListed` and `testWaitingForAListingThatDoesNotEndGivesUpAtItsLimit`.
- **A cancel is heard at once** (`OfficeXMLGuardTests.testCancelLandsInTheMiddleOfARead`, `OwnReaderCancellationTests.testCancelPartwayThroughALargeWordDocumentIsHeardAtOnce`).
  `XMLInputGuard`'s attribute-count scan of the whole part, which runs before the parser, asks every 4,096 start tags whether the import was cancelled.
  `XMLInputGuard.problem(throwingWhenCancelled:)`, which `PackageSAXParser.parseDocument()` uses, throws `ImportCancelled` for a scan it did not finish (it never answers nil for one, so a caller cannot forget to ask before it hands the part to a parser).
  `XMLInputGuardTests.testACancelledImportEndsTheGuardsScanAtOnceAndNoParserSeesThePart` measures the scan against the same scan uncancelled on the same machine, so it holds on both machines with no scale.
- **Timing tests that cannot compare the app with itself** (`KF8HostileFileTests`, `MOBIHostileFileTests`): their limits are multiplied by `TestMachine.timeScale`, which is 1 unless the runner's script sets `TEXTMOUTH_TEST_TIME_SCALE` (2.5, through `TEST_RUNNER_TEXTMOUTH_TEST_TIME_SCALE`).
  The development Mac sets nothing, so its limits are as written, and a value below 1 is read as 1.
  The iPhone's tests run on GitHub alone and take 2.5 by themselves.
  A request may carry `time_scale` to try another, from 1 to 10; anything else (a word, a truth value, 0.5, 1000) makes the run fail with its results written and no test run ("FAILED: the request's time_scale ...").
  A new timing test that has no uncancelled run of its own to compare with uses `TestMachine.allowed(seconds)`.
- **The audio-decoding hang** in `AVAssetReaderOutput.copyNextSampleBuffer()` has not recurred on the runner, where audio-reading tests run.
  `AudioMediaProbe.duration(of:decoding:deadline:)` lets tests supply the decode check and its deadline (`decodeDeadline`, normally 60 seconds).
  The check runs on a dispatch queue outside the concurrency pool, so a hung call holds one dispatch thread and its reader without blocking later tests.
  At the deadline the probe marks the job abandoned without touching its readers and accepts the header's duration, since a slow read alone cannot prove damage.
  The check cancels its reader at its next step.
  Apple's header forbids calling `cancelReading()` while the sample read is in progress.
  Calling it from the deadline thread is a likely but unproven cause of two iPhone test host crashes in `startReading()` (`EXC_BAD_ACCESS`, B55).
  Tests show the supplied check decides, hung checks time out, more held checks than cores leave the pool free and a check held in `startReading()` cancels its own reader.
- **`SpeechBufferSynthesizerTests.testStopEndsAWriteAtOnce`** looks up a stand-in voice first, which takes longer on a cold runner, so it presses Stop only after the write has started.
  `testStopPressedBeforeTheWriteStartsEndsItWithNothingToStop` pins the other outcome.
- **A caught error on the line of a `defer`** hides the one that failed the test.
  XCTest names the last error thrown, even one that `try?` swallowed while the test was being left, so look for what threw before the `defer` ran.
  `AudioSectionSaveTests` named a folder that couldn't be removed when a lock had been refused (`testUndoWaitsForTheSweepAfterASave`).
- **A run that failed with no failed test** says why on its page: the function `unexplained_failure` in `Scripts/agents/run-on-runner.py`, which that script's `judge` calls, names the first ERROR line, else the first CRASH line, else that the log lacks `** TEST SUCCEEDED **`.

## Flaky or unexplained on the runner
<!-- id: flaky-unexplained-runner; keys: intermittent, flake, not retried, 503, rate limit, egress, network error; src: TextMouthProductionTests/IntegrationPersistenceTests.swift, TextMouthProductionTests/MenuKeyShortcutTests.swift, TextMouthProductionTests/LibraryLaunchFilesTests.swift, TextMouthProductionTests/RecordingSaveTests.swift, TextMouthProductionTests/IntegrationWindowRoutingTests.swift, TextMouthProductionTests/ContinueToNextBookTests.swift, TextMouthProductionTests/PreferenceStoreTests.swift, TextMouthProductionTests/MigrationStagingLeftoversTests.swift, TextMouthProductionTests/ReaderLifecycleAuditTests.swift, TextMouthProductionTests/NowPlayingOwnershipTests.swift, TextMouthProductionTests/HostedTestIsolationTests.swift, Scripts/agents/runner-skips.conf, Scripts/agents/github_run.py, Scripts/agents/merge_shards.py, Scripts/agents/test_tries.py, Scripts/agents/app_log_lines.py, Scripts/agents/run-ios-ui-tests.py -->

Mac test runs give a failing test up to three tries (`RETRY_ARGUMENTS` in `Scripts/agents/test_command.py`).
The last result counts, and `RETRIED` names tests that failed first, under "Passed on a later try" or "Skipped on a later try".
Whatever judges a log first rejoins the lines that app logs or a runtime checker's backtrace split (`app_log_lines.py`).
`test_tries.py` uses the iteration number on each start to count earlier tries without results as failures.
The `RETRIED` and `ITERATIONS` lines say how many failed tries had unreadable results.
A final try missing its result fails if an assertion failed.
Otherwise the Mac omits it (a lost pass or a crash reported under `CRASH`), and the iPhone counts a failure and says "started and never finished" unless it has an earlier error.
The runner omits tests on its skip list, but investigate other intermittent failures on this Mac if they occur twice in a row on a quiet change.
To check a fix, set `test_iterations` to 2 through 100 (a list refuses any other number) to repeat the selected Mac, Mac interface and iPhone tests without retries, each repeat counted by the time check (`test_command.py`, `run-on-runner.py`, `run-ios-ui-tests.py`).
The iPhone reads the request and the Mac looks under `Command line invocation:` in the log for `-test-iterations` above 1 without `-retry-tests-on-failure`.
Only absent or conflicting commands make the Mac infer repetition from a pass immediately followed by try 2 or later.
Each try counts in the `Executed` and bundle totals, and any failure fails the test.
Each reporting shard or iPhone job gives one `ITERATIONS` line and no `RETRIED` lines, and the merged page keeps each job's line.

- Rebalanced shards change which classes share a test host, bringing out order dependencies a fixed order hid.
- **Cause unknown**
  - The runner skips `IntegrationPersistenceTests.testReadOnlyDataDirectoryShowsTheFailedSaveUntilRetryWritesIt` after a five-second wait for the main queue failed in three of five full runs.
  - It skips `LibraryLaunchFilesTests.testNoMoreThanEightLaunchFilesAreReadAtOnce` after queued reads took over eight seconds in two of twelve runs.
  - `IntegrationWindowRoutingTests.testFinishedBookOpensOneReaderForTheNextBookWithNoLibraryWindow` and two ContinueToNextBookTests: an audio book did not finish loading.
- **Explained and fixed:**
  - `MenuKeyShortcutTests` saw the menus keep their default keys in three runs, because the process's settings store was named by a path and could cover new values with an old one (Q74, [where it is kept now](testing.md#where-a-hosted-tests-preferences-are-kept)).
  - `RecordingSaveTests.testSavingARecordingAddsItsBookToTheLibrary` saved a take to be kept for one day under a date in October, so the sweep after each save deleted it, at times before the test looked.
  - `LibraryFeedMoveToFolderTests` heard a Delete Download test's late record save fail after its folders were gone because teardown stopped the engine without waiting for writes.
    Every extra engine comes from [`makeFeedEngine(on:)`](../architecture/state/hosted-test-sandbox.md), which waits for writes at teardown.
  - `ReaderCloudDownloadTests` heard "Settings could not be saved: The folder config.json doesn't exist." when an earlier test's 250 ms save outlived its folder.
    `ConfigTestWorldTeardownTests` tests the mechanism and requires [`makeConfigService(fileURL:)`](../architecture/state/hosted-test-sandbox.md), which drops waiting saves at teardown (failure never reproduced, next train passed).
  - `LibrarySessionLeaseTests` waits up to 30 seconds per refresh event when a lease ends mid-refresh, since finishing needs a pool thread and the runner had three.
  - Taking a hand edit in `BookManifestEditTests` writes nothing back because a queued title write could overwrite the next save (Q16, 20 of 20 failed in run 44841797810, 2,450 of 2,450 passed in run 44843120549).
  - `testAPitchFirstSetJustAfterAPlayReachesTheFile` (B63): a starting player left its tap uncalled ([fixed](../architecture/state/media-playback-audio-pitch.md)).
- **Not the tests:**
  - GitHub gave one of four shards no machine for 15 minutes in run 42867725014 ("The job was not acquired by Runner of type hosted even after multiple attempts"), so the join named the silent shard and the run failed without a test failing.
  - `xcodebuild -downloadPlatform iOS` failed with "Unable to connect to simulator." in run 42887766443 (up to three attempts in all).
  - A dropped connection to `api.github.com` ended a Mac wait (`github_run.py` allows four attempts per call).
  Rerun after such a failure because it gives no test verdict.
  After many result-bundle downloads (130 MB per failed shard), `gh run download` briefly returned "503 Egress is over the account limit" while job logs stayed readable (`gh api repos/AERobertAI/TextMouth/actions/jobs/ID/logs`), so download bundles only to inspect failures.

The workflow's safety rules (token, secrets, pinned actions, the trigger) are in [Tests on GitHub Actions: safety](testing-github-safety.md).
