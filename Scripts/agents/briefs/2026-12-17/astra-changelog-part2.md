# Docs pass 3 and the 0.6.9 changelog, part 2: merge gate B's branches (GPT-6.3 Astra)

Continue on your branch `docs/0.6.9-changelog-astra`, in your worktree. Part 1's rules all still hold: plain, terse, current; name controls by what VoiceOver says and where they sit; each item says what the iPhone does or why it lacks it; link each item to a user page section whose anchor exists; a changelog line is a promise, checked against the code.

## The task

Merge gate B carries nine branches to main. Its train is running now, so none of them is on main yet. Read each one's code at its branch tip (`git show BRANCH:path`, `git diff main...BRANCH`):

| Branch | What it is |
|---|---|
| `fix/q68-main-queue-turn` | Q68: a test fix only. No docs or changelog line |
| `fix/b65-zipfoundation-0921-check` | B65: ZIPFoundation 0.9.21 |
| `fix/b72-cancel-comics-word-astra-check` | B72: Cancel in comics and Word |
| `feature/dr32-iphone-text-rules-check` | DR32: the iPhone's text rules (carries its own docs) |
| `refactor/lean1-hash-heading-commands-check` | R07, R86, R96: no behavior change, so no changelog line |
| `fix/b28-epub-drm-astra-check` | B28: copy-protected EPUB chapters |
| `fix/b73-kindle-page-anchors-astra-check` | B73: Kindle page places |
| `fix/b44-name-bytes-opus-check` | B44: file names the disk accepts |
| `fix/fu62-iphone-episode-info-check` | FU62: the iPhone's read-only episode Book Information |

Do three things:

1. **Docs pass 3.** Apply the docs wording for these branches. Its source is `build/orchestrator/dec17/docs3-notes.md`, in the main checkout, which you may read, together with each report file its sections name in `build/orchestrator/dec17/`.
   - Use its sections B65, lean1, DR32, B72, B44, B28, B73 and FU62.
   - Skip its B69 section: B69 rides the next gate.
   - The notes are the checkers' wording. Check each claim against the branch's code, and write what the code does.
2. **Your own four findings from part 1** (board #9129-9132): fix those pages now. Also fix one stale line in `docs/user/reads-audiobooks.md`: an uncalled tap "has not happened in testing". It has been stale since B63; read B63's guard in the code and say what is true now.
3. **Changelog part 2.** Add these branches to the `## 0.6.9 (date to come)` section, as part 1 did.
   - DR32 and FU62 close part 1's iPhone gaps. Say what each gives the iPhone.
   - FU64 is still outstanding. It rides the next gate, so leave it out.

Part 3 comes as a later message: the next gate's fifteen branches.

## Checks before your report
- `python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main` and `doclib.py check`: no new problems.
- `doclib.py stale`: a reference to code that exists only on a gate B branch counts as stale until gate B merges. List those references in your report; don't drop the words to quiet the check.
- When I tell you gate B has merged: merge main into your branch (`git merge --no-ff main`), run the checks again, and fix what they find.

## Limits
- Edit only Markdown under `docs/`. Don't build, type-check, request a train or push.
- Outside your worktree, read only the files named here. Never read the main checkout's other `build/` files, `humanQuestions/`, `humanReports/`, `HumanFiles/`, `~/.TextMouth`, or your home folder outside the repository.
- Small commits on your branch, each ending with the line `Agent: GPT-6.3 Astra (Codex)`. Don't merge to main.

## Your report (your last message)
- Your branch's tip.
- **Each branch:** the changelog heading it went under, or why it has none. The docs sections you changed, as page and section.
- **Each note you didn't apply,** and why.
- **Each claim you couldn't confirm in the code,** with where you looked.
- **The stale references** that wait for gate B's merge.
- Your questions, if any.
