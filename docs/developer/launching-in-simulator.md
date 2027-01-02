# Launching the iPhone app in the simulator
<!-- id: launching-iphone-app-simulator; keys: launch variables, simctl launch, sandbox, simulator sound; src: TextMouth/Phone/PhoneLaunchRequest.swift -->

Part of [TextMouth's documentation](../../README.md).
The build is in [Building TextMouthiOS for the simulator](building-ios.md#building-textmouthios-for-the-simulator).

## Installing, launching, and the launch variables
<!-- id: installing-launching-launch-variables; keys: simctl install, simctl launch, SIMCTL_CHILD_, TEXTMOUTH_UI_TEST, TEXTMOUTH_OPEN_AT_LAUNCH, screenshot; src: TextMouth/Phone/PhoneLaunchRequest.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, project.yml -->

- **Installing and launching.**
  - The app's bundle identifier is `com.textmouth.TextMouth.iOS`, and the product is TextMouth.app.
  - `xcrun simctl install` puts the built app on the booted device, and `xcrun simctl launch` starts it.
    `xcrun simctl io booted screenshot FILE` takes a screenshot, and the app's log is the other way to see what it did.
  - Afterward run `xcrun simctl shutdown all`, since the Mac has 8 GB of memory.
- **The `SIMCTL_CHILD_` launch variables.**
  - `xcrun simctl launch` passes an environment variable to the app when its name starts with `SIMCTL_CHILD_`, and drops that prefix.
  - [PhoneLaunchRequest](../architecture/platforms.md#phonelaunchrequest) reads these variables in a Debug build, and the sandbox and open requests below.
    - `TEXTMOUTH_EXPORT_TO` gives Export an absolute folder path instead of a picker.
    - `TEXTMOUTH_UI_FEED_EPISODE` supplies an absolute audio file path for the test feed.
    - In the sandbox, `TEXTMOUTH_UI_SPEECH_MODEL=missing` simulates a model awaiting download.
    - `TEXTMOUTH_UI_TEXT_DRAFT` supplies nonempty text for a sandbox draft.
    - `TEXTMOUTH_UI_DAMAGED_INDEX=1` gives the sandbox an unreadable index before library startup.
    - In the sandbox, `TEXTMOUTH_UI_KEYBOARD=1` takes a hardware keyboard to be connected, so menus name their keys; any other sandboxed launch has none.
    - In the sandbox, `TEXTMOUTH_UI_STILL=1` turns UIKit's animations off.
    - In the sandbox, `TEXTMOUTH_UI_HELD_SEARCH=1` lets a library search go on until it is stopped.
    - In the sandbox, `TEXTMOUTH_UI_INBOX` names the folder that stands for the app's Inbox.
    - In the sandbox, `TEXTMOUTH_UI_LARGE_ARCHIVE` gives a file name, and the question about a large archive asks about it, with no archive opened.
    - In the sandbox, `TEXTMOUTH_UI_CONVERSION` gives a book's title, and the Library shows that book's audio being converted, with nothing converted.
    - In the sandbox, `TEXTMOUTH_UI_SCAN` gives the text of a scanned PDF's pages, with no text recognition.
    - In the sandbox, `TEXTMOUTH_UI_TEMPORARY_BOOK` names a file that opens as a temporary book once the first screen shows (FR131), the tests' way in while a listener has none.
      The book counts as one that an older TextMouth read, and read again its pages have only the first word.
    - In the sandbox, `TEXTMOUTH_UI_KEYS` names an empty temporary folder by its absolute path; each key going down leaves a file there that says whether it counted as free, and what each screen that takes shortcuts answered before and after.
      A key that the app can't name, such as Command-Period or Page Down, leaves none, though it came.
    - In the sandbox, `TEXTMOUTH_UI_LOG` names an empty temporary folder by its absolute path, which gets a file for each line of the app's log, the seconds since 1970 in front.
      With `TEXTMOUTH_TRACE_LOG=1` the trace lines come too.
    - In the sandbox, `TEXTMOUTH_UI_SHEET_ESCAPES` names an empty temporary folder by its absolute path.
      The three-sheet test counts one file for each Escape action.
      Each file says which route answered, `window` or `application`.
      It adds `after shortcut release` if UIKit still reported the opening shortcut's modifiers on Escape.
  - The placement probe's variable, `TEXTMOUTH_PROBE_SYSTEM_PLACEMENT`, is gone, with the probe test.
    Setting it now does nothing.
  - `SIMCTL_CHILD_TEXTMOUTH_UI_TEST=1` gives the launch a library of its own, in a sandbox.
    Without it, a run uses the simulator app's real container.
  - `SIMCTL_CHILD_TEXTMOUTH_OPEN_AT_LAUNCH=/absolute/path/to/book.epub` sends the app that file at launch, as another app would.
    The path must be absolute.
    The app copies the file and never moves or deletes the original.
  - Use a public-domain book from `TestData`, such as `TestData/alice.epub` (Project Gutenberg #11).

## Play, typing, and sound
<!-- id: play-typing-sound; keys: TEXTMOUTH_UI_SOUND, no sound tests, simulator audio, GITHUB_ACTIONS, speakers; src: Scripts/agents/run-ios-ui-tests.py -->

- **Do not press Play or type by hand, and run no sound test here.**
  The simulator plays through the Mac's speakers, which the user could hear at any hour, and the keyboard's clicks are sounds too.
  The interface tests that press Play or type run on GitHub's runners, where nobody listens, and so do the unit tests, which make no sound and so never skip.
  On this Mac the interface tests that make sound skip unless `TEXTMOUTH_UI_SOUND` is 1, and only `Scripts/agents/run-ios-ui-tests.py` sets it, which refuses to run anywhere but on a GitHub runner (see [Testing the iPhone app](testing-iphone.md)).
  Nothing records audio anywhere.
  The VoiceOver tests turn VoiceOver on, which would take over the user's own, so they run only in a request sent by hand on GitHub ([VoiceOver tests on GitHub](testing-voiceover.md)).
