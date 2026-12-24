# Tests on GitHub Actions: a shared list of parts
<!-- id: shared-list; keys: list of parts, scarce Macs, TL95, several jobs, lost runner; src: Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, .github/actions/next-part/action.yml, .github/workflows/tests.yml -->

Part of [Tests on GitHub Actions](testing-github.md).

GitHub often has fewer Macs free than a request asks for, and gives up a job that got none.
So a request sent by hand may hold a list of parts, the most important first, and every Mac that the run gets works through the same list.
One Mac alone does everything it has time for, and no part belongs to a Mac that never came.

The tests carry out the workflow's steps with a stand-in for GitHub (`Scripts/agents/tests/list_world.py`), which keeps artifacts as GitHub did in the first trial, on Linux.
The list has not run on GitHub's Macs yet.

## The request with a list
<!-- id: shared-list-request; keys: list_jobs, kind, minutes, slice, speed, voiceover, mac-tests, practice; src: Scripts/agents/shared_list.py, Scripts/agents/plan_shards.py, Scripts/agents/probes/machine-speed.swift -->

```json
{"list_jobs": 3,
 "list": [{"name": "speed", "kind": "speed"},
          {"name": "settings", "kind": "mac-tests", "minutes": 40, "request": {"classes": ["ConfigSyncTests"]}}]}
```

- A request with a list holds nothing but `list` and `list_jobs`, and the run's other jobs don't start.
- `list_jobs` is how many Macs are asked for at once, 1 to 5; without it, one for each part, up to 5.
- `kind` says what runs:
  - `speed` measures how fast the Mac is, in about two minutes;
  - `voiceover` is one place of the VoiceOver bench, and needs a commit that has the bench;
  - `mac-tests` is what `run-on-runner.py` does with a request;
  - `iphone-tests` builds the iPhone app and runs its tests;
  - `practice` only waits, and a list of nothing else runs on Linux, to try the list itself.
    With `lost` in its request, the first job that takes it pretends that its machine was lost.
- `request` is the request that the kind's script reads, and `slice` (`[2, 4]`) the share of it that this part does.
- `minutes` is the most the part may take, builds included, and 300 at most.
  Then it is stopped, and its result says `STOPPED`.
  Each kind has a default (`KINDS`).

A mistake in the list, such as a test class that the version does not have, stops the send, or the plan at the latest, and never a Mac.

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

## Adding parts while the list runs
<!-- id: shared-list-mailbox; keys: mailbox, mail, letter, add_parts, version, skip ci, TestBuild; src: Scripts/agents/github_run.py, Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, Scripts/agents/tests/test_mailbox.py -->

`github_run.add_parts` adds parts to the list of a sender that is at work, in front of a part or at the end, from any process on the Mac.

- The sender mails them: it pushes a commit with the longer list on top of the run's own commit, addressed to that run.
  `[skip ci]` in its message keeps GitHub from starting a run for it, which would cancel the one that goes on.
- Each job fetches `TestBuild` before it chooses a part, which needs no permission, since the repository is public.
  A letter that it can't fetch or use changes nothing, and the next part's result says why.
- A letter only adds: a part keeps its name, its content and its version for the whole run, so jobs that read it at different times agree.
- A run keeps the number and the kind of machines it began with, so a short list that is to grow needs `list_jobs`.
  A part that needs a Mac waits for the next run if this one has only practice parts, and so is on Linux.
- A part can have a `version`, a commit of its own.
  The job puts that commit's files in place, all but `.github`, so only what differs is compiled, and takes the run's `Scripts` back afterwards.
- `add_parts` asks the VoiceOver bench of its own checkout about a `voiceover` part, so add one from a checkout of the version it is done with.
- Parts that come too late for the run are in the next ordinary one.
  If no sender is at work, or its run hasn't begun, `add_parts` returns False: start the sender again with the same folder.
  It refuses if another is at work after all, which then sees to the new parts.
- A list has 20 parts at most, the added ones included.

The mail takes no turn in the line of the senders, since the running list has it.
It is pushed without `--force`, so it can't replace another push.

In the first trial, on Linux, a letter started no run and the list's run went on.
Only the message of a push's last commit counts, though GitHub's announcement says "any": that run itself had started with such a commit behind its own.

## Between two parts
<!-- id: shared-list-between-parts; keys: VoiceOver, preferences, cfprefsd, simulator, make_ready, after, products; src: Scripts/agents/runner_list.py -->

Parts run one after another on a Mac, and before each `make_ready` puts back what the last one may have changed:

- the app, VoiceOver, simulators, `xcodebuild` and readers of the system's log are ended;
- the user's settings and VoiceOver's own are put back from a copy made before the first part;
- after a VoiceOver part, the permissions, the system log's settings for the speech engine, and Screen Sharing are as they were;
- the app's library is moved away;
- simulators are shut down and erased.

Builds stay, so parts that need the same version compile it once.

Each part's `part.json` has its verdict, its minutes, the parts that ran before it on that Mac (`after`), and what couldn't be put back (`ready`).

## Sending a list
<!-- id: shared-list-send; keys: run_list, missing parts, rounds, resume, part.json; src: Scripts/agents/github_run.py, Scripts/agents/tests/test_list_sender.py -->

`github_run.run_list` sends the list and sends the missing parts again until every part ran to its end.
It downloads each part's results while the run goes on, about half a minute after they were uploaded.

- A part that failed counts as done: a pass on a second try would hide the failure.
- It stops after 12 runs, after two in a row that had a Mac and brought nothing, or when somebody cancelled a run.
- Each run's results are in a folder of their own, `run-1` and so on.
- Called again with the same folder, it goes on where it stopped, and collects a run that is still going.

## Adding a kind of part
<!-- id: shared-list-new-kind; keys: KINDS, commands_of, new kind; src: Scripts/agents/shared_list.py, Scripts/agents/runner_list.py -->

1. Add its name and default minutes to `KINDS`, and to `WITH_REQUEST` if it reads a request.
2. Add its commands to `commands_of`; the last one's exit status is the verdict.
3. Add to `make_ready` whatever it leaves behind that isn't put back yet.

None of that touches `.github`, so it runs on `TestBuild` without a push of `main` first.
