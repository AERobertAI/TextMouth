# Spoken messages in categories: research and design (FR75)

Research agent `speechmsg`, December 3, 2026, on main at 468180227 (version 0.6.5).
The user asked whether TextMouth can tell that VoiceOver is on and that its speech is muted, and asked for every message TextMouth speaks to be sorted into categories, each with its own verbosity, sounds, and voice, framed by sounds as Where Am I is, pausing a playing book when needed, and spoken by VoiceOver when it is on and unmuted (FR75).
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
- **The end of an announcement: yes, for the app's own.** `UIAccessibility.announcementDidFinishNotification` carries the words (`announcementStringValueUserInfoKey`) and `announcementWasSuccessfulUserInfoKey`: "an NSNumber representing whether VoiceOver successfully outputted the announcement" (`UIAccessibilityConstants.h`).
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
  In TextMouth, open a book and add a bookmark (an announcement).
  Does the braille display show "Bookmark added" (or the line TextMouth uses)?
  Then turn Mute speech off.
  Repeat with the volume lowered to nothing instead of Mute speech.
- **B. The finish flag while muted (iPhone).** This needs phase 0's logging build: with speech muted (three-finger double-tap), add a bookmark, unmute, and send the debug log's announcement lines.
- **C. VoiceOver's voice while muted (Mac and iPhone).** This needs phase 1's setting: choose "TextMouth, in VoiceOver's voice", mute VoiceOver's speech, and ask Where Am I: are the words heard?
  Repeat with VoiceOver's volume lowered to nothing.

## 2. The messages today

(Drafting: the counts and the shape of today's code; the full table is the appendix.)

## 3. Categories

(Drafting.)

## 4. Each category's settings

(Drafting.)

## 5. One path for every message

(Drafting.)

## 6. Phases

(Drafting.)

## 7. Questions for the user

(Drafting.)

## Sources

- Apple, macOS 27.2 SDK headers: `AppKit.framework/Headers/NSAccessibility.h` (`voiceOverEnabled`), `NSAccessibilityConstants.h` (`NSAccessibilityAnnouncementRequestedNotification`, `NSAccessibilityPriorityKey`, `NSAccessibilityPriorityLevel`), `Accessibility.framework` (`AXSettings.h`, `AXRequest.h`, the Swift interface's `AccessibilityNotification`), `AVFAudio.framework/Headers/AVSpeechSynthesis.h`.
- Apple, iOS 27.2 SDK headers: `UIKit.framework/Headers/UIAccessibility.h` (`UIAccessibilityIsVoiceOverRunning`, `UIAccessibilityVoiceOverStatusDidChangeNotification`), `UIAccessibilityConstants.h` (`UIAccessibilityAnnouncementDidFinishNotification`, `UIAccessibilityAnnouncementKeyWasSuccessful`, the priorities).
- Apple, [View Controller Programming Guide for iOS: Supporting Accessibility](https://developer.apple.com/library/prerelease/ios/featuredarticles/ViewControllerPGforiPhoneOS/SupportingAccessibility.html) (the finish notification in Books, Listing 6-2).
- Apple, [Pause or mute VoiceOver](https://support.apple.com/en-ca/guide/voiceover-guide/mchlp2707/web).
- Apple, [Braille Layout tab in VoiceOver Utility](https://support.apple.com/guide/voiceover/cpvoubralayout/mac).
- Apple, [Review VoiceOver announcements on braille displays](https://support.apple.com/en-ca/guide/voiceover-guide/vo15621/web).
- Apple, [Verbosity Announcements tab in VoiceOver Utility](https://support.apple.com/en-au/guide/voiceover/cpvouverbann/10/mac/27).
- Apple, [Use a braille display with VoiceOver on iPhone](https://support.apple.com/guide/iphone/iph73b8c43/ios) (Braille Alert Messages, Sound Curtain).
- Apple, [Common braille commands for VoiceOver](https://support.apple.com/en-asia/118665) (Toggle mute).
- Apple, [WWDC23 session 10036, Build accessible apps with SwiftUI and UIKit](https://developer.apple.com/videos/play/wwdc2023/10036/) (announcement priorities).
- Apple Developer Forums, [How to detect VoiceOver status changes in Mac app](https://developer.apple.com/forums/thread/128600) (KVO on `voiceOverEnabled`).
