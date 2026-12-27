# The hosted-test sandbox
<!-- id: hosted-test-sandbox; keys: unit test environment, test isolation, XCTest, test host; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
How a hosted test reads a window, its controls, and its redraws is in [Hosted tests: windows, controls, and waits](hosted-test-views.md).

## The process's runtime
<!-- id: process-runtime; keys: fake home, user data protection, test host detection, immutable runtime, XCTest environment; src: TextMouth/Models/CloudStorageContract.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/NowPlayingService.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouthProductionTests/CloudDriveIntegrationTests.swift, TextMouth/Base/TextMouthRuntime.swift, TextMouth/Services/TextMouthPaths.swift -->

The process's runtime.

- Owner: TextMouthRuntime.current, decided once at first use: whether the process hosts the tests (the XCTestConfigurationFilePath environment variable is set), the directory that stands for the user's home, and the preferences store.
  In a test host they are a TextMouthTests- folder named after the process number, in the temporary directory, and a preferences store of the process's own, emptied at the start.
  [Where it is kept](../../developer/testing.md#where-a-hosted-tests-preferences-are-kept) says why it has no path for a name on the iPhone.
  A new process clears whatever an earlier process with its number left in that folder (clearEarlierSandbox(at:)), moving a kept one aside under its name followed by -kept- and a short suffix.
- Who may write it: no one; it is immutable.
  A test that needs the app's behavior builds a runtime value of its own.
- How others observe it: everything that could reach the user's data follows it: TextMouthPaths.root (which ignores a custom data directory in a test host), this Mac's own folders (MachineLocalPaths), the legacy data locations, AppDelegate's window-restoration setting, and every preference owner.
  SpeechService's convenience initializer still uses UserDefaults.standard directly.
  In a test host the cloud refresher never refreshes, TextMouthRelauncher never opens TextMouth again, the Now Playing coordinator takes no part in the system's media session, and the feed engine neither works on its own nor reaches the network (both below).
  Tests install fake cloud services through CloudServices.
  The opt-in real-drive tests (CloudDriveIntegrationTests) touch only the folders TEXTMOUTH_CLOUD_TEST_ROOTS names, each named TextMouth Cloud Tests, and never move the app's library out of the sandbox.

## Sandboxes left behind
<!-- id: sandboxes-left-behind; keys: stale folders, pid reuse, process id, XCTestObservation, crashed run, orphan folders; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Base/TextMouthRuntime.swift, TextMouthProductionTests/HostedTestObservers.swift, TextMouthProductionTests/HostedSandboxCleanup.swift -->

Sandboxes left behind.

- Owner: HostedSandboxCleanup, which the test bundle's principal class, TextMouthTestBundle, registers.
  As the bundle starts, it deletes, off the main thread, the sandboxes earlier processes left behind (TextMouthRuntime.removeAbandonedSandboxes).
  They are folders named for another process that has ended, as isFolderMakerRunning judges it, the one rule of both sweeps of folders that ended processes leave behind, this one and the archive extraction sweep at launch.
  The system reuses process numbers, so a running process with the folder's number counts as its maker only when it started no later than an hour after the folder was made (folderMakerStartAllowance, and startDate(ofProcess:), read with sysctl).
  When either date is unknown, the folder is kept, and so are kept sandboxes and anything that is not a plain folder.
  As the bundle finishes, it waits for that sweep, at most a minute, and deletes its own sandbox (finishWithSandbox()), unless TEXTMOUTH_KEEP_SANDBOX is 1, which marks it kept with a KEPT-SANDBOX.txt file instead.
  A run that crashes leaves its sandbox to the next run's sweep.

## Config saves a test leaves waiting
<!-- id: config-saves-test-leaves-waiting; keys: settings tests, isolated settings, debounced save, flaky test, delayed write; src: TextMouth/Services/ConfigService.swift, TextMouthProductionTests/ConfigTestSupport.swift, TextMouthProductionTests/HostedTestObservers.swift, TextMouthProductionTests/ConfigTestWorldTeardownTests.swift, TextMouthProductionTests/IntegrationTestSupport.swift -->

Config saves a test leaves waiting.

- Owner: ConfigSaveFlush, which TextMouthTestBundle registers too.
  As each test ends, it writes a config.json save the test left waiting (ConfigService.flushScheduledSave()), so the save never lands during the next test.
  A test that changes the global settings makes a settings model of its own, makeIsolatedSettings(_:configFile:configWrite:) (TextMouthProductionTests/ConfigTestSupport.swift).
  Its preferences are a sandboxed store, its config.json a file of the test's own, never watched, written as the test chooses, and its notifications its own (REV13).
- A test's own settings service: every ConfigService a test makes on a file comes from makeConfigService(fileURL:) (ConfigServiceTestSupport.swift, in the Mac's tests and the iPhone's), as makeIsolatedSettings and the integration world do.
  A settings change on such a service leaves a save waiting for 250 milliseconds (scheduleSave()), and the helper's teardown drops it (ConfigService._dropScheduledSaveForTesting()).
  Nothing in the app calls that: there a quit and a move write a waiting save, and a missing folder is a failure the user must hear.
  A save that fired after the test's folders were deleted failed with "The folder config.json doesn't exist" and was announced into whichever test ran next.
  Settings changes are the only source of such a save: a reader's open saves through ConfigService.shared, which ConfigSaveFlush writes.
  Teardown blocks run last registered first, and the folder's removal has to be registered before the helper's drop: an asynchronous block that ran between the removal and the drop would let the save fire into the missing folder.
  ConfigTestWorldTeardownTests scans the test folders' sources, the iPhone's too, and fails for a service made any other way, however Swift spells it (testEveryOtherConfigServiceComesFromTheHelper).
  The integration world's teardown also waits for the statistics' queue (ReadingStatsService.waitForQueuedSaves()), so that write is made inside the test that asked for it.

## The library the tests share
<!-- id: library-tests-share; keys: shared index, library.json, leftover book, test order, setUp; src: TextMouthProductionTests/HostedTestObservers.swift, TextMouthProductionTests/HostedTestIsolationTests.swift, TextMouthProductionTests/LibraryIndexTestSupport.swift -->

The library the tests share.

- Owner: SharedLibraryReset, which TextMouthTestBundle registers too.
  As each test ends, it lets index writes held for a damaged index go on, and writes an empty library in place of a save still waiting.
  So no library that a test starts holds another test's book, or begins with an alert about it.
- It writes only when the process hosts tests and the library lies in that process's own sandbox (mayEmptyLibrary(in:of:)).
- Who else writes the index: every library model a test makes, also one made with initializeServices: false, and a reader, which saves its place as it closes.
- A test that reads an alert or a question uses a model made with initializeServices: false, since a library that was started can raise alerts of its own.
- A class whose tests need an index stages it in setUp(), never once for all of them.
  A test that writes library.json itself then loads it through the service, or puts the old bytes back as LibraryIndexSandbox does.
  The service does not write bytes again that it remembers as already there.
- The iPhone's unit test bundle registers no observer, so a library that a test starts there can still hold another test's books.
  An observer stands in a file of the Mac's bundle alone: in a file the iPhone compiles too, the tools' test counter takes XCTest's callbacks, such as testCaseDidFinish, for lost tests.

## Performance baselines
<!-- id: sandbox-performance-baselines; keys: benchmark, timing tests, regression, machine load, slow tests, perf run; src: TextMouth/Services/ReadingTextCache.swift, Makefile, TextMouthProductionTests/PerformanceBaselineSupport.swift, TextMouthProductionTests/PerformanceBaselineFixtures.swift, TextMouthProductionTests/PerformanceBaselineTests.swift, TextMouthProductionTests/PerformanceBaselineRulesTests.swift, TextMouthProductionTests/performance-baselines.json, TextMouthProductionTests/performance-substitutions.json, Scripts/perf-baselines.sh, Scripts/check.sh -->

Performance baselines.

- Owner: PerformanceBaselineRun.shared (TextMouthProductionTests/PerformanceBaselineSupport.swift), the run every PerformanceBaselineTests test in a process shares.
  It reads once the committed baselines, TextMouthProductionTests/performance-baselines.json (PerformanceBaselineFile), which name the Mac model, the build configuration, and the date they were recorded with.
  Before each test, prepareToMeasure() decides whether the test measures, skips with a PERFORMANCE SKIPPED: line, or, when recording, first waits up to five minutes for a quiet Mac.
  It decides from TEXTMOUTH_PERFORMANCE_STRICT and TEXTMOUTH_PERFORMANCE_RECORD (PerformanceRunSettings), the Mac model and build configuration, and the one-minute load average.
  PerformanceRules holds the rules: the median of five runs after one uncounted warm-up, a second five runs for a number more than twice its baseline, which fails only when the lower median still is, a warning at 1.5 times, and a note at half.
- Who may write it: a recording run, which rewrites the file once every measurement in PerformanceMeasure.all has its number, printing each old and new one.
  Running make perf-baselines (Scripts/perf-baselines.sh) starts one, running the tests alone with TEST_RUNNER_TEXTMOUTH_PERFORMANCE_RECORD=1, and puts the file back as it was unless the whole run succeeds.
- How others observe it: every line the tests print begins with PERFORMANCE.
  The make check target runs them strictly, through make test PERFORMANCE_STRICT=1, whose TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT=1 xcodebuild hands the test host as TEXTMOUTH_PERFORMANCE_STRICT.
  It repeats their PERFORMANCE WARNING: and PERFORMANCE SKIPPED: lines (Scripts/check.sh).
  The measured inputs are generated (PerformanceFixtures), never the user's library, and the developer's 16 substitution rules are a frozen copy, performance-substitutions.json, so a change to the standard rules never changes what a baseline measured.
  The measurement open.textBook measures a first open, each run first forgetting the kept text through ReadingTextCache.remove(bookID:).
  The measurement open.textBookCached checks that each run read the same kept file.

## A hosted view wider than its window
<!-- id: hosted-view-wider-than-window; keys: layout loop, constraints crash, window resize loop, test host crash, fixed frame; src: TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/ViewsAndWindowsTestSupport.swift, TextMouthProductionTests/SettingsTabFitTests.swift -->

A hosted view whose width outgrows the width it is offered.

- Owner: the test.
  A hosting view sets its window's smallest and largest sizes from its content's.
  So content whose width follows the width it is given and adds to it, as a macOS form in the columns style did, makes the window chase it until AppKit raises "more Update Constraints in Window passes than there are views in the window".
  That ends the test host with a crash dialog the user sees (in exploratory runs no committed test makes).
  Host such a view inside a frame of a fixed size, as SettingsTabFitTests hosts each Settings tab at the window's size, or measure it with NSHostingController.sizeThatFits(in:) and no window.
  The hosting helpers, withHostedView (TextMouthProductionTests/AccessibilityTestSupport.swift) and hostOffscreen (TextMouthProductionTests/ViewsAndWindowsTestSupport.swift), say so in their documentation.

## A delayed closure that outlives its test
<!-- id: delayed-closure-that-outlives-test; keys: teardown order, addTeardownBlock, leaked save, announcement in next test, flaky test, timer; src: TextMouthProductionTests/EpisodeDownloadContinuationTests.swift -->

A delayed closure that outlives its test's teardown.

- Owner: the test.
  A move asks for its book half a second after saying so (0.05 seconds in most tests' readers, `NextBookAsk.delay`), and holds its reader, with the test's settings, until then; a settings save waits a quarter of a second.
  A test that ended sooner left a save that ran after its sandbox was removed, and its failure sentence landed in the next test, which records every announcement.
  A fixture that removes a folder at teardown writes any waiting save first, in a teardown block added after the folder's (teardown blocks run last-added first).

## VoiceOver announcements
<!-- id: voiceover-announcements; keys: accessibility announcement, NSAccessibility, speech recorder, announce text, spoken messages; src: TextMouth/Views/ContentView.swift, TextMouth/Services/VoiceOverAnnouncer.swift -->

VoiceOver announcements.

- Owner: VoiceOverAnnouncer, through which the reader, the speech service (a text the speech engine refused, when no reader listens), the library and its import questions, the sleep timer, settings, transcription, the audio editor, and the feed reader announce.
  Its poster asks VoiceOver to speak in the app and records the announcement instead under hosted tests; a test may install a poster of its own and must restore the previous one.
  ContentView's folder announcement goes through it too (announceFolderChange).

## The network
<!-- id: network; keys: URLProtocol, offline tests, notifications permission, URLSession, no internet, stubbing; src: TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Feeds/FeedNetwork.swift, TextMouth/Services/Feeds/FeedNetwork+App.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Views/Feeds/FeedArrivals.swift, TextMouthProductionTests/FeedTestSupport.swift, TextMouthProductionTests/FeedUIAddFeedTests.swift, TextMouthProductionTests/AccessibilityTestSupport.swift -->

The network.

- Owner: FeedNetwork.app, whose sessions refuse every request in a process hosting tests (FeedNetworkRefusal), and FeedCenter.shared, which never works on its own there (FeedEnvironment.worksOnItsOwn).
  There it makes no launch or scheduled refresh, no downloads asked for again from the last quit, no sweep of played downloads, and no pass of the newest-N rule nor its ten-second wait, which a test runs itself (applyItemPolicy(to:retrying:)).
  The move of the retired settings to the List and download choice still runs.
  The feed tests answer their requests, a podcast directory search's included (FeedEnvironment.directory), from a stub server of their own (FeedNetwork.stubbed(protocolClasses:reachability:)), so no test reaches the network.
  FeedArrivals.shared posts its notifications through InertFeedNotifier there, so no test reaches the system's notification center or shows a permission prompt.
  FeedCenter.finishForTest() stops a test's feed engine and, as quitting does, its downloads.
  It waits up to 15 seconds for the sweeps, passes, and refreshes under way.
  Then it waits for every write they asked for: the engine's records (FeedStore.flush()), its fetch details, and the statistics saves.
  Every engine a test needs besides the world's own comes from makeFeedEngine(on:) (FeedEngineTestSupport.swift, in the Mac's tests and the iPhone's), whose teardown runs finishForTest() before the test's folders go.
  FeedTestWorld.engine(_:on:) calls it.
  One made by hand left its last record writes to land once the sandbox was gone, and the failure was announced into LibraryFeedMoveToFolderTests on GitHub's runner.
  FeedUIAddFeedTests.testEveryOtherEngineComesFromTheWorld reads the sources of all three test folders and fails on any engine made by hand, however it is spelled.
  StubResponse.answerGate holds a whole answer on a background queue until a test lets it go, for a refresh or download whose request has reached the server.
  recordingAnnouncementsWhileAwaiting(_:) records what is announced while a test waits for work to end, the store's flush included.
  FeedTestWorld.relaunch(_:configuring:) lets a test hook the next engine.
  FeedTestWorld.holdImports(_:), through a WorkGate, holds the import queue until the gate is released, as heavy load can.
  The test's teardown releases the gate too.
  Each world's teardown runs finish(_:) while the world's folders are still there, so no record write fails in, and is announced into, a later test.

## The system's media session
<!-- id: system-media-session; keys: remote commands, MPRemoteCommandCenter, CoreAudio listener, headphone buttons, Bluetooth, play pause key; src: TextMouth/Services/NowPlayingService.swift, TextMouthProductionTests/IntegrationTestSupport.swift, TextMouthProductionTests/MediaCommandPlaybackTests.swift, TextMouthProductionTests/NowPlayingOwnershipTests.swift -->

The system's media session.

- Owner: NowPlayingService.shared, which in a process hosting tests takes no part in it (installsSystemIntegrations(in:)).
  It registers no MediaPlayer command targets, tells the system's Now Playing center nothing, and starts no CoreAudio device listener, though it still routes the commands handed to it among its readers.
  The test host is TextMouth.app itself, with the bundle identifier of the developer's own copy, and macOS sends the AirPods and the media keys to the app that last said it was playing, so a suite whose readers play silent test audio could otherwise take the developer's AirPods presses.
  MediaCommandPlaybackTests and NowPlayingOwnershipTests give their readers a coordinator of their own (IntegrationWorld.openReader(nowPlaying:)) and see what the system would be told through a writer of their own.
  RecordedSoundEffects (TextMouthProductionTests/IntegrationTestSupport.swift) records the sounds a reader asks for and plays none, for the tests of which sounds a reader makes.

## The microphone
<!-- id: microphone; keys: capture session, recording tests, AVCaptureDevice, TCC permission, privacy prompt; src: TextMouth/Services/AudioInputPermission.swift, TextMouthProductionTests/RecordingTestSupport.swift, TextMouthProductionTests/RecordingEndToEndTests.swift -->

The microphone.

- Owner: AudioInputPermission, the one place TextMouth asks macOS for the microphone.
  Its system answer never shows macOS's prompt in a process hosting tests: it answers no instead, unless TEXTMOUTH_MICROPHONE is 1, which the opt-in real-microphone test (RecordingEndToEndTests) needs.
  Every other recording test hands the recorder an answer of its own (FakeMicrophonePermission) and a capture backend that writes CAF files of generated sound (FakeCaptureBackend), so the suite needs neither a microphone nor the permission.

## Speech a hosted test makes
<!-- id: speech-hosted-test-makes; keys: FU41, beep, NSBeep, AVSpeechSynthesizer, audible, mute, silent suite, hosted-sound; src: TextMouthProductionTests/SpeechPreparationCacheTests.swift, TextMouthProductionTests/PreRenderedSpeechInvalidationTests.swift, TextMouthProductionTests/StoppableSynthesizerSpeechTests.swift, TextMouthProductionTests/SilentSpeechTestSupport.swift, TextMouthProductionTests/SpeechStopSameTurnProbeTests.swift, TextMouthProductionTests/IntegrationTestSupport.swift, TextMouthProductionTests/SoundEffectTestSupport.swift, TextMouthProductionTests/SpeechEngineQueueTests.swift, TextMouthProductionTests/SpeechEngineTestSupport.swift, TextMouthProductionTests/ViewsAndWindowsTestSupport.swift, Scripts/test/trap-lint.py, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/LibraryInfoSpeaker.swift, TextMouth/Phone/PhoneSettingsVoicePreview.swift; status: incomplete; issues: FU70 -->

A stop sent before speech starts can be refused, and even a [second stop at the start](media-playback-speech-stops.md) may let the first sound through.
A hosted test must silence speech before it hands over any text.

- Owner: `SilentSpeechTestSupport.swift`.
  `SpeechService.silenceDirectSpeechForTesting()` hands every utterance to a recorder that does nothing (`_directUtteranceRecorderForTesting`), so nothing starts and no callback or watchdog comes, and what speech decides before it hands an utterance over is as in the app.
  `ReaderViewModel.silenceSpeechForTesting()` also silences its Where Am I? announcements (`_whereAmIUtteranceRecorderForTesting`).
  A recorder the test set already is kept.
- Every real speech service a test makes, itself or through a reader, is silenced in the function that makes it, or the test runs on GitHub only (`TestMachine.skipUnlessGitHubRunner`).
  `world.openReader` (`IntegrationTestSupport.swift`) silences the readers it makes, and the iPhone sessions' tests use it as their reader maker.
  The reader helpers in `SpeechPreparationCacheTests` and `PreRenderedSpeechInvalidationTests` silence only direct speech.
  Their callers supply the Where Am I? recorder (FU70).
  `trap-lint.py`'s `real-speech` rule fails a line that makes one otherwise (see [Check the lines a branch adds](../../developer/testing-tools.md#check-the-lines-a-branch-adds)).
- GitHub alone measures real speech in `SpeechStopSameTurnProbeTests` (SPEECHSTOP lines) and `StoppableSynthesizerSpeechTests` (STOPPABLE lines).
  The first class's probes of the synthesizer alone run only for a request with `"speech_stop_probes": true`.
- Sound effects: every `SoundEffectService` a test makes is given `SilentSoundEffectPlayer()` (`SoundEffectTestSupport.swift`), or `HeldSoundEffectPlayer` where the test checks the sounds asked for.
  `real-sound-effects` fails one that is not, and a bare `PhoneAppModel()`, whose speech `real-speech` fails too.
- The alert sound: AppKit plays it for a key no view takes, at the window where the key's path ends, and for a close a window with no close button cannot make (SwiftUI's `dismiss()` in a titled window with no close button).
  A window a test sends keys to is a `SilentTestWindow` (`ViewsAndWindowsTestSupport.swift`; `hostOffscreen` and `withHostedView` make one).
  It counts a key, command, or text nothing took in `keysNoViewTook`, and a close it cannot make in `closesRefused`, and plays nothing; its own handling comes first, so Escape still closes a popover.
  `real-alert-sound` fails a plain `NSWindow(` or `NSPanel(` in a file that sends keys, or one given a view.
  A window the app makes, or one given a window controller, still plays it, as do a key reaching a greyed-out menu item and AppKit's own refusals (a number field rejecting its entry, a find with no match).
  A run on GitHub fails when a test played it, and names the test (`Scripts/agents/alert_sounds.py`), unless the test stands behind `TestMachine.skipUnlessGitHubRunner`: there a sound is meant, and the user never hears it.
- The speech engine's own calls: `SpeechEngineQueueTests` give an engine `StandInSpeechEngineHardware`, the real engine but for a start that can wait as a stuck output does.
  Each test waits for the engine's queue before it ends, so no call runs or logs during a later test (see [the engine's queue](media-playback-engine-queue.md#tests-of-the-engines-queue)).
  `settle(_:)` and `installSilentRenderedAudio(of:in:)`, in `SpeechEngineTestSupport.swift`, are the hosted tests' way to wait for that queue and to give speech silent rendered audio.
- The audiobook player and the rendered-audio engine, measured on GitHub by a probe: 315 tests start the player and 22 an engine on the default output device.
  Every file played is silent, or on purpose not audio at all, and every engine plays zeros, so nothing is heard, but they do open the device.
  A tool that stops a run at any use of the output device would stop it early.
- Where Am I?, spoken summaries and voice previews use a `StoppableSynthesizer`, which sends another stop if speech starts after the first stop.
  The real-synthesizer rule in `trap-lint.py` rejects a `StoppableSynthesizer`, `LibraryInfoSpeaker`, `PhoneSpeakInfo` or `PhoneSettingsVoicePreview` made without a test synthesizer outside GitHub-only tests.
  A test that reaches one through a view still gets the real synthesizer.

## Reader windows a test leaves open
<!-- id: reader-windows-test-leaves-open; keys: window leak, XCTestObservation, leaked windows, close windows, test cleanup; src: TextMouthProductionTests/HostedTestObservers.swift -->

Reader windows a test leaves open.

- Owner: ReaderWindowLeakCheck, registered by the test bundle's principal class, TextMouthTestBundle.
  It notes the reader windows open when each test starts, then closes any new one after the test's teardown blocks and fails the test.

## A data directory a test leaves elsewhere
<!-- id: data-directory-test-leaves-elsewhere; keys: storage move, data folder, leak check, restore preferences, test pollution; src: TextMouthProductionTests/HostedTestObservers.swift, TextMouthProductionTests/StorageGenerationTestSupport.swift -->

A data directory a test leaves elsewhere.

- Owner: DataDirectoryLeakCheck, which TextMouthTestBundle registers too.
  A move a test publishes takes the whole process's data directory with it, so a test moves it only into a folder from makeDataDirectoryMoveDestination(_:), which puts the data directory, config.json's copy of its path, and its preferences back when the test ends.
  The check notes the data directory as each test starts, and once the test and its teardown blocks have run, puts back any other and fails the test, naming where it was left.

## Build slots
<!-- id: build-slots; keys: mkdir lock, concurrent builds, parallel agents, machine-wide lock, slot reclaim, pid file; src: .claude/skills/agent-bbs/scripts/build-slot-with-bbs.sh, .claude/skills/agent-bbs/scripts/build-slot-rules.sh, Scripts/agents/hold-build-slots.sh, Scripts/check.sh, Scripts/test/run-area.py -->

Build slots.

- Owner: the build-slot wrapper, .claude/skills/agent-bbs/scripts/build-slot-with-bbs.sh, which runs each build while holding one of three machine-wide slots: directories made atomically with mkdir, each with its holder's pid file, and released on exit.
  The wrapper takes a slot back when its holder has ended, when it has no pid and is older than five minutes (a holder writes its pid well within a millisecond of its mkdir), and when its holder still runs but has held it for over 40 minutes.
  Those rules are build-slot-rules.sh, beside the wrapper; Scripts/agents/hold-build-slots.sh, which holds every slot while the build train runs, follows the first two.
  Each minute it touches its slots' folders and pid files, so that they never look held too long and macOS's daily /tmp cleaner, which deletes files untouched for three days, never takes a pid file.
  It writes again a pid file it finds gone or empty, and leaves a slot whose pid file names another holder to that holder.
  The wrapper likewise removes its slot on exit only while the slot's pid file still names it, since a slot taken back from it as hung may be another holder's by then.
  BUILD_SLOT_ROOT moves the slots elsewhere.
  Scripts/test/run-area.py uses such a wrapper unless given --no-slot (the test kit, below).
  Scripts/check.sh takes no slot and builds directly, under the heavy-work lock its caller holds.
  In a slot the gate would wait with no limit while hold-build-slots.sh holds them all, a test step that ran past 40 minutes would have its slot taken back as hung, and with BBS_AGENT set the wrapper's board messages would reach the test log the gate reads for warnings.

## The test kit
<!-- id: test-kit; keys: lint scripts, golden files, fuzzing, sparse image, test scripts, xcodebuild wrapper, test areas; src: TextMouthProductionTests/DocumentGoldenTests.swift, TextMouthProductionTests/VoiceSweepTests.swift, TextMouthProductionTests/ImportFuzzTests.swift, TextMouthProductionTests/StorageDrillTests.swift, TextMouthProductionTests/CorpusReportTests.swift, Scripts/test/testkit.py, Scripts/test/difflint.py, Scripts/test/run-area.py, Scripts/test/areas.conf, Scripts/test/trap-lint.py, Scripts/test/a11y-lint.py, Scripts/test/ogg-lint.py, Scripts/test/test-diff.py, Scripts/test/test-logs.py, Scripts/test/make-corpus.py, Scripts/test/update-goldens.sh, Scripts/test/corpus-report.sh, Scripts/test/voice-sweep.sh, Scripts/test/import-fuzz.sh, Scripts/test/storage-drill.sh, Scripts/test/storage-drill-selftest.sh, TextMouthProductionTests/DiskImageDrill.swift, Makefile -->

The test kit: the scripts in Scripts/test/, whose use is in [Reusable test tools](../../developer/testing-tools.md).

- Owner: Scripts/test/testkit.py, the shared module: it inventories the hosted test classes by scanning TextMouthProductionTests (hosted_test_classes), reads Scripts/test/areas.conf (parse_areas), builds the xcodebuild command (build_command), and summarizes an xcodebuild log (summarize_log).
  Scripts/test/difflint.py is the engine under trap-lint.py, a11y-lint.py, ogg-lint.py, and test-diff.py.
  It asks git which lines a branch added (added_lines), masks Swift strings and comments (mask_swift), runs a list of rules over a file (lint_file), and prints the findings as plain words (report).
  Scripts/test/run-area.py is the one command line every wrapper script calls (update-goldens.sh, corpus-report.sh, voice-sweep.sh, import-fuzz.sh, storage-drill.sh, and make test-area).
  It runs xcodebuild once for all the classes asked for, through the build-slot wrapper unless given --no-slot, hands the test host the TEST_RUNNER_ variables a sweep needs to switch itself on (--env), and sets sys.dont_write_bytecode, as the linters do, so that no bytecode lands in the tree.
  Scripts/test/storage-drill.sh keeps the runner's lines in a file to tell whether any drill test ran (at least one executed and not every one skipped), asks hdiutil info whether an image is left attached.
  It ends in one verdict, PASSED, FAILED, or NOT RUN (the words and exit statuses are in [Reusable test tools](../../developer/testing-tools.md)).
  TEXTMOUTH_DRILL_RUN_AREA and TEXTMOUTH_DRILL_HDIUTIL name the programs run in place of run-area.py and hdiutil, which Scripts/test/storage-drill-selftest.sh sets to stubs so that make check-selftest tests every verdict without building or attaching an image.
  The drill's hosted side, TextMouthProductionTests/DiskImageDrill.swift, keeps its disk images safe.
  DiskImage.fillToCapacity writes zeros only to the image's own mounted volume, by the pure decisions of FillGuards.
  Those are volumeDevice(inside:outside:), refusalBeforeFilling(volumeDevice:capacityBytes:), refusalForDescriptor(descriptorDevice:volumeDevice:), and exceedsCap(written:capacityBytes:), which stops a fill at twice the image's size, capMultiple.
  DiskImage.sweepLeftovers detaches the drill's images that an earlier crashed run left, except those in the sandbox of a test run going on at the same moment (LeftoverImages.sparingRunningRuns, which reads the process number from the `TextMouthTests-<number>` folder in the image's path).
- Who may write it: a person, for areas.conf (its header says how to place a class) and for the goldens, `TestData/golden/<file name>.golden`, which carry that extension because .gitignore ignores *.txt and *.md; update-goldens.sh writes the goldens too.
  The other scripts write logs, reports, and generated documents where their options say, in the temporary folder by default.
- How others observe it: the Makefile's test-area, lint-tests, lint-a11y, lint-ogg, and check-selftest targets; DocumentGoldenTests reads the goldens, and the sweeps (VoiceSweepTests, ImportFuzzTests, StorageDrillTests, and CorpusReportTests) skip unless their scripts set their variables.
