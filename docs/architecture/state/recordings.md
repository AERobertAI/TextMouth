# Recordings
<!-- id: recordings; keys: audio recording, Record window, microphone; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## A take being recorded
<!-- id: take-being-recorded; keys: Record window, microphone permission, AVCaptureSession, RecordingLevels, level meter, punch-in, audio recorder, microphone capture; src: TextMouth/Services/RecordingService.swift, TextMouth/Services/RecordingCaptureBackend.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Services/AudioInputPermission.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWindowView.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/ViewModels/AudioEditorModel+PunchIn.swift -->

A take being recorded (FR04).

- Owner: RecordingService, on the main actor, one for each Record window and each audio editor window, recording one take at a time.
  Its capture backend, CaptureSessionRecordingBackend, owns the AVCaptureSession, the microphone's input, and the AVCaptureAudioFileOutput, which writes the take into a CAF file in this Mac's Recordings folder (MachineLocalPaths.recordings), named for when it started.
  The file is 16-bit PCM, one channel, at the microphone's own sample rate, or, should capture refuse that, in the microphone's own PCM format (RECORDING_FORMAT_FALLBACK).
  A CAF file stays readable when a crash cuts the recording off.
- Who may write it: RecordingWindowModel, through start, pause, resume, stop, discard, and reset, and an audio editor's punch-in (AudioEditorModel+PunchIn), which plays a count-in before capture begins and keeps the take as an edit.
  AudioInputPermission.ensureAccess() runs first, so a refusal records nothing.
  A capture event belongs to the file named at start, even if it arrives before the backend returns.
  Stop and the editor's `finishPunchIn` wait for the same `interruptedStop`.
  After a failed start, `measureAndRemoveEmptyTake` keeps readable sound and any nonempty file it cannot open.
- How others observe it: the service publishes its state (idle, starting, recording, paused, stopping, finished with its take, or failed with why and the take, if any), the time recorded, pauses left out, and the levels, read every tenth of a second while a take is under way.
  The window shows them once a second.
  On the iPhone the recorder is an audio engine's with a 200 MB floor, and a call or a lost microphone pauses the take (see [Recording and the audio editor on the iPhone](../platforms-phone-recording-editing.md)).
  On the Mac, a lost microphone, a disk with less than 512 MB free (minimumFreeDiskSpace), or a failed capture arrives as a RecordingCaptureEvent: the take ends, kept, and the window says why and saves it.
  RecordingWording words everything the window shows and speaks, its buttons' hints naming their keys in force (the keyboard shortcuts, in [Preferences: keyboard shortcuts](preferences-shortcuts.md)).
  On the Mac, `WindowCloseKey` sends Escape through the window's normal close request, so `windowShouldClose` still asks about a take, and keeps Escape from the shortcuts.
  To quit, `AppDelegate` calls `RecordingWindowController.holdQuit` after the data-directory move and before the audio editors.
  While the window holds a take (recording, paused, starting, or unsaved), the quit is cancelled and the window, brought forward, asks its close question (CloseQuestion, CloseAnswer); carryOut does the answer (stopAndSave or discard) before TextMouth asks to quit again.
  A question already on screen answers the quit too, a save that fails keeps TextMouth open, and a start or save under way is waited out (settle).
  Tests hand in askQuestion and bringForward.

## A take's markers
<!-- id: recording-take-markers; keys: .markers, Add Marker, writeMarkers, appendMarker, markerWrite, ChapterTrackWriter; src: TextMouth/Services/RecordingService.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/ChapterTrackWriter.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

`RecordingService.addMarker()` reads the time from capture.
The first marker needs some recorded sound and gets the number 1.
Pressing Add Marker again repeats the number until the time advances.
Each new marker waits for the preceding write off the main actor, and finishing the take waits for the final write.

The `.markers` file beside the CAF holds one time in seconds per line.
`RecordingTakeFiles.appendMarker` checks the previous length before appending and refuses a file with another hard link.
Reads and appends refuse symbolic links.
The first write and a repair after a failed append replace the file atomically.
Recovery reads complete lines, ignoring an unfinished line, and still reads the older JSON arrays.
`RecoveredTake.take` leaves out times at or beyond the end of the audio.

`RecordingEncoder.addChapters` gives `ChapterTrackWriter` the distinct times inside the recording, named "Marker 1", "Marker 2", and so on.
The book's title heads the sound before the first marker.
Only a copy whose marker chapters read back with the expected titles and times replaces the encoding.

## Takes left behind
<!-- id: takes-left-behind; keys: crash recovery, recovered takes, Recordings folder, Save as Audiobook, orphaned take, leftover take; src: TextMouth/Services/RecordingTake.swift, TextMouth/Services/RecordingService.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/Views/Recording/RecordingWindowView.swift, TextMouth/Views/Recording/RecordingWording.swift -->

Takes left behind (FR04): takes in this Mac's Recordings folder that no window holds, as a crash, a forced quit, or a save that failed after its window closed leaves them.

- Owner: the folder itself.
  RecordingTakeFiles.leftovers lists regular CAF files, oldest first, as RecoveredTake values, each with its start, read from its name, and its length, read from the file (readLeftovers, off the main thread).
  The window excludes held files after the scan so a take that started meanwhile stays out of recovery.
  A take is held:
  - while any live recorder has it, starting, under way, or ended and not yet handed on (RecordingService.takesInUse, a weak list of every recorder, the Record window's and each audio editor's),
  - or while the Record window saves it or keeps it to save again (RecordingWindowModel.ownedTakes).
  An editor holds a punch-in until the edit takes its copy, releasing the original to recovery if that fails.
  `RecordingWindowModel.savesInProgress` keeps a new window from offering a file while its predecessor waits for a duplicate decision.
- Who may write it: the Record window, which saves one through Stop's save, titled for when it was recorded, or discards it with any encoding beside it, only while nothing records, starts, or is being saved, and no take waits to be saved again (canHandleRecoveredTakes).
  Cleanup unlinks individual files, so a folder at one of their names stays intact.
  A take that cannot be removed keeps its markers.
- How others observe it: the window lists them whenever it opens, saying once how many.
  RecordingWindowController looks once, as the first Library window attaches the library, and opens the window on them, VoiceOver on the first one's Save as Audiobook (RECORDING_TAKES_RECOVERED; never in a test host).
  A recovered take's origin.json names no microphone, since its file doesn't say which recorded it.

## Microphones and the chosen one
<!-- id: microphones-chosen-one; keys: Microphone pop-up, input device, RecordingInputCatalog, AVCaptureDevice, default input, recordingInputDeviceID; src: TextMouth/Services/RecordingInputDevices.swift, TextMouth/Services/RecordingPreferences.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Base/StoredPreference.swift, TextMouth/ViewModels/AudioEditorModel+PunchIn.swift -->

Microphones, and which one records.

- Owner: SystemRecordingInputCatalog, which lists the microphones (an AVCaptureDevice.DiscoverySession of microphones and external devices, less the virtual and aggregate devices, which carry other apps' sound) and hears them connect and disconnect.
  And RecordingInputChoice, which owns recordingInputDeviceID through StoredPreference and resolves it: the remembered microphone when it is connected, otherwise macOS's default input, never written in its place, so the remembered one is used again once it is back.
  Microphones of the same name are numbered (distinctlyNamed).
- Who may write it: RecordingWindowModel.chooseDevice, from the Microphone pop-up, AudioEditorModel.chooseMicrophone(_:), from the editor's Microphone for Punch In, and config.json.
- How others observe it: the Record window lists the microphones and says when it falls back to another.
  While nothing records, it also says when one connects: that recordings now use it, the remembered one or the first at all, or that others are in the pop-up (refreshDevices(announcingChanges:)).
  During a take the list still follows changes, and `RecordingWindowModel.selectedInput` keeps the name and number to announce if that microphone disconnects.
  The recorder and the editor resolve the remembered choice again when the take ends, leaving the preference untouched.

## A saved recording
<!-- id: saved-recording; keys: Save Again, Open in Reader, Stop and save, M4A, AAC, original take, recording import; src: TextMouth/ViewModels/LibraryViewModel+Recording.swift, TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Services/FileImportService+Recording.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Services/AudioEditing/AudioOriginalSweep.swift, TextMouth/Models/AudioOriginalPolicy.swift -->

A saved recording.

- Owner: the library, as for any import.
  RecordingWindowModel.librarySaver has RecordingEncoder write the take as an M4A beside it (AAC, one channel, at the highest bit rate up to 64 kbit/s the encoder accepts at the take's sample rate, the title tagged).
  `RecordingEncoder.measure` compares the file with the take before the chapters are added.
  One that is shorter by more than `ImportAudioConverter.soundLengthError`, or whose take can't be measured, keeps the take in the package whatever the policy, and VoiceOver says so (`SavedRecording.lacksSound`, B270).
  If writing [chapters](#a-takes-markers) fails or the encoding ends before a marker, the save sets `SavedRecording.lacksMarkers`.
  In that case `RecordingTakeFiles.ensureMarkers` checks the list on disk before import and repairs it if necessary.
  A failed repair leaves the take and its markers in memory for Save Again.
  Then LibraryViewModel.saveRecording runs FileImportService.importRecording on the import queue, as storage work:
  - the package is staged and published with one rename, holding:
    - the M4A,
    - original-take.caf when the original policy keeps one (see [The originals and the original policy](audio-edits.md)),
    - and origin.json (a recording's origin record, in [Recording origin record](package-records-places-and-files.md)),
  - and the book, whose author is Unknown, is added as any import's book is.
- Who may write it: the Record window, on Stop, on Save Again, when a take ends on its own, and on a take left behind's Save as Audiobook (takes left behind, above).
- How others observe it: the window announces the saved book and offers Open in Reader.
  `RecordingWindowModel.questionLibrary` keeps a duplicate's answer tied to the saving library.
  A successful save, including Keep Both or Replace Existing, removes the take and its marker file only if the audiobook has all its markers.
  Otherwise the window announces the missing markers and lists the take under Recovered recordings.
  Cancel or a failed save keeps it.
  Each save writes a RECORDING_SAVED line and starts a sweep of the originals (AudioOriginalSweep).
