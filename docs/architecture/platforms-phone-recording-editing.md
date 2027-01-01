# Recording and the audio editor on the iPhone
<!-- id: phone-recording-editing; keys: FR53, iPhone recording, iPhone audio editor, PhoneRecordSheet, PhoneAudioEditorHub; src: TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift, TextMouth/Phone/PhoneAudioEditorHub.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).
The iPhone runs the Mac's recorder model and audio editor model ([Recordings](state/recordings.md), [Audio edits](state/audio-edits.md)) and the Mac's words; FR53's phases R1 and R2 (recording) and E1 to E3 (editing) add the iPhone's screens, backend, and policies over them.
What a person reads is in [Recording from a microphone](../user/recording.md#on-the-iphone) and [Editing audio](../user/editing-audio.md#on-the-iphone).
Nothing in either has run on a phone: the sources' own notes list what the hand check must settle.

## The recorder
<!-- id: phone-recording-screen; keys: RecordingWindowController, PhoneRecordingScreen, PhoneRecordSheet, PhoneRecordingPresentations, heldSaver, PhoneScreenSleep, magic tap, RecordingCloseQuestion; src: TextMouth/Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift, TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift, TextMouth/Platform/iOS/App/PhoneRecordingPresentations.swift, TextMouth/Views/Recording/RecordingCloseQuestion.swift -->

- `RecordingWindowController` keeps the Mac's name, so shared code names one type; on the iPhone it publishes a `PhoneRecordingScreen`, which the root presents as a sheet (`PhoneRecordingPresentations`) over the Mac's `RecordingWindowModel`.
  New Recording… in the Add to Library sheet only calls `requestNewRecording(inFolder:)`; `showRequested()` opens the screen once that sheet has closed, as Add Feed… does.
- While a screen is open the controller pauses every book, holds the audio session for recording (`PhoneAudioSession.beginRecordingHold()`) and the screen awake (`PhoneScreenSleep`), and gives both back in `screenClosed()`.
  Its saver is held by the life cycle (`heldSaver`), so a save goes on in the background.
- The recorder's [opening control](state/voiceover-landing.md#where-voiceover-lands) is Microphone, or the first recovered take when the app opens the recorder for recovery.
  Closing either choice list returns to Microphone or Save in, whichever opened it.
- `PhoneRecordSheet.primary(in:device:canRecord:)` gives the first button's title and hint in each state, and the action whose keys do the same then, which end the hint (B200).
- `PhoneRecordSheet` draws the model and redraws once a second at most; only the drawn level meter follows the recorder's ten readings a second.
  `RecordingWindowModel` counts captured seconds across pauses for optional level readings.
  `PhoneLevelAnnouncer` checks every output before posting and limits outstanding speech.
  A skipped level leaves a caption and is reported after capture pauses or ends.
  A route change after posting cannot retract queued speech, and Bluetooth or USB speakers can look like headphones.
  `CloseQuestion` moved to `RecordingCloseQuestion.swift`, shared with the Mac's window.
- The magic tap reaches `performMagicTap()`, which does `recordOrTogglePause()`; it returns false with no screen, and the tap plays the book.
- At the first launch, `lookForRecoveredTakes()` opens the screen on `RecordingTakeFiles.readLeftBehind()`, and withdraws it if the root can't present it in `launchOfferPatience`.

## The backend and the system's events
<!-- id: phone-recording-backend; keys: AudioEngineRecordingBackend, RecordingTakeWriter, RecordingAudioSource, PhoneRecordingEventPolicy, PhoneRecordingInputCatalog, minimumFreeDiskSpace, pauseForSystem; src: TextMouth/Services/AudioEngineRecordingBackend.swift, TextMouth/Services/RecordingCaptureBackend.swift, TextMouth/Phone/PhoneRecordingAudioSource.swift, TextMouth/Platform/iOS/Services/PhoneRecordingAudioSource+System.swift, TextMouth/Phone/PhoneRecordingEventPolicy.swift, TextMouth/Phone/PhoneRecordingInputCatalog.swift, TextMouth/Phone/PhoneRecordingInputs.swift, TextMouth/Platform/iOS/Services/PhoneRecordingInputCatalog+Session.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

- `RecordingService.system()` makes the iPhone's recorder over `AudioEngineRecordingBackend`, an actor: iOS has no `AVCaptureAudioFileOutput`.
  It takes buffers from a `RecordingAudioSource`: an audio engine's input on the phone, and a test's own buffers in tests, so no test opens a microphone.
  `RecordingTakeWriter` writes them into the take's CAF file as 16-bit mono PCM, mixing channels and converting a changed sample rate, and measures the time and levels.
- The writer reads the volume's free space every few buffers and ends the take, kept, below `minimumFreeDiskSpace`, 200 MB where the Mac's `CaptureSessionRecordingBackend` uses 512 MB.
- Pause stops the source, so the microphone is closed while paused; `RecordingService.resume()` now returns whether capture started, and `recoverCapture()` starts a take's capture again after a hardware change.
- `PhoneRecordingInputCatalog` takes the Mac's `SystemRecordingInputCatalog` name on the iPhone (that class is `#if os(macOS)`), listing the audio session's inputs, which iOS gives only while the session's category records, hence the hold; `PhoneRecordingInputs` names a call-quality headset.
- `PhoneRecordingEventPolicy.response(to:take:microphoneIsAvailable:)` decides what each `PhoneAudioEvent` does to a take and is plain, so the Mac's tests cover it; the controller's `heard(_:)` carries it out through the model's `pauseForSystem`, `recoverCapture`, and the interruption methods.
  A call pauses and keeps a take, and only the listener resumes it.
- Why a take is paused is said by `RecordingWindowModel.saysWhyPaused(_:alreadySaid:appIsActive:)`, once per pause and only while TextMouth is active.
  `interruptionEnded()` asks it when an interruption ends (`appIsActive` is `PlatformApplication.isActive`), and `returnedToApp()` when the controller hears the app become active, for another app's playing, which iOS never reports as ended.

## Markers and chapters
<!-- id: phone-recording-markers; keys: addMarker, writeMarkers, markers file, chapteredEncodingURL, ChapterTrackWriter, Marker 1; src: TextMouth/Services/RecordingService.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Services/RecordingEncoder.swift -->

- `RecordingService.addMarker()` appends the take's time in seconds.
  `RecordingTakeFiles.writeMarkers` keeps the list whole, atomically, in a `.markers` JSON file beside the take, so a take left behind keeps them (`RecoveredTake.markers`, those past its end dropped).
  `RecordingTakeFiles.remove` of a take removes its markers file, and of an encoding does not, since Save Again may need them.
- A save's `RecordingEncoder.addChapters` writes them as chapters through `ChapterTrackWriter` into `chapteredEncodingURL`, which then replaces the encoding.
  The chapters are named "Marker 1", "Marker 2" by `AudioEditorWording.markerName`; a failure is a log line (`RECORDING_CHAPTERS_NOT_WRITTEN`) that leaves the encoding as it was.
- Both apps' windows have the Add Marker button (FR60), after Stop.
  `RecordingWindowModel.addMarker()` calls the service's and says `RecordingWording.markerAdded`, the editor's sentence; `canAddMarker` is true while a take is under way.
  Both apps use `ShortcutAction.recordingAddMarker` ("New Recording: Add Marker", Command-K, scope `.recording`), and the hint names the key in force: the Mac's through `RecordingWording.addMarkerHint(key:)`, the iPhone's through `View.accessibilityHint(_:naming:)`.
  Both apps save through `RecordingWindowModel.librarySaver`, which calls `addChapters` (the iPhone wraps it in `heldSaver`), so the Mac's markers become the same chapters.

## The editor's way in
<!-- id: phone-editor-opening; keys: AudioEditorOpening, AudioEditorWindowing, AudioEditorLauncher.Services.phone, AudioEditorTracks, closeReader, PhoneAudioEditorPresentations; src: TextMouth/Views/AudioEditor/AudioEditorOpening.swift, TextMouth/Services/AudioEditing/AudioEditorTracks.swift, TextMouth/Platform/iOS/Views/AudioEditor/AudioEditorLauncher+iOS.swift, TextMouth/Platform/iOS/Views/AudioEditor/AudioEditorWindowController+iOS.swift, TextMouth/Platform/iOS/App/PhoneAudioEditorPresentations.swift -->

- `AudioEditorLauncher.open` and its `Services` moved into `AudioEditorOpening.swift`, shared by both apps: the same steps (refusals, the track question, closing the reader, the edit session, presenting).
  Each app's questions, reader, and window are in its own `Services`; the iPhone's is `Services.phone(_:)`.
  `AudioEditorTracks.of` reads a book's tracks for the Mac and the iPhone alike.
- On the iPhone `PhoneAudioEditorHub` is the launcher's "windows" (`AudioEditorWindowing`): one editor at a time, the track question's sheet, and the Start Over alert, which the root presents (`PhoneAudioEditorPresentations`).
  `present` pauses the playing book and loads the preview; the reader the launcher closed is not opened again.
- The reader's Book Actions menu reaches the launcher through `PhoneBookActionCommand` (FR61), whose `isOffered(for:)` reuses `LibraryAudioCommand.isAudioEditable`, and `PhoneReaderView.perform(_:in:)` calls `AudioEditorLauncher.edit`.
  `hub.closeReader` is `PhoneAppModel.closeReader(ofBook:)`: it leaves the reader's screen first (`PhoneRoute.leavingReader`), then closes the book, so the editor closes onto the Library whichever way it was opened.
- `AudioEditorWindowController` on iOS is a stand-in that holds nothing: edits are in the book's history as they are made, and an iPhone app is never asked to quit.

## The editor's screen
<!-- id: phone-editor-screen; keys: PhoneAudioEditorView, PhoneAudioEditorControls, PhoneAudioEditorRotor, PhoneAudioEditorStep, PhoneControl, PhonePunchInCue, AudioEditorExportDestination; src: TextMouth/Phone/PhoneAudioEditor.swift, TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouth/Platform/iOS/Views/AudioEditor/PhoneAudioEditorView.swift, TextMouth/Platform/iOS/Services/PhonePunchInCue.swift, TextMouth/Views/AudioEditor/AudioEditorFileSheets.swift -->

- `PhoneAudioEditor.swift` holds, as plain values the Mac's tests check: the step (`PhoneAudioEditorStep`), what VoiceOver reads of the time display and the step (`PhoneAudioEditorControls`), the rotors (`PhoneAudioEditorRotor`), the button groups, and a hardware keyboard's keys.
  `PhoneAudioEditorView` asks for the time display when the editor opens and when one of its sheets closes.
  The sheet itself follows [the opening rules](state/voiceover-landing.md#where-voiceover-lands).
  The time display and the step are the reader's `PhoneControl`, whose words are computed when VoiceOver asks.
  Its title follows a change of text size on the open screen: `PhoneControlButton` registers for the content size trait and redraws the title in the new headline font and lays out again, since a button whose bounds stay the same does not (B41).
  Every command is the Mac's `AudioEditorModel.perform`, and the hub's `perform(_:)` adds only what Punch In needs: pausing a book and holding the audio session for recording.
- `PhoneAudioEditorPlayer` asks the audio session whether audio may start before each play.
  The hub pauses the editor's audio as the app leaves the foreground and on an interruption.
  It ends a punch-in the system interrupts (`heard(_:)`, by `PhoneRecordingEventPolicy`, with no Resume).
- `PhonePunchInCue` waits for VoiceOver to finish the sentence before the take and sounds a tone of the app's own.
- A save or an export begins a continued processing task through `PhoneExportTasking`, with the app held running meanwhile (`beginHold`).
  The task ends as successful only once the file is written (`AudioEditorProgress.succeeded`, B464).
  An expiry that arrives late never stops the next save, since it names its own task (B465).
  The export sheet asks for a folder with the system's picker and writes a new file named by `AudioEditorExportDestination`.
- `closedBooks` tells the Library which book's editor closed, once its screen is gone, so VoiceOver's focus returns to that row.
