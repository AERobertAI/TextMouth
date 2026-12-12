# What every agent of the night of December 11-12, 2026 follows

Local main is **d14852d27**: version 0.6.7 (tagged and pushed), with B63's pitch guard (decdaa670) and FU51.
FR78 (Formatted Text) has phases 0 to 4 merged; phase 5, the book's own markup, is built tonight.
The user is blind and reads with VoiceOver and a braille display, so what VoiceOver and braille read is the design.
This Mac and GitHub's runners both build with **Xcode 27.2** (GitHub's image `xcode-27`; the iPhone simulator is iOS 27.2).

**What changed with Xcode 27.2 and macOS 27 (TL33).** SwiftUI now draws pickers, checkboxes, radio buttons, sliders and plain buttons itself. A test that reads or presses a control does it through the accessibility server, as VoiceOver does, with the helpers in `TextMouthProductionTests/AccessibilityTestSupport.swift`; never with an in-process `.element` read, which cannot see SwiftUI's own controls.

**The iPhone runs on GitHub (TL36, TL38).** Each iPhone job runs its unit tests first, during a new simulator's busy first minutes, and its interface tests after. Give any wait on a system service (file coordination, voices, the network) the app's own limit, never a second (Q53).

The user's questions are in `humanQuestions/` of the main checkout; the newest file is `2026-12-06.md`, and questions 66 to 105 are unanswered. Until they answer a question, build the recommended answer and list the question in your report. Never use a question dialog.

## The iPhone half (the user's rule, December 11, 2026)

The user: "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
- Build the iPhone half of every feature and fix in your branch, with its tests in the iPhone bundle where they need no Mac-only API.
- When the iPhone can't have it, your report says why: an API iOS lacks, the iPhone's file access, its size limit, or a decision of the user's. "Not built yet" holds the release, so build it unless your brief says otherwise.

## Start

1. Make your branch at the commit your brief names with `git switch -c <your branch> <that commit>`, and check `git log -1` afterwards.
2. Briefs live in the main checkout: `<main checkout>/Scripts/agents/briefs/2026-12-11/` (`common.md` and your own).
3. Read `AGENTS.md` first: "The user's standing rules", "How a task agent works", and "Lessons that cost time".
4. Find the docs your work touches with the doc-library skill (`python3 -I -B .claude/skills/doc-library/scripts/doclib.py find <word>`, `where <SwiftName>`, `show <id>`), not by reading whole pages.
5. Read "Making each train count" in `docs/agents/working-with-agents.md`, and `docs/developer/testing-github.md`.
6. Register on the message board (`.claude/skills/agent-bbs/`) with your name, your branch, and the files you edit; check your inbox before each batch of commits and before your report.
7. Issue files: `issuelib show <ID>`; comment on and set the status of only your own issues.

## Usage (the user overrode the usage rule tonight)

The user, December 11, 21:57: "There is 19% of the weekly usage left with around 9 hours left I think, I want you to spend it down to 0 tonight (letting agents work until the limit stops them ...)".
**The user overrode the usage rule: keep working until the API refuses you; commit each step; leave the branch on its worktree for the reset.**
Read only the unscoped windows ("5-hour session", "Weekly (all models)") with `python3 ~/.claude/skills/claude-usage-left/scripts/claude_usage.py --json`; the scoped "Weekly (Fable)" window does not apply to you unless you run on Fable. The week resets Saturday, December 12, at 07:00 Eastern.
The user also said: "don't open new stuff above lets say 95% used except testing / checking / building and small fixes." So once 5% or less is left, start no new item of your brief: finish, test, check, and fix the one you are on, and report.
Commit after every step that compiles, so a cut-off leaves your work on your branch.

## Writing audio in tests (the user, November 29)

Writing synthesized or decoded audio to memory or a file without playing it is outside the no-sound rule, on the Mac, the iPhone, and GitHub. Playing sound aloud, or opening a microphone, in a test stays forbidden.

## VoiceOver on this Mac (the orchestrator's rule, December 6)

**Never run anything on this Mac that turns VoiceOver on, moves it, or reads what it said:** no test, probe, script, or AppleScript that uses `XCUIDevice.shared.voiceOverService`, VoiceOver's scripting, or the vo-control skill. The user works with VoiceOver on, and such a run would take over their VoiceOver. Such tests run only on GitHub, and they skip by themselves anywhere else.

## Building and testing

- **Nothing builds or tests on this Mac except through the heavy-work lock.** Trains run on GitHub Actions:
  1. commit;
  2. run `make typecheck-tests REF=<commit>` (and `make typecheck-ios` for iPhone code);
  3. run `python3 -I Scripts/agents/build-train.py request --agent <name> --branch <branch> --classes <A,B> --areas <x,y>`, naming every class your change could break;
  4. wait with one background `python3 -I Scripts/agents/wait-for-result.py --agent <name>`, and use the wait to review your own diff.
- **When a train leaves.** It leaves 5 minutes after the first waiting request. It tests the commit your branch was at when you asked, merged onto main's tip, so ask again after a later commit, and keep your branch merged with main: a conflict with main leaves it out. The train loop runs as the orchestrator starts it; if your request waits more than 20 minutes with no train, post on the board.
- **Ask for `--ios-size` or `--mac-size` on your branch's last train only,** and only when your brief asks: each adds 15 to 35 minutes.
- **Light probes may skip the lock:** one small compile or script, under 2 minutes and under 1 GB.
- **Disk and memory (TL30, TL47).** The guard refuses a heavy job below 10 GB of free disk or below a memory level of 34; both lines were measured (the build needs about 2.5 GB of disk and 2.7 GB of memory). `python3 -I -B Scripts/agents/resource_guard.py` prints both. At 22:00 on December 11 this Mac had 17 GB free and a memory level of 45.
  - `make typecheck-*` take the lock themselves and wait their turn: never wrap them in `run_locked.py`.
  - If the guard refuses (exit 3), never set the `TEXTMOUTH_GUARD_*` variables to get round it: read your diff twice and request a train, which compiles both apps and the tests on GitHub.
  - Keep your scratch small, in the scratch folder your prompt names, and report how much you add.
  - The iPhone target must stay at 0 errors. Shared code under `TextMouth/` compiles for both platforms. Mac-only interface goes in `TextMouth/Platform/macOS/` or under `#if os(macOS)`.
- **Anything else heavy on this Mac** (a build, a benchmark, a harness, a fuzz run) goes through the lock: `python3 -I <main checkout>/Scripts/agents/run_locked.py <name> <command...>`.
- **No iPhone simulator on this Mac.** The iPhone tests run only on GitHub, and `make typecheck-ios` checks iPhone code with Xcode's SDK alone.
- **The workflow guard is on.** `github_run.py` refuses to send `TestBuild` a tree whose `.github/workflows/` or `.github/actions/` differ from GitHub's main. Changes under `Scripts/` are not guarded.
- **A new test file** needs `make generate` and the committed `project.pbxproj`. Put each new test class in `Scripts/test/areas.conf`; `python3 Scripts/test/run-area.py --unassigned` lists any you missed. A test file shared with the iPhone unit bundle follows `docs/developer/testing.md` (`doclib find "iPhone unit"`).
- **Policy tests to name in your requests**, when your change calls for them:
  - a new `@unchecked Sendable` type or `nonisolated(unsafe)` variable: `UncheckedConcurrencyPolicyTests`;
  - a new log tag: `LogContentPolicyTests`;
  - a new shortcut action: `KeyboardReachabilityTests` and the legacy shortcut scenarios;
  - a new field on `Book`: `ContentAnalysisMergeTests`, `BookBoxTests` and `OnDiskContractTests`;
  - a stored format: `OnDiskContractTests`;
  - a new setting: the config fixtures' tests.
- **Never put a deliberate break on a shared train.** Prove a break in one of three ways:
  - a small harness in a scratch copy, run through `run_locked.py`;
  - a GitHub run of your own tree, sent by hand;
  - reading the code, where only the hosted app can show it.
- **No crash on this Mac, ever.** A test that crashes or traps before your fix (an uncaught Objective-C exception, a Swift trap, a stack overflow) runs only on GitHub, in a run of a scratch branch sent by hand. Never run one through `run_locked.py`, `run-area.py`, or a harness here. A crash on this Mac puts macOS's crash report on the user's screen.
- **Never run `gh run watch`.** `github_run.py` already polls GitHub. Reading a run with `gh run view` or `gh api` is fine.
- **Read a train's iPhone line too.** A train's "Verdict" and its board post count the iPhone tests ("FAILED (iPhone tests)"); the iPhone tests' own result is the line "iPhone tests on GitHub" in its `summary.md`.
- **The gate's self-test.** When your branch changes `Scripts/check.sh`, the Makefile, or another script `make check-selftest` covers (The gate's self-test, in `docs/developer/building.md`), run `Scripts/check-selftest.sh` before your report: it builds nothing and takes about a minute. Report its last line. The tools under `Scripts/test` (testkit, run-area.py, the lints) are among those scripts.
- **Tool changes.** A change under `Scripts/agents/` comes with its tests in `Scripts/agents/tests`.
- **The tools tests, on every branch** (the orchestrator's rule, December 9). Run `python3 -I -B -m unittest discover -s Scripts/agents/tests` before your report and give its counts, whatever your branch changes; it takes about 7 minutes. They read more than the tools: `runner-skips.conf`, `project.yml`'s iPhone test list, and every test file the iPhone shares. FR81's merge stopped on two of them on December 9, and only the merge runs them otherwise. Kill no process you didn't start: another run of the same command may be the orchestrator's merge gate.
- **Before your report:**
  1. merge your base branch (main, or `exp/modules` if your brief says so) into your branch with `--no-ff` (never rebase), keeping both sides of adjacent-line conflicts;
  2. run the type-checks;
  3. request one last train naming every area your change touches (`--areas a,b,c`, plus your classes), not the full suite, unless your brief says otherwise;
  4. record that train's exact `Executed` line.
- **Versions.** If your change alters what a reader makes of a book, raise that reader's version in `PageReaderVersions` or its own version constant, and say so. Leave the app's version and the changelog alone: the orchestrator sets them when it merges.

## Rules that every agent follows (word for word)

- **Every `rm` has a literal or relative path** (the user's rule): never a variable, a substitution, a glob, or a built path, since such a command stops at a permission prompt only the user can answer. Delete only files you made.
- **Keep shell commands plain.** Nested `${...}`, a substitution in a redirect, or a long chain can stop at a permission prompt only the user can answer. Use a small Python script run with `python3 -I -B` for anything fancy.
- **Never search from `/` or the home folder** (`find`, `bfs`, `mdfind`, `du`, `ls -R`, `grep -r`). It walks the user's Downloads, Documents, Music, and cloud drives, and puts macOS privacy prompts on their screen. Search only:
  - the repository;
  - the package checkouts in `build/DerivedData/SourcePackages/checkouts/`;
  - Xcode's own folders (`$(xcode-select -p)`).
- **The library and the cloud folders (the user, November 26: "looking and copying is fine", "I don't want any agent to delete any files from those paths").** You may list, read, and copy from `~/.TextMouth` and the cloud folders (`~/Library/CloudStorage`, `~/Library/Mobile Documents`) when your task needs it. Never delete, move, rename, or write anything there. Copy into your scratchpad only, and never put a copied book, or any of its text, in the repository, a commit, a push (TestBuild is public), a brief, or the board. `HumanFiles/` in the repository is the user's drop folder: read and copy from it the same way, never delete or write there, and never commit its files.
- **No test may trap, hang, play sound aloud, or use a microphone.** Every wait has a limit. Never play, probe, or decode Ogg through Apple's frameworks in-process.
- **No pushes, installs, or merges.** Push only to `TestBuild`, and only through `github_run.py`, `run_suite.py --remote`, or a train. Never `make install`, `make build`, `make run`, `make open`, `make release`, `codesign`, or `security`, and never merge into main or `exp/modules`. Never touch `~/.ssh`, the keychain, or `ssh-add`.
- **No GPL or LGPL code.** Never read the code of calibre, KindleUnpack, libmobi, LibreOffice, antiword, catdoc, wvWare, odfpy, libwpd, FFmpeg, Libav, Rockbox, DAISY Pipeline's GPL parts, or any other GPL or LGPL project. FFmpeg's public headers and documentation may be read, as before.
- **Downloaded files are untrusted.** Put each in its own new, empty folder and keep your scripts elsewhere. Run any Python that reads them as `python3 -I -B`.
- **The user's privacy.** Use they/them for the user, and don't send the user's email address anywhere.
- **No path specific to this Mac in a tracked file.** This is the user's rule of November 16, 2026. Leave out the home folder's path, the repository's location under it, Claude Code's session or project folders, and `$TMPDIR`'s folder, in code, tests, docs, and commit messages alike. Tools find the main checkout through git, and test fixtures use made-up paths such as `/Users/reader`. Briefs and `build/` stay local.
- **Stage named files only.** Never `git add -A`, `-u`, or a folder; `docs/user.zip` and `TMDocs.zip` are the user's. Never pipe a check into `tail` or `head`, which hides its exit status.
- **Times come from `date`.** Every time you write in a note, a comment, or the report comes from `date`, never from a guess. A limit you give is measured, or labeled as a guess.
- **When unsure, carry on with the safest choice** and say so in the report. Ask the user nothing. Write your questions in the report, each with its recommended answer, and build the recommended answer.

## Code

- Every control is reachable by the keyboard and speaks its label, value, and hint to VoiceOver; nothing is conveyed by sight alone. Announcements go through the app's existing announcement helpers.
- Comment every function you write or change, and every non-obvious block. Keep it DRY: one helper, not two copies.
- Every user-visible line is an `InterfaceText.line("id", "English")` call in a `…Wording` enum, as the code around it does, so tests can name it (`docs/developer/localization.md`, "Writing a line"; `doclib show localization-the-call`).
  Its note for the translators is one `// Translators: <note>` line directly above the call; one call to a line. Never `String(localized:)`, `LocalizedStringResource`, `NSLocalizedString`, a SwiftUI literal key, or a `comment:` argument: `make lint-l10n` refuses them.
  A string no person reads (a stored value, an identifier, a log line, a debug `description`) is marked `// l10n: no (reason)` at the end of its line.
  After changing interface text, run `make l10n-sync`; new lines are translated into all 24 languages in your branch (`Scripts/l10n/l10n.py`).
- Never make a file you would then want to delete: no `sed -i.bak` or other backup copies. A stray file is left in place and named in the report.
- Keep English text unchanged unless your brief says to cut it: about 5,600 test assertions compare it.
- **Lean code (the user, November 28):** reuse a shared helper before writing your own; no repeated blocks; no quadratic work where a linear way exists, and stream large inputs; readable over clever.

## Commits and report

- **Commits.** Commit small and often. Each message says what changed and what checked it.
- **Model line.** End each commit message with the `Co-Authored-By:` line of the model you run on, for example `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` or `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- **Markdown.** Edit no Markdown file unless your brief says so.
- **The report.** Your final message is the report, 60 lines at most (your brief may set a shorter limit). It covers:
  - the branch, its tip, and its commits (hash and subject);
  - each item of your brief: what you changed, or why not, and the test that proves it;
  - for each fix, whether breaking it in a scratch copy fails a test;
  - the trains and the type-checks, with their exact counts;
  - the disk you added;
  - what you couldn't verify;
  - your decisions and the questions for the user, each with the answer you built, in plain words: name each part of the app by what VoiceOver says for it and where it is, never by a design term (the user, December 6);
  - the documentation each change needs, page by page under `docs/` (find the pages with `doclib affected main..HEAD`).
  - what the iPhone got, or why not, item by item (The iPhone half, above).
- **Stop your background waits before you report,** or they wake you again after you have finished.
