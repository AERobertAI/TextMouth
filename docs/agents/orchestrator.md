# Orchestrating TextMouth's agents
<!-- id: orchestrating-textmouth-agents; keys: no-ff, shared list, handoff, sub-orchestrator, set-version; src: Scripts/agents/merge-chain.sh, Scripts/agents/mac-list.py, Scripts/agents/record-merge.py -->

Part of [working on TextMouth with coding agents](../../AGENTS.md).

## Every launch names its model
<!-- id: every-launch-names-model; keys: model override, Sonnet, Opus, Fable, effort high, weekly window, launch message, worktree isolation; src: Scripts/agents/usage-watch-unscoped.py -->

**Every launch names its model, Sonnet by default.**
Workers, verifiers, documentation passes, and narrow fixes run on Sonnet at high effort (`model: "sonnet"`, `effort: "high"`), and Opus (`model: "opus"`) is kept for the lead of a large design and the first outside review of a big or risky branch.
Every launch also passes `subagent_type: "general-purpose"` and `isolation: "worktree"`; an agent launched without a model override inherits the orchestrator's model and spends that model's weekly window.
The orchestrator, on Fable, writes the briefs, reads each report and diff, decides, merges, and records; it uses a Fable agent only when the user asks for one.
Briefs are kept in `Scripts/agents/briefs/<date>/` (stage with `git add -f`), never only in the session's scratch folder, so the next session can launch from them.
The orchestrator itself may run on Opus too; the launches still name the model.
The usage script's `binding` window can then be a weekly cap scoped to one model, such as "Weekly (Fable)", which Opus work does not count.
Read only the unscoped windows ("5-hour session", "Weekly (all models)"), watch them with `Scripts/agents/usage-watch-unscoped.py <left%>` as a background task, and say in every launch message that the scoped window does not apply, or an agent following the usage rule stops at once.

## Fable builds, Opus waits
<!-- id: fable-builds-opus-waits; keys: Fable, handoff note, test wait, prompt cache, checker, Opus, Sonnet; src: Scripts/agents/mac-list.py -->

When the user asks for a Fable agent to build or review, it hands off before waiting for tests, so that its prompt cache stays warm (the user's wish).
- The Fable agent compiles, prepares [its parts](../developer/testing-github-list.md#an-agents-parts), and stops after giving the branch, tip, parts file, what to watch and the known risks in a handoff note.
- The orchestrator sends the list and gives the results and note to a fresh Opus agent (Sonnet for mechanical work) to fix failures and report.
- When a run only confirms a change, start a fixer only if it fails.
- A Fable agent stops its own background waits before it reports, or it wakes again on Fable when they end.
- The prompt cache lasts an hour, so resuming a long session after testing can cost the full price of reading its context again.
- A Fable agent idle for more than an hour is never resumed; a fresh agent starts from its note.

## One brief per task
<!-- id: one-brief-per-task; keys: brief, wave, launch message, origin/main, shared contract, core branch, issuelib assign; src: .claude/skills/issue-library/scripts/issuestore.py -->

- One brief per task, written to `Scripts/agents/briefs/<date>/` and pointed at from the launch message;
- it names the branch the agent makes its own from (local main or the team branch, by name), since a worktree starts at origin/main, which can be far behind local main;
- the user's decisions quoted in the brief in their own words;
- the issue the agent works on, named in the brief, assigned to it on main and committed before the launch (`issuelib assign ID AGENT --branch BRANCH --as orchestrator`), since a branch made before the assignment may not set its status until it rebases;
- waves of three to five agents whose file regions do not overlap, with a shared contract or a first "core" branch when they must share types.

## After an agent reports
<!-- id: after-agent-reports; keys: merge message, worktree remove, unregister, DerivedData-main, flaky test, rerun, AGENT-NOTES; src: Scripts/agents/merge-chain.sh, Scripts/agents/record-merge.py, TextMouthProductionTests/BookmarkKeyboardAccessTests.swift, TextMouthProductionTests/StorageGenerationMoveTests.swift, TextMouthProductionTests/BookSearchModelTests.swift, TextMouthProductionTests/DataDirectoryMoveTests.swift, TextMouthProductionTests/ViewsAndWindowsReaderSheetTests.swift, TextMouthProductionTests/FeedDownloadTests.swift, TextMouthProductionTests/MacBrailleTableCheckTests.swift -->

After an agent reports:
- write the merge message to a file;
- note the agent's unverified items and its documentation wording where the next documentation pass will find them (`AGENT-NOTES-2026-10-04.md` is the current such file);
- run the full suite on the merged tree through [the shared list](../developer/testing-github-list.md#the-request-with-a-list).
  `Scripts/agents/merge-chain.sh` runs hosted tests locally, so leave it out of a GitHub run.
- Once the suite passes, follow [the merge rules](../../AGENTS.md#the-users-standing-rules) and record the merge in the TODO with `Scripts/agents/record-merge.py`.
  - `--entry` puts the `- [x]` entry before `**Open follow-ups noted by the September 28 agents**`.
  - Each record follows the last on the verification paragraph's counts line.
  - Give exact `--counts` (`After the … merge: **N tests, S skipped, 0 failures**.`).
  - Without a suite use `--note` starting with `After the … merge …:`.
  - Either takes one sentence on one line ending in a period.
  - `--followups` appends to `**Open follow-ups noted on October 3 afternoon and evening**`.
  - `--tick FR09 --hash <merge>` ticks an entry.
  - `--close B16 --hash <merge>` closes B16 in `Issues/` at the merge and ticks its TODO pointer.
  - Run `--reorder-notes` alone to restore merge order once (`--dry-run` previews it).
- commit the TODO, with the issue files `--close` changed in `Issues/`;
- remove the agent's worktree (`git worktree remove --force --force` and `git worktree prune`);
- unregister and delete `build/DerivedData-main` when the disk is tight;
- and post `merged: <branch>` on the board with the new counts so the other agents rebase.

A suite that fails only in a load-sensitive test is rerun on that class alone before the merge stands.
The load-sensitive tests are:
- the sleep-timer integration tests;
- `BookmarkKeyboardAccessTests`;
- `StorageGenerationMoveTests`;
- `BookSearchModelTests.testCancelledSearchPublishesNothing`;
- `DataDirectoryMoveTests.testAMoveShowsItsProgressWhileItCopies`;
- the reader-sheet redraw count in `ViewsAndWindowsReaderSheetTests`;
- the resume-data test `FeedDownloadTests.testADownloadThatStopsPartwayGoesOnFromWhereItStopped`;
- the audiobook-open benchmark;
- `MacBrailleTableCheckTests.testFrenchGermanAndSpanishPassAndRoundTrip` (its reading of the braille helper's memory can miss three short runs);
- and the performance baselines, which skip while the Mac is busy.


## When an issue file stops a merge
<!-- id: issue-file-stops-merge; keys: ISSUES_CHECK_FAILED, merge driver, conflict markers, issues-merge-driver, issuelib check; src: Scripts/agents/merge-chain.sh, .claude/skills/issue-library/scripts/issuemerge.py, Makefile -->

`make issues-merge-driver`, run once in the main checkout, defines the merge driver that every worktree uses for `Issues/*.md`.
Without it they merge as text, and `issuelib resolve` settles a conflict.
`make project-merge-driver` does so for `project.yml`'s file lists.
Two things can still stop a merge at an issue file:
- A conflict: one header field, one description line, or one older comment changed both ways.
  The chain aborts it (`UNMERGED` in its log), so merge by hand: `git merge --no-ff --no-commit <branch>`.
  Between git's markers `current` is main and `other` the branch: keep the right line, delete the markers, and run `issuelib check`, which also names a comment whose line count no longer matches its text.
  Then commit, and restart the chain with the branches after it.
- `ISSUES_CHECK_FAILED`: `issuelib check` found a problem on the merged tree that main did not have, in a file the merge changed, and the chain prints each.
  A problem main already had, or one in a file the merge left alone (an issue citing a doc section the branch renamed), does not stop it, and the next `issuelib check` on main names it.
  Fix it on the branch and merge again, or by hand in the merge commit.

## Questions for the user
<!-- id: questions-user; keys: humanQuestions, Answer line, recommended answer, numbered questions; src: -->

Questions for the user go into a new file in `humanQuestions/` for each session or batch, so the user can answer while away and the answers are kept:
- each question numbered, with its context in a sentence or two, a recommended answer, and an `Answer:` line for the user;
- an optional "Answer for the whole section:" line;
- and an "Answered this session" section quoting the answers already given in chat.

Say in chat which file holds new questions.
When acting on an answer, record the decision in the TODO with the user's words, as before.

## A documentation pass
<!-- id: documentation-pass; keys: docs agent, Markdown-only merge, no build, doc-library; src: -->

A documentation pass is its own agent (no build) that edits only the documentation (README.md, ARCHITECTURE.md, and the pages under docs/) from the merged code and the agents' wording, one commit per documented branch.
It runs `doclib check`, which names each section whose marker still cites an issue that has closed, and updates those sections.
It is merged without a suite as a Markdown-only merge and recorded in the TODO with a sentence.

## The docs' checks
<!-- id: docs-checks; keys: make lint-docs, lint baseline, rebuild-baseline, ratchet, doclib; src: Makefile, Scripts/agents/merge-chain.sh, .claude/skills/doc-library/scripts/doclib.py -->

**The docs' checks:** before each fast-forward of main, run `make lint-docs` on the merged tree.
After each docs merge, run `python3 -I .claude/skills/doc-library/scripts/doclib.py lint --update-baseline`.
When main's docs changed under a branch, run it with `--rebuild-baseline` instead, which only the orchestrator runs because it can raise a count.
`Scripts/agents/merge-chain.sh` also runs the issue tracker's check on each merged tree before it commits, a ratchet by file: it fails only on a problem that is new and in a file the merge changed ([When an issue file stops a merge](#when-an-issue-file-stops-a-merge)).
It runs the layering and error-text checks too, and the interface-text lint, aborting the merge on a failure; the lint on success lowers `Scripts/l10n/scan-baseline.json` into the merge ([The scanner's lint](../developer/localization.md#the-scanners-lint)).

## The end of a campaign
<!-- id: end-campaign; keys: Where things stand, hand-over, campaign, history.md; src: AGENTS.md, docs/agents/history.md -->

**The end of a campaign:** move `AGENTS.md`'s `Where things stand` to the top of `docs/agents/history.md` as `## Where things stood on <date>`.
Then write a new `Where things stand` of at most 1,400 bytes, without dates.

## Reading an agent's report
<!-- id: reading-agent-report; keys: transcript, subagent, last message, extract-report; src: Scripts/agents/extract-report.py -->

**Reading an agent's report:** `Scripts/agents/extract-report.py <transcript> [max_chars]` prints a subagent transcript's last message.

## The version
<!-- id: orchestrator-version; keys: bump-patch, bump-minor, set-version, changelog, annotated tag, MAJOR MINOR PATCH; src: Scripts/set-version.sh, Makefile, docs/user/changelog.md -->

**The version.**
The user's rule is one bump for each day on which main gains bug fixes or small backward-compatible features.
After the day's last merge, run `make check` on this Mac and send [the release candidate to GitHub](../developer/building-release.md#the-release-candidate-on-github).
They can run together and must pass on the same commit.
Then update the version lines, changelog, other pages and issue files without a second candidate.
Any other change requires both checks again.

Before the user's next install, run `make bump-patch`.
Run `make bump-minor` instead when that day holds a change that is not backward compatible (an older TextMouth cannot open the library, every book is read again, a stored format changes, or a setting, shortcut, or file is removed or renamed).
- Commit the bump on its own;
- add the day's dated section to the top of `docs/user/changelog.md` with one plain sentence per change (a MINOR section first says what an older TextMouth can no longer do with the library);
- in an item the iPhone lacks, say why; while a new feature's iPhone half is only not built yet, hold the bump and the push (the rule is in `AGENTS.md`);
- After the usual release checks, make the annotated tag `vX.Y.Z` on the commit the user is to install and push it with main.
- run `make release-goldens` before the user installs, and after a change to the Release build settings (`Scripts/size_settings.py`), through `Scripts/agents/run_locked.py` while other agents work ([The Release golden tests](../developer/building-release.md#the-release-golden-tests)).
  On a Mac it tests the light profile.
- never build the full profile on the Mac (`make install`, `make release`, `SIZE_PROFILE=full`): its link takes several GB of memory and once froze the user's Mac, and installing is the user's;
- never run `make install-ios` or its script without `--dry-run`: it signs with the user's Apple ID and installs on their iPhone, and is the user's;
- and record the bump in the TODO.

MAJOR stays 0 until the user calls TextMouth released.
Versions in `docs/developer/building.md` has the rules and the cases they leave open.

## Builds on GitHub
<!-- id: builds-github; keys: shared list, TestBuild, runner skips, workflow guard, paired test; src: Scripts/agents/mac-list.py, Scripts/agents/github_run.py, Scripts/agents/runner-skips.conf, .github/workflows/test-build.yml -->

Use [the shared list](../developer/testing-github-list.md#how-to-use-a-list) for agents' parts and the merged tree's full suite.
For a deliberate break, put the broken and corrected versions on the same list under distinct names, each with its own commit and the same tests.
Read each result as it comes and send it to the agent responsible.
A compile failure belongs to that part's version and leaves the other parts free to run.
A test in `Scripts/agents/runner-skips.conf` has no verdict there.
See [what runs where](../developer/testing-github.md#what-runs-where) for the push queue.
The workflow guard refuses changes to `.github/workflows/` or `.github/actions/` until they are on GitHub's main.
After each list, correct the list page for any new limit or measured time.

### The helper scripts
<!-- id: helper-scripts; keys: heavy lock, exit status, xcodebuild, pbxproj, make generate; src: Scripts/agents/run_locked.py, Scripts/agents/run_suite.py, Scripts/agents/copy_phases.py, Scripts/agents/regenerate-project.py -->

**The helpers** are in `Scripts/agents/`, each found from its own location, so they work from any checkout.
`python3 -I Scripts/agents/run_locked.py NAME COMMAND...` runs one command under the lock and exits with its status.
`python3 -I Scripts/agents/run_suite.py NAME LOG` runs the full hosted suite under the lock from the checkout to test (as a background task), ends an xcodebuild that outlives its tests, prints the log's Executed line, and exits 0 only when every test passed.
`run_suite.py --remote COMMIT NAME LOG` is a standalone suite in the same push queue.
It writes the Mac log to LOG, returns 4 if it cannot get a verdict and reports the iPhone results separately.
It requests the iPhone app's size unless given `--no-ios-size` after COMMIT and fails on Swift warnings in the Mac build.
`python3 -I Scripts/agents/copy_phases.py A.pbxproj B.pbxproj` says whether two projects copy the same files to the same places.
`Scripts/agents/regenerate-project.py` is what `make generate` runs.
`project_sources.py` reads a target's sources in `project.yml` (TL61).
Their tests are in `Scripts/agents/tests`.

## Two branches can fail together
<!-- id: two-branches-can-fail-together; keys: rebase, merged tree, final suite, combined failure; src: -->

Two branches that each pass can fail together; the suite after each merge on the merged tree is what counts.
A branch started before another merged must rebase before its final suite.

## Intermittent failures are bugs
<!-- id: intermittent-failures-are-bugs; keys: flaky test, retry, test_iterations, indeterminate; src: Scripts/agents/test_command.py -->

The user's rule: always spend time tracking down and fixing intermittently failing tests.
A test that passes on a retry is a bug to hunt, not a pass: find the cause, fix it, and prove the fix with many runs (`test_iterations`, see [Tests on GitHub Actions](../developer/testing-github.md)).

## The orchestrator's own memory
<!-- id: orchestrator-own-memory; keys: memory directory, report to the user, decisions, unverified; src: -->

The orchestrator keeps its own memory of the campaign (the harness's memory directory) and tells the user, in plain words, what landed, what is unverified, and what decisions are theirs.

## Team leads and their workers
<!-- id: orchestrator-teams; keys: sub-orchestrator, delegation, hierarchy, team lead; src: Scripts/agents/agent-cost.py, Scripts/agents/briefs/2026-10-12/teams-common.md, .claude/skills/agent-bbs/SKILL.md -->

For a wave of small tasks, the orchestrator can launch team leads in place of task agents.
- **How a team works.**
  A lead (Sonnet for a wave of small tasks, Opus for a large design) owns a team branch `team/<team>`.
  It breaks its charter into tasks of one or two commits, writes a brief for each, and launches a worker per task with the Agent tool (`model: "sonnet"`, `effort: "high"`, `isolation: "worktree"`): agents can launch agents.
  It reviews every diff, integrates the accepted work in a straight line, runs the full suite once, and reports.
  The orchestrator merges the team branch like any other.
- **The briefs.**
  The pattern, the rules, and the report format are in `Scripts/agents/briefs/2026-10-12/teams-common.md`; each team has a charter beside it (`team-board.md`, `team-polish.md`, `team-t6d.md`).
- **The board.**
  It has teams, channels addressed `team:NAME`, and task lists (`SKILL.md`).
- **What it cost** on the first day of teams, by `Scripts/agents/agent-cost.py`, which prices each call by its model (Sonnet 5.5 at half Opus 5.5's prices):
  - The board team (24 commits) and the polish team (eight fixes) cost about 0.7 and 0.6 weekly points.
  - Each lead cost about 0.5; each Sonnet worker cost 0.01 to 0.03, its context staying under 100,000 tokens.
  - A single Opus fix agent that day cost 1.56.
  - Workers were accepted as written 15 times in 16, when their briefs gave exact line ranges, the mechanism, and the tests.
  - A lead's growing context is the team's largest cost.

## Lessons
<!-- id: orchestrator-lessons; keys: disk, icon cache, lsregister, usage override, weekly reset, stall-watch, exit status; src: Scripts/agents/stall-watch.py, Scripts/agents/wait-for-usage-reset.py, Scripts/agents/usage-watch-unscoped.py, Scripts/agents/run_suite.py -->

### Briefs and launches
<!-- id: lessons-briefs-and-launches; keys: brief, launch, SendMessage, subagent limit, recommended answer, extract-report; src: Scripts/agents/extract-report.py -->

- Save a subagent's report from its final message (`Scripts/agents/extract-report.py` prints it): a subagent often cannot write outside its worktree.
- Keep the user's rules apart from yours: never pass off a rule of the orchestrator's as the user's.
- When an agent's task is to search for inputs that defeat a security check, the model's safeguards can stop it, on Sonnet and Opus alike.
  Don't do its work yourself and don't hand the case to another agent: make the defence not depend on the search.
- When the user has not answered a question, build the recommended answer and record that choice.
- Put the rule against reading or copying the user's live library (`AGENTS.md`, The user's standing rules) in every prompt, a reviewer's included: a reviewer copied two books to `/tmp` when its prompt lacked it.
- A message sent with SendMessage reaches an agent at its next tool call, and a question on the board can go unseen, so send a message for anything urgent.
- **The Agent tool runs at most 20 subagents at once** in a session ("Concurrent subagent limit reached (20)"), so count the leads, reviewers, and workers before a launch.
  A finished agent keeps its slot until it is stopped, so stop it, and launch the rest as slots free.
  Stopping it also ends its leftover background checks and timers.
- An agent in an isolated worktree cannot write the main checkout, so scratch folders and reports go elsewhere, and the report is the agent's final message.
- A translator must not run `check`: `apply` checks every string it writes, and the orchestrator runs `check` on the merged catalog (see [Translating TextMouth](../developer/translation.md#translating-at-scale)).

### Builds
<!-- id: lessons-builds; keys: zsh status, shared base, pending results; src: Scripts/agents/github_run.py -->

- Give branches that would conflict a common base early, and check the merged tree as well.
- A sender that loses its connection can [resume collection](../developer/testing-github-list.md#continuing-a-list-with-newer-tools) in the same folder.
- Never assign `status` in a zsh script that waits on a suite: it is read-only there, so the script dies after the suite and reports a failure; use another name.

### Reviews and merges
<!-- id: lessons-reviews-and-merges; keys: review, fix round, verifier, integration branch, merge-tree, regenerate-project, merge-chain, exit status; src: Scripts/agents/merge-chain.sh, Scripts/agents/regenerate-project.py, Scripts/agents/run_suite.py -->

- Take every branch through a review, a fix round, a narrow check, the Mac's full suite on an integration branch, and a fast-forward of main: every review finds real problems, so keep review, fix, and verify as separate steps.
- Review a large or data-touching branch whole, first with Opus, and a small batch with Sonnet: the review of a whole branch is worth its cost for anything that rewrites the live library.
- Give the narrow check to a fresh Sonnet verifier with the review report, the fix range, and one shared brief: it takes 2 to 18 minutes and costs less than resuming the reviewer.
- Give each fix round its own review, right after it or after the merge, and have it measure on real samples: one braille fix split 98 of 233 titles of a real book.
- Integrate on a fresh branch from main that merges only verified branches, so main stays installable; a branch that fails verification is left out.
  Merge two conflicting team branches there, in a scratch worktree, and fast-forward main once the suite is green.
- Scout conflicts before merging with `git merge-tree --write-tree --name-only main <branch>`, or with a trial merge made with `git commit-tree` while the reviews run: neither touches the working tree.
- Run `Scripts/agents/regenerate-project.py` after every merge, clean or not: a clean textual merge of `project.pbxproj` can leave out a branch's new file when the branch never listed it.
- A suite on a lead's version can reveal failures early, but three `TranscriptionFixtureTests` skip when their TestData zips are untracked.
- **Check every part of the merged tree's suite.**
  Read each verdict and the counts, since "1 failure (0 unexpected)" is a real failure.

### Usage, disk, and the Mac
<!-- id: lessons-usage-disk-and-the-mac; keys: disk, icon cache, usage override, weekly reset, stall-watch, login expiry, scratchpad, 403; src: Scripts/agents/stall-watch.py, Scripts/agents/wait-for-usage-reset.py, Scripts/agents/usage-watch-unscoped.py -->

- **Deleting to free disk:** the user allows the orchestrator, when the disk runs low or whenever it helps, to delete build folders that can be rebuilt.
  That means DerivedData, release and scratch builds, and finished agents' worktrees, each folder's apps unregistered first (the icon-cache lesson).
  When the disk falls under 8 GB, clear finished worktrees and scratch at once, with literal paths.
  Keep two gigabytes free before a merge suite: the archive-import tests refuse to run under the app's one-gigabyte reserve.
- **The system icon cache** (`/Library/Caches/com.apple.iconservices.store`, root-only, invisible to `du`) grows about 23 MB with every build-and-launch of the test host, and only the user can purge it.
  At each merge check `stat -f %l /Library/Caches/com.apple.iconservices.store` (entries plus two), and tell the user when it passes 10,000.
  Before deleting any build folder run `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u <folder>/Build/Products/Debug/TextMouth.app`.
  Batch targeted test runs into fewer launches.
- Under 10 GB free, run one heavy job at a time and delete `build/DerivedData-main` right after each merge suite: an idle one blocked a team for 45 minutes.
- Keep your scripts and working files in `build/orchestrator/`, never in the session's scratch folder: a restart of the Mac or of the session empties it, and the old session's agents cannot be resumed ("No transcript found").
  Agents commit small and often, and a fresh agent finishes from the branches.
- **The usage override before the weekly reset** (Saturdays at 12:00 UTC).
  On a Friday night or Saturday morning, keep a full set of agents going until the limit runs out, and tell every agent so in its launch message.
  An agent that follows the usage rule stops itself at a "critical" reading, so say in the launch message whenever the user has overridden it.
  Keep a background task that exits after the reset, so you are re-invoked to resume agents that were cut off.
- Agent work may run the weekly window down to about 10% left.
- **A spent usage window:** nothing re-invokes you when it comes back, and once the limit is reached you cannot start a watcher.
  At the start of any long unattended run, start `Scripts/agents/wait-for-usage-reset.py` as a background task: it exits, re-invoking you, when a window it saw spent has headroom again.
- A login expiry or an API 403 ("Please run /login") stops every agent and watcher silently, and the usage monitor exits with "AUTH PROBLEM".
  After the user logs in, a SendMessage to each agent's id resumes it with its uncommitted work; a 403 that passes by itself needs only that resume.
  Take over the last steps of a lead near a million tokens instead of resuming it: it met the 403 again on resume.
- After a weekly reset, resume few agents at first: a resumed long-context agent is costly (3% of a week in 10 minutes).
- **Stalled agents:** an agent can stall with "no progress for 600s": a message to its id resumes it with its context intact, and its branch keeps its commits.
  A background suite stopped at its time limit must be rerun.
  While agents work, run `python3 -I Scripts/agents/stall-watch.py --subagents ~/.claude/projects/<project folder>/<session id>/subagents` as a background task.
  It exits naming any agent whose tool call has waited fifteen minutes for its result, usually at a permission prompt.

### Teams
<!-- id: lessons-teams; keys: team lead, outside review, signature, Sonnet lead; src: .claude/skills/agent-bbs/SKILL.md -->

- A team lead may run on Sonnet: Sonnet leads matched Opus leads on waves of small tasks with exact line ranges; keep Opus for a large design and the first outside review.
- Give a team branch an in-team reviewer and then an outside review before the merge; the outside review's fixes are small enough for one agent each.
- When one team declares a signature that another calls, pick that single commit onto the integration branch at once, so the other team can rebase.
