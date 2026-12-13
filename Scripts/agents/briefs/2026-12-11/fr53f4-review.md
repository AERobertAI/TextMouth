# fr53f4rev (Fable): review the iPhone's feeds phase F4, fix what you find, and hand off

Slug: `fr53f4rev`. Issue: FR53 (iPhone), held by fr53f23check for F2 and F3: comment through the board only.
**Your branch:** `git switch -c feature/fr53-f4-opml-feedinfo-check 3f413388a`. That is fr53f4's tip, built on fr53f23check's `c643cab38`.
Merge fr53f23check's later commits into your branch before your train (it posts them on the board); after F2 and F3 are in main, merge main with `--no-ff`.

## Why

fr53f4, a Fable builder, gave the iPhone FR53's phase F4 (plan: `research/FR53-IPHONE-FEEDS-RECORDING-EDITING-2026-11-27.md`, "Feeds, phase F4" and "Feeds: the iPhone screens in VoiceOver's order"):
- Import OPML…, Export OPML… and Refresh All Feeds Now, the last buttons under Feeds in Settings, through one seam both apps call (`chooseOPMLFile`, `chooseOPMLDestination` in `OPMLImportSheet.swift`);
- Feed Info's "Downloads go to" and "This Feed's Settings", each exception a switch naming the global setting it follows, with Unsubscribe and Delete Feed… last;
- the word after a refresh the person asked for, through `PhoneAnnouncer`, and silence for any other refresh;
- Move to Library… on an episode's row, with focus following the row.
Its report is `build/orchestrator/dec11/fr53f4-report.md` in the main checkout: read it first, including its handoff note.
- **The three type-checks were clean.** Its train is requested (`fr53f4`, at 3f413388, queued at 00:45); the result goes to `build/orchestrator/train/results/fr53f4.md`. Read it if it has come by the time you finish, but never wait for it.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and another agent waits on GitHub.
- **The user listens to feeds with VoiceOver.** Managing subscriptions without looking is what this is for.

## Your task, in this order

1. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The Mac stays as it was.** The OPML seam and `PhoneSettingRows.swift` touch shared code: prove the Mac's Import and Export panels, its counts and refusals, and its Settings are unchanged.
   - **Files on the iPhone.** A file chosen in the Files app is outside the sandbox: check security-scoped access is started and stopped on every path, including a refusal. Check a damaged file, an empty one, a file whose feeds are all subscribed already, and a large one, against the Mac's words for each. Check the exporter's file and what happens when the person cancels.
   - **Feed Info** in the plan's VoiceOver order: each control is one element whose label says what it does, and each exception names the setting it follows. Nothing moves the focus except the person's own step.
   - **The refresh's word** is said once, behind VoiceOver's own speech, for Refresh All Feeds Now only; a refresh at launch, on the interval, or in the background says nothing.
   - **Move to Library…**: focus follows to the moved row. fr53f4 names a risk: the move may be asked for while the sheet is still closing. Make it wait on the state, not on time.
   - **Where the tests run.** `PhoneFeedCommandsTests` and `PhoneFeedInfoTests` run in the Mac's host, because the feed test world isn't shared with the iPhone bundle. Say what iPhone-only code they leave untested, and move or share what can be, so the iPhone's own paths run in the iPhone bundle.
   - **`FeedInfoUITests`**: its audit's accepted list is fr53f4's guess, and its order test scrolls a lazy form. Accept no audit finding without a reason that names it.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **fr53f4 edited fr53f23check's files** (`PhoneSettingsView`, `PhoneSettingsModel`; board #8504). Keep your changes apart from F2 and F3's, and say on the board what you change there.
3. **The docs:** `docs/user/feeds-on-iphone.md`, `docs/user/feed-listening-and-settings.md`, and `formats-list.md`'s "iPhone: not checked" for OPML (leave it until a train has passed, and say so in your note). Run `doclib affected`. Translate every new or changed interface line into all 24 languages.
4. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent fr53f4rev --branch feature/fr53-f4-opml-feedinfo-check --areas feeds,phone,settings --classes <fr53f4's classes and yours> --ios-size --note "FR53 F4 review"`.
   Before it, check with `git merge-tree` that your tip merges with the branches in `build/orchestrator/train/queue/` except in `project.pbxproj`.
5. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting. Another agent then waits for the train and fixes.
   The note gives your branch and tip, the train request, what to watch in its result (fr53f4's own result too, if it came), and the known risks.
6. **fr53f4's four questions for the user** stay questions, but check each one's facts against the Mac's code and the plan.

## Rules for this branch

- **Tonight** `make check` runs on this Mac for the release (from 02:00 at the latest), and your type-checks wait for the heavy lock meanwhile: keep reading and writing. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start. If one waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Nearby branches.** dr27check, fr33fr89, fr88, dr32 and fr84 change nearby files (`ScreenOrderUITests.swift`, `project.yml`, `areas.conf`, the String Catalog, Settings). Keep your changes apart from theirs.
- **No test** reaches the network (the feed tests have stubs: `PhoneUITestFeedStub.swift`), plays sound, or traps.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr53f4.md`, fr53f4's own brief, and `fr53f23.md`.
- `Issues/FR53.md`, and the plan's sections above.

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps, and what the iPhone still lacks of the Mac's feeds, with why;
- anything left, with any decision of yours marked as yours.
