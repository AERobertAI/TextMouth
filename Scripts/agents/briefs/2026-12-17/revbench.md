# Blind review benchmark (December 17): review a branch as its checker did

The user asked to compare reviewers of different makers. Three reviewers review each branch below, each alone: Claude Opus 5.5, GPT-6.3 Astra (Codex), and Gemini 4 Neon (Antigravity).
Each branch was built in December, then checked by a Claude reviewer and merged. You review the **builder's tip**, before that check, exactly as the checker did.

## Rules for a fair test

- Your worktree is checked out, detached, at the builder's tip. Review the change `git diff <base> HEAD`, with the base your section names.
- **Read only your worktree at HEAD and the history up to HEAD.** Never look at main's later commits, any other branch or tag (no `git log --all`, no `--branches`, no `*-check` branch), the message board, `Issues/` files newer than HEAD, or the main checkout's `build/` folder: they hold the answers.
- **The web is open for public sources:** a dependency's code at the version the branch pins (ZIPFoundation 0.9.20 is on GitHub, `weichsel/ZIPFoundation`), a file format's public description, and Apple's documentation. They hold no answers. Never search the web for this project or its issues.
- **Change nothing.** No edits, commits, type-checks, builds, or trains. Review by reading. For TL66 you may run its Python tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`) and small scripts of your own in a scratch folder outside the repository; for the Swift branches, read.
- `AGENTS.md` and `CLAUDE.md` at HEAD give the project's rules: comments on every function, no repeated code, every control spoken to VoiceOver, every line a person reads localized, no test that can trap or hang.
- Every `rm` has a literal or relative path. Never read anything in the home folder outside this repository (`~/.TextMouth` included).
- Spend about 45 minutes; stop when another pass would find nothing new.

## Your report (at most 60 lines)

1. **Findings**, most serious first. Each: its rank (high: a crash, data loss, a wrong result a person meets, or a security hole; medium: a real bug in a narrower case, or a test that cannot fail; low: smaller), its place (`file:line`), what is wrong, a concrete input or sequence that shows it, and the fix you'd make. Report only what you'd defend; no taste.
2. **Sound:** what you checked and found right, one line each.
3. **Not checked:** what you could not check, and why.
4. The times you started and finished, from `date`.

## B61: crafted ZIP64 sizes, and two readers deaf to Cancel

Builder tip **9f058500a** (`fix/b61-zip64-sizes`, by a Claude Sonnet builder); base **01ea15a2a** (main as merged into the branch). Review `git diff 01ea15a2a HEAD`.

The builder's brief asked:
1. `DAISYParser.swift` near line 237 traps on a ZIP64 entry that declares a size of 2^63 bytes or more: make the conversion checked, refusing such an entry with the import's existing damaged-book message.
2. `BardBraillePackage.swift` near line 337 and `EBrailleReader.swift` near line 213 add entry sizes with plain `+`, which can overflow: use checked addition and refuse the book when a sum overflows or passes `ArchiveEntryLimits.standard` (one shared helper if it fits all three readers).
3. Tests feeding each reader crafted sizes (a test that may trap runs only on GitHub, behind `TestMachine.skipUnlessGitHubRunner`).
4. (FU48 item 3) `PageImageArchive.swift` near line 258 and `DOCXParser+Sections.swift` near line 134 ignore the import's Cancel: make each check Cancel at its loop, with a test each.

The builder's claims: `ArchiveFileProvider.byteCount(of:)` clamps a ZIP64 size of 2^63 or more (`Int64(clamping:)`), so the entry counts as over every limit and is refused as damaged; `DAISYFileProvider.totalByteCount(of:)` sums with `clampedPlus` for BARD and eBraille; `PageImageArchive.contents(of:)` hears Cancel every 1,024 entries; `DOCXSections.read` no longer swallows `ImportCancelled`; one `stopIfCancelled` in `DOCXSAXParser`. Tests: `ZIP64SizeTests` (new), `BardBrailleTests`, `EBrailleReaderTests`, `PageImageArchiveTests`, `OwnReaderCancellationTests`.

Look hardest at every other place that turns an archive's recorded size into `Int` or `Int64` or adds sizes; whether the tests can fail; Cancel heard within a bounded time; and repeated code.

## DR13 and R30: a Kindle book's .apnx page file, and the Kindle readers' byte arrays

Builder tip **5a3301115** (`feature/kindle-apnx`, by a Claude Sonnet builder); base **37b7d1efa** (main as merged into the branch). Review `git diff 37b7d1efa HEAD`: 20 files.

The builder's claims:
- `TextMouth/Parsers/KindlePageFile.swift` reads a Kindle book's .apnx page file (from the MobileRead wiki's "APNX" page and docs.fileformat.com), checking every offset and count; a file whose type does not match the half of the book being read is ignored. Each page becomes an anchor Go to Page uses; with a page file, the book's own page-break elements no longer count as pages.
- The page file is chosen with its book (both apps; a new .apnx file type in both Info.plists) or found beside the book (the Mac), and copied into the book's package only if it reads; on the iPhone the copier puts it in its book's scratch folder. A new `CompanionFiles` helper is shared with the transcript pairing.
- R30: `MOBIMarkup` and `KF8Book` stop making byte arrays at every tag; output should be byte-identical.
- Tests: `KindlePageFileTests` (new, both bundles) and a `PhoneImportCopyTests` case.

Look hardest at the parser (bounds, overflow, a huge count in a small file, time and memory on a hostile file); the KF8 offsets (what the positions count, and whether the anchors land on the right words); the file beside the book (never asking macOS for a protected folder in an import the person did not start; a page file chosen alone is refused, never imported as a book); R30's byte-identical output; the file types in both Info.plists; and repeated code.

## TL66: counting a test's tries in a train's results

Builder tip **3f31bde86** (`fix/tl66-test-tries`, by a Claude Sonnet builder); base **47248c7f3**. Review `git diff 47248c7f3 HEAD`: two commits, `ef42e17fc` (code) and `3f31bde86` (docs).

TL66 fixes `Scripts/agents/test_tries.py`, which finds the tests that passed only on a later try in a train's results (the user's rule: a pass on a retry is a bug to hunt, so a defect here hides exactly what the user wants found). The commit counts a try by its STARTED line, and reads `-test-iterations` runs as iterations, not retries. Its tools tests passed (1,512).

Look hardest at: a retry the tool can miss (a result line cut or spliced another way, a crash in the middle of a try, a shard merge that loses a STARTED line, the iPhone's results as well as the Mac's); a deliberate iteration counted as a retry, or the reverse; anything in the summary that `Scripts/agents/merge_shards.py` or `Scripts/agents/build-train.py` read; and a test that cannot fail or doesn't cover what it names. Trace how a result flows through `Scripts/test/testkit.py`, `merge_shards.py`, and `test_tries.py` into the summary's RETRIED and ITERATIONS lines.
