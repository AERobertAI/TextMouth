# What every agent of December 21 and 22, 2026 follows

Read `Scripts/agents/briefs/2026-12-17/common.md` first: all of its rules hold, except where this page says otherwise.
Version 0.6.10 is published (e3cf35abf); this work is for the next version, and it starts from local `main`.

## Usage

A new week began on December 21 at 21:57, and it lasts until Saturday, December 26, 07:00.
The user, at 22:07: "Please slow the agents down if usage hits 30% tonight, it still resets on Saturday anyway but I don't want to use it all quite yet".
The orchestrator does that by pausing agents, so don't watch the usage yourself: no percentage stops you.
Commit each step, and when you are asked to pause, commit what you have (WIP is fine) and end your turn with one line.

## What is different from December 17

- Every agent is Claude Opus. End each commit message with the attribution line your own session gives.
- Start your branch from local `main` unless your brief names another commit.
- The user names every place TextMouth sends VoiceOver to. Add no focus move and change no target, unless your brief quotes the user asking for it.
- Closing a screen asks before discarding text only for a multi-line editor, never for a one-line box (the user, December 21).
- A new screen needs an interface test on GitHub that opens and leaves it.
- The one GitHub lane is shared by everyone. Send no run by hand and never re-run a job there: ask for a train, once, for everything your change touches.
- The user works on this Mac with VoiceOver, and twenty agents' own checks overloaded it on December 21. So run no `make typecheck-*`, no tools tests and no `l10n.py check` here.
  Commit, run `make lint-tests`, and request your train as soon as your work is ready: it compiles both apps and all tests on GitHub. The orchestrator runs the other two at the merge.
- Put the gate in front of everything heavier than a grep (`swiftc`, a harness, a probe, a merge, a lint, `l10n.py todo` or `apply`): `python3 -I -B MAIN/build/orchestrator/dec21/turn.py COMMAND`, with the main checkout's path for MAIN.
  For all agents together it runs two heavy commands at a time, and one light one: git and `make lint-...` count as light, and so does your own short script with `--light` before it.
  A heavy command may wait for minutes, so run it in the background or with a long timeout, and don't repeat a check that has passed on the same commit.
- Compile with `-module-cache-path` on the shared module cache that your launch message names. A cache of your own takes 300 MB or more, and the disk is nearly full.
  Delete your harness's compiled products when you have finished with them.
- A post on the board to `all` wakes every waiting agent. Post to the agents it concerns.
- Name only the classes and areas your change can break; the orchestrator runs the full suite before a merge.
- Another agent may work beside you. Claim your files on the board, and post a finding for a file you don't own.

## Hand over at your train request

The orchestrator's rule, so that every place holds an agent that works rather than waits: a builder doesn't wait for its train.
When everything is committed, main is merged in, `make lint-tests` passes and the train is requested, read your own diff once more, stop your background waits, and send your report.
A fresh Opus checker (`check.md`) takes over the branch, the train's result and every failure. `freeze` is the exception: it goes on with its own runs.

## Report

At most 40 lines, as December 17's page says, with the documentation wording, the changelog sentence, and what the iPhone got or why not.
