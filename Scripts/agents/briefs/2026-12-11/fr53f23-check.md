# fr53f23check (Opus): take over FR53 F2 and F3's train, check them, and fix what you find

Slug: `fr53f23check`. Issue: FR53 (P2, iPhone), phases F2 and F3.
**Your branch:** `git switch -c feature/fr53-f2f3-feeds-background-check 623f48391`. That is fr53f23's tip, with main 0.6.8 merged.
Merge main into your branch with `--no-ff` before your own train. FR53's phases merge after 0.6.8.

## Why

fr53f23, a Fable builder, gave the iPhone feeds that refresh in the background (F2) and episode downloads that go on in the background (F3), with a Feeds section in Settings. Its report is `build/orchestrator/dec11/fr53f23-report.md` in the main checkout: read it first, including its handoff note.
- **Built and type-checked, but no test has run**, nothing has run on an iPhone, and nothing has used a real URLSession.
- **Its train request** (`fr53f23`, at 623f4839, areas feeds, phone and settings, 17 named classes, `--ios-size`) is queued. The result goes to `build/orchestrator/train/results/fr53f23.md`.
- **The plan** is `research/FR53-IPHONE-FEEDS-RECORDING-EDITING-2026-11-27.md`, its phases F2 and F3.
- **The user is blind.** What VoiceOver says, its order and its focus are the design.

## Your task

1. **Review F2 and F3 as a checker while the train runs**, against Apple's documentation, and fix what you find, each fix with a test that fails without it:
   - **Background refresh.** The task is registered before launch ends, with its identifier in `BGTaskSchedulerPermittedIdentifiers` and `fetch` in `UIBackgroundModes`. It is asked for again at each move to the background.
     At expiry it completes the task at once and cancels the work under way. Nothing is said aloud from the background.
   - **The background session.** The delegate moves a finished file before it returns. `handleEventsForBackgroundURLSession`'s completion handler is called once the session's events are delivered, and not before.
     After a relaunch the tasks are asked for again. A force quit ends background transfers on iOS: say what TextMouth does then.
   - **Cellular.** With "Download on cellular" off, no transfer uses cellular data. **A change of the switch must reach transfers already running or resumed**: fr53f23 left this, and it is about the person's data plan, so fix it.
   - **Cancel.** It clears the system's partial files for the session as well as TextMouth's (fr53f23 left this), or say why it can't.
   - **fr53f23's guesses:** 4 transfers at once, 20 seconds for the completion handler, a 7-day resource timeout. Ground each in Apple's documentation or a measurement, or label it as a guess in the code's comment.
   - **`FeedBackgroundSessionDelegate`**, the URLSession adapter, has no test: give it one.
   - **Timing.** `FeedBackgroundTransfersTests` polls a state for up to 10 seconds. Make tests wait on what they wait for, not on time: under the user's rule, a test that passes only on a retry is a bug.
   - **VoiceOver.** Check the Feeds section's order, each row's label, value and hint, and the sheet of the Mac's three choices. fr53f23 left the steppers out of the order test on purpose: check that VoiceOver still reaches them, in order.
   - **The 24 translations.** fr53f23 wrote Apple's own names for Background App Refresh and Low Power Mode from memory: check them against Apple's.
     Apple's own words for each language are in the iOS runtime's Settings app (`Preferences.app`'s `.lproj` folders), under `/Library/Developer/CoreSimulator/Volumes/`. List that folder; don't search the disk, and start nothing.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **fr53f23's train.** When its result comes, fix every failure on your branch. fr53f23 names the likely ones:
   - `ScreenOrderUITests`' Feeds test and the Settings order test;
   - `FeedBackgroundTransfersTests`;
   - `FeedRefresherTests.testCuttingARefreshShortPutsFeedsOffAndStartsNoMore`;
   - `FeedTransportDownloadTests`;
   - the iPhone size line.
3. **Your own train:** `python3 -I Scripts/agents/build-train.py request --agent fr53f23check --branch feature/fr53-f2f3-feeds-background-check --areas feeds,phone,settings --classes <fr53f23's classes and yours> --ios-size --note "FR53 F2 F3 check"`. Wait for it with `Scripts/agents/wait_train.py`, fix, and report its exact Executed lines.
4. **fr53f23's three questions for the user** stay questions, but check each one's facts. In particular: does the iPhone's Sync section show a connection choice today?

## Rules for this branch

- **dr27check** (`feature/dr27-iphone-transcribe-check`) changes the same files: `PhoneSettingsView`, `project.yml`, `areas.conf`, the String Catalog and `ScreenOrderUITests`. Whichever merges second resolves the conflicts; keep your changes apart from its where you can.
- **Tonight from 23:00 or 02:00**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
  When it starts, the shared type-check work folders are cleared to make room, so your next type-check builds from the start.
- **The disk is at 10 to 11 GB free**, the type-checks' line. If a type-check says the disk is short, tell the orchestrator on the board, and delete nothing that isn't yours.
- **No test** reaches the network, plays sound, or traps. Background-session tests use stand-in transports, never a real URLSession transfer.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check, the Info.plist check, and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr53f23.md`, fr53f23's own brief.
- `Issues/FR53.md`.
- The feeds pages under `docs/user/`, as `doclib find feeds` lists them.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each finding, with its severity, its fix commit, and the test that proves it;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
