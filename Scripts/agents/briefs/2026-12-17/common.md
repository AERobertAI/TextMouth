# What every agent of December 17-19, 2026 follows

Local main is **5c915262c** (this wave's briefs and issue assignments on 70462b1f4): version 0.6.8 is tagged and pushed (29af2c1b3), and gates B1c and B2 merged after it (FR84 to FR90, FR53 F2 to F4, DR27, B67, B70, Q63, Q64, TL66).
They wait for 0.6.9, which FU62 holds (the iPhone half of a feed episode's Book Information).
The user is blind and reads with VoiceOver and a braille display, so what VoiceOver and braille read is the design.
This Mac and GitHub's runners both build with **Xcode 27.2** (GitHub's image `xcode-27`; the iPhone simulator is iOS 27.2).

**Agents of three makers work this campaign.** Most are Claude (Sonnet 5.5 or Opus 5.5). Some are GPT-6.3 Astra (OpenAI, through Codex) or Gemini 4 Neon (Google, through Antigravity); `outside.md` beside this file says what differs for them. Every rule below holds for all of them alike.

**What changed with Xcode 27.2 and macOS 27 (TL33).** SwiftUI now draws pickers, checkboxes, radio buttons, sliders and plain buttons itself. A test that reads or presses a control does it through the accessibility server, as VoiceOver does, with the helpers in `TextMouthProductionTests/AccessibilityTestSupport.swift`; never with an in-process `.element` read, which cannot see SwiftUI's own controls.

**The iPhone runs on GitHub (TL36, TL38).** Each iPhone job runs its unit tests first, during a new simulator's busy first minutes, and its interface tests after. Give any wait on a system service (file coordination, voices, the network) the app's own limit, never a second (Q53). The iPhone's interface tests are slow (Q57): prove logic with unit tests, and add an interface test only where only the screen can show it.

The user's open questions are in the main checkout's `humanQuestions/` (newest `2026-12-11.md`; questions 66 to 105 of `2026-12-06.md` are unanswered too). Your brief quotes any answer you need. Until the user answers a question, build the recommended answer and list the question in your report. Never use a question dialog.

## The iPhone half (the user's rule, December 11, 2026)

The user: "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
- Build the iPhone half of every feature and fix in your branch, with its tests in the iPhone bundle where they need no Mac-only API.
- If you find anything else the Mac app does and the iPhone app doesn't, however old, post it on the board at once: the orchestrator files it as P1 (the user, December 19).
- When the iPhone can't have it, your report says why: an API iOS lacks, the iPhone's file access, its size limit, or a decision of the user's. "Not built yet" holds the release, so build it unless your brief says otherwise.

## Start

1. Make your branch from what your brief names, local `main` by name unless it says otherwise (`git switch -c <your branch> main`), and check `git log -1` afterwards: a new worktree can start on an older commit, and only local main holds this wave's issue assignments.
2. Briefs: `Scripts/agents/briefs/2026-12-17/` (`common.md`, `outside.md` if you are not Claude, and your own).
3. Read `AGENTS.md` first: "The user's standing rules", "How a task agent works", and "Lessons that cost time".
4. Find the docs your work touches with the doc-library script (`python3 -I -B .claude/skills/doc-library/scripts/doclib.py find <word>`, `where <SwiftName>`, `show <id>`), not by reading whole pages.
5. Read "Making each train count" in `docs/agents/working-with-agents.md`, and `docs/developer/testing-github.md`.
6. Register on the message board (`python3 .claude/skills/agent-bbs/scripts/bbs.py register <slug> --role "<one line>" --branch <branch> --files <paths>`), then `bbs.py claims` and `bbs.py read --last 10`; read your inbox (`bbs.py inbox <slug> --unread`) before each batch of commits and before your report.
7. Issue files: `python3 -I -B .claude/skills/issue-library/scripts/issuelib.py show <ID>`; comment on and set the status of only the issues your brief assigns you (`issuelib comment ID TEXT --as <slug>`).

## Usage (the user overrode the usage rule)

The user, December 17 at about 15:25: "I want to use it up by Saturday. so run a bunch".
**The user overrode the usage rule: keep working until the API refuses you; commit each step; leave the branch on its worktree for the reset.**
For Claude agents: read only the unscoped windows ("5-hour session", "Weekly (all models)") with `python3 ~/.claude/skills/claude-usage-left/scripts/claude_usage.py --json`; the "Weekly (Fable)" window does not apply to you. The week resets Saturday, December 19, at 07:00 Eastern.
Commit after every step that compiles, so a cut-off leaves your work on your branch.

## Writing audio in tests (the user, November 29)

Writing synthesized or decoded audio to memory or a file without playing it is outside the no-sound rule, on the Mac, the iPhone, and GitHub. Playing sound aloud, or opening a microphone, in a test stays forbidden.

## VoiceOver on this Mac (the orchestrator's rule, December 6)

**Never run anything on this Mac that turns VoiceOver on, moves it, or reads what it said:** no test, probe, script, or AppleScript that uses `XCUIDevice.shared.voiceOverService`, VoiceOver's scripting, or the vo-control skill. The user works with VoiceOver on, and such a run would take over their VoiceOver. Such tests run only on GitHub, and they skip by themselves anywhere else.

## Building and testing

- **Nothing builds or tests on this Mac except through the heavy-work lock.** Trains run on GitHub Actions:
  1. commit;
  2. run `make typecheck-tests REF=<commit>` (and `make typecheck-ios` for code the iPhone shares; `make typecheck-ios-tests` for a test file the iPhone's unit bundle shares);
  3. run `python3 -I Scripts/agents/build-train.py request --agent <slug> --branch <branch> --classes <A,B> --areas <x,y>`, naming every class your change could break;
  4. wait with one background `python3 -I Scripts/agents/wait-for-result.py --agent <slug>`, and use the wait to review your own diff (an agent that is not Claude ends its turn instead: `outside.md`).
- **When a train leaves.** It leaves 5 minutes after the first waiting request. It tests the commit your branch was at when you asked, merged onto main's tip, so ask again after a later commit, and keep your branch merged with main: a conflict with main leaves it out. If your request waits more than 30 minutes with no train, post on the board.
- **Ask for `--ios-size` or `--mac-size` on your branch's last train only,** and only when your brief asks: each adds 15 to 35 minutes.
- **Light probes may skip the lock:** one small compile or script, under 2 minutes and under 1 GB.
- **Disk and memory (TL30, TL47).** The guard refuses a heavy job below 10 GB of free disk or below a memory level of 34. `python3 -I -B Scripts/agents/resource_guard.py` prints both. At 16:00 on December 17 this Mac had 25 GB free and a memory level of 41.
  - `make typecheck-*` take the lock themselves and wait their turn: never wrap them in `run_locked.py`.
  - If the guard refuses (exit 3), never set the `TEXTMOUTH_GUARD_*` variables to get round it: read your diff twice and request a train, which compiles both apps and the tests on GitHub.
  - The iPhone target must stay at 0 errors. Shared code under `TextMouth/` compiles for both platforms. Mac-only interface goes in `TextMouth/Platform/macOS/` or under `#if os(macOS)`.
- **Anything else heavy on this Mac** (a build, a benchmark, a harness) goes through the lock: `python3 -I Scripts/agents/run_locked.py <slug> <command...>`.
- **No iPhone simulator on this Mac,** and no `xcodebuild test`: the hosted tests run only in trains.
- **The workflow guard is on.** `github_run.py` refuses to send `TestBuild` a tree whose `.github/workflows/` or `.github/actions/` differ from GitHub's main. Changes under `Scripts/` are not guarded.
- **A new test file** needs `make generate` and the committed `project.pbxproj`. Put each new test class in `Scripts/test/areas.conf`; `python3 Scripts/test/run-area.py --unassigned` lists any you missed.
- **Policy tests to name in your requests**, when your change calls for them:
  - a new `@unchecked Sendable` type or `nonisolated(unsafe)` variable: `UncheckedConcurrencyPolicyTests`;
  - a new log tag: `LogContentPolicyTests`;
  - a new shortcut action: `KeyboardReachabilityTests` and the legacy shortcut scenarios;
  - a new field on `Book`: `ContentAnalysisMergeTests`, `BookBoxTests` and `OnDiskContractTests`;
  - a stored format: `OnDiskContractTests`;
  - a new setting: the config fixtures' tests;
  - changed interface text: the classes `python3 -I -B Scripts/l10n/l10n.py reach --base main` prints.
- **Never put a deliberate break on a shared train.** Prove a break with a small harness in a scratch copy run through `run_locked.py`, by a GitHub run of your own tree sent by hand, or by reading the code where only the hosted app can show it.
- **No crash on this Mac, ever.** A test that crashes or traps before your fix (an uncaught Objective-C exception, a Swift trap, a stack overflow) calls `try TestMachine.skipUnlessGitHubRunner(_:)` first and runs only on GitHub. A crash on this Mac puts macOS's crash report on the user's screen.
- **Never run `gh run watch`.** `github_run.py` already polls GitHub. Reading a run with `gh run view` or `gh api` is fine.
- **Read a train's iPhone line too.** A train's "Verdict" counts the iPhone tests ("FAILED (iPhone tests)"); the iPhone tests' own result is the line "iPhone tests on GitHub" in its `summary.md`. A failure outside the classes you asked for is another branch's: say so, and don't chase it.
- **Tool changes.** A change under `Scripts/agents/` comes with its tests in `Scripts/agents/tests`. When your branch changes `Scripts/check.sh`, the Makefile, or a script `make check-selftest` covers, run `Scripts/check-selftest.sh` before your report and give its last line.
- **The tools tests, on every branch.** Run `python3 -I -B -m unittest discover -s Scripts/agents/tests` before your report and give its counts (about 7 minutes). Kill no process you didn't start.
- **Before your report:**
  1. merge main into your branch with `--no-ff` (never rebase), keeping both sides of adjacent-line conflicts; a conflict in `project.pbxproj` is settled by taking main's copy and running `make generate`;
  2. run the type-checks and `make lint-tests`;
  3. request one last train naming every area your change touches (`--areas a,b,c`, plus your classes), not the full suite, unless your brief says otherwise;
  4. record that train's exact `Executed` lines (Mac and iPhone).
- **Versions.** If your change alters what a reader makes of a book, raise that reader's version in `PageReaderVersions` or its own version constant, and say so. Leave the app's version and the changelog alone: the orchestrator sets them when it merges.

## Rules that every agent follows (word for word)

- **Every `rm` has a literal or relative path** (the user's rule): never a variable, a substitution, a glob, or a built path, since such a command stops at a permission prompt only the user can answer. Delete only files you made.
- **Keep shell commands plain.** Nested `${...}`, a substitution in a redirect, or a long chain can stop at a permission prompt only the user can answer. Use a small Python script run with `python3 -I -B` for anything fancy.
- **Never search from `/` or the home folder** (`find`, `bfs`, `mdfind`, `du`, `ls -R`, `grep -r`). It walks the user's Downloads, Documents, Music, and cloud drives, and puts macOS privacy prompts on their screen. Search only the repository, the package checkouts in `build/DerivedData/SourcePackages/checkouts/`, and Xcode's own folders (`$(xcode-select -p)`).
- **The user's library and cloud folders** (`~/.TextMouth`, `~/Library/CloudStorage`, `~/Library/Mobile Documents`). The user, November 26: "looking and copying is fine", "I don't want any agent to delete any files from those paths". So never delete, move, rename, or write anything there. The orchestrator's rule for this campaign, not the user's: no task here needs those folders, so don't read them either; an agent that is not Claude never reads them, since what it reads goes to its maker. `HumanFiles/` in the repository is the user's drop folder: never delete or write there, and never commit its files.
- **No test may trap, hang, play sound aloud, or use a microphone.** Every wait has a limit. Never play, probe, or decode Ogg through Apple's frameworks in-process.
- **No pushes, installs, or merges.** Push only to `TestBuild`, and only through a train. Never `make install`, `make install-ios`, `make build`, `make run`, `make open`, `make release`, a plain `make` with no target, `codesign`, or `security`, and never merge into main. Never touch `~/.ssh`, the keychain, or `ssh-add`.
  These bans are on commands you type. The gate's own tests, the tools tests and `Scripts/check-selftest.sh`, run `make -n` and a throwaway keychain in their sandbox by design, never the login keychain: run them whole.
- **No GPL or LGPL code.** Never read the code of calibre, KindleUnpack, libmobi, LibreOffice, antiword, catdoc, wvWare, odfpy, libwpd, FFmpeg, Libav, Rockbox, DAISY Pipeline's GPL parts, or any other GPL or LGPL project. FFmpeg's public headers and documentation may be read.
- **Downloaded files are untrusted.** Put each in its own new, empty folder and keep your scripts elsewhere. Run any Python that reads them as `python3 -I -B`.
- **The user's privacy.** Use they/them for the user, and don't send the user's email address anywhere.
- **No path specific to this Mac in a tracked file** (the user's rule of November 16, 2026): not the home folder's path, the repository's location under it, Claude Code's session or project folders, or `$TMPDIR`'s folder, in code, tests, docs, and commit messages alike. Test fixtures use made-up paths such as `/Users/reader`.
- **Stage named files only.** Never `git add -A`, `-u`, `.`, or a folder; `docs/user.zip` and `TMDocs.zip` are the user's. Never pipe a check into `tail` or `head`, which hides its exit status.
- **Times come from `date`.** Every time you write in a note, a comment, or the report comes from `date`, never from a guess. A limit you give is measured, or labeled as a guess.
- **When unsure, carry on with the safest choice** and say so in the report. Ask the user nothing. Write your questions in the report, each with its recommended answer, and build the recommended answer.

## Code

- Every control is reachable by the keyboard and speaks its label, value, and hint to VoiceOver; nothing is conveyed by sight alone. Announcements go through the app's existing announcement helpers.
- Comment every function you write or change, and every non-obvious block. Keep it DRY: one helper, not two copies.
- Every user-visible line is an `InterfaceText.line("id", "English")` call in a `…Wording` enum, as the code around it does, so tests can name it (`doclib show localization-the-call`).
  Its note for the translators is one `// Translators: <note>` line directly above the call. Never `String(localized:)`, `LocalizedStringResource`, `NSLocalizedString`, a SwiftUI literal key, or a `comment:` argument: `make lint-l10n` refuses them.
  A string no person reads (a stored value, an identifier, a log line) is marked `// l10n: no (reason)` at the end of its line.
  After changing interface text, run `make l10n-sync`; new lines are translated into all 24 languages in your branch (`python3 -I -B Scripts/l10n/l10n.py todo`, then `apply`; `docs/developer/translation.md`).
- Never make a file you would then want to delete: no `sed -i.bak` or other backup copies.
- Keep English text unchanged unless your brief says to change it: about 5,600 test assertions compare it.
- **Lean code (the user, November 28):** reuse a shared helper before writing your own; no repeated blocks; no quadratic work where a linear way exists; readable over clever.

## Commits and report

- **Commits.** Commit small and often, one logical change each. Each message says what changed and what checked it.
- **Model line.** Claude agents end each commit message with the `Co-Authored-By:` line of the model they run on, for example `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Other agents follow `outside.md`.
- **Markdown.** Edit no Markdown file unless your brief says so; report the documentation wording instead.
- **The report.** Your final message is the report, 40 lines at most unless your brief says otherwise. It covers:
  - the branch, its tip, and its commits (hash and subject);
  - each item of your brief: what you changed, or why not, and the test that proves it;
  - for each fix, whether breaking it in a scratch copy fails a test;
  - the trains and the type-checks, with their exact counts;
  - what you couldn't verify;
  - your decisions and the questions for the user, each with the answer you built, in plain words: name each part of the app by what VoiceOver says for it and where it is, never by a design term (the user, December 6);
  - the documentation each change needs, page by page under `docs/` (`doclib affected main..HEAD`), and the changelog sentence;
  - what the iPhone got, or why not, item by item.
- **Stop your background waits before you report,** or they wake you again after you have finished.
