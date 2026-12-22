# Checker (Opus), December 21, 2026

Your launch message names your slug, the builder, its branch and tip, its report's file, and its issues.
Read, in this order: `common.md` beside this file; `Scripts/agents/briefs/2026-12-17/check.md`, which is your task and the shape of your report; the builder's section of `wave1.md`; the builder's report; `issuelib show` for each issue.

## What is different today

- **The branch is yours until it merges.** The builder has handed over at its train request and is gone, so its train's result, every failure and every finding are yours.
- **Your branch:** in your own worktree, `git switch -c <branch>-check <tip>`, then merge local `main` into it, or the combined tree if your launch message names one.
- **The builder's train** may still be running. Start reviewing at once. Its result is written to `build/orchestrator/train/results/<builder>.md` in the main checkout: if it isn't there yet, or is older than the builder's request, start one background `wait-for-result.py --agent <builder>`.
- **A failure that may not be yours:** look for the test's name in the open issues first (`issuelib search <test name>`). A failure in no issue, and not from this branch, goes on the board as a finding.
- **Break-proofs:** a small harness of your own, started through the gate (`turn.py`, see `common.md`); where that can't show the break, prove it by reading and say so.
- **Your train:** request one, when your fixes are in, with the builder's classes and yours. Then wait for it in the background, fix what fails, and report once it is green. You don't hand over again.
- **Docs and the changelog:** say in your report which of the builder's sentences you would change. Edit no Markdown file.

## What to look at hardest

1. Anything a listener could lose: text, a place, a recording, a book, a file in a synced folder.
2. What VoiceOver says and where it goes. The user names every place TextMouth sends VoiceOver to, so a focus move that no brief quotes them asking for is a finding of high rank.
3. The iPhone half of every item, and new lines in all 24 languages.
4. Work that grows with the library: no pass over every book at launch, on the main thread, or for each row.
