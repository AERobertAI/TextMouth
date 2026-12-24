# Tests on GitHub Actions: a shared list of parts
<!-- id: shared-list; keys: list of parts, scarce Macs, TL95, several jobs, lost runner; src: Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, .github/actions/next-part/action.yml, .github/workflows/tests.yml -->

Part of [Tests on GitHub Actions](testing-github.md).

GitHub often has fewer Macs free than a request asks for, and gives up a job that got none.
So a request sent by hand may hold a list of parts, the most important first, and every Mac that the run gets works through the same list.
One Mac alone does everything it has time for, and no part belongs to a Mac that never came.

The list has not run on GitHub yet: its tests carry out the workflow's steps with a stand-in for GitHub (`Scripts/agents/tests/list_world.py`).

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
- `request` is the request that the kind's script reads, and `slice` (`[2, 4]`) the share of it that this part does.
- `minutes` is the most the part may take, builds included, and 300 at most.
  Then it is stopped, and its result says `STOPPED`.
  Each kind has a default (`KINDS`).

A mistake in the list, such as a test class that the version does not have, stops the send, or the plan at the latest, and never a Mac.

## How the jobs share a list
<!-- id: shared-list-marks; keys: mark, artifact name, overwrite, claim, race, turn, in doubt, 330 minutes; src: .github/actions/next-part/action.yml, Scripts/agents/shared_list.py, Scripts/agents/runner_list.py -->

- A job takes a part by uploading a small artifact, a mark, whose name only that part has.
  GitHub refuses a name that the run has already, so of two jobs that ask at once one gets the part.
- When the part has ended, its results are uploaded at once, and then a second mark that says so.
  If either upload fails, the job sends the same results again in its next round, and fails at its end if that didn't help.
- A job reads and writes the artifacts of its own run without any permission, so the workflow still has only `contents: read`.
- A mark holds the time by which its job must be done: the part's minutes and 15 more.
  After that another job takes the part for lost and does it.
- A mark can also fail for want of a connection.
  Then the job leaves one under a name of its own, looks again after 20 seconds, and does the part if nobody else has it.
  So a part may be done twice when GitHub is in trouble, but not left undone.
- No part begins that couldn't end within 330 minutes of the job's first round.
  A later part that still fits is taken instead.
- A job that finds nothing to do ends at once, and never waits for another.

Each upload in a round says `overwrite: false`, unlike every other upload of the workflow: with `true` two jobs could take the same part.

## Between two parts
<!-- id: shared-list-between-parts; keys: VoiceOver, preferences, cfprefsd, simulator, make_ready, after, products; src: Scripts/agents/runner_list.py -->

Parts run one after another on a Mac, and before each `make_ready` puts back what the last one may have changed:

- the app, VoiceOver, simulators, `xcodebuild` and readers of the system's log are ended;
- the user's settings and VoiceOver's own are put back from a copy made before the first part;
- the app's library is moved away;
- simulators are shut down and erased.

Builds stay, so parts that need the same version compile it once.
Two things of the VoiceOver bench stay: the accessibility permissions it gives programs, and Screen Sharing switched off by its place `untracked`.
So put `untracked` after the other places, and look at `after` when a test's result depends on either.

Each part's `part.json` has its verdict, its minutes, the parts that ran before it on that Mac (`after`), and what couldn't be put back (`ready`).

## Sending a list
<!-- id: shared-list-send; keys: run_list, missing parts, rounds, resume, part.json; src: Scripts/agents/github_run.py, Scripts/agents/tests/test_list_sender.py -->

`github_run.run_list` sends the list, downloads the results, and sends the missing parts again until every part ran to its end.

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
