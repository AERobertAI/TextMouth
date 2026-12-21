# What every agent of December 21 and 22, 2026 follows

Read `Scripts/agents/briefs/2026-12-17/common.md` first: all of its rules hold, except where this page says otherwise.
Version 0.6.10 is published (e3cf35abf); this work is for the next version, and it starts from local `main`.

## Usage (the user overrode the usage rule)

The user, December 21: "I want you to go full ahead with Claude Opus agents fixing bugs and features today to try getting down to 0% usage by tomorrow."
**The user overrode the usage rule: keep working until the API refuses you; commit each step; leave the branch on its worktree for the reset.**
Read only the unscoped windows; "Weekly (Fable)" does not apply to you.

## What is different from December 17

- Every agent is Claude Opus. End each commit message with the attribution line your own session gives.
- Start your branch from local `main` unless your brief names another commit.
- The user names every place TextMouth sends VoiceOver to. Add no focus move and change no target, unless your brief quotes the user asking for it.
- Closing a screen asks before discarding text only for a multi-line editor, never for a one-line box (the user, December 21).
- A new screen needs an interface test on GitHub that opens and leaves it.
- The one GitHub lane is shared by everyone. Send no run by hand and never re-run a job there: ask for a train, once, for everything your change touches.
- The user works on this Mac with VoiceOver, and twenty agents' own checks overloaded it on December 21. So run no `make typecheck-*`, no tools tests and no `l10n.py check` here.
  Commit, run `make lint-tests`, and request your train as soon as your work is ready: it compiles both apps and all tests on GitHub. The orchestrator runs the other two at the merge.
- Start everything else heavier than a grep (`swiftc`, a harness, a probe, `l10n.py todo` or `apply`) with `nice -n 15`, one at a time.
- Name only the classes and areas your change can break; the orchestrator runs the full suite before a merge.
- Another agent may work beside you. Claim your files on the board, and post a finding for a file you don't own.

## Hand over at your train request

The orchestrator's rule, so that every place holds an agent that works rather than waits: a builder doesn't wait for its train.
When everything is committed, main is merged in, `make lint-tests` passes and the train is requested, read your own diff once more, stop your background waits, and send your report.
A fresh Opus checker (`check.md`) takes over the branch, the train's result and every failure. `freeze` is the exception: it goes on with its own runs.

## Report

At most 40 lines, as December 17's page says, with the documentation wording, the changelog sentence, and what the iPhone got or why not.
