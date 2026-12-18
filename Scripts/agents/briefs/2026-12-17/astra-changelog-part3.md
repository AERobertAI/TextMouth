# Docs pass 4 and the 0.6.9 changelog, part 3: the other fifteen branches of merge gate BC (GPT-6.3 Astra)

Continue on your branch `docs/0.6.9-changelog-astra`, in your worktree. The rules of parts 1 and 2 all still hold.

## What changed since part 2

Gate B's train ran no Mac tests: GitHub gave two of its jobs no runner, twice. So gate B's nine branches and fifteen more ride one train, merge gate BC, which left at 14:24. None of the 24 is on main until that train passes and they merge, so your part 2 references stay stale until then. Two branches changed since part 2:
- `fix/b46-rar-standin-leftovers-astra-check` now carries B28's merge;
- `fix/b26-table-cell-commas-astra-check` carries lean1's.

## The task

Read each of these fifteen at its branch tip, as in part 2:

| Branch | What it is |
|---|---|
| `fix/b69-finished-after-duplicate-check` | B69: "Finished importing" waits for the duplicate question's answer |
| `fix/fu64-iphone-reading-list-add-check` | FU64: books added while the Reading List is shown join it |
| `fix/b47-feed-info-roles-check` | B47: VoiceOver finds each detail of Feed Info and three other sheets as text |
| `fix/b71-daisy-damaged-file-gemini-check` | B71: a damaged DAISY text or SMIL file refuses the book |
| `fix/b64-old-word-refusal-gemini-check` | B64: the iPhone's refusal of a Word file older than Word 6 |
| `fix/b66-iphone-mpeg4-codec-astra-check` | B66: the iPhone converts Opus, AC-3 and Vorbis inside MPEG-4 |
| `fix/b46-rar-standin-leftovers-astra-check` | B46: the next launch removes a stand-in a quit left |
| `fix/b43-b45-add-from-url-gemini-check` | B43 and B45: Add from URL… keeps its own downloads; a file is named a file |
| `fix/q57-language-picker-speed-gemini-check` | Q57: tests only; developer docs, no changelog line |
| `fix/fu38-other-synthesizers-stop-check` | FU38: Where Am I?, Speak Info and Preview Voice stop when stopped |
| `fix/b74-page-file-not-content-gemini-check` | B74: a Kindle book's page file is a companion |
| `fix/b26-table-cell-commas-astra-check` | B26: a new book reads a table's cells with a comma between them |
| `fix/b23-b24-number-punctuation-astra-check` | B23 and B24: French punctuation; decimals as the region writes them |
| `fix/b50-farewell-joined-words-gemini-check` | B50: an iPhone sheet's farewell waits for VoiceOver |
| `fix/b39-priority-inversions-check` | B39: no user-initiated wait on utility-priority work |

1. **Docs pass 4.** The wording for each branch is in `build/orchestrator/dec17/docs4-notes.md`, in the main checkout. Read it, and the report files and line ranges it names in `build/orchestrator/dec17/`.
   - Where two reports cover a branch, the note says which one wins. The code wins over both.
   - The reports' questions for the user are still open: write what the code does now.
2. **Changelog part 3.** Add these branches to the 0.6.9 section, as before.
   - FU64 closes part 1's iPhone gap for adds at the Reading List.
   - B26's release note belongs in it: an older TextMouth reads a new Markdown or Word book's tables with spaces, so update every device.
   - B39 and B47 change the Mac; say what the iPhone gets, or why it has nothing.

## Checks, limits and commits
- **Checks:** as in part 2. List the references that wait for gate BC's merge.
- **When I tell you gate BC has merged:** merge main into your branch, run the checks again, and fix what they find. I'll also give you the IDs of the issues the merges file, for the pages that cite them.
- **Limits:** as in part 2. Edit only Markdown under `docs/`, and read nothing outside your worktree but the files named here.
- **Commits:** small commits with your trailer. Don't merge to main or push.

## Your report
As in part 2: your tip; each branch's heading or why none; the sections changed; notes not applied; claims not confirmed in the code; stale references; questions.
