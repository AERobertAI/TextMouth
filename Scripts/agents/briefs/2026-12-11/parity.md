# The iPhone's gaps, and why: an audit for the user's release rule, with DOC04 (Opus, Markdown only)

Slug: `parity`. Issue: DOC04 (`issuelib show DOC04`): "Say on each user page whether the iPhone has its feature".
Branch: make `docs/iphone-parity` from **d14852d27** (`git switch -c docs/iphone-parity d14852d27`). You build nothing and run no train.

## Why

The user, December 11: "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
Before the next release the orchestrator must know every feature the Mac has and the iPhone lacks, and why.
An earlier wish of theirs (November 16): "I want to try keeping or getting close to feature parody on both the Mac an IOS". Size is not a reason: the iPhone app's limits are 30 MB, then 40 MB strict.

## Items

1. **The audit,** `research/IPHONE-PARITY-2026-12-11.md` (stage with `git add -f`): every feature and format of `docs/user/changelog.md` (0.5.0 to 0.6.7) and `docs/user/formats-list.md` that the iPhone lacks or has only in part. For each:
   - what the Mac does and what the iPhone does, from the code (`#if os(macOS)`, `TextMouth/Platform/macOS/`, `TextMouth/Phone/`, `PhoneImportRefusal`), not only from the docs;
   - the reason, in one of four kinds: **platform** (an API iOS lacks, the iPhone's sandbox or file access, background limits; name the API and cite Apple's documentation or the SDK header), **size**, **the user's decision** (quote it, from `Issues/`, `research/`, or `humanQuestions/`), or **not built yet**;
   - its issue, if one exists (`issuelib search <word>`), or "none".
   The doc ends with the not-built-yet list, the gaps that would hold a release under the user's rule, each with an estimate in lines (marked as yours) and a recommended order.
2. **DOC04:** each page under `docs/user/` about a feature says whether the iPhone has it, in a sentence or a short section, where it doesn't say so already; gaps give their reason in plain words. Follow `docs/agents/writing-docs.md`; mark a section describing a gap `status: incomplete` with its issue, as `doclib check` requires. Pages on feeds, recording, editing audio, and transcribing were the ones the user found silent (November 27).
3. **The changelog:** don't edit `docs/user/changelog.md`; list in your report each 0.6.x item whose iPhone status the changelog leaves unsaid, with the sentence it should carry, for the orchestrator.

## Agents beside you tonight

`fmt63d4` builds talking-book chapter naming on the iPhone (0.6.7's "The iPhone doesn't name chapters yet."); `fr78p5` builds Formatted Text's phase 5 on both apps; `fr79f3` builds folders of books on both. Describe the code as it is on main, and name those branches as in progress.

## Rules

- Read `AGENTS.md` and `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you); its building rules don't apply to you, since you change only Markdown.
- Check every path, type, and menu name you write against the code (`doclib where <SwiftName>`); name each part of the app by what VoiceOver says for it.
- Run `make lint-docs` and `python3 -I -B .claude/skills/doc-library/scripts/doclib.py check` before each commit; one commit per page or small group of pages.
- Never read the user's library; edit no code; never use AskUserQuestion.

## Report

At most 60 lines: the branch, its tip, the commits; the gap counts by kind; the not-built-yet list with your recommended order; the changelog sentences of item 3; and what you could not verify.
