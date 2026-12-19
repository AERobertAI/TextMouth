# Docs checker (Opus): check and fix the 0.6.9 changelog and docs passes 2 to 4 before they merge

Your slug is `docscheck`.
- **Your branch:** `git switch -c docs/0.6.9-changelog-astra-check 881203e7b` in your worktree, then check `git log -1`.
- **Your rule:** the user's rule of November 26 makes you the reviewer that fixes what it finds before the merge, as `check.md` beside this file says for code.

## What you check

GPT-6.3 Astra wrote `docs/0.6.9-changelog-astra`: 34 commits over 59 files, in three parts.
- **The changelog:** the 0.6.9 section of `docs/user/changelog.md`.
  - Part 1 covers main's merges since v0.6.8.
  - Part 2 covers the nine branches of gate B.
  - Part 3 covers the fifteen of gate C.
- **Docs passes 2 to 4:** the pages those changes touch.

**Where the instructions and the code are**
- Astra's briefs are `astra-changelog.md`, `astra-changelog-part2.md` and `astra-changelog-part3.md`, beside this file. What they ask is what the changelog must do.
- **The code to check against** is `scratch/gate-bc-trial` (ddc79587d): main with all 24 branches of merge gate BC merged, which is what 0.6.9 will hold if gate BC's train passes. Read it with `git show scratch/gate-bc-trial:<path>` and `git grep <pattern> scratch/gate-bc-trial`. The checkers' reports in `build/orchestrator/dec17/` (named in `docs4-notes.md` there) say what each branch does, but the code wins over them.

## Your task

1. **Each changelog item** must:
   - be true of the code at the trial;
   - be written in plain words, naming a control by what VoiceOver says and where it sits;
   - be on the right platform. An item the iPhone lacks says why (the user's rule of December 11). If the reason would be "not built yet", don't write it; tell me, since that holds the release.
   - Each link must resolve.
2. **Each section the docs passes changed** must be true of the code, claim nothing the code doesn't do, and follow `docs/agents/writing-docs.md`.
3. **What's missing:**
   - a change since v0.6.8 (`git log --first-parent v0.6.8..scratch/gate-bc-trial`) that a person meets but the changelog doesn't mention;
   - a page that one of those changes made untrue (`doclib affected`).
4. **Fix** on your branch, in small commits. Edit only Markdown under `docs/`. List what you don't fix.
   - Rank each finding: **high** for a claim that is false for the person reading it (a feature that isn't there, the wrong platform, the wrong control); **medium** for wording that would mislead a reader into acting wrongly; **low** for anything else.
   - Your counts matter to the comparison of makers the user asked for. Never soften or sharpen a finding for who made it.

## Checks and limits

- **Checks:**
  - `make lint-docs`. Its only failures should be references to names and files that come with gate BC's merge (`doclib stale`). List any other.
  - `doclib check`.
  - `git diff --check`.
- **Limits:**
  - No build, type-check or train: your change is Markdown only.
  - Don't edit Astra's branch. It merges yours after gate BC merges.
  - Don't merge to main, and don't push.
- **Rules:** `common.md` beside this file. Every `rm` uses a literal or relative path. Never read `~/.TextMouth` or any cloud folder. Nothing on this Mac makes a sound.

## Report (at most 40 lines)

1. **Counts:** Astra's findings by rank (high, medium, low).
2. **Each finding:** its rank, its place (`file:line`), and what you did: fixed in `<commit>`, or listed.
3. **Changelog items held:** any item whose iPhone half is "not built yet", for my decision.
4. **Checks and tip:** the checks' results, and your branch's tip.
