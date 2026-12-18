# The 0.6.9 changelog, part 1: the merges since 0.6.8 already on main (GPT-6.3 Astra)

Branch `docs/0.6.9-changelog-astra`, from main. You edit one file: `docs/user/changelog.md`.

## The task

Write the `## 0.6.9 (date to come)` section at the top of `docs/user/changelog.md`, above 0.6.8, for the merges on main since the `v0.6.8` tag that change what either app does.

Part 2 comes later, as a message: tonight's merges, as they land on main. Leave room for them; don't guess at them.

The merges of part 1 are main's own (first-parent) merges after `v0.6.8`:
```
git log --first-parent --merges --format='%h %ad %s' --date=short v0.6.8..main
```

Of those:
- **These change the apps:** FR53 F2 and F3 (3f26e7f04), DR27 (4d8c709f3), B67 (29e647457), FR33 and FR89 (5e73b9ba3), FR90 (c3357d587), FR88 (2849db316), FR86 (2f5880812), FR85 (a2f3912e6), FR84 (fda8991ea), FR53 F4 (6bb24f182).
- **Check one:** Q63 (7e6b3939d) made the libraries' error enums describe themselves. Find whether any of those descriptions reach a message the user sees. If one does, write a line; if none does, say so in your report.
- **No line:** test and tooling merges (TL…, Q64, TL66, B70), the docs passes, merges of main into branches, and the 0.6.8 release merge.

## How to write it

- **The model is the 0.6.8 section.** Follow its grouping: a `###` heading per feature, in plain words, then short bullets that say what you can now do and where. Write the same way and at the same level of detail.
- **What the iPhone does (the user's rule of December 11, 2026).** Each item says what happens on the iPhone, or why the iPhone lacks it. For a Mac-only item that names no reason, say so in your report and don't invent a reason.
  - An iPhone item that is "not built yet" holds the release, so name any such item in your report.
- **Name controls by what VoiceOver says and where they sit** (the user's rule): "Search Library, a button at the top of every Library screen after the screen's title", not a design term or a type name. No Swift names in the changelog.
- **Plain, terse, current.** Write in present tense, about what the app does now. Follow `docs/agents/writing-docs.md`.
- **Links.** Link each item to the user page section that describes it, as 0.6.8 does: `[words](page.md#anchor)`. The anchor must exist: check it with `python3 -I -B .claude/skills/doc-library/scripts/doclib.py outline docs/user/<page>.md`.
- **A changelog line is a promise.** Check each sentence against main's code and the merged user pages, not only against the merge's message:
  - the merge's record in `TODO-2026-09-04.md` (search for its hash);
  - its issue (`python3 -I -B .claude/skills/issue-library/scripts/issuelib.py show <ID>`);
  - its user docs: `git diff <hash>^1 <hash> -- docs/user`;
  - its code.

  Where a user page says something the code doesn't do, write the changelog from the code, and list the page in your report: you edit no other page.
- **Order.** Biggest change for the user first. The 0.6.8 section puts formatted text first; use your judgment and say why in one line of your report.

## Checks before your report
- `python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main` and `doclib.py check`: no new problems.
- `python3 -I -B .claude/skills/doc-library/scripts/doclib.py stale`: 0.
- Read the section aloud in your head as VoiceOver would: every link's words make sense without the text around them.

## Commits
Small commits on your branch, each ending with the line `Agent: GPT-6.3 Astra (Codex)`. Don't merge and don't push.

## Your report (your last message)
- Your branch's tip.
- **Each merge of part 1:** the heading it went under, or why it has no line.
- **Each claim you couldn't confirm in the code,** with where you looked.
- **The user pages that disagree with the code,** each with file:line.
- **Any iPhone item that is "not built yet",** and any Mac-only item with no reason given.
- Your questions, if any.
