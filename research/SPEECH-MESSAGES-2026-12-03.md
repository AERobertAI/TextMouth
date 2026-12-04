# Spoken messages in categories: research and design (FR75)

Research agent `speechmsg`, December 3, 2026, on main at 468180227 (version 0.6.5).
The user asked whether TextMouth can tell that VoiceOver is on and that its speech is muted (FR75).
They also asked for every message TextMouth speaks to be sorted into categories, each with its own verbosity, sounds, and voice, framed by sounds as Where Am I is, pausing a playing book when needed, and spoken by VoiceOver when it is on and unmuted.
B48's coming message, that the audio output stopped responding, started it.

## 1. What an app can tell about VoiceOver

Sources: the headers of the macOS 27.2 and iOS 27.2 SDKs in Xcode 27.2, Apple's VoiceOver and iPhone user guides, and WWDC23 session 10036 (links in Sources, at the end).

### The Mac

- **On or off: yes.** `NSWorkspace.shared.isVoiceOverEnabled` (macOS 10.13): "Indicates if VoiceOver is currently running. This is observable through KVO." (`AppKit.framework/Headers/NSAccessibility.h`).
  There is no notification; observe the `voiceOverEnabled` key path.
- **Announcements:** `NSAccessibility.post(element:notification:userInfo:)` with `.announcementRequested`, the text under `.announcement`, and `.priority`: low (10), medium (50), or high (90) (`NSAccessibilityConstants.h`).
  The header says VoiceOver "can decide to speak the announcement immediately or after the current speech is completed based on the priority level", and that the notification "should be posted for the application element".
  TextMouth posts it from a window (`VoiceOverAnnouncer.postThroughAccessibility`), which works; posting from `NSApp` is what the header asks.
- **No end and no outcome.** The Mac has no announcement-finished notification and no success flag, in AppKit or in the Accessibility framework.
  So the Mac cannot know when VoiceOver has finished a message, nor whether it spoke it.
- SwiftUI's `AccessibilityNotification.Announcement(_:).post()` (macOS 14, iOS 17) posts the same request, with its priority in the attributed string's `accessibilitySpeechAnnouncementPriority` (`.low`, `.default`, `.high`); it returns nothing either.
  The 27 SDKs add `accessibilitySpeechSSML` (an SSML string on announcement text), which could carry a pause or a pronunciation.
- Nearby, and not what is wanted: `AccessibilitySettings.isApplicationAccessibilityEnabled` (27.0, true when any assistive technology has asked for the app's accessibility), and `AccessibilityRequest.current?.technology` (macOS 15, iOS 18, which technology is asking during an accessibility call).
- **Muted: no public way.** No API reports VoiceOver's speech muted, its volume, or all of VoiceOver muted.
  - VoiceOver's scripting dictionary (`sdef /System/Library/CoreServices/VoiceOver.app`, read on this Mac) has no such property.
    It has `output` (speak text through VoiceOver), `last phrase` (the last text VoiceOver output), `caption window` and `braille window` (each with `enabled`, their panels' visibility), and an `announcement history` outputable.
    A script reaches it only when "Allow VoiceOver to be controlled with AppleScript" is on in VoiceOver Utility, after the user grants TextMouth Automation consent.
  - `defaults read com.apple.VoiceOver4/default` says "Domain 'com.apple.VoiceOver4/default' not found" on this Mac (macOS 27.2): VoiceOver no longer keeps its settings in the user's Preferences folder, and its key names were never documented.
    I looked no further: VoiceOver's own container is other app data, which macOS protects with a privacy prompt.
  - TextMouth's Mac app is not sandboxed and is signed ad hoc, with one entitlement, the microphone (`TextMouth/Resources/TextMouth.entitlements`).
    It could send Apple Events after a consent prompt, but there is nothing to read; reading VoiceOver's private files would break with any release and could put a prompt on the user's screen.
    Neither is wise.
- **How the user mutes on the Mac:** the Mute speech checkbox (VoiceOver Utility, Speech, Voices), or VoiceOver's volume lowered to nothing (VO-Command-Shift-Right Arrow to Volume, then VO-Command-Shift-Down Arrow); Control pauses speech instead.
- **Braille:** VoiceOver shows announcements on the braille display as alerts.
  VoiceOver Utility's Braille Layout tab has "Show alert messages for duration": "Control how long alerts, such as notifications or VoiceOver announcements, are shown on the braille display".
  VoiceOver also "stores up to 30 announcements in the history", which a braille display can review.
  Apple doesn't say whether muted speech changes this; braille is a separate output, so it most likely doesn't, and hand test A below settles it.

### The iPhone

- **On or off: yes.** `UIAccessibility.isVoiceOverRunning`, and `UIAccessibility.voiceOverStatusDidChangeNotification` (iOS 11) when it starts or stops (`UIKit.framework/Headers/UIAccessibility.h`).
- **The end of an announcement: yes, for the app's own.** `UIAccessibility.announcementDidFinishNotification` carries the words (`announcementStringValueUserInfoKey`) and `announcementWasSuccessfulUserInfoKey`.
  The header calls the latter "an NSNumber representing whether VoiceOver successfully outputted the announcement" (`UIAccessibilityConstants.h`).
  Apple's View Controller Programming Guide reads the flag as whether the reading "was successful or was interrupted by the user", and tells how Apple's own Books app used the notification "to turn the page and continue reading when VoiceOver finishes speaking the last line on a page".
  TextMouth already waits for it before a sheet's farewell starts the book (`PhoneAnnouncementWait`, in `PhoneReaderSheetContent.swift`).
- **Muted: no public way,** and the app's sandbox reaches none of VoiceOver's settings.
  Whether a muted VoiceOver reports the announcement as unsuccessful is not documented anywhere I found: hand test B.
  If it does, that flag is the only signal an app gets, and only after the fact.
- **Priorities** (`UIAccessibilityConstants.h`, WWDC23 session 10036): high "will interrupt other speech and cannot be interrupted once started"; default interrupts but can be interrupted; low is "queued and spoken when other speech utterances have completed".
- **How the user mutes on the iPhone:** a three-finger double-tap, or the braille commands Toggle speech on or off (dots 1-3-4 with Space) and Toggle mute (dots 1-3-4-7 with Space).
  Toggle announcement history (dots 1-3-4-5 with Space) reviews past announcements on the braille display.
  Settings also has Braille Alert Messages ("When turned on, your braille display shows an alert message for the specified duration") and Sound Curtain, which mutes most sounds while a braille display is connected; an app can read neither.

### VoiceOver's voice without VoiceOver

`AVSpeechUtterance.prefersAssistiveTechnologySettings` (macOS 11, iOS 14): "If an assistive technology is on, like VoiceOver, the user's selected voice, rate and other settings will be used for this speech utterance instead of the default values" (`AVFAudio.framework/Headers/AVSpeechSynthesis.h`).
Where Am I and Speak Info set it to false today, to speak in the book's voice.
Set to true, TextMouth's own synthesizer speaks in VoiceOver's voice and rate, keeps its finish callback (so the book resumes exactly when the words end), and is heard while VoiceOver's speech is muted.
One risk: "other settings" may include VoiceOver's volume, so a VoiceOver muted by lowering its volume may silence these words too (hand test C).

### What follows for the design

- Neither platform can tell muted from unmuted, so "VoiceOver when it is on and unmuted" cannot be decided by the app.
  The route is the user's setting, with a command to switch it at once: the user mutes VoiceOver, then tells TextMouth to speak its messages itself.
- When VoiceOver is off, TextMouth's voice is the only route, and that the app can tell.
- On the iPhone, if hand test B shows a muted VoiceOver reporting failure, a failed announcement can be spoken again in TextMouth's voice: a fallback after the fact, kept behind a setting.
- B48's own message, the audio output not responding, cannot be spoken by TextMouth: its audio is what is stuck, and on December 3 VoiceOver's speech failed in the same stall.
  It goes to VoiceOver as an announcement, which still reaches the braille display, is kept in the message history, and is said again once the audio returns.

### Hand tests for the user

- **A. Braille while VoiceOver's speech is muted (Mac).** With VoiceOver and the braille display on, open VoiceOver Utility (VO-F8), choose Speech, then Voices, and select Mute speech.
  In TextMouth, open a book and add a bookmark.
  Does the braille display show "Bookmark 1 added" (with the bookmark's number)?
  Then turn Mute speech off.
  Repeat with the volume lowered to nothing instead of Mute speech.
- **B. The finish flag while muted (iPhone).** This needs phase 0's logging build: with speech muted (three-finger double-tap), add a bookmark, unmute, and send the debug log's announcement lines.
- **C. VoiceOver's voice while muted (Mac and iPhone).** This needs phase 2's build, which offers "TextMouth, in VoiceOver's voice" as a trial choice: choose it, mute VoiceOver's speech, and ask Where Am I: are the words heard?
  Repeat with VoiceOver's volume lowered to nothing.

## 2. The messages today

A script walked every Swift file under `TextMouth/` at 468180227 and found every call that hands words to VoiceOver or to TextMouth's own voice, following wrappers that pass their words on (method at the head of the appendix).

- **491 message sites in 117 files and 83 types, saying 374 distinct messages** (the appendix's lines) through 470 wording keys.
  125 sites pass words built elsewhere (an error's description, an outcome's sentence).
  328 sites are in shared code, 112 on the Mac alone, 51 on the iPhone alone.
- **Who speaks:** VoiceOver, for 489 sites.
  TextMouth's own voice speaks only Where Am I (both platforms) and the Library's Speak Info (`LibraryInfoSpeaker`, Mac); the voice previews speak samples, not messages.
  The reader's Speak Info says the Library's words through VoiceOver instead (`ReaderViewModel.speakInfo`): one report, two routes.
  With VoiceOver off or its speech muted, the 489 say nothing aloud.
- **Priorities:** high at 258 sites, medium at 17, and low at 36.
  The other 178 go through closures their owners are given; the audio editor's and the recording window's, 129 of them, are high on the Mac and low on the iPhone (`PhoneAnnouncer.say`).
- **Paths:** 11 primitives, and 53 wrappers and stored closures around them (33 functions, 20 closures), most of them so a test can listen.
  `LibraryInfoSpeaker` repeats Where Am I's synthesizer code (`docs/architecture/known-duplication.md`, "Library info speaker").
- **Sounds:** only Where Am I has a start and an end sound (Glass and Submarine by default, `SoundEvent.whereAmIStart` and `whereAmIEnd`); the play, pause, and skip sounds belong to the commands.
  On the iPhone no sound plays at all: `SoundEffectService.soundFile(named:)` looks in `/System/Library/Sounds`, the Mac's folder, and the iPhone's Settings offer no sounds (read from the code, not tried on a device).
- **Pausing:** only Where Am I pauses a playing book for a message, and resumes it 0.3 seconds after its words end, once its end sound has played.
  The state that makes this safe (a Play held, a chapter held, a sleep timer or the AirPods pausing meanwhile) fills `ReaderViewModel+WhereAmI.swift` and its REV11 to REV13 fixes.
  The iPhone's Preview Voice pauses and resumes the book with code of its own (`PhoneSettingsVoicePreview`, 144 lines), telling its utterances apart as `LibraryInfoSpeaker` does: a third copy of one idea.
- **Timing, each feature its own:**
  - words wait 0.6 seconds after a sheet closes (`VoiceOverAnnouncer.afterSheetDelay`), at 14 sites;
  - the iPhone waits 0.15 seconds, and joins sentences said together into one announcement (`PhoneAnnouncer.say(inOrder:)`);
  - progress speaks by quarters or milestones (`ImportProgress`, `FeedDownloadProgress`, `ReaderDownloadAnnouncements`);
  - recording levels speak every few seconds when turned on (`RecordingLevelAnnouncements`).
- **A history exists once:** the audio editor shows its last announcement on a Last message line (`AudioEditorModel.lastMessage`), where a braille display can read it again.
- **A bug found on the way:** `PhoneSheetFarewell.say` posts its words joined into one announcement but waits for the finish of the last sentence alone.
  So with two or more sentences the book starts at the 4-second limit (`PhoneSleepTimerModel.longestWaitBeforePlaying`), early or over the words (board finding #7587).

## 3. Categories

The user's four (error, warning, activity, and information), with activity split in two, and four more that each need different handling: 10 categories.
The counts are sites, then distinct messages; the appendix assigns each one.

- **Error (71 sites, 49 messages):** something TextMouth tried failed.
  "The edits couldn't be saved."; "Speech stopped: the Mac's speech engine refused this text."; B48's coming message about the stuck audio output.
- **Warning (9, 8):** nothing failed yet, but something needs attention.
  "No sound from …. Check that the microphone is on and not muted."; "The text was reloaded, but the editor's file does not say what encoding it is in, so some characters may be wrong."
  Few warnings are spoken: a warning that needs an answer is an alert or a confirmation dialog (56 in the code), which VoiceOver reads as it opens.
- **Refusal (80, 54):** a command that can't be done now, and why.
  "Nothing is selected."; "Sections of a book with a password can't be skipped. …"
  It answers a key press at once, and a short sound can stand for it, as VoiceOver's own boundary sound does.
- **Confirmation (104, 83):** a command did what was asked.
  "Bookmark 3 added"; "Results copied to the clipboard."
- **Progress (61, 48):** long work the user started: its start, its milestones, and its end.
  "Moving the library, 50 percent."; "Downloaded. Loading."
- **Background (13, 12):** events nobody asked for at that moment.
  "A change made on another device replaced the text of “…”."; "The library is available."
  Progress and background together are the user's "activity".
- **Navigation (73, 61):** where a move landed, and its edges.
  "Heading: …"; "Jumped to page 12."; "No pause after the cursor."
- **Playback (51, 35):** the listening state: speed, voice, pitch, the sleep timer, the end of a book, and the start of the next.
  "Voice changed to …"; "Sleep timer: 5 minutes remaining".
- **Information (24, 19):** reports the user asks for.
  Where Am I, Speak Info, Speak Import Progress, a search's status, and recording levels.
- **Hint (5, 5):** what to do next.
  "Press a key twice."; "You can close this. The export goes on."

Considered and folded in: success (confirmation), status and search results (information), the audio editor's feedback (spread by kind), and "reports" (information, in the user's own word).

## 4. Each category's settings

Each category has the same six settings, with defaults chosen so that nothing changes until the user changes it, except where the user asked.

- **On or off.** Errors can be turned down but not off: an error's words are the only sign that something failed.
- **Verbosity:** Full (the whole sentence), Brief (a message's short form, where it has one, such as "Chapter 3" for "Heading: Chapter 3"), and Sound only (the start sound, no words).
  Errors stop at Brief.
  Progress has its own cadence: every milestone, start and end only, or end only.
  A message without a short form says its full sentence at Brief, so short forms can be written over time, the chattiest first (navigation, confirmations, progress).
- **Who speaks:**
  - VoiceOver: speech and braille, as VoiceOver's own settings say (today's route for 489 sites).
  - TextMouth's voice: the book's voice and rate, as Where Am I speaks today, unless a message voice and rate are chosen.
  - TextMouth's voice and braille: TextMouth speaks and also posts the announcement to VoiceOver, which shows it on the braille display; meant for while VoiceOver's speech is muted, since otherwise VoiceOver would speak it too.
  - TextMouth, in VoiceOver's voice: `prefersAssistiveTechnologySettings`, after hand test C.
  - A braille flash alone is not possible: no public API sends text to the braille display without speech.
  - **"VoiceOver's speech is muted"**, one app-wide switch with a command (and a shortcut on the Mac), turns every category set to VoiceOver into TextMouth's voice and braille until it is turned off.
    It is the nearest an app can come to the user's "through VO if it's on and unmuted"; with VoiceOver off, TextMouth's voice speaks without it.
  - One voice, rate, and volume for all categories at first; a voice for each category is a later option (phase 5), useful if errors should sound different.
- **Sounds:** a start and an end sound for each category, chosen from None, the Mac's 14 system sounds, and a set of short sounds of TextMouth's own in both apps.
  The Mac's are Basso, Blow, Bottle, Frog, Funk, Glass, Hero, Morse, Ping, Pop, Purr, Sosumi, Submarine, and Tink; the iPhone needs TextMouth's own, since it has none of them.
  Where Am I's pair becomes the information category's pair, read from its stored keys so nothing changes.
  Proposed start sounds: errors Basso, warnings Funk, refusals Bottle, confirmations Pop, progress Purr, background Blow, information Glass, and hints Tink.
  Proposed end sound: Submarine for all of them, as Where Am I's, so one sound means "the message is over".
  Navigation and playback start at None, since their messages come in fast runs of key presses; the user can give them sounds.
  The end sound needs the end of the words: TextMouth's voice and the iPhone's VoiceOver report it, but the Mac's VoiceOver doesn't.
  So on the Mac's VoiceOver route only the start sound plays, until phase 5's measured timing can place the end sound.
- **While a book plays:** pause and resume (Where Am I's model), lower the book (duck), speak over it, or hold the message until the book pauses.
  Proposed defaults: errors, warnings, and information pause; background holds; the rest speak over, since they answer a key press and are short.
  With nothing playing, the message speaks at once with its sounds.
  Pausing needs to know when the words end: TextMouth's voice and the iPhone's VoiceOver tell it (`announcementDidFinishNotification`, with a limit), the Mac's VoiceOver doesn't; there the book is ducked or spoken over, unless phase 5's measured pause proves out.
- **Order and repetition:**
  - An error interrupts anything but an earlier error.
  - Refusals, navigation, confirmations, and playback answer a key press: each interrupts the one before it of its own kind, so ten presses of Next Heading say only where the last landed.
  - Information interrupts too, as Where Am I does today.
  - Progress, background, and hints wait for the speech before them, at low priority.
  - A message the same as one said in the last two seconds plays its start sound alone, so a repeated key press is still answered.
  - A newer progress message of one job replaces its older one still waiting.
  - Background speaks at most once in 5 seconds; the rest go to the history.
  - The Mac's three priorities and the iPhone's three map onto this; iOS's high (cannot be interrupted) is kept for errors.
- **History:** the last 50 messages, kept in memory only, with their category and time: a Message History window on the Mac (a list a braille display reads at its own pace) and a sheet on the iPhone, and Repeat Last Message.
  VoiceOver's own announcement history keeps 30 and mixes every app's.

## 5. One path for every message

- **One speaker:** a `MessageCenter` in shared code takes every message as a `SpokenMessage`: its category, its full and brief words, a kind (to collapse repeats and replace old progress), the window it belongs to, and whether it waits for a sheet to close.
  The center applies the category's settings, queues, plays the sounds through `SoundEffectService`, posts to VoiceOver through `VoiceOverAnnouncer`'s poster or speaks through one message synthesizer, pauses and resumes the book through the reader, and keeps the history.
- **The sites:** each of the 491 sites names its category, as in `Messages.say(.confirmation, ReaderViewModel.bookmarkAddedAnnouncement(number: 3))`.
  The words themselves don't change, so the about 5,600 test assertions on English text stand (`docs/developer/localization.md`).
  The 53 wrappers shrink to a few: a model's injected `(String) -> Void` becomes a message closure with its category, and tests listen to the center as they listen to `VoiceOverAnnouncer` today (a recording poster in hosted tests).
  A lint fails any `VoiceOverAnnouncer.announce` outside the center, and any synthesizer outside the center, the book's speech, and the Mac's two voice previews.
- **Where Am I becomes the speaker, not a second copy:** its synthesizer, delegate, and live-utterance checks become the center's message voice, and its pause, hold, and resume state becomes the reader's side of any pausing message (`ReaderMessagePause`).
  Its tests move with the code and must pass unchanged, which shows both that nothing was copied and that the REV11 to REV13 cases still hold.
  Where Am I keeps its own part, the brief and full summaries and what a second press does (`SummaryPress`); the center adds "replace the message of the same kind that is speaking".
  The Library's Speak Info speaks through the same voice, and `LibraryInfoSpeaker`'s copy of the synthesizer code goes (the known duplication).
  The iPhone's Preview Voice speaks through it too, in the voice it previews and with the same pause, so `PhoneSettingsVoicePreview`'s copy goes as well.
  The voice keeps Where Am I's markup guard (`SpeechMarkupGuard.neutralized`), since messages quote the book.
- **Platforms:** the Mac posts from the application element, as Apple's header asks, once a hand check shows nothing lost.
  The iPhone's `PhoneAnnouncer` delay and joining become the center's, and `AnnouncementAfterSheet` and `PhoneSheetFarewell` become one shared type.
- **Settings, Mac:** a Messages tab in Settings, with the categories as a list and then the selected category's controls.
  Those are an On checkbox, the Verbosity, Speaks with, Start sound, End sound, and While a book plays pop-ups, and Preview.
  Below them are the shared ones: the message voice, a rate slider, a volume slider, and the muted switch.
  Every control is reached with Tab, and each label names its category ("Errors, start sound: Basso"), so a value read alone is never ambiguous; no stepper beside a slider.
  Each pop-up's VoiceOver value is its choice, and its hint says what it changes ("Plays before each error message").
  The sound pop-ups reuse the Sound Effects settings' row, a picker with a Preview button beside it (`SoundEffectsSettingsView`), rather than a second copy.
  The muted switch and Repeat Last Message are menu commands too, with shortcuts set in Keyboard Shortcuts settings.
- **Settings, iPhone:** Settings, then Messages: a list of the categories, each opening a form with the same controls, and the muted switch first.
  The switch is also on the reader's screen, so it can be flipped without leaving the book.
- **config.json:** one `messages` object: `voiceOverSpeechMuted`, `voice`, `rate`, `volume`, `historyLength`, and `categories`, one object per category with `on`, `verbosity`, `speaker`, `startSound`, `endSound`, and `whilePlaying`.
  The settings model (`MessageSettings`, Codable, with the defaults above) is mirrored into the preferences store as the sound settings are, and its keys join the config fixtures and `SettingsPolicy`.
- **Translation:** about 70 new lines: the 10 category names, the settings' labels and choices, the names of TextMouth's own sounds, the switch's two sentences, Repeat Last Message, and Message History.
  Each phase's lines are translated into all 24 languages before it merges (`Scripts/l10n/l10n.py`); the short forms of phase 4 add more, a few at a time.

## 6. Phases

Each phase ships alone; sizes are rough lines of Swift, tests included.
No test speaks aloud: the synthesizer and the sound player have recording stand-ins, and audio may be written to memory without being played.

0. **Probe and fix (about 60 lines).** Log each announcement's finish and its success flag on the iPhone, and VoiceOver on or off with each message on the Mac (category and length, never the words), for hand test B; fix the farewell wait to wait for the joined words.
   Test: a farewell of two sentences starts the book on the finish of the joined words.
1. **One path (about 1,200 lines, most of them the 491 sites).** `MessageCategory`, `SpokenMessage`, and `MessageCenter` with the VoiceOver route only, so nothing sounds different.
   Every site names its category, and the wrappers collapse; the history, Repeat Last Message, and the Message History window and sheet come with it.
   Tests: the center's queue, interruptions, repeats, and history; a lint that no site bypasses the center; the inventory's categories as a fixture.
   Risk: a mechanical change across 117 files; many small commits, one area at a time, each on its own train.
2. **TextMouth's voice and the muted switch (about 800 lines).** The message voice (Where Am I's synthesizer, moved), the Speaks with setting, and the switch and its command.
   Start and end sounds for every category, TextMouth's own sounds in both apps (under 250 KB), the settings on both platforms, `config.json`, and translations.
   Where Am I and the Library's Speak Info move onto the center.
   Tests: utterances recorded, not played; the sounds asked for; the config fixtures; `KeyboardReachabilityTests` for the command; `LogContentPolicyTests` for new log tags.
3. **Pausing for any category (about 500 lines).** Where Am I's pause and resume, generalized; While a book plays for each category; the iPhone waits for VoiceOver's finish; the Mac's VoiceOver route ducks or speaks over.
   Tests: Where Am I's tests, moved unchanged, plus the same cases for an error and a background message.
   Risk: the cases REV11 to REV13 fixed; the moved tests are the guard.
4. **Verbosity (about 400 lines, and translations).** Full, Brief, and Sound only; progress cadence; the short forms of the chattiest messages; collapsing progress per job and the background rate limit.
   On the iPhone, an unsuccessful announcement is spoken again in TextMouth's voice, if hand test B shows that a muted VoiceOver reports failure.
5. **Later, if wanted (about 300 lines).** A voice for each category; a measured pause on the Mac, timing VoiceOver's words by writing them in VoiceOver's voice to memory first, if hand test C shows that `prefersAssistiveTechnologySettings` follows VoiceOver's rate.

## 7. Questions for the user

Each has the answer I recommend, which the phases assume until the user answers.

1. No app can tell that VoiceOver's speech is muted.
   Is a switch you turn on yourself, "VoiceOver's speech is muted", with a command and a shortcut, a good answer?
   **Recommended: yes.**
2. While that switch is on, should TextMouth speak with its own voice and still send each message to VoiceOver, so it shows on your braille display?
   **Recommended: yes.**
3. Should Where Am I and Speak Info go through VoiceOver when it speaks, like every other message, or keep TextMouth's own voice as Where Am I does today?
   **Recommended: keep TextMouth's voice by default** (the Mac's book then resumes exactly when the words end), with the Speaks with setting to change it.
4. Which categories should pause a playing book?
   **Recommended: errors, warnings, and information; background messages wait until the book pauses; the rest speak over the book.**
5. Should every message have a start and an end sound, as Where Am I does?
   **Recommended: yes, with a start sound of its own for each category and Submarine to end them all (section 4); navigation and playback start without sounds, since they come in runs of key presses.**
6. May both apps carry about a dozen short sounds of TextMouth's own (under 250 KB), which the iPhone needs?
   **Recommended: yes, made by a script from plain tones, so no licence is involved.**
7. Is a history of the last 50 messages, in memory only, with Repeat Last Message and a Message History window, what you want?
   **Recommended: yes.**
8. Are the 10 categories right, and is Refusal worth its own category?
   **Recommended: yes to both.**
9. One voice, rate, and volume for all messages at first?
   **Recommended: yes, the book's voice and rate unless you choose others; a voice for each category later if you want one.**
10. Should B48's stuck-audio message go to VoiceOver, braille, and the history, and be said again once the audio returns?
    **Recommended: yes**, since TextMouth's voice can't be heard while its audio is stuck.
11. Will you run hand tests A to C (section 1)?
    Test A needs nothing new; B needs phase 0's build, and C phase 2's.

## Sources

- Apple, macOS 27.2 SDK headers:
  - `AppKit.framework/Headers/NSAccessibility.h` (`voiceOverEnabled`);
  - `NSAccessibilityConstants.h` (`NSAccessibilityAnnouncementRequestedNotification`, `NSAccessibilityPriorityKey`, `NSAccessibilityPriorityLevel`);
  - `Accessibility.framework` (`AXSettings.h`, `AXRequest.h`, the Swift interface's `AccessibilityNotification`);
  - `AVFAudio.framework/Headers/AVSpeechSynthesis.h`.
- Apple, iOS 27.2 SDK headers:
  - `UIKit.framework/Headers/UIAccessibility.h` (`UIAccessibilityIsVoiceOverRunning`, `UIAccessibilityVoiceOverStatusDidChangeNotification`);
  - `UIAccessibilityConstants.h` (`UIAccessibilityAnnouncementDidFinishNotification`, `UIAccessibilityAnnouncementKeyWasSuccessful`, the priorities).
- Apple, [View Controller Programming Guide for iOS: Supporting Accessibility](https://developer.apple.com/library/prerelease/ios/featuredarticles/ViewControllerPGforiPhoneOS/SupportingAccessibility.html) (the finish notification in Books, Listing 6-2).
- Apple, [Pause or mute VoiceOver](https://support.apple.com/en-ca/guide/voiceover-guide/mchlp2707/web).
- Apple, [Braille Layout tab in VoiceOver Utility](https://support.apple.com/guide/voiceover/cpvoubralayout/mac).
- Apple, [Review VoiceOver announcements on braille displays](https://support.apple.com/en-ca/guide/voiceover-guide/vo15621/web).
- Apple, [Verbosity Announcements tab in VoiceOver Utility](https://support.apple.com/en-au/guide/voiceover/cpvouverbann/10/mac/27).
- Apple, [Use a braille display with VoiceOver on iPhone](https://support.apple.com/guide/iphone/iph73b8c43/ios) (Braille Alert Messages, Sound Curtain).
- Apple, [Common braille commands for VoiceOver](https://support.apple.com/en-asia/118665) (Toggle mute).
- Apple, [WWDC23 session 10036, Build accessible apps with SwiftUI and UIKit](https://developer.apple.com/videos/play/wwdc2023/10036/) (announcement priorities).
- Apple Developer Forums, [How to detect VoiceOver status changes in Mac app](https://developer.apple.com/forums/thread/128600) (KVO on `voiceOverEnabled`).

## Appendix: every message, by category

**How it was made.** A script (kept in the agent's scratch folder, not committed) parsed every Swift file under `TextMouth/` at 468180227.
It started from the calls that speak: `VoiceOverAnnouncer`'s posts (every VoiceOver announcement goes through it), the reader's `announceToVoiceOver` pair, `speakWhereAmI`, and the iPhone sheets' kept farewells.
It then followed every function and stored closure that passes its words on to one of them, and listed each call that hands them words.
Each site's category came from keyword rules on its words, then from 235 corrections made by reading every line; read the categories as a first assignment, which phase 1 confirms site by site.
The Library's Speak Info, which speaks through its own synthesizer, was added by hand; the voice previews speak samples and are left out.

**How to read a line.** Each line is one message, its fields in this order:
- the wording key, with "(+2)" when the site picks among that many more keys, or the Swift expression when the words are built elsewhere;
- the English, shortened, with "…" for each value put in;
- what says it, as type and function;
- who speaks: "VO high", "VO medium", or "VO low" for VoiceOver at that priority, "VO" alone for the priority its owner gives, or "TextMouth voice";
- the platform: Mac, iPhone, or both;
- the number of sites, when more than one.

Unless a line says otherwise, a message has no sound and doesn't pause the book.

### Errors (49 messages)

- `at: .failed(.download(cloudError)), announcing: explanation`: ReaderViewModel.downloadDidFail; VO high; both
- `audioEditor.diskTooFullToKeepClip` "The disk is too full to keep this audio for pasting.": AudioEditorModel.keepClip; VO; both
- `audioEditor.exportFailed` "The audio couldn't be exported.": AudioEditorModel.export; VO; both
- `audioEditor.pausesFailed` "The pauses couldn't be found.": AudioEditorModel.pausesFound; VO; both
- `audioEditor.saveFailed` "The edits couldn't be saved.": AudioEditorModel.save; VO; both
- `audioFilterChain.split` (+2) "A quote isn't closed in “…”.": AudioFilterPresetsView.save; VO high; Mac
- `because: .download(cloudError), message: explanation`: ReaderViewModel.downloadDidFail; VO high; both
- `bookExport.shareFolderFailed` "Couldn't prepare the files to share.": BookExportModel.export; VO high; both
- `brailleSettings.refusal.choose` (+1) "TextMouth could not check this Mac's table “…”: …. Choose it…": BrailleTablePickers.choose; VO high; Mac
- `common.valuePeriodValue` "…. …": LibraryViewModel.announceDataDirectoryUnavailability; VO high; both
- `endOfBook.nextEpisodeNotDownloaded.article` (+1) "The next article could not be downloaded, so playback stopped. …": ReaderViewModel.announceDownloadFailed; VO high; both
- `error.localizedDescription`: AudioEditorModel.performEdit, AudioEditorModel.moveCut and 9 more; VO/VO high; both; 11 sites
- `failure`: PhoneFolderSheetModel.confirm, OperationFailureNotice.message; VO/VO high; both; 2 sites
- `failure.errorDescription ?? ""`: AudioEditorModel.startPunchIn, AudioEditorModel.stopPunchIn and 2 more; VO; both; 5 sites
- `failure.message(about: host)`: AddFromURLModel.add; VO; Mac
- `fileImportService.bookNoValid` (+2) "This book has no valid managed package. Remove it from the li…": LibraryViewModel.removeBooks; VO high; both
- `interfaceTextFile.editFailed` "The file of your own lines could not be made.": InterfaceTextEditing.edit; VO; Mac
- `interfaceTextFile.editOpenFailed` "The file of your own lines could not be opened.": InterfaceTextEditing.edit; VO; Mac
- `interfaceTextFile.editVersionUnknown` "The file's version is not one TextMouth knows, so it was left…": InterfaceTextEditing.edit; VO; Mac
- `interfaceTextFile.exportFailed` "The interface text could not be exported.": InterfaceTextEditing.export, InterfaceTextEditing.write; VO/VO high; Mac; 2 sites
- `libraryViewModel.stillNotAvailable` "The library is still not available. …": LibraryViewModel.retryDataDirectory; VO high; both
- `logsSettings.showFailure` "TextMouth couldn't open … in Finder.": LogsInFinder.show; VO high; Mac
- `message`: AddFeedModel.subscribe, AddFeedModel.search; VO; Mac; 2 sites
- `metadataEditor.notInLibrary` (+1) "Could not save metadata: “…” is no longer in the library.": ReaderViewModel.saveAudioMetadata; VO high; both
- `persistenceBannerRow.announcement.retry` (+1) "Retry is at the top of the Library window.": PersistenceFailureCenter.publish; VO high; both
- `phoneAudio.cannotPlayNow` "Can't play: a call or another app is using the audio.": PhoneAudioSession.audioMayStart; VO high; iPhone
- `phoneImport.downloadFailed` "“…” couldn't be downloaded from iCloud. Check the connection,…": PhoneImportCopier.copied; VO low; iPhone
- `problem`: AudioFilterPresetsView.change, LibraryViewsSettingsView.save; VO high; Mac; 2 sites
- `prompt.failure ?? ""`: ReaderViewModel.finishUnlock; VO high; both
- `protection.removeFailed` "The password could not be removed. The book is as it was.": ReaderViewModel.removePasswordThenLoad; VO high; both
- `readerCloud.partNotOnThisPhone` (+1) "Part of … isn't on this iPhone.": ReaderViewModel.finishLoadingDownloadedBook; VO high; both
- `readerOgg.conversionFailed` "This book's audio could not be converted from Ogg to AAC. Tex…": ReaderViewModel.chapterAudioIsClearOfOgg; VO high; both
- `readerViewModel.bookmarkNotAddedAnnouncement` "Could not add the bookmark: “…” is no longer in the library.": ReaderViewModel.addBookmark, ReaderViewModel.announceBookmarkAdded; VO high; both; 2 sites
- `readerViewModel.bookmarkNotRemovedAnnouncement` "Could not remove the bookmark: “…” is no longer in the library.": ReaderViewModel.toggleBookmarkAtCurrentPosition; VO high; both
- `readerViewModel.chapterNotPlayed` (+4) "Chapter … could not be played: … from the book's package.": ReaderViewModel.handleAudioPlaybackFailure; VO high; both
- `readerViewModel.memoryRunawayMessage.system` (+1) "Playback stopped because TextMouth's memory grew to … GB whil…": ReaderViewModel.stopPlaybackForMemoryRunaway; VO high; both
- `recording.couldNotResume` "The recording can't continue yet: a call or another app is us…": RecordingWindowModel.togglePause; VO; both
- `recording.saveFailed` "The recording couldn't be saved: … It is kept; choose … or ….": RecordingWindowModel.save; VO; both
- `request.state.failure ?? ""`: LibraryViewModel.finishImportPassword; VO high; both
- `said.isEmpty ? nil : said, isFailure: true`: WebReloadModel.take; VO; Mac
- `saying: failure.errorDescription`: AudioEditorModel.stopPunchIn; VO; both
- `sentence.pair` (+8) "… …": PersistenceFailureCenter.announceRetryOutcome, ReaderViewModel.announceDownloadFailed; VO high; both; 2 sites
- `sleepTimerHandOver.noBook` "Sleep timer cancelled, because the next book could not be ope…": SleepTimerService.announceNoBook; VO medium; both
- `speechRefusal.announcement` "Speech stopped: the speech engine refused this passage. Detai…": ReaderViewModel.showSpeechRefusalReport; VO high; both
- `speechService.engineRefusedAnnouncement` "Speech stopped: the Mac's speech engine refused this text.": SpeechService.endDirectSpeechRefused, ReaderViewModel.showSpeechRefusalReport; VO high; both; 2 sites
- `speechService.voiceDidNotStartAnnouncement` "Speech paused: the voice did not start. Press Play to try again.": SpeechService.pauseAfterStalls, ReaderViewModel.showPlaybackPausedAfterStartStalls; VO high; both; 2 sites
- `textImportPolicy.editorNotOpenedAnnouncement` "Could not open the text in an editor, because no app opened i…": TextInputView.openInEditor; VO high; Mac
- `textImportPolicy.editorOpenFailedAnnouncement` "Could not open the text in an editor, because its file could…": TextInputView.openInEditor; VO high; Mac
- `textImportPolicy.reloadFailed.unchanged` (+1) "Could not read the text back from the editor's file, so the t…": TextInputView.reloadFromEditor; VO high; Mac

### Warnings (8 messages)

- `audioEditor.discardKept` "The book's audio holds edits its history lost, so they stay,…": AudioEditorModel.carryOut; VO; both
- `recording.microphoneDisconnected.connect` (+1) "… was disconnected. Connect a microphone to record.": RecordingWindowModel.refreshDevices; VO; both
- `recording.noSound` "No sound from …. Check that the microphone is on and not muted.": RecordingWindowModel.tick; VO; both
- `recording.pausedByInterruption` "A call or another app interrupted the recording. It's paused…": RecordingWindowModel.sayInterruptionOnce; VO; both
- `recording.pausedForLostMicrophone` "… was disconnected, so the recording is paused with … kept. ……": RecordingWindowModel.pauseForSystem, RecordingWindowModel.recoverCapture; VO; both; 2 sites
- `recording.rememberedMicrophoneMissing` "The microphone TextMouth used last isn't connected, so record…": RecordingWindowModel.refreshDevices; VO; both
- `sentence.pair` "… …": AddFromURLModel.sayNewNotes; VO; Mac
- `textImportPolicy.reloadMayBeMisread.characters` (+1) "The text was reloaded, but the editor's file does not say wha…": TextInputView.reloadFromEditor; VO high; Mac

### Refusals (54 messages)

- `audioEdit.undoLimit.nothingToUndo` (+2) "There's nothing to undo.": AudioEditorModel.undo; VO; both
- `audioEditor.copyTooLong` "Copy at most 10 minutes at a time.": AudioEditorModel.copy; VO; both
- `audioEditor.cutTooLongToPaste` "Too long to keep for pasting. To move it, paste right after c…": AudioEditorModel.paste; VO; both
- `audioEditor.findingPauses` "Still finding the pauses. Try again in a moment.": AudioEditorModel.pausesFound; VO; both
- `audioEditor.noChapters` "This audio has no chapter markers.": AudioEditorModel.nextChapter, AudioEditorModel.previousChapter and 1 more; VO; both; 3 sites
- `audioEditor.noMicrophone` "No microphone is connected. Connect one to punch in.": AudioEditorModel.startPunchIn; VO; both
- `audioEditor.nothingToPaste` "Nothing has been cut or copied.": AudioEditorModel.paste; VO; both
- `audioEditor.nothingToPreview` "There's no audio after the cursor to preview.": AudioEditorModel.previewFilter; VO; both
- `audioEditor.nothingToRedo` "There's nothing to redo.": AudioEditorModel.redo; VO; both
- `audioEditor.nothingToRevert` "Nothing to revert: no edit can be undone.": AudioEditorModel.revertToOriginal; VO; both
- `audioEditor.nothingToSave` "Nothing to save: the book's audio holds every edit.": AudioEditorModel.save; VO; both
- `audioEditor.notPlaying` "Nothing is playing.": AudioEditorModel.stop; VO; both
- `audioEditor.notReadyToPlay` "The audio isn't ready to play yet.": AudioEditorModel.togglePlay, AudioEditorModel.playSelection; VO; both; 2 sites
- `audioEditor.revertNoOriginal` (+1) "No original is kept, so it can't be reverted. Undo takes back…": AudioEditorModel.askToRevert; VO; both
- `audioEditor.selectionIsEverything` "The selection is all the audio; nothing to trim.": AudioEditorModel.trimToSelection; VO; both
- `audioEditor.stillRecording` "Recording. Stop the recording first.": AudioEditorModel.performWhileRecording, AudioEditorModel.beginWork; VO; both; 2 sites
- `audioEditor.stillWorking` "Still working on the last change.": AudioEditorModel.openSheet, AudioEditorModel.ask and 2 more; VO; both; 5 sites
- `bookExport.destinationInLibrary` "Export can't write into TextMouth's library folder. Choose an…": BookExportModel.export; VO high; both
- `bookExport.noWindowOpen` (+1) "No Library window or book is open, so there is nothing to exp…": ExportCommandRouting.perform; VO high; Mac
- `bookSearch.value` (+3) "… has no transcript to search.": ReaderViewModel.announceNoTextToSearch; VO high; both
- `common.nothingIsSelected` "Nothing is selected.": AudioEditorModel.cut, AudioEditorModel.copy and 8 more; VO/VO high; both; 10 sites
- `common.valueIsntDownloaded` "… isn't downloaded.": ReaderViewModel.cancelDownload; VO high; both
- `dataDirectoryMove.refusal.openBookFile` (+1) "Books can't be added while the library is moving.": LibraryWindowView.refuseWhileTheLibraryMoves; VO high; Mac
- `feed.folderMissing` "The folder of … is no longer in the library.": PhoneLibraryView.openFeed, LibraryView.openFeed; VO high/VO low; both; 2 sites
- `feed.nothingToMoveToLibrary` "… moves an episode or article downloaded in its feed. Select…": ReaderBookCommandsSupport.requestMoveToLibrary; VO high; Mac
- `libraryBookInfo.writeRefusal.downloaded` (+1) "The book's EPUB file is only in the cloud, so it can't be wri…": LibraryView.bookInfoEditor; VO high; Mac
- `libraryCloud.isntFolderBooks` (+4) "The library isn't in a cloud folder, so its books are always…": LibraryCloudCommands.setKeptFromMenu; VO high; both
- `libraryCloud.noBooksSelected` (+1) "No books are selected.": LibraryExportSupport.body, LibraryView.performKeepOnAllDevicesMenuCommand and 1 more; VO high; Mac; 3 sites
- `libraryFolderSettings.nothingToOpen` "Open a folder first to see its settings": LibraryFolderSettingsTarget.open; VO; Mac
- `librarySearch.bookGone` "… is no longer in the library.": LibrarySearchModel.open; VO; both
- `librarySearch.matchGone` "That match is no longer in the book's text. Search again to f…": ReaderViewModel.searchForLibraryMatchNearby; VO high; both
- `manualBookOrder.cannotMoveAnnouncement.cantUp` (+1) "… can't move up.": LibraryView.moveSayingPlace; VO high; Mac
- `mediaControls.notHeld` "Media controls not released: this book does not hold them.": ReaderViewModel.releaseMediaControls; VO high; both
- `metadataEditor.titleCleared.empty` (+1) "Could not save: the book's title is empty.": MetadataEditorView.save; VO high; Mac
- `problem`: PhoneGoToSheet.take, AudioEditorModel.answer and 1 more; VO/VO low; both; 3 sites
- `protection.cannotSkip` "Sections of a book with a password can't be skipped. Remove i…": ReaderViewModel.toggleHeadingSkip; VO high; both
- `readerCloud.chapterNotDownloaded` "Chapter … of … isn't downloaded.": ReaderViewModel.cancelDownload; VO high; both
- `readerCloud.partNotOnThisPhone` (+1) "Part of … isn't on this iPhone.": ReaderViewModel.chapterFilesReadyToPlay; VO high; both
- `readerCloud.waitingForSyncPhone` (+1) "… hasn't arrived on this iPhone yet. … may still be syncing it.": ReaderViewModel.continueOpening; VO high; both
- `readerOgg.beingConverted` "This book's audio is being converted from Ogg to AAC. It play…": ReaderViewModel.chapterAudioIsClearOfOgg; VO high; both
- `readerOgg.needsConverting` "This book's audio needs converting from Ogg to AAC. TextMouth…": ReaderViewModel.chapterAudioIsClearOfOgg; VO high; both
- `readerPage.noPages` "This book has no pages.": ReaderViewModel.pageCommandHasPages; VO high; both
- `readerViewModel.restartLastSleepTimer.none` "No previous sleep timer to restart.": ReaderViewModel.restartOrStartLastSleepTimer; VO high; both
- `readingListReader.notReadFromReadingList` "This book was not opened from the reading list.": ReaderViewModel.goThroughReadingList; VO high; both
- `refused.message`: SyncRemoveDownloadRow.remove; VO high; Mac
- `shortcutsSettings.refused` "… not recorded for …: …": ShortcutBindingRow.announcing; VO high; Mac
- `speechExport.destinationInKeptChapters` "Export can't write into the folder where TextMouth keeps spok…": BookExportModel.export; VO high; both
- `sync.folderAlreadyThere` "A folder named TextMouth Sync is already there. To use it, ch…": SyncSettingsModel.setUp; VO high; both
- `sync.libraryNotLocal` (+2) "Sync is for a library kept on this Mac. Move this one here wi…": SyncSettingsModel.setUp, SyncSettingsModel.join; VO high; both; 2 sites
- `sync.notASyncFolder` (+11) "That isn't a TextMouth Sync folder, or its files haven't arri…": SyncSettingsModel.join, SyncSettingsModel.run; VO high; both; 3 sites
- `sync.status.off` "Sync is off.": SyncSettingsModel.stop; VO high; both
- `textImportPolicy.noClipboardText.unchanged` (+1) "The clipboard has no text to paste, so the text is unchanged.": TextInputView.pasteFromClipboard; VO high; Mac
- `webSource.notFromWeb` "Reload from Web is for a book added from a web address.": LibraryViewModel.reloadFromWebSayingOutcome, LibraryWebReloadSupport.body; VO/VO high; both; 2 sites
- `Wording.restoreNameTaken(name: shipped.name)`: LibraryViewsSettingsView.perform; VO high; Mac

### Confirmations (83 messages)

- `announcement`: LibraryViewsSettingsView.perform; VO high; Mac; 2 sites
- `announcement, from: nil`: LibraryViewsSettingsView.save, LibraryViewsSettingsView.restore; VO high; Mac; 2 sites
- `audioEditor.copied` "Copied ….": AudioEditorModel.copy; VO; both
- `audioEditor.exported.alone` (+4) "Exported “…”.": AudioEditorModel.export; VO; both
- `audioEditor.markerAdded` "Marker … at ….": AudioEditorModel.addMarker, RecordingWindowModel.addMarker; VO; both; 2 sites
- `audioEditor.markerDeleted` "… deleted.": AudioEditorModel.deleteMarker; VO; both
- `audioEditor.markerRenamed.name` (+1) "Marker … has no name now.": AudioEditorModel.renameMarker; VO; both
- `audioEditor.pastedBack` "Pasted … back where they were cut.": AudioEditorModel.moveCut; VO; both
- `audioEditor.policyChanged.nil` (+3) "This book follows the global setting now.": AudioEditorModel.setPolicy; VO; both
- `audioEditor.punchInDiscarded` "Recording discarded.": AudioEditorModel.cancelPunchIn; VO; both
- `audioEditor.redid` "Redid ….": AudioEditorModel.redo; VO; both
- `audioEditor.reverted.original` (+1) "Reverted to the original audio. Redo brings back the … edits.": AudioEditorModel.revertToOriginal; VO; both
- `audioEditor.saved.book` (+2) "Saved. The book's audio is now … long.": AudioEditorModel.save; VO; both
- `audioEditor.undid` "Undid ….": AudioEditorModel.undo; VO; both
- `audioFilterPresets.moved` "… moved to position … of …": AudioFilterPresetsView.perform; VO high; Mac
- `audioFilterPresets.reset` "… reset to its default": AudioFilterPresetsView.perform; VO high; Mac
- `audioFilterPresets.resetAll` "The filter presets are reset to the defaults.": AudioFilterPresetsView; VO high; Mac
- `brailleCode.keptGuess` (+3) "“…” keeps ….": BrailleCodeChoiceModel.keepGuessedTable; VO high; both
- `common.sortedByValue` "Sorted by …": LibraryView; VO high; Mac
- `common.valueDeleted` "… deleted": AudioFilterPresetsView.perform, SubstitutionsSettingsView.delete; VO high; Mac; 2 sites
- `cut.range, to: place`: AudioEditorModel.moveCut; VO; both
- `deleted.announcement`: LibraryViewsSettingsView.delete; VO high; Mac
- `duplicateReplacement.keptTextAnnouncement` "Replaced “…”.": LibraryViewModel.replaceBook, LibraryViewModel.finishReplacing; VO medium; both; 2 sites
- `feed.itemPolicyApplied.inEffect` (+3) "… is now in effect: ….": FeedArrivals.handle; VO high; Mac
- `feed.refreshedAll.withCounts` (+1) "Refreshed …: …": FeedCenter.refreshAllSaying; VO; Mac
- `feed.subscribed` "Subscribed to …: ….": LibraryFeedsPresenter.addFeedDidClose; VO high; Mac
- `interfaceLanguage.announcement` "Interface language: …": InterfaceLanguagePicker.apply; VO high; both
- `interfaceTextFile.exported` "Exported the interface text to ….": PhoneSettingsView.finishInterfaceTextExport, InterfaceTextEditing.write; VO/VO high; both; 2 sites
- `libraryCloud.stoppedKeeping.onThisMac` (+3) "Stopped keeping … on this Mac": LibraryCloudCommands.stopKeeping; VO high; both
- `libraryComparison.copiedSentence` "Results copied to the clipboard.": LibraryComparisonModel.copyResults; VO high; both
- `libraryFolderPicker.newFolderCancelled.alone` (+1) "New Folder cancelled.": LibraryFolderPicker.cancelNewFolder; VO high; Mac
- `libraryFolderPicker.newFolderCreatedAnnouncement` "Folder … created. …: ….": LibraryFolderPicker.createFolder; VO high; Mac
- `libraryTransition.completion` "Done. Moved … books.": LibraryViewModel.performLibraryTransition; VO high; both
- `libraryViewModel.moveSelection(bookIDs, direction: direction`: LibraryView.moveBooks; VO high; Mac
- `libraryViewPicker.feedsOrderAnnouncement` "Feeds are listed by title": LibraryView; VO high; Mac
- `made.announcement`: LibraryViewsSettingsView.perform; VO high; Mac
- `mediaControls.released` "Media controls released": ReaderViewModel.releaseMediaControls; VO high; both
- `message`: PackageFileEditing.announcePending, LibraryView.announceRecoveryOutcome and 2 more; VO high; Mac; 5 sites
- `message, from: window`: LibraryViewModel.addToReadingList, LibraryViewModel.removeFromReadingList; VO high; both; 2 sites
- `newFolderSheet.createdAnnouncement` "Folder … created in ….": PhoneFolderSheetModel.confirm, LibraryView; VO/VO high; both; 2 sites
- `note`: LibraryViewModel.moveBooks; VO high; both
- `outcome.message`: LibraryView; VO high; Mac
- `protection.removed` "Password removed.": ReaderViewModel.removePasswordThenLoad; VO high; both
- `protection.unlocked` (+1) "Unlocked.": LibraryViewModel.endCollectionQuestion, LibraryViewModel.finishImportPassword and 1 more; VO high; both; 3 sites
- `readerViewModel.bookmarkAddedAnnouncement` "Bookmark … added": ReaderViewModel.addBookmark, ReaderViewModel.announceBookmarkAdded; VO high; both; 2 sites
- `readerViewModel.bookmarkRemovedAnnouncement` "Bookmark … removed": ReaderViewModel.toggleBookmarkAtCurrentPosition; VO high; both
- `readerViewModel.copyReadingPosition` "Reading position copied to clipboard": ReaderViewModel.copyReadingPosition; VO high; both
- `readerViewModel.metadataUpdatedAnnouncement` "Metadata updated": PhoneBookInfoSave.sayUpdated, ReaderViewModel.saveAudioMetadata; VO high/VO low; both; 2 sites
- `readingList.addedAnnouncement.single` (+4) "Added to reading list: …": PhoneLibraryView.perform; VO low; iPhone
- `readingList.importedAnnouncement.book` (+1) "The book is in ….": LibraryViewModel.addImportedBooksToReadingList; VO medium; both
- `readingList.removedAnnouncement.single` (+4) "Removed from reading list: …": PhoneLibraryView.perform; VO low; iPhone
- `recording.discarded` "The recording was discarded.": RecordingWindowModel.discard; VO; both
- `recording.savedAnnouncement` "Saved Recording as …": RecordingWindowModel.save; VO; both
- `resetAnnouncement`: RepeatedSymbolsSettingsView.resetSymbols; VO high; Mac
- `result.placeAnnouncement`: LibraryView.moveSayingPlace; VO high; Mac
- `said`: PhoneLibraryView.move, PhoneReaderView.perform and 1 more; VO/VO high/VO low; both; 3 sites
- `said, from: window`: ReaderBookCommandsSupport.describePictures; VO high; Mac
- `said, isFailure: false`: WebReloadModel.take; VO; Mac
- `save.message`: ReaderViewModel.saveEPUBMetadata, LibraryView.bookInfoEditor; VO high; both; 2 sites
- `saved.message`: PhoneEPUBBookInfo.save; VO high; iPhone
- `saying: nil`: AudioFilterPresetsView.perform; VO high; Mac
- `sentence`: AudioEditorModel.performEdit; VO; both
- `sentence.pair` (+1) "… …": LibraryCloudCommands.removeDownloads; VO high; both
- `shortcutsSettings.resetAnnouncement` "… reset to default: …": ShortcutBindingRow.resetToDefault; VO high; Mac
- `shortcutsSettings.resetDone` "Shortcuts reset to defaults.": KeyboardShortcutsSettingsView.resetEveryShortcut; VO; Mac
- `shortcutsSettings.scopeChanged` "… works in ….": ShortcutBindingRow.changeScope; VO high; Mac
- `shortcutsSettings.sentences` "…, recorded for …": ShortcutBindingRow.announcing; VO high; Mac
- `sort.subfolderAnnouncement`: LibraryView.sortItems; VO high; Mac
- `soundEffectsSettings.resetDone` "Sound effects reset to defaults": SoundEffectsSettingsView.resetEverySound; VO; Mac
- `speechRefusal.copiedAnnouncement` "Details copied": SpeechRefusalReportSheet.copyDetails; VO high; both; 2 sites
- `substitutions.moved` "… moved to position … of …": SubstitutionsSettingsView.announcePosition; VO high; Mac
- `summary.sentence`: OPMLImportModel.start; VO; Mac
- `sync.announce.keeping` (+1) "Keeping … on all devices.": PhoneKeepOnAllDevices.set, LibraryCloudCommands.setKeptOnAllDevices; VO high/VO low; both; 2 sites
- `sync.announce.removedUnopened` "Removed downloads of … not opened in …. All stay in iCloud Dr…": LibraryCloudCommands.removeUnopenedDownloads; VO high; both
- `sync.booksOnDevice.announce.all` (+1) "All books. Books missing here download after the next sync.": SyncSpaceSettings.setBooks; VO; both
- `sync.connection.any` (+1) "Any connection": SyncSpaceSettings.setUsesAnyConnection; VO; both
- `sync.keptState` "Kept on all devices": LibraryView.performKeepOnAllDevicesMenuCommand; VO high; Mac
- `sync.removeAfter.announce.off` (+1) "Not removing the downloads of unopened books.": SyncSpaceSettings.setRemoveAfterDays; VO; both
- `textEncoding.sentences` (+1) "“…” is now read as ….": LibraryViewModel.readTextAgain; VO high; both
- `voiceAndSpeed.sectionIncluded` "Section included: …": ReaderViewModel.toggleHeadingSkip; VO high; both
- `voiceAndSpeed.sectionSkipped` "Section skipped: …": ReaderViewModel.toggleHeadingSkip; VO high; both
- `wording.announcement`: ImportDecisionSheet.presentQuestion; VO; Mac
- `words`: ImportDecisionSheet.give; VO; Mac

### Progress (48 messages)

- `audioEditor.applyingFilter` "Applying ….": AudioEditorModel.applyFilter; VO; both
- `audioEditor.exportingDetail` "Exporting … of audio as … to “…”.": AudioEditorModel.export; VO; both
- `audioEditor.savingDetail.book` (+1) "Saving … of audio into the book.": AudioEditorModel.save; VO; both
- `common.countPercent` "… percent": AudioEditorModel.progressed; VO; both
- `common.doneSentence` (+2) "Done.": LibraryViewModel.presentMove; VO high; both
- `common.downloadingTheNextEpisodeValue` (+3) "Downloading the next episode: …": ReaderViewModel.goThroughFolder; VO high; both
- `common.downloadingValue` "Downloading …": LibraryCloudCommands.download; VO high; both
- `dataDirectoryMove.cancelled.moveStopped` (+1) "Move cancelled.": LibraryViewModel.presentMove; VO high; both
- `dataDirectoryMove.cancellingAnnouncement` "Cancelling the move.": DataDirectoryMoveProgress.cancel; VO high; both
- `dataDirectoryMove.finishedDespiteCancelSentence` "The copy was already complete when Cancel was pressed, so the…": LibraryViewModel.copyAndPublish; VO high; both
- `dataDirectoryMove.quarterAnnouncement` "Moving the library, … percent.": DataDirectoryMoveProgress.receive; VO high; both
- `dataDirectoryMove.quitAnnouncement` "Stopping the library move before quitting.": DataDirectoryMoveProgress.stopForQuit; VO high; both
- `dataDirectoryMove.startAnnouncement.location` (+1) "Moving the library to the default location, ….": DataDirectoryMoveProgress.beginCopying; VO high; both
- `describePictures.describing` "Describing pictures…": PhoneReaderView.perform, ReaderBookCommandsSupport.describePictures; VO high; both; 2 sites
- `describePictures.progress` "Describing pictures: … of ….": LibraryViewModel.describePictures; VO; both
- `ending`: FeedDownloadProgress.change; VO high; both
- `ending.announcement(bookTitle: job.bookTitle), from: announc`: TranscriptionJobCenter.finish; VO high; both
- `feed.checkingAddress` "Checking the address…": LibraryViewModel.reloadFromWebSayingOutcome, AddFeedModel.subscribe and 1 more; VO; both; 3 sites
- `feed.searching` "Searching for podcasts…": AddFeedModel.search; VO; Mac
- `feedDownloadProgress.quarter.count` (+1) "Feed downloads: ….": FeedDownloadProgress.announceQuarter; VO medium; both
- `feedDownloadProgress.underWay.downloadsCount` (+1) "Feed downloads: … under way.": FeedDownloadProgress.announceStartIfDue; VO medium; both
- `feedSettings.refreshing` "Refreshing all feeds…": FeedCenter.refreshAllSaying; VO; Mac
- `importProgress.cancelling` "Cancelling after this book...": ImportProgress.cancel; VO high; both
- `importProgress.finished.imported` (+5) "… books imported": ImportProgress.end; VO high; both; 2 sites
- `importProgress.quarter.withoutTimeLeft` (+1) "Importing “…”: ….": ImportProgress.announceQuarter; VO high/VO medium; both; 2 sites
- `libraryCloud.downloadFinished.value` (+3) "… downloaded": LibraryCloudCommands.download; VO high; both
- `libraryCloud.keepStarted.keeping` (+3) "Keeping … on this Mac": LibraryCloudCommands.keep; VO high; both
- `libraryCloud.readingListStarted.one` (+4) "Downloading …, a reading list book": LibraryCloudCommands.announceShortfallOfLaterPass, LibraryCloudCommands.announceReadingListDownloads; VO medium; both; 2 sites
- `libraryComparison.progressSentence` "Still comparing: … seconds so far. Press Escape to stop.": LibraryComparisonModel.start; VO; both
- `message`: QuitFinisher.answerRepeatedRequest, QuitFinisher.answerSessionEnd; VO; both; 2 sites
- `phoneImport.importing` (+1) "Importing …": PhoneImportCopier.addPicked, PhoneImportCopier.receiveOpenedFiles; VO low; iPhone; 2 sites
- `protection.unlocking` "Unlocking.": LibraryViewModel.submitCollectionPassword, ReaderViewModel.submitUnlock; VO high; both; 2 sites
- `quitHold.message` "TextMouth is finishing up before it quits: …. It quits when t…": QuitFinisher.finish, QuitFinisher.reply; VO; both; 2 sites
- `readerCloud.downloaded` "Downloaded.": ReaderViewModel.downloadDidFinish; VO high; both
- `readerCloud.downloadedLoading` "Downloaded. Loading.": ReaderViewModel.downloadDidFinish; VO high; both
- `readerCloud.downloadStarted.downloading` (+2) "Downloading … from ….": ReaderViewModel.startDownload; VO high; both
- `readerCloud.milestone` "… percent downloaded.": ReaderViewModel.downloadDidProgress; VO medium; both
- `readerCloud.stillDownloading` "Still downloading, … elapsed.": ReaderViewModel.announceQuietDownload; VO medium; both
- `readerView.loading` "Loading …": PhoneReaderView.arrive; VO low; iPhone
- `recording.saving` "Saving the recording…": RecordingWindowModel.save; VO; both
- `said, from: window`: LibraryWindowView.cancelFeedDownloads; VO high; Mac
- `speechExport.progress.speaking` (+6) "Speaking chapter … of ……": BookExportModel.export; VO high; both
- `sync.remove.checking` "Checking the copy in iCloud Drive.": LibraryCloudCommands.removeDownloads; VO high; both
- `sync.status.syncing` "Syncing…": PhoneSyncSettingsSection.picked, SyncSettingsSection.choose; VO high; both; 2 sites
- `sync.waitingForFiles` "Waiting for the sync folder's files to arrive from iCloud Drive.": SyncSettingsModel.join; VO high; both
- `transcription.milestone` "…: … percent transcribed.": TranscriptionJobCenter.receive; VO medium; both
- `transcription.started.untimed` (+1) "Transcribing ….": TranscriptionJobCenter.start; VO high; both
- `work.waitingMessage`: DataDirectoryMoveProgress.wait, LibraryViewModel.performLibraryTransition and 1 more; VO high; both; 3 sites

### Background events (12 messages)

- `libraryViewModel.available` "The library is available.": LibraryViewModel.openLibraryAfterDataDirectoryReturned; VO high; both
- `libraryViewPicker.deletedView` "The view this window showed was deleted. It now shows ….": LibraryView.followDeletedView; VO high; Mac
- `lines.first ?? ""`: PhoneSyncSettingsSection; VO high; iPhone
- `recording.microphoneConnectedAndChosen` "… was connected, so recordings use it.": RecordingWindowModel.refreshDevices; VO; both
- `recording.microphonesConnected.wasChoose` (+1) "… was connected; choose it in the … pop-up to record from it.": RecordingWindowModel.refreshDevices; VO; both
- `recording.recoveredAnnouncement.discard` (+1) "Found a recording from before TextMouth last quit, under …. S…": RecordingWindowModel.refreshRecoveredTakes; VO; both
- `recording.recoveredDiscarded.which` (+1) "Discarded the recording of …, which holds no sound.": RecordingWindowModel.discardRecovered; VO; both
- `sentence`: PhoneImportCopier.rootAppeared; VO low; iPhone
- `sentence.commaJoined` "…, …": PhoneFeedsHub.heard; VO low; iPhone
- `statusSentence`: SyncSettingsSection; VO high; Mac
- `sync.editedText.replaced` "A change made on another device replaced the text of “…”.": LibraryViewModel.reconcileMarkedEditedText, LibraryViewModel.readTextAgain; VO high; both; 2 sites
- `words`: PhoneReopeningAtLaunch.reopen; VO low; iPhone

### Navigation (61 messages)

- `[own].compactMap { $0 } + said.map(\.message)`: PhoneHeadingsSheet.go; VO low; iPhone
- `[PhoneBookmarksWording.jumpAnnouncement(to: bookmark)] + sai`: PhoneBookmarksSheet.go; VO low; iPhone
- `announcement`: ReaderViewModel.announcePendingJump; VO high; both
- `announcement.message, priority: announcement.priority`: PhoneReaderModel.postThroughAnnouncer; VO high; iPhone
- `audioEditor.afterPause` "After a pause of …, at ….": AudioEditorModel.nextPause, AudioEditorModel.previousPause and 1 more; VO; both; 3 sites
- `audioEditor.atEnd` "Already at the end.": AudioEditorModel.skip; VO; both
- `audioEditor.atStart` "Already at the start.": AudioEditorModel.skip; VO; both
- `audioEditor.chapter` "Chapter …: …, at ….": AudioEditorModel.goToChapter; VO; both
- `audioEditor.endOfAudio.withoutTime` (+1) "End of the audio.": AudioEditorModel.playerStopped, AudioEditorModel.goToEnd; VO; both; 2 sites
- `audioEditor.markedIn` "In at ….": AudioEditorModel.markIn; VO; both
- `audioEditor.markedOut` "Out at ….": AudioEditorModel.markOut; VO; both
- `audioEditor.marker` "…, at ….": AudioEditorModel.goToMarker; VO; both
- `audioEditor.noChapterAfter` "No chapter marker after the cursor.": AudioEditorModel.nextChapter; VO; both
- `audioEditor.noChapterBefore` "No chapter marker before the cursor.": AudioEditorModel.previousChapter; VO; both
- `audioEditor.noPauseAfter` "No pause after the cursor.": AudioEditorModel.nextPause, AudioEditorModel.selectToNextPause; VO; both; 2 sites
- `audioEditor.noPauseBefore` "No pause before the cursor.": AudioEditorModel.previousPause, AudioEditorModel.selectToPreviousPause; VO; both; 2 sites
- `audioEditor.selectedAll` "Selected all ….": AudioEditorModel.selectAll; VO; both
- `audioEditor.selectedBeforeFirstChapter` "Selected the … before chapter 1.": AudioEditorModel.selectChapter; VO; both
- `audioEditor.selectedChapter` "Selected chapter …: …, ….": AudioEditorModel.selectChapter; VO; both
- `audioEditor.selectionCleared` "Selection cleared.": AudioEditorModel.clearSelection; VO; both
- `audioEditor.selectionSentence` "Selection from … to …; … long.": AudioEditorModel.speakSelection; VO; both
- `audioEditor.startOfAudio` "Start of the audio.": AudioEditorModel.goToStart; VO; both
- `AudioTimeRange(start: cursor, end: pause.end)`: AudioEditorModel.selectToNextPause; VO; both
- `AudioTimeRange(start: pause.end, end: cursor)`: AudioEditorModel.selectToPreviousPause; VO; both
- `AudioTimeRange(start: pause.start, end: pause.end)`: AudioEditorModel.selectPause; VO; both
- `bookSearch.nothingToGoBackTo` "No previous position to return to.": ReaderViewModel.goBack; VO high; both
- `collection.largeHeading` "Large Archive": LibraryViewModel.askLargeCollection; VO high; both
- `common.library` (+6) "Library": PhoneLibraryView.arrive, LibraryWindowView.announceFolderChange; VO high/VO low; both; 2 sites
- `common.pageValue` "Page …": ReaderViewModel.go; VO high; both
- `common.valuePeriod` "….": ReaderViewModel.goThroughFolder; VO high; both
- `inOrder: said.map(\.message)`: PhoneHeadingsSheet.toggleSkip; VO low; iPhone
- `librarySearch.movedToMatch.alone` (+1) "Moved to the match.": ReaderViewModel.moveToLibrarySearchMatch; VO high; both
- `librarySearch.movedToMatchFoundAgain` "The text changed since the search; moved to the nearest match.": ReaderViewModel.moveToLibrarySearchMatch; VO high; both
- `libraryTransition.feedItemsLeft.more` (+2) "…": LibraryView.moveToFolder; VO high; Mac
- `next.name`: ReaderViewModel.goToNextBookmark; VO high; both
- `nextUnit.playbackMenuAccessibilityLabel(direction: direction`: ReaderViewModel.cyclePlaybackSkipUnit; VO high; both
- `outcome.announcement`: LibraryView.goToView; VO high; Mac
- `previous.name`: ReaderViewModel.goToPreviousBookmark; VO high; both
- `protection.heading` "Unlock “…”": ReaderViewModel.beginUnlocking; VO high; both
- `protection.importHeading` "Add protected books": LibraryViewModel.askForPasswordsBeforeImporting; VO high; Mac
- `readerPage.jumped.numbered` (+7) "Jumped to page ….": ReaderViewModel.goToPage; VO high; both
- `readerPage.onlyOnePage` "This book has only one page.": ReaderViewModel.pageCommandHasPages; VO high; both
- `readerTime.jumped.recording` (+2) "Jumped to … in the recording.": ReaderViewModel.jumpToPercent, ReaderViewModel.jumpToTime; VO high; both; 2 sites
- `readerViewModel.headingAnnouncement` "Heading: …": ReaderViewModel.nextSubheading, ReaderViewModel.previousSubheading and 2 more; VO high; both; 4 sites
- `readerViewModel.nextParagraphAnnouncement` "Next paragraph": ReaderViewModel.nextParagraph; VO high; both
- `readerViewModel.nextSentenceAnnouncement` "Next sentence": ReaderViewModel.nextSentence; VO high; both
- `readerViewModel.previousParagraphAnnouncement` "Previous paragraph": ReaderViewModel.previousParagraph; VO high; both
- `readerViewModel.previousSentenceAnnouncement` "Previous sentence": ReaderViewModel.previousSentence; VO high; both
- `readerViewModel.returnToSavedPosition` "Returned to previous position": ReaderViewModel.returnToSavedPosition; VO high; both
- `readingListReader.noNeighbor.next` (+3) "No next book in the reading list.": ReaderViewModel.goThroughReadingList; VO high; both
- `said.map(\.message)`: PhoneBookmarksSheet.add, PhoneGoToSheet.take; VO low; iPhone; 2 sites
- `Self.sectionCrossingAnnouncement( in: headings, chapterIndex`: ReaderViewModel.announceSectionCrossing; VO high; both
- `shown.changeAnnouncement`: LibraryView.userChangedSort; VO high; Mac
- `shown.heading`: LibraryComparisonModel.finish; VO; both
- `snapshot.title`: PhoneReaderView.arrive; VO low; iPhone
- `sync.announce.movedToPlace` "Moved to the place saved on ….": ReaderViewModel.takeSyncedReadingState; VO high; both
- `to: from + seconds`: AudioEditorModel.skip; VO; both
- `transcriptWords`: ReaderViewModel.moveToLibrarySearchMatch; VO high/VO medium; both; 2 sites
- `unit.playbackMenuAccessibilityLabel()`: ReaderViewModel.setSharedPlaybackSkipUnit; VO high; both
- `unit.playbackMenuAccessibilityLabel(direction: .backward)`: ReaderViewModel.setPlaybackSkipUnit; VO high; both
- `unit.playbackMenuAccessibilityLabel(direction: .forward)`: ReaderViewModel.setPlaybackSkipUnit; VO high; both

### Playback (35 messages)

- `[words], thenRun: { model.playScreenBookUnlessUnderWay() }`: MagicTapWindow.motionEnded; VO low; iPhone
- `audioEditor.paused` "Paused at ….": AudioEditorModel.togglePlay; VO; both
- `audioEditor.playingFromStart` "Playing from the start.": AudioEditorModel.togglePlay; VO; both
- `audioEditor.punchInStarting.insert` (+1) "Recording to insert at …, from …, after the beep. Punch In or…": AudioEditorModel.startPunchIn; VO; both
- `audioEditor.stopped` "Stopped. Back at ….": AudioEditorModel.stop; VO; both
- `audioSpeed.spokenLabel` "… times speed": ReaderViewModel.setAudioSpeed; VO high; both
- `bookSettings.resetDone` "Using global voice, speed, and pitch settings": ReaderViewModel.resetToGlobalSettings; VO high; both
- `common.countWordsPerMinute` "… words per minute": ReaderViewModel.adjustSpeed; VO high; both
- `endOfBook.finished` (+1) "Finished: …": ReaderViewModel.goOnPastThisBook, ReaderViewModel.saySleepTimerKeepsNextBookFromStarting and 2 more; VO/VO high; both; 6 sites
- `endOfBook.nextEpisodeDownloadCancelled` "Download cancelled, so playback stopped.": ReaderViewModel.announceDownloadCancelled; VO high; both
- `endOfBook.restarting` "Restarting: …": ReaderViewModel.playFromTheEnd, ReaderViewModel.handleEndOfBook; VO high; both; 2 sites
- `endOfBook.starting` "Starting: …": ReaderViewModel.announceMove, ReaderViewModel.handOverToNextBook; VO high; both; 2 sites
- `endOfBook.startingAgain` "Starting again: …": ReaderViewModel.playFromTheEnd; VO high; both
- `endOfBook.stillStarting` "Still starting: …": ReaderViewModel.playGoesToTheHandOver; VO high; both
- `folderNavigation.nextEpisodeCancelled` (+7) "Download of the next episode cancelled.": ReaderViewModel.announceDownloadCancelled; VO high; both
- `inOrder: said.map(\.message)`: PhoneVoiceSheet.sayAfterwards; VO low; iPhone
- `readerViewModel.restartLastSleepTimer.reset` "Timer reset.": ReaderViewModel.restartOrStartLastSleepTimer; VO high; both
- `readerViewModel.restartLastSleepTimer.restarted` "Timer restarted: ….": ReaderViewModel.restartOrStartLastSleepTimer; VO high; both
- `readerViewModel.sleepTimerStoppedHeadingEnd` "Sleep timer expired at the end of the heading. Playback paused.": ReaderViewModel.stopForSleepTimerAtChapterEnd, ReaderViewModel.endSleepTimerAtHeadingEnd; VO high/VO medium; both; 3 sites
- `recording.paused` "Paused.": RecordingWindowModel.togglePause; VO; both
- `recording.pausedReaders` "Paused … books that were playing.": RecordingWindowController.show; VO low; iPhone
- `said.map(\.message)`: PhoneVoiceSheet.keepForAfterChoosing; VO low; iPhone
- `saying: nil`: AudioEditorModel.stopPunchIn, AudioEditorModel.recorderChanged; VO; both; 2 sites
- `sentence.pair` (+1) "… …": RecordingWindowModel.record, RecordingWindowModel.togglePause; VO; both; 2 sites
- `sleepTimerExpiredAnnouncement`: ReaderViewModel.sleepTimerRanOut; VO high; both
- `sleepTimerExpiredAnnouncement, priority: .high`: ReaderViewModel.sleepTimerRanOut; VO high; both
- `sleepTimerHandOver.fadeEndedByTheMove` "Sleep timer cancelled, because you moved to another book whil…": ReaderViewModel.announceTimerFadeEndedIfNeeded; VO medium; both
- `sleepTimerService.milestoneAnnouncement.minutes` (+1) "Sleep timer: … minutes remaining": SleepTimerService.announceIfMilestone; VO medium; both
- `sleepTimerView.announcement.minutes` (+1) "Timer set for … minutes.": PhoneSleepTimerSheet.set, SleepTimerView.setNewTimer; VO high/VO low; both; 3 sites
- `sleepTimerView.cancelledAnnouncement` "Sleep timer cancelled.": PhoneSleepTimerSheet.cancel, SleepTimerView; VO high/VO low; both; 2 sites
- `sleepTimerView.resetAnnouncement` "Timer reset: ….": PhoneSleepTimerSheet.reset, SleepTimerView; VO high/VO low; both; 3 sites
- `voiceAndSpeed.audioSpeedReset` (+1) "Audio speed reset to …": ReaderViewModel.resetToGlobalSettings; VO high; both
- `voiceAndSpeed.defaultAudioSpeed` (+2) "Default audio speed: …": ReaderViewModel.saveSettingsToGlobal; VO high; both
- `voiceAndSpeed.pitchAnnouncement` "Pitch …": ReaderViewModel.adjustPitch; VO high; both
- `voiceAndSpeed.voiceChanged` "Voice changed to …": ReaderViewModel.setLocalVoice; VO high; both

### Information (19 messages)

- `audioEdit.duration.unknownLengthTitle` (+1) "Unknown Length": AudioEditorModel.goToTime; VO; both
- `common.countBooks` "… books": PhoneLibraryView.searched; VO low; iPhone
- `duplicateFinder.scanResult.duplicates` (+1) "No duplicates found with the selected criteria": DuplicateFinderWording.announceScanResult; VO high; Mac
- `feed.noPodcastsFound` (+1) "No podcasts were found for “…”. Try other words, or type the…": AddFeedModel.search; VO; Mac
- `feeds.downloads.spokenProgress()`: LibraryViewModel.speakDownloadProgress; VO high; both
- `importProgress.spokenStatus(whileImporting: isImporting)`: LibraryViewModel.speakImportProgress; VO high; both
- `libraryInfo.*` "a book's brief or full summary": ReaderViewModel.speakInfo, LibraryInfoSpeaker.press; TextMouth voice/VO high; both; 2 sites; no sounds; speaks over a playing book
- `librarySearch.listedAll.listing` (+1) "Listing … matches in …": LibrarySearchModel.finishShowAll; VO; both
- `pageLine`: DuplicateFinderView.turnPage; VO high; Mac
- `readerViewModel.speakWhereAmISummary` "No book is loaded.": ReaderViewModel.speakWhereAmISummary; TextMouth voice; both; start and end sounds; pauses the book
- `recording.levelAnnouncement.idle` (+2) "… not recording": PhoneRecordSheet, RecordingWindowModel.tick; VO/VO low; both; 2 sites
- `report, from: hostWindow`: LibraryWindowView; VO high; Mac
- `said`: PhoneLibraryView.sheetClosed, PhoneLibraryView.remove; VO low; iPhone; 2 sites
- `said.map(\.message)`: PhoneSearchSheet.go; VO low; iPhone
- `shortcutsSettings.trialResult.doublePress` (+4) "Double press.": KeyboardShortcutsSettingsView.tryDoublePress; VO high; Mac
- `status.text`: BookSearchModel.publish, LibrarySearchModel.stopSearch and 2 more; VO; both; 4 sites
- `statusSentence`: AudioEditorModel.whereAmI; VO; both
- `transcription.broughtTranscriptNotUsed.replacing` (+2) "Replacing kept the existing copy's transcript.": LibraryViewModel.finishReplacing; VO medium; both
- `whereAmI.*` "the reading position's brief or full summary": ReaderViewModel.speakWhereAmISummary; TextMouth voice; both; start and end sounds; pauses the book

### Hints (5 messages)

- `feed.choosePrompt` "That page names … feeds. Choose one, then Subscribe.": AddFeedModel.subscribe; VO; Mac
- `phoneExport.canCloseNow` "You can close this. The export goes on.": PhoneExportSheet.progressMoved; VO low; iPhone
- `shortcutsSettings.tryDoublePressPrompt` "Press a key twice.": KeyboardShortcutsSettingsView.tryDoublePress; VO high; Mac
- `suggestion`: BrailleCodeChoiceModel.announceSuggestionOnce; VO high; both
- `Wording.instructionsFull`: PictureSettingsRows; VO high; Mac
