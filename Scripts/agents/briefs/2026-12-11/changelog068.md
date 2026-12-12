# changelog068 (Sonnet): the 0.6.8 section of the changelog

Slug: `changelog068`. Markdown only, one file: `docs/user/changelog.md`. No issue of your own.
**Your branch:** `git switch -c docs/changelog-0-6-8 bddebb869` (main on December 12, 2026 at 14:00). Check `git log -1` afterwards.
Read `common.md` beside this brief ("Start" and the iPhone half) and `AGENTS.md` ("The user's standing rules") first.

## Why

TextMouth 0.6.8 is released tonight, after `make check`. Its changelog section lists what changed for the user since 0.6.7 (tag `v0.6.7`), and the user's rule of December 11 asks each item to say what the iPhone does.

## Your task

Write the section `## 0.6.8 (December 12, 2026)` at the top of `docs/user/changelog.md`, above `## 0.6.7 (December 10, 2026)`.
If the release slips past midnight, the orchestrator changes the date.
- **Form:** as 0.6.7's section.
  - A `###` heading for each feature, then one for "Fixes".
  - Plain sentences that say what changed for the user, naming controls as VoiceOver says them and where they sit.
  - Then the iPhone bullet.
  - Then a "See" bullet that links the user pages, with their anchors, that the item's branch added or changed.
- **Items merged since 0.6.7:** read them with `git log --first-parent --oneline v0.6.7..main`.
  - `decdaa670`: B63's pitch guard and FU51's two corrections to the pitch tap. Read its diff. If a user hears or sees nothing different, leave it out.
  - `f3071869e` (B58): while formatted text follows the speech, VoiceOver no longer says "Current location" at each paragraph.
  - `e1ed5eef0` (FU33): an audiobook's time left counts at the speed it will play at.
  - `040e8292e` (B54): a sync folder's busy files are said to be busy, not "not downloaded".
  - `556466225` (DOC04): the user pages now say what the iPhone does. One short item, if the section has a natural place for it.
  - The tools and tests merges change nothing a user sees, so leave them out: `1f8630e4f`, `e71b868d2`, `f36294265`, `b7873a925`, `61abe97c5`, `f4ec18e30`, `c1804c2f9`, `5a4189cf4`.
- **Items merged today:**
  - Read each one with `git diff main...<tip>`, the user pages it changes, and the reports in `build/orchestrator/dec11/` of the main checkout (`<name>-report.md` and `<name>check-report.md`).
  - Items on one theme may share a heading, such as DR13 with FU53.

  | Item | Branch | Tip | What it does |
  |---|---|---|---|
  | FMT63 D4 | `feature/daisy-names-iphone-check` | `3e82de90b` | The iPhone names a talking book's chapters at import, as the Mac does. 0.6.7 said "The iPhone doesn't name chapters yet."; leave 0.6.7's section as it is. |
  | DR13 | `feature/kindle-apnx-check` | `c22c3f104` | A Kindle book read with its .apnx page file has its printed pages. |
  | DR29 | `feature/caf-markers-int` | `d11cc2949` | A CAF audio book lists its markers as chapters. |
  | B61 | `fix/b61-zip64-sizes-check` | `63caf72db` | A ZIP that records a file as 2^63 bytes or more is refused, not a crash. |
  | FU53 | `fix/fu53-apnx-case-check` | latest | The iPhone finds a Kindle book's page file whatever the case of its name. |
  | FR78 phase 5 | `feature/formatted-text-p5-check` | latest | Formatted text shows a chapter as the book's own document when one matches it. |

  FU53 and phase 5 still have checkers at work, so read those two last, at their branch tips then, and name the tips you read.

## The iPhone bullet (the user's rule, December 11, 2026)

The user: "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
- Each item has one bullet that says what the iPhone does, before its See bullet. Use the wording of commit `8aa41f50f` (`git show 8aa41f50f`): "On the iPhone too, since both apps share the X." or "The fix is the Mac's alone: …".
- **Check each against the code, not a branch's own words.** Look for:
  - shared code with no `#if os(...)` branch;
  - the iPhone's own screens and copies (`TextMouth/Phone/`);
  - code that only the Mac builds.
- **When the iPhone lacks an item, give the reason:**
  - an API iOS lacks;
  - the iPhone's file access: an iPhone app reaches only the files it is given;
  - the 30 MB size limit;
  - or a decision of the user's.
- DR13 on the iPhone, for example: the page file is found only when it is chosen with its book in the file picker. Confirm that in the code (`PhoneImportCopy`) before you write it.
- **If an item's only reason is that nobody has built it yet, don't write it as a limit.** Leave its iPhone bullet out and say so first in your report: it holds the release.

## Rules

- Change only `docs/user/changelog.md`, and no older section of it.
- Follow `docs/agents/writing-docs.md`: plain words, short sentences, no issue IDs (the changelog has none), and nothing a user can't see or hear.
- Checks:
  - `python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main`
  - `python3 -I -B .claude/skills/doc-library/scripts/doclib.py check`
  - `make lint-docs`
- **One commit:** "Changelog: 0.6.8's section: …" naming its headings. End it with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Stage the file by name.
- No builds, no tests, no train, no push, no merge. Every `rm` takes a literal or relative path (the user's rule).

## Your report

- The commit.
- Each item: its heading, its iPhone bullet, and how you checked it (the file and function).
- The tips of FU53's and phase 5's branches that you read.
- What you left out, and why.
