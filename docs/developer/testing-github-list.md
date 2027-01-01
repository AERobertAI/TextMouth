# Tests on GitHub Actions: a shared list of parts
<!-- id: shared-list; keys: list of parts, scarce Macs, TL95, several jobs, lost runner; src: Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, .github/actions/next-part/action.yml, .github/workflows/tests.yml -->

Part of [Tests on GitHub Actions](testing-github.md).

GitHub often has fewer Macs free than a request asks for, and gives up a job that got none.
Each Mac that joins a run takes the next part of a shared list, the most important first.
One Mac alone does everything it has time for, and no part belongs to a Mac that never came.

## An agent's parts
<!-- id: shared-list-agent-parts; keys: quick check, tests, version, slug, dry-run, handoff; src: Scripts/agents/mac-list.py, Scripts/agents/shared_list.py, Scripts/agents/heavy_line.py -->

1. Commit, then run the quick compile check in the brief through [the line for heavy commands](../agents/working-with-agents.md#the-line-for-heavy-commands).
   Check both platforms for shared files, and look for callers outside the changed files that a quick check can miss.
2. Write `build/lists/SLUG.json` in the worktree, outside git.
   Use [the request with a list](#the-request-with-a-list), one `mac-tests` part and, when the change reaches the iPhone, one `iphone-tests` part.
   Give each part its own name, a `minutes` limit including the first build, and the full commit from `git rev-parse HEAD` as `version`.
   Put only the classes the change can break in `request.classes` for the Mac and `request.ios_ui_classes` for the iPhone.
   [Choosing tests](../agents/working-with-agents.md#choosing-tests) covers shared files and policy tests.
3. Run `python3 -I -B Scripts/agents/mac-list.py send build/lists/SLUG.json build/lists/SLUG --dry-run`.
   Report the file and commit to the orchestrator, who sends the list and returns each result.
   After a fix, repeat the check and give the new part a new name and version so the earlier result stays visible.

## How to use a list
<!-- id: shared-list-how-to; keys: mac-list, how to send, order of parts, scarce Macs, read results, part.json, status; src: Scripts/agents/mac-list.py, Scripts/agents/tests/test_mac_list.py -->

The orchestrator combines the parts, including those for the full suite on the merged tree.
Each version bump also has a separate list for [the release candidate](building-release.md#the-release-candidate-on-github).
Each Mac keeps its build products for later parts of that job.
It neither restores them from GitHub's cache nor saves them there.

1. **Write it** to a folder that git ignores, such as `build/lists/NAME.json` ([the request with a list](#the-request-with-a-list)), and commit what is to be tested.
2. **Order it.**
   What decides something comes first.
   Long work that can wait comes last: it keeps the Macs busy until more parts are added, since a Mac with nothing to do ends.
   Parts of 25 to 60 minutes bring results early.
   Give a small one 25 too: building takes about 10, and the tests are stopped 5 before the end, to save their results.
   A VoiceOver part of 30 to 40 windows took 22 to 30 minutes with its build, 37 with three versions of the app, and an hour with five.
   To learn whether a change made something worse, let one part try the published version and the new one by turns.
3. **Check and send it.**
   Only the orchestrator sends the list with the second command and keeps it running while the jobs work.

       python3 -I -B Scripts/agents/mac-list.py send build/lists/NAME.json build/lists/NAME --dry-run
       python3 -I -B Scripts/agents/mac-list.py send build/lists/NAME.json build/lists/NAME

4. **Look at it** at any time: what each Mac does since when, what is done, and what is left.

       python3 -I -B Scripts/agents/mac-list.py status build/lists/NAME

5. **Add parts** while it runs, from a file with the new parts alone ([more](#adding-parts-while-the-list-runs)).

       python3 -I -B Scripts/agents/mac-list.py add build/lists/MORE.json build/lists/NAME --before PART

6. **[Read each result as it comes](#the-logs-and-the-recording)** in the folder `part-PART…` in `build/lists/NAME/run-1/PART/`, or in `run-2` for the second run.
   `part.json` has the verdict, what ran before it on that Mac (`after`), and what couldn't be put back (`ready`), and `part.log` what its commands said.
   `FAILED: ran no test` means that everything ended well, but no test ran or all were skipped.
   `FAILED: gave up after N windows` is the VoiceOver bench's: 5 windows in a row told nothing, and `run.log` says what they lacked.
   Beside them are the files of its kind, such as `run-summary.txt` or `ios-ui-summary.txt`.

**When Macs are scarce,** GitHub gives up a job after 15 to 20 minutes without one, and the Macs that came do the whole list.
What is missing when the run ends is asked for by a new run.
With five Macs both complete suites were done 57 minutes after the first one began: the two Mac pieces took 26 and 35 minutes, the four iPhone ones 28 to 46, builds included.
On an evening when one Mac came of three, it did 9 parts in 5 hours, 5 of them added on the way.

## How fast a GitHub Mac is
<!-- id: shared-list-mac-speed; keys: M1, 3 cores, 7 GB, slower, benchmark, minutes of a part; src: Scripts/agents/probes/machine-speed.swift -->

To guess a part's minutes from its time on the developer's Mac (M3, 8 cores), multiply by what it mostly does.
The GitHub Mac (M1, 3 cores, 7 GB) took:

- 1.4 to 1.5 times as long on one core;
- 1.8 times as long to compile, and 1.9 to move memory;
- 2.8 times as long to start programs;
- 3.3 times as long on all cores;
- about the same time for the disk.

A part of the kind `speed` measures the Mac it gets.
One VoiceOver window takes 19 to 31 seconds (49 with an earlier bench).
On a Mac that has built a near version already, 90 to 100 of the Mac's test classes take 9 to 12 minutes with their build.
The candidate's Mac part has taken 85 to 171 minutes.
In [a five-Mac run](https://github.com/AERobertAI/TextMouth/actions/runs/53064603284), the two halves of the Mac suite took 41 and 43 minutes.
The four iPhone parts took 51 to 57 minutes each, including interface tests.
The fourth iPhone part started when a Mac finished its first part.
Lists have run 386 parts in about 175 hours of GitHub's Macs.

## The request with a list
<!-- id: shared-list-request; keys: list_jobs, kind, minutes, slice, speed, voiceover, mac-tests, practice; src: Scripts/agents/runner_mac_ui.py, Scripts/agents/runner_program.py, Scripts/agents/shared_list.py, Scripts/agents/plan_shards.py, Scripts/agents/dealt_classes.py, Scripts/agents/probes/machine-speed.swift -->

```json
{"list_jobs": 3,
 "list": [{"name": "speed", "kind": "speed"},
          {"name": "settings", "kind": "mac-tests", "minutes": 40, "request": {"classes": ["ConfigSyncTests"]}}]}
```

- A request with a list holds nothing but `list` and `list_jobs`, and the run's other jobs don't start.
- `list_jobs` is how many Macs are asked for at once, 1 to 5; without it, one for each part, up to 5.
- `kind` says what runs:
  - `speed` measures how fast the Mac is, in about two minutes;
  - `voiceover` is one place of the VoiceOver bench, asked for by `voiceover_focus`, and needs a commit that has the bench;
  - `mac-tests` runs `run-on-runner.py` with a request (keys in its comment); class-only parts compile [needed test files](testing-tools.md#run-only-some-tests) unless `"every_test_file": true`; `mac_ui_classes` alone runs Mac UI tests, dealt to a part's slices, and `program` alone runs a probe;
  - `iphone-tests` builds the iPhone app and runs its tests, all with `{"ios_ui": true}`, or those that `ios_ui_classes` names;
  - `sound-restarts` measures whether repeated restarts of `coreaudiod` stop an iPhone simulator from booting (`runner_sound_restarts.py`, TL103);
  - `practice` only waits, and a list of nothing else runs on Linux, to try the list itself.
    With `lost` in its request, the first job that takes it pretends that its machine was lost.
- `request` is the request that the kind's script reads, and `slice` (`[2, 4]`) the share of it that this part does.
- `version`, if given, is the full hash of the commit that the part is done with; without it, the list's own.
- `minutes` is the most the part may take, builds included (up to 300, defaulting per kind in `KINDS`); past that it is stopped as `STOPPED`.

A mistake in the list, such as a test class that the version does not have, stops the send, or the plan at the latest, and never a Mac.
So does a part that would run no test, such as one with more pieces than classes, and an iPhone part that names a class which only the Mac's tests have: `send` and `add` ask the scripts of its version.
A `voiceover` part's request names the versions of the app to measure, and they are pushed along with the list.

**The whole suite in pieces** is one part for each piece, with the same request and `slice` counting up:

```json
{"name": "suite-1", "kind": "mac-tests", "request": {"areas": ["all"], "no_warnings": true}, "slice": [1, 2]},
{"name": "suite-2", "kind": "mac-tests", "request": {"areas": ["all"], "no_warnings": true}, "slice": [2, 2]}
```

- The pieces are dealt as a merge gate's shards are: every class once, and about equally long.
- `"full": true` says the same, but not in every older version: there its pieces ran nothing, and were called `PASSED`.
- The iPhone's suite in pieces is `iphone-tests` with `{"ios_ui": true}`, in **four pieces** of 70 minutes (five on older versions whose runner holds a 1.25 margin for the interface tests ahead of the unit tests).
  Its runner gives the unit tests their recorded time with a margin before holding back the interface tests' 1.25 margin, keeps the late runs' recorded time and start-up, and stops any run at 40 minutes (`DEFAULT_LIMIT_MINUTES` in `run-ios-ui-tests.py`).
  `send` and `add` ask the version's runner whether each piece fits, refuse a part whose interface, total, or unit tests would be cut off, and say how many pieces fit (older versions without the limits pass with a warning).
  They count the recorded times 1.1 times over (`ESTIMATE_MARGIN` in `dealt_classes.py`), since the 40 minutes hold the run's start too.

## Time limits and logs of a part
<!-- id: shared-list-part-limits; keys: minutes, STOPPED, first build, TEST_SECONDS, run.log, ios-ui.log, ios.log, sandbox; src: Scripts/agents/run-on-runner.py, Scripts/agents/runner_program.py, Scripts/agents/probes/app-sizes/run.py, Scripts/agents/run-ios-ui-tests.py -->

- A part is stopped at its own `minutes`, builds included.
  Give one that is the first to compile the iPhone app on its Mac 40 minutes more than its tests take.
- A unit candidate's optimized build gets its part's `minutes` but for the last 60, and has taken 71.
  So such a part needs 150 or more, best 210; `send` and `add` refuse a shorter one (TL22).
- One test may take 2 minutes in a `mac-tests` part and 5 in an `iphone-tests` part, with all its loops (`TEST_SECONDS`).
  So split a test that measures many rounds into several.
- What the tests print is in a Mac part's `run.log` and an iPhone part's `ios-ui.log`, which holds the unit tests' lines too; `ios.log` is the build.
- An interface test's own process on the Mac runs in a sandbox.
  It can't write into a folder of the app under test, start a program, or read the app's preferences, which come back empty: let the app log what the test wants to know.
  `run.log` has the app's log only after a failure, so a test that measures ends with one on purpose.
- A `mac-tests` part with `{"program": "Scripts/agents/probes/app-sizes/run.py"}` (or another probe's `run.py` in a subfolder of `Scripts/agents/probes/`) alone runs `python3 -I -B PROGRAM OUT MINUTES` in that version's root, on a hosted runner only (`runner_program.py`, TL124).
  Its stdout and stderr go to `run.log`, and its last `Checks: N, failed: F` line produces `run-summary.txt` and `summary.md`; missing counts, nonzero status with `failed: 0`, or a timeout ends the process group and fails the part.
  `send`, `add`, and `relist` refuse any path outside `Scripts/agents/probes/`, any `..`, any file other than `run.py` in its own probe folder, a file absent from the part's version, extra keys, or another part kind.
  `Scripts/agents/probes/app-sizes/run.py` builds and measures both apps with the light size profile (`Checks: 2, failed: F`) and brings back each linker's map, packed.

## How the jobs share a list
<!-- id: shared-list-marks; keys: mark, artifact name, same name, claim, race, turn, done twice, 330 minutes; src: .github/actions/next-part/action.yml, Scripts/agents/shared_list.py, Scripts/agents/runner_list.py -->

- A job claims a part by uploading a small artifact, a mark, under a name that has the part, the job and the round in it.
  Then it waits 20 seconds and reads all marks again: the earliest claim has the part, and every other job chooses again.
- The names can't settle who was first.
  GitHub takes the same name from two jobs of a run, though `upload-artifact` says that a name is unique, and shows only one of the two.
  The first trial had parts done three times by that.
- When the part has ended, its results are uploaded at once, and then a second mark that says so.
  GitHub may show that mark a moment late, so the job looks for it twice, the second time after its claim to the next part.
  If it isn't there then, an upload failed: the job sends the same results again before any other part, and fails at its end if that didn't help.
- A job reads and writes the artifacts of its own run without any permission, so the workflow still has only `contents: read`.
- A claim holds the time by which its job must be done: the part's minutes and 15 more.
  After that another job takes the part for lost and does it.
- A claim that didn't come up is made again in the next round.
- No part begins that couldn't end within 330 minutes of the job's first round.
  A later part that still fits is taken instead.
- A job that finds nothing to do ends at once, and never waits for another.

A part is still done twice when a job misses an earlier claim: it came up too late, or the download brought only some of the marks.
That costs the part's minutes on a second Mac.
Both jobs' results are kept, and the sender reads the first, or the one that didn't pass.

The tests carry out the workflow's steps with a stand-in for GitHub (`Scripts/agents/tests/list_world.py`), which keeps artifacts as GitHub did in the first trial.

## Adding parts while the list runs
<!-- id: shared-list-mailbox; keys: mailbox, mail, letter, add_parts, version, skip ci, TestBuild; src: Scripts/agents/github_run.py, Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, Scripts/agents/tests/test_mailbox.py -->

`mac-list.py add` adds parts to the list of a sender that is at work, in front of a part or at the end.
A Mac takes an added part when it has ended the one it is at, so put it in front of the part that can wait longest.

- The sender mails them: it pushes a commit with the longer list on top of the run's own commit, addressed to that run.
  `[skip ci]` in its message keeps GitHub from starting a run for it, which would cancel the one that goes on.
- Each job fetches `TestBuild` before it chooses a part, which needs no permission, since the repository is public.
  A letter that it can't fetch or use changes nothing; the next part's result says why, and the sender's log and `status` name the refused parts.
- An ordinary letter only adds: a part keeps its name, its content and its version for the whole run, so jobs that read it at different times agree.
  Only a letter that ends a run may leave parts out: the sender's [own](#sending-a-list) and [`relist`'s](#a-new-plan-for-a-run-at-work).
- A run keeps the number and the kind of machines it began with, so a short list that is to grow needs `list_jobs`.
  A part that needs a Mac waits for the next run if this one has only practice parts, and so is on Linux.
- A part can have a `version`, a commit of its own.
  The job puts that commit's files in place, all but `.github`, so only what differs is compiled, and takes the run's `Scripts` back afterwards.
- `send`, `add` and `relist` ask the VoiceOver bench of a `voiceover` part's own version about it, or else of the list's commit.
  Any one checkout can so hand in parts of several benches; a version without a bench is refused.
- Parts that come too late for the run are in the next ordinary one.
  When most Macs have ended and a new run with all its Macs would finish sooner, the sender keeps them for the next run and logs both times; `--now` mails them anyway (TL108).
  If `origin/main`'s workflow files change while a run goes on, letters matching `TestBuild`'s tip still go through, while a new run stops and asks for the rest as a new list from a version with main's workflow files (TL109).
  If no sender is at work, `add` says so: send the same list again with the same folder.
- An ordinary letter may hold at most 20 unfinished parts: finished parts free their places for added ones, though each job still has 28 rounds in one run.
  A full list can't take an urgent part, so don't fill it: mail what is needed next, and keep the rest beside it.
- With `--wait`, `mac-list.py add` takes one or more files and adds them in order as places free up, checking every minute.
  It puts them before `--before`'s part while that waits, or at the front of the waiting parts after its own if that part has started or ended, and says so.
  It stops with status 1 and names the files not added if the sender ends or anything other than a full list is refused.

The mail takes no turn in the line of the senders, since the running list has it.
It is pushed without `--force`, so it can't replace another push.

In the first trial, on Linux, a letter started no run and the list's run went on.
Only the message of a push's last commit counts, though GitHub's announcement says "any": that run itself had started with such a commit behind its own.

## A new plan for a run at work
<!-- id: shared-list-relist; keys: relist, new order, leave parts out, take back, more than 20, TL115, -r2; src: Scripts/agents/github_run.py, Scripts/agents/mac-list.py, Scripts/agents/tests/test_relist.py -->

`relist` gives the run at work a whole new plan: another order, parts left out, and any number waiting.

    python3 -I -B Scripts/agents/mac-list.py relist PLAN.json build/lists/NAME
    python3 -I -B Scripts/agents/mac-list.py relist PLAN.json build/lists/NAME --do

`PLAN.json` is `{"list": [...]}`: what the run shall still do, in this order; an entry is the name of a part that the list has, or a new part.
Without `--do` it says what every Mac takes next, and changes nothing.

- Parts that are done or at work stay by themselves, also one that a Mac took a moment ago.
- A Mac keeps the order it knows, so a part that has to move gets a new name (`NAME-r2`, then `-r3`); the command says which.
- A plan that would leave a Mac without a part is refused, since that Mac would end for good.
- One run can take several plans one after another, also while it still waits for its Macs.
  But it never gets more Macs than it had parts at its start, five at most.
- New parts are checked as `send` checks them; a part that only gets a new name isn't checked again.
- After it the sender mails nothing more to that run, and goes on collecting; parts added then wait for the next run.
  The list's folder says so before the letter is pushed, so a sender that is started again agrees, and `status` names what was left out.
- A new run takes the first 20 parts that are missing, and the rest follow by mail or in the run after it.
- To get a new run with all its Macs soon, give the run at work a short plan of small parts, and `add` the large ones again under new names.

## What to put on a list, and in which order
<!-- id: shared-list-order; keys: merged tree, branch's part, whole suite, pairs, full compile, twin part; src: Scripts/agents/github_run.py, Scripts/ios/typecheck.py -->

- The merged tree comes before the branches: in the work on 0.6.13 it failed 11 tests after every branch had passed its own checks.
- A branch's own part can fail in tests that another branch has cured since it was sent.
  Look at the merged tree before an agent hunts such a failure.
- Changed classes that hold tests for GitHub's Macs only (`TestMachine.skipUnlessGitHubRunner`) come first, as a part of their own: on another Mac they skip, and a new one may never have run (TL120).
- Compile the merged tree whole before its suite is sent, with `typecheck.py --tests` for both platforms.
  A quick check sees only files that a branch changed, and a test that no branch touched can call something that one of them renamed.
  Let the quick check of a version end before you add its part: a part keeps its version, and only [a new plan](#a-new-plan-for-a-run-at-work) takes it back.
  One that can't be built ends after 5 minutes, so put its corrected twin in front of it.
- Never put the candidate's Mac part (240 minutes at most) first: it once kept the only Mac of five for four hours.
- The iPhone's four classes that read VoiceOver's words (`voiceover_probe`) don't fit into 45 minutes together: deal them to two parts.
- A whole suite holds each branch's tests too, so a branch's part that still waits when the suite is sent is only worth its time for what the suite leaves out: VoiceOver, repeats, measurements.
- To prove a fix, give the same test two adjacent parts with different `version` commits, one with the fix and one without it.
  Sending the faulty version separately used to hold the queue for 10 to 40 minutes (TL82).
  Without that version, a test that passes may be one that can't fail.
- Measure what a cure changes besides, against the version without it.
  A setting that kept old book windows from coming back made every window forget its size, which its own test didn't look at.
- Read which test failed in a part that must fail, and why.
  One such part had only run out of its minutes while it compiled, which proves nothing.

## Between two parts
<!-- id: shared-list-between-parts; keys: VoiceOver, preferences, cfprefsd, simulator, make_ready, after, slowness; src: Scripts/agents/runner_list.py -->

Parts run one after another on a Mac, and before each `make_ready` puts back what the last one may have changed:

- the app, VoiceOver, simulators, `xcodebuild` and readers of the system's log are ended;
- the user's settings and VoiceOver's own are put back from a copy made before the first part, or go if there were none then;
- after a VoiceOver part, the permissions, the system log's settings for the speech engine, and Screen Sharing are as they were;
- the app's library is moved away;
- simulators are shut down and erased.

Builds stay, so parts that need the same version compile it once.
So a Mac can hold several copies of TextMouth, and opening a book as the Finder does starts any one of them.
A name in `mac_ui_classes` that `TextMouthMacUITests` lacks is refused before anything is sent.
The request.json of a joined run is the whole request.
A part with `mac_ui_classes` therefore has Launch Services forget the other copies first (`forget_other_copies` in `runner_mac_ui.py`).
The windows that macOS saved for TextMouth stay too.
So a test of what a launch shows opens and quits TextMouth first, and opens another book in each case: a book opened twice brings up the question about a duplicate.

A Mac can slow down for good after some hours, and why isn't known yet: in one list three did after more than four, and one hadn't read the names of the test classes after 20 minutes.
So a fixed piece of work is timed before each part (`slowness`).
A Mac that takes five times as long for it as before its first part, three times running, leaves the rest of the list to others.
At half its speed or less, a result's line says so; a test of a time may have failed for that alone.
`make-ready.log` has the Mac's state before each part: its storage, its memory, and the programs that take the most time.

## Sending a list
<!-- id: shared-list-send; keys: run_list, missing parts, rounds, resume, part.json; src: Scripts/agents/github_run.py, Scripts/agents/tests/test_list_sender.py -->

`mac-list.py send` (`github_run.run_list`) sends the list and asks again for missing parts until every part has run to its end.
It waits 30 seconds between polls.
While the run goes on, the sender mails new parts first, then collects each result that has come in.
It still collects if the letter fails, and goes on to the other results if a download fails.
For each failed letter or download, the sender prints the time and the reason and tries again at the next poll.
At the end it collects once more and keeps `pending.json` for [another send](#continuing-a-list-with-newer-tools) if a download still fails.

- A part that failed counts as done because a pass on a second try would hide the failure.
- It stops after 12 runs, after two in a row that had a Mac and brought nothing, or when somebody cancelled a run.
  Runs that never got a Mac count among the 12: then send what is left as a new list.
- When GitHub has no Mac free, it cancels the run's jobs after 15 minutes ("The job was not acquired by Runner of type hosted even after multiple attempts").
  Nothing is wrong with the list then, and the sender asks again by itself.
- It gives a run up 390 minutes after its push, and the wait for a Mac counts, which can last hours.
  The run goes on without it: give `send` the original list file and folder again, and it collects that run without a push.
- A push of main takes all five Macs for its own check.
  A list sent in the next half hour waits that long for its first one, and jobs of the check can end without any.
- When no job waits any more, some never got a Mac, and a new run with one Mac fewer than it asks for would finish all that is left 30 minutes sooner, the sender ends the run after the parts at work (TL112).
  It waits while a Mac is between two parts, since that Mac may just be taking the longest one (TL121).
  It logs both times, mails that run nothing more, and doesn't do it again before a part that began later is done; a run whose scripts are older is left alone.
- Each run's results are in a folder of their own, `run-1` and so on.
  Leave them there until the list has ended: a part whose folder has gone counts as missing, and the next run does it again.
- Called again with the same folder, it goes on where it stopped, and collects a run that is still going, also after a restart of the Mac.

## The logs and the recording
<!-- id: shared-list-recording; keys: TL104, Range, ZIP, xcresult, .recording.json, download timeout; src: Scripts/agents/mac-list.py, Scripts/agents/github_run.py, Scripts/agents/part_archive.py, Scripts/agents/tests/test_part_archive.py, .github/actions/next-part/action.yml -->

Each part's ZIP holds the verdict, logs and any Xcode recordings (`.xcresult` bundles).
The sender reads the index and the ranges it needs for the logs and verdict, leaving the recordings on GitHub.
Each request gets 20 seconds to connect plus time for its bytes at 50 kB a second.
After the run, or when you ask for a recording, the sender tries a missing range up to four times and prints the time and reason for each failure.
When all the logs have arrived, the result folder appears and the part frees its place on the list.

For a failed part, `status` prints the path of that folder and says when a recording is available.
To get it, give `recording` that path, including all four numbers, within five days of the upload.

    python3 -I -B Scripts/agents/mac-list.py recording build/lists/NAME/run-1/settings/part-settings.1.1.1.2

The command reads `.recording.json` beside the logs and puts the bundles in `recording/` there.
It prints their location and uses any copy already there, including one an older sender brought with the logs.

## Continuing a list with newer tools
<!-- id: shared-list-resume; keys: old sender, logs, --resume-at, sender.lock, pending.json; src: Scripts/agents/mac-list.py, Scripts/agents/github_run.py, Scripts/agents/tests/test_mac_list.py -->

**If an older sender is still running**, leave it at work, unless it can't mail new parts, as after a push of the workflow files (TL109).
Then stop it and go on as for a sender that has stopped: the run doesn't notice, and the new sender mails what waits.
The dry run refuses in that case, since it checks what a new run would need too, but the command itself takes over and pushes nothing but letters.

If it keeps timing out on the same large download, use the new tools to bring that one part's logs into its run folder.
For a part called `settings`, use this command.

    python3 -I -B Scripts/agents/mac-list.py logs build/lists/NAME settings

This waits for the sender's own attempt to end before putting the logs in place.
The sender can then skip that download and mail any new parts on its next poll.
Neither `logs` nor `recording` sends a request to start a run or mails a letter.

**If the sender has stopped**, give `send` the original list file and folder.
If `status` says the pending run may still have results to collect, send again even when every part is done.
From a newer checkout, name the original commit with `--resume-at`.
If `pending.json` still names a `commit`, its first parent is that original commit.

    python3 -I -B Scripts/agents/mac-list.py send build/lists/NAME.json build/lists/NAME --resume-at COMMIT --dry-run
    python3 -I -B Scripts/agents/mac-list.py send build/lists/NAME.json build/lists/NAME --resume-at COMMIT

Without `--resume-at` a dry run doesn't look into the folder: it counts the parts that are done too, though `send` won't repeat them.
Both commands check the original version and parts against `list.json`, allowing for parts added since.
If `pending.json` names a different tree or changes a part, both commands stop and leave the folder intact.
The second collects any pending run and can start a new run for missing parts.
Once GitHub confirms the commit, the sender continues in the latest run folder and checks earlier folders for results an older sender already collected.
If two jobs did the same part, it still looks for the other result because a failure on either job counts.
You can repeat the command after each interruption while GitHub still has the results.
When every part has a result and the sender cannot verify the pending run, it stops without sending another request.

If an older sender stopped halfway through writing `pending.json`, both commands and `status` report the unreadable file.
Keep it for recovery because a job's failure may still be waiting on GitHub.

## Known limits
<!-- id: shared-list-limits; keys: workaround, sent twice, idle, take back, workflow guard, SSH, tmate, terms; src: Scripts/agents/runner_list.py, Scripts/agents/github_run.py -->

Each with what it costs, and when it can go.

- **Results may be sent twice** after a job's last part, when GitHub shows the "done" mark a moment late.
  It costs 25 seconds and a second copy, of which the sender reads one.
  It can go once the steps tell the next round that their uploads worked, a change to `next-part/action.yml`.
- **No Mac waits for work.**
  GitHub's terms forbid a burden out of proportion to the use, so a part that comes after the last one ended waits for a new run and its Macs.
  Long work at the list's end is the way around it.
  When most Macs have ended and a new run would finish sooner, the sender keeps added parts for the next run unless `add --now` is given (TL108).
- **A part that a Mac may have read can't be changed**, since the jobs read the mail at different times and would disagree.
  An ordinary letter can't take it back either: add the right part under another name, or give the run [a new plan](#a-new-plan-for-a-run-at-work).
- **A version's `.github` must equal the one on GitHub's main**, and so must that of an app version that a VoiceOver part measures.
  Only a commit that GitHub's main has, such as a published version, may have an older one.
  For any other, make a scratch commit of that version with main's `.github`, and name that.
- **A sender knows only the requests of its own checkout.**
  An older one refuses a new key, such as `program`; send such a part from a newer checkout, in a new list.
- **A change to the list's own workflow files needs a push of main first** ([the guard](testing-github-safety.md#safety)).
  So whatever can be done in Python is not done in a step.
- **Nobody can log in to a Mac** by SSH to look at it live.
  GitHub's terms forbid a remote desktop, tmate's public servers are shut down, the log with the address would be public, and a server of one's own needs a secret, which the workflow may not have.
  A part that prints what it saw, and a further part by mail, take its place.

- **Permissions aren't all put back** after a VoiceOver part (`not all permissions were put back` in the next part's `ready`).
  An iPhone part after six VoiceOver parts, and a VoiceOver part after that, went well all the same.
- **A Mac whose simulator cannot boot** ends its iPhone part as `NO SIMULATOR` and takes no more `iphone-tests` parts in that run.
  So does one whose simulator doesn't answer before the build: each step of `download-ios-platform.sh` has a time limit (TL118).
  That takes about 5 minutes (twice 120 seconds of `simctl list`), and `part.log` says that the fault is the Mac's.
  A part whose own `version` is older than the limits runs that version's script, which has none.
  The sender puts a `NO SIMULATOR` part into the next run once, and keeps the verdict if it meets `NO SIMULATOR` a second time.
  Two copies of one job's report count as one attempt.
- **A Mac boots no simulator after about ten parts** if the list's `Scripts` restart `coreaudiod` before every part (TL103).
  Measured on a GitHub Mac, the simulator failed after seven restarts, and in none of eight boots without.
  Newer `Scripts` restart it before a Mac's first part, and later only if it gives no output device.
  On two of those Macs `xcodebuild` also hung in plain Mac parts, without a line in `run.log`; whether that had the same cause isn't known.
  So a late `NO SIMULATOR`, or a `STOPPED` with an empty `run.log`, counts as not run.

Not seen on a Mac yet, only in the tests or on Linux: a lost Mac's part taken over by another.

## Adding a kind of part
<!-- id: shared-list-new-kind; keys: KINDS, commands_of, new kind; src: Scripts/agents/shared_list.py, Scripts/agents/runner_list.py -->

1. Add its name and default minutes to `KINDS`, and to `WITH_REQUEST` if it reads a request.
2. Add its commands to `commands_of`; the last one's exit status is the verdict.
   If it runs tests, add the file that counts them to `SUMMARIES`.
3. Add to `make_ready` whatever it leaves behind that isn't put back yet.

None of that touches `.github`, so it runs on `TestBuild` without a push of `main` first.
