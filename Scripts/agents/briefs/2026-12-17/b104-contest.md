# B104: VoiceOver lands on the right control, once

You are one of three builders given this same brief. Each works alone on a branch of its own. One test then measures all three versions on GitHub, and a reader who doesn't know who wrote which compares the code. The best version, with the good ideas of the others, goes into both apps.

Don't read the other two's branches, worktrees, logs or board posts, and post nothing about your approach on the board before the contest ends.

## The request

The user is blind and uses VoiceOver and a braille display. On December 19, 2026, they wrote:

> When opening the sheets for headings / sleep timer or views like the library view or book view, Text Mouth attempts to move the VO cursor to a desired control, however this doesn't always work perfectly and sometimes tries it multiple times. [...] I want them to look at the current solutions in all locations and improve them.

## What counts, in this order

1. **The right control.** VoiceOver stands on it soon after the view or sheet opens, every time.
2. **Once.** It's moved there one time. A second move or a repeated announcement cuts speech and braille off, and can pull back a listener who has already moved on.
3. **Never against the listener.** Once the listener has moved VoiceOver, typed or pressed something, the app leaves it alone.
4. **Everything is heard.** The window's or sheet's title, then the control. Nothing cut off, nothing twice.
5. **Soon.** No fixed wait where the system can tell you that the view is ready.
6. **Back to the right place.** When a sheet closes, VoiceOver returns to the control that opened it, or to the sensible one if that has gone.
7. **Less code.** One way for each app, or one for both where the systems allow it, in place of today's several. What it replaces is deleted.

With VoiceOver off, the keyboard's focus works as it does today.

## What is measured

Each place is opened in a launch of its own, on GitHub, with VoiceOver on: a Mac with macOS 27, and an iPhone 17 simulator with iOS 27.2. "Main today" is the first run, of December 19. Times run from the moment the place appears.

| App | Place | The right control | Main today |
|---|---|---|---|
| iPhone | Library at launch | the title "Library" | right 12 of 12, after 3.3 s; the app makes no request |
| iPhone | a book, opened | Play | right 11 of 12, after 1.9 s; 5 times by way of "Book content"; 2 requests |
| iPhone | Headings, opened | the current heading | **never: 0 of 12**, always the sheet's title |
| iPhone | Headings, closed | the Headings button | right 12 of 12, after 1.6 s; 1 request |
| iPhone | Sleep Timer, opened | "Set timer for 10 minutes" | right 11 of 11, after 1.3 s, each time by way of the title |
| iPhone | Sleep Timer, closed | Book Actions | right 11 of 11, after 1.5 s; 1 request |
| iPhone | a sheet from the Library's bottom bar, closed | the button that opened it | lands on Back (measured in another run) |
| Mac | Library at launch | the Continue button | right 6 of 6, after 2.1 s; 2 requests |
| Mac | a book, opened | Play | heard 5 of 6, after 1.5 s; two phrases cut off before it every time; 2 requests |
| Mac | Headings, opened | the current heading | right 6 of 6, after 0.8 s; "In dialog Display Duration selected radio button" cut off before it; 4 requests |
| Mac | Headings, closed | Play, where VoiceOver was before | **2 of 6**; "toolbar" 4 of 6; no request |
| Mac | Sleep Timer, opened | "Set timer for 10 minutes" | right 6 of 6, after 0.6 s; "In dialog Close button" cut off before it; 4 requests |
| Mac | Sleep Timer, closed | Play, where VoiceOver was before | **2 of 6**; "toolbar" 4 of 6; no request |

The Mac's rows say what VoiceOver spoke; where its cursor stood is measured from the second run on. If you think that another control is the right one somewhere, say so in your report, and build for the one in the table.

Read, in this order:
1. issue B104: `python3 -I -B .claude/skills/issue-library/scripts/issuelib.py show B104`
2. `research/BOTTOM-BAR-FOCUS-2026-12-19.md`: why VoiceOver lands on Back after a sheet opened from the iPhone's bottom bar, with an attempt that failed
3. how the test measures: `git show tools/b104-focusbench:Scripts/agents/probes/voiceover-focus/FocusMacUITests.swift`, and beside it `FocusPhoneUITests.swift`, `FocusRecord.swift` and `FocusWatcher.swift`

## The code today

- The Mac: `TextMouth/Platform/macOS/Views/VoiceOverFocus.swift` (two versions of one idea), and every place that uses `vo-focus-target`, `VoiceOverFocus`, `StandardVoiceOverFocus` or `InitialVoiceOverFocusModifier`.
- The iPhone: `PhoneFocusRegistry` with `PhoneFocusPolicy`, `PhoneListFocus`, and the views that wait for themselves before they set an `@AccessibilityFocusState`.
- Nobody has tried `accessibilityDefaultFocus(_:_:)` (iOS 26, macOS 26). The iPhone app needs iOS 26. The Mac app runs on macOS 14 and later, so there it needs an older way beside it.
- Check every claim about what a system call does against Apple's documentation or a measurement. Several comments in today's code state as fact what nobody measured.

## What to do

1. **Take stock.** List every place in both apps that moves VoiceOver's focus: the view, the control, and how it does it today. This list goes into your report.
2. **Choose one way** and build it. Use it for the measured places. Places that already share their code gain it by themselves. Leave the others as they are, so that the three versions can be compared, and say in your report how yours would take them in.
   **Add no new place, and change no place's control.** The user, December 19: "I would want the consistant solution first and I would designate the new focuses." Make it easy to add one later: a line or two at the view, naming its control.
3. **Delete what it replaces**, and say how many lines the change adds and removes.
4. **Unit tests with teeth** for every decision you can take out of the views: when to move, when to stop, what happens when the control never appears or goes away, and what happens after the listener moves. Each must fail with its rule undone.

## The two rounds

The test runs only on GitHub, and only the orchestrator starts it. When your branch is ready, end your turn with your report and "ready for round 1". You then get your version's numbers and the system's log of its moves, beside main's, and may change your branch once more. Round 2 decides.

Don't change the test to suit your version. If you think that it measures something wrongly, say so in your report.

## Rules

- The common rules are in `AGENTS.md`, `Scripts/agents/briefs/2026-12-17/common.md`, and, for builders outside Claude Code, `Scripts/agents/briefs/2026-12-17/outside.md`.
- Nothing on this Mac turns VoiceOver on, opens the app, starts a simulator, runs the hosted tests or plays a sound. You compile with the type-check tool, and test logic in scratch programs.
- No train and no GitHub run of your own.
- New interface lines, if any, go into the String Catalog in all 24 other languages.
- Edit no Markdown file. Put documentation and changelog wording in your report.
- Commit in small steps. Stage named files only.

## Finish

Run `make lint-tests`, `make lint-l10n`, the tools tests, and both type-checks of your tip with `--tests --wait 90`. End your turn with a report of at most 50 lines:

- your way, in a few sentences, and why you chose it over the others you considered
- the list of places
- what the system does by itself, and how you know
- lines added and removed
- the tests, and how each fails without its rule
- what you couldn't check
- your tip
