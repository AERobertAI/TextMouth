# The iPhone's test jobs on GitHub
<!-- id: iphone-test-jobs-github; keys: iPhone job, runner, simulator boot, number of jobs, retry; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/ios_ui_tests.py -->

Part of [TextMouth's documentation](../../README.md).
The tests themselves are in [Testing the iPhone app](testing-iphone.md), and a run as a whole in [Tests on GitHub Actions](testing-github.md).

## A new simulator's first minutes
<!-- id: simulator-first-minutes; keys: SETTLE_MINUTES, SIMULATOR_BOOT, RUNNER_LOAD, TL51, HANDOFF, RESULT_BUNDLES, ios-unit-result, voice_classes; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/ios_ui_tests.py, Scripts/agents/ios-class-times.json -->

On the iOS 27.2 runtime a new simulator spends the minutes after its boot on iOS's own first-run work, which keeps the runner's three cores busy.
Every interface test of the kept trains that stalled for the runner began 10.7 to 20.9 minutes after the boot (trains 1201-0330 and 1201-0515: the app's main thread waited on a stuck voice service, the keyboard drew 80 times slower, the app's accessibility never loaded).
Left out are the tests a run's time limit cut off, and train 1130-2350's third job, whose app hung at every launch, from 11.9 to 34.8 minutes, before fbba55d94 bounded the first launch's wait for the voice service.
So `Scripts/agents/run-ios-ui-tests.py` makes its `xcodebuild` runs on GitHub in this order: the unit tests, which need nothing of XCTest's accessibility, then, once the simulator is calm, the late runs: the unit tests that write with the system's voices and the interface tests.
It is calm when the runner's one-minute load has stayed under 30 for a minute (`wait_until_calm`), no sooner than 5 minutes after the boot and at the latest after 23 (`SETTLE_MINUTES`).
The load falls once and for good: in 68 jobs it never passed 30 again before the tests began, and the rule would have ended the wait 3.4 minutes sooner on average.
Those are the classes of the files `SPEECH_WRITE_FILES` names (`ios_ui_tests.voice_classes`): their voice lookups wait on the same stuck service, and in a merge suite one began 9.6 minutes after the boot and waited 6.6 minutes, past its 5-minute allowance (TL38).
When a job has both late kinds, the voice tests are a run of their own, and the interface run follows a handoff (TL51).
xcodebuild leaves the voice tests' host app running, and the first interface test's launch has to end it.
It once could not ("Failed to get background assertion for target app", train 1206-2321).
`hand_off` sends `simctl terminate`, then waits up to 30 s (`HANDOFF_SECONDS`) until the simulator's process list (`launchctl list` inside it) holds no process of the app.
It writes one `HANDOFF` line: how long the app took to end, or that it was not running, or that it was still there and the interface run began anyway.
The wait has not been seen to find the app on a runner: in the first train that logged a handoff (1207-0156) the app was already gone.
The wait never takes the time the late runs need (their classes' recorded times times 1.25, and 4 minutes for each run's start-up), so a job whose interface tests fill its step waits less.
Each run has its own limit (`DEFAULT_LIMIT_MINUTES`, 40) within what the step leaves it, so a unit run slowed by the first minutes takes nothing from the late run's.
A run with interface tests splits the iPhone's work as finely as a phone-only run (`plan_shards.asks_interface_tests`).
With five iPhone jobs or more the Mac still takes every shard it asked for, since one machine can't run its whole suite in 80 minutes (train 1220-0559).
The planner uses measured times from `ios-class-times.json` and estimates new classes until measured.
Jobs past the 5 macOS jobs a free account runs at once wait for a free one and end last (TL70).
The late run's start-up and closing take 2.1 minutes in the middle, and 3.5 at the most (30 jobs).
`ios-ui.log` says when the boot began and ended (`SIMULATOR_BOOT`), how long the late run waited and why the wait ended (`SETTLE`), and the runner's one-minute load each minute after the boot (`RUNNER_LOAD`).
The interface run writes `ios-ui-result.xcresult` and the unit runs `ios-unit-result.xcresult`, which a failed job uploads as `ios-ui-result-bundle` and `ios-unit-result-bundle` (3 days).
With a run of its own for the voice tests, the early and voice runs write `ios-unit-early.xcresult` and `ios-unit-voice.xcresult`, which `xcresulttool merge` joins into `ios-unit-result.xcresult`.
A `RESULT_BUNDLES` line says what the merge held, or why the first bundle stands alone (the two stay beside it, not uploaded).
A test past its time allowance is failed in the summary even when it printed "passed" after, as is any test in xcodebuild's closing `Failing tests:` list.
The test sources are read once, before the simulator boots (`ios_ui_tests.one_reading`): read again for each class, a job's 70 to 75 classes took 5 to 6.4 minutes after the boot (train 1201-0330).
After a failed test xcodebuild collects the simulator's diagnostics, for up to 35 seconds, and the unit run's limit allows for it.

## How many iPhone jobs
<!-- id: iphone-job-count; keys: MAX_SHARDS_INTERFACE, CALM_BY_MINUTES, INTERFACE_TIME_MARGIN, ios_shards, slice_for, TL93; src: Scripts/agents/ios_ui_tests.py, Scripts/agents/plan_shards.py, Scripts/agents/tests/test_plan_shards.py, Scripts/agents/ios-class-times.json, Scripts/agents/class_times.py, Scripts/agents/run-ios-ui-tests.py -->

The planner splits interface work across five jobs at the most (`MAX_SHARDS_INTERFACE`), and a request may ask for up to eleven itself (`ios_shards`).
Interface tests are dealt to the jobs by themselves, the unit tests after them, because only what waits for a calm simulator decides when a job ends (`slice_for`).
After [shortening interface tests](testing-iphone.md#launches-animations-and-waits), leave `ios-class-times.json` alone until a whole suite has run on GitHub.
Give `Scripts/agents/class_times.py` the `ios-ui.log` from every part together, with `Scripts/agents/ios-class-times.json` as its last argument.
It replaces the file, so a run of selected classes alone would lose the other classes' times.
When choosing [parts of a shared list](testing-github-list.md#the-request-with-a-list), allow for the 40-minute limit on the interface run even if the part itself has longer.
The fewer jobs a whole suite gets, the less time each simulator has after its boot to become calm.
`test_plan_shards.py` fails when a job of the whole suite would leave it less than 11 minutes, by the recorded times (`CALM_BY_MINUTES`).
The recorded times add up to 118 minutes of interface tests and 14 of unit tests, so five jobs leave their simulators 16.2 to 17.6 minutes, six 21.2 to 22.5, and seven 24.8 to 26.5; four would leave 8.7 to 9.7.
Without its idle services the simulator was calm after 7.7 to 10.8 minutes (four jobs of run 51537469925).
A job whose time to become calm runs out begins its interface tests anyway.
That start is no worse than before the services were off: the load at minute 11 was 22 to 39 in those four jobs, and the ten jobs of run 51380092372, with every service on, passed with peaks of 92 to 301 during their interface tests.
A job that waited to the end of that time is stopped, and fails, when its interface tests take 1.25 to 1.3 times their recorded times; the slowest of 34 jobs took 1.15 times.
Send the classes that a stopped job did not run again as a new request.
Five jobs still have room for about 20 minutes of new interface tests.
When new interface tests make `test_plan_shards.py` fail, raise the number of jobs, or the step's limit, which takes a push of main (the workflow guard).
A sixth job waits for one of the 5 machines, so the whole suite then takes two rounds.
The whole suite's last run in ten jobs took 38 to 47 minutes a job (run 51380092372).
Shortened, and in four parts of a [shared list](testing-github-list.md), it took 28.2 to 44.2 minutes a part (run 51969473564).

## The simulator's services that are off
<!-- id: simulator-idle-services; keys: ios_services, QUIET_SERVICES, BUSIEST, PosterBoard, launchd, disabled.plist, simslim; src: Scripts/agents/quiet_simulator.py, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/tests/test_quiet_simulator.py -->

The simulator on GitHub boots with 14 of iOS's services switched off, so that it is calm sooner: wallpapers, widgets, push messages, Siri's suggestions, photo analysis, and others that no test uses.
`IDLE_SERVICES` in `Scripts/agents/quiet_simulator.py` lists them with what each does.
An app that begins to use one of them (a widget, a Shortcuts action, the photo picker, Health, push) needs its service taken off the list; `test_quiet_simulator.py` fails when the app imports such a framework.

- The services are written into the file from which the simulator's launchd reads what is off, before the boot.
  Apple does not document that file, so a new iOS may stop reading it.
- When the wait for a calm simulator is over, the script asks launchd which of them run, and changes nothing.
  Right after the boot launchd gave no answer in 30 seconds.
- The `QUIET_SERVICES` lines of `ios-ui.log` hold both steps.
  The first says only what was asked for; the second is the check:
  - `OFF`: launchd has loaded none of them.
  - `NOT OFF`: the services it names run.
  - `NOT PROVEN`: none runs, but the ones it names are loaded.
  - `NOT CHECKED`: launchd gave no answer, or no test of the job waits for a calm simulator.
- The check never fails the job: a service that still runs only makes the wait longer.
- `BUSIEST` lines name the programs that kept the runner busy before the wait, and after one that ended without a calm simulator.
- To learn whether a failure comes from a service that is off, send the same request with `"ios_services": "all"`.

## SpringBoard's crash and the second try
<!-- id: springboard-crash-second-try; keys: TL49, RETRIED, Critical process SpringBoard crashed, DiagnosticReports, RERUN_SPRINGBOARD, SPRINGBOARD_REPORT, ios-ui-rerun.xcresult, install progress; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/merge_ios_shards.py, Scripts/agents/merge_shards.py, Scripts/agents/run_suite.py -->

On GitHub the simulator's SpringBoard can crash in Apple's own code for an app install's progress, before TextMouth runs, and XCTest then fails the running test with "Critical process SpringBoard crashed" (TL49).
No fix is published, so `Scripts/agents/run-ios-ui-tests.py` gives such a test one more run, by name, after all the runs, when all of these hold:
- the crash is the test's first failure message, so a test that had failed on its own is not tried again;
- every SpringBoard report the runner wrote in `~/Library/Logs/DiagnosticReports` since the job began shows that crash: the crashed thread on the queue `com.apple.launchservices.clientprogress`, inside `applicationInstallsDidStart:`;
- there are at least as many reports as such tests (the script waits up to 3 minutes for them: TL49's report came 90 seconds after its crash);
- no run was stopped at its time limit, and the request has no `test_iterations`, since a flaky hunt counts every failure; and
- the step still has the time one test run needs.

A pass is a `RETRIED Class.test (Bundle) passed on try 2 of 2: why` line in `ios-ui-summary.txt`, and the job passes when nothing else failed.
Anything else fails the test as before: a second failure, a skip, or no result is one `FAILED` line that ends with what the first try was.
The job's status clears only when every run that ended badly failed by tests that then passed, so an error of xcodebuild's own still fails it.
`ios-ui.log` holds a `SPRINGBOARD_REPORT` line for each report, a `SECOND_TRY none:` line when there was no second try (the summary's `Reason:` says why too), and the second run's output after a `RERUN_SPRINGBOARD` line.
The second run's result bundle, `ios-ui-rerun.xcresult`, is not uploaded: the workflow keeps only the first runs' bundles.

## Which process took a key
<!-- id: which-process-took-key; keys: backboardd, KCMD, key command registrations, system.logarchive, keyboardFocus, pressFirstCommandKey, SpringBoard; src: TextMouthiOSUITests/TextMouthUITestCase.swift, Scripts/agents/mac-list.py -->

A hardware key that did nothing in an interface test may never have reached TextMouth.
The simulator's own log, which is part of the test's recording, says which process got it.

1. [Fetch the recording](testing-github-list.md#the-logs-and-the-recording) of the part.
2. Take the diagnostics out of its `.xcresult` bundle, into a new folder:
   `xcrun xcresulttool export diagnostics --path BUNDLE.xcresult --output-path FOLDER`
3. Read the key lines of the `system.logarchive` in there:

        /usr/bin/log show --archive FOLDER/…/system.logarchive --info --style compact --start 'YYYY-MM-DD HH:MM:SS' --end 'YYYY-MM-DD HH:MM:SS' --predicate 'process == "backboardd" AND (eventMessage CONTAINS "key command" OR eventMessage CONTAINS "KCMD")'

   `--start` and `--end` are in your Mac's time zone, though the lines that come out are in UTC, as in the test's log.

What the lines mean:
- `sequence starting with key command` is a key going down, such as `cmd-b`, with the processes asked in turn: iOS's home screen (SpringBoard) is always among them, and TextMouth only once it has told its keys.
- `new key command registrations for pid:N` is process N telling its keys.
  An app does it when Command first goes down in a launch, mostly within 20 ms, once after 828 ms.
- `KCMD: match in pid:N keyboardFocus` is the process that took the key.
  With no such line, the key went to the app in front as an ordinary press.

What the app itself made of a key that it got is in its notes (`TEXTMOUTH_UI_KEYS`, `MagicTapWindow.noteKey`).
UIKit's own lines are of no use here: a Mac without that iOS version's simulator shows them as `compose failure`.
