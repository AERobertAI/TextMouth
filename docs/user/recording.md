# Recording from a microphone
<!-- id: new-recording-window; keys: audio recorder, voice memo, mic, dictation, capture; src: TextMouth/Views/Recording/RecordingWindowView.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift -->

Part of [TextMouth's documentation](../../README.md).

File menu, New Recording… (Option-Command-N), also in the Library menu, opens the New Recording window, which records from a microphone into a new audiobook in your library.
One such window is open at a time, and the command brings it forward.
VoiceOver starts on its Microphone pop-up, Tab reaches every control, and each control's label, value, and hint say in speech and braille what the screen shows.

## Choosing what to record
<!-- id: new-recording-choosing; keys: input device, mic, source, title, folder; src: TextMouth/Services/RecordingInputDevices.swift, TextMouth/Services/RecordingPreferences.swift, TextMouth/Views/Recording/RecordingWording.swift -->

### The microphone list
<!-- id: new-recording-microphone-list; keys: input device, USB, AirPods, aggregate device, virtual device; src: TextMouth/Services/RecordingInputDevices.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Microphone lists the microphones connected to this Mac by name: its own, AirPods or other headphones, or an external one.
Two of the same name are numbered, as in "USB Microphone (2)".
Virtual and aggregate devices, which carry other apps' sound, aren't listed, so TextMouth can't record other apps.
The list follows microphones as they connect and disconnect, even while recording, though the choice can't change while a recording is under way.

### The remembered microphone
<!-- id: new-recording-remembered-microphone; keys: RecordingInputChoice, system input, punch-in, disconnected, reconnected; src: TextMouth/Services/RecordingPreferences.swift, TextMouth/Services/RecordingInputDevices.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

TextMouth remembers its own choice of microphone, which the audio editor's punch-ins use too, and leaves the input macOS uses for everything else alone.
When the remembered microphone isn't connected, recordings use the system's input, and the window says so as it opens, as in "The microphone TextMouth used last isn't connected, so recordings use MacBook Pro Microphone.".
If it disconnects during a recording, TextMouth chooses an available microphone for the next recording and remembers your choice for when it comes back.
While nothing is recording, the window says when the microphone in use disconnects, and which one recordings use now.
When one connects that recordings now use, the remembered one coming back or the first connected at all, as in "AirPods Pro was connected, so recordings use it."
And when others connect, as in "USB Microphone was connected; choose it in the Microphone pop-up to record from it."

### Title and folder
<!-- id: new-recording-title-folder; keys: default title, timestamp, Save in, destination folder; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Title starts as "Recording" followed by the date and time, as in "Recording YYYY-MM-DD HH:MM", the year, month, day, hour, and minute.
Save in chooses the library folder, the top of the library, Library, by default.

## Recording
<!-- id: new-recording-record-controls; keys: record button, start recording, microphone permission; src: TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Services/RecordingService.swift, TextMouth/Views/Recording/RecordingWording.swift -->

### Record, Pause, and Stop
<!-- id: new-recording-record-pause-stop; keys: Command-R, Command-P, Command-Period, Command-K, Add Marker, Privacy & Security, microphone access, shortcuts; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Services/RecordingService.swift -->

Record (Command-R), Pause or Resume (Command-P), Stop (Command-Period), and Add Marker (Command-K), unless you give them other keys in the Shortcuts tab of Settings, under New Recording.
The window has no menu of its own, so the keys work only while it is the front window.
Each button's hint names its key in force, in words, as in "Starts recording from AirPods Pro.
Shortcut: Command + R.", and names none while the button has no key.
The first recording asks macOS's permission to use the microphone, once.
After a no, the window says where to change it, System Settings, Privacy & Security, Microphone, offers Open Privacy Settings, and records nothing.

### Adding markers
<!-- id: new-recording-adding-markers; keys: Add Marker, Command-K, Marker 1, chapters, paused; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Services/RecordingService.swift, TextMouth/Services/RecordingEncoder.swift -->

On the Mac and iPhone, press Add Marker while recording or paused to start a chapter at that point.
You hear its number and time, as in "Marker 2 at 1 minute, 4 seconds."
Press it again at the same place and you hear the same number.
Before the microphone has recorded anything, you hear "Record some audio before adding a marker."
The first chapter takes the book's title and runs up to the first marker.
The chapters that follow are "Marker 1", "Marker 2", and so on.
If you stop without recording anything past a marker, it makes no chapter.
A recording with no markers has no chapters.

### What VoiceOver says as recording starts
<!-- id: new-recording-voiceover-speech; keys: announcement, speakers, feedback, Recording from, Paused, Resuming; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Record says "Recording from" and the microphone's name, and recording starts a second later; Pause says "Paused.", and Resume says "Resuming." a second before recording goes on.
Through speakers, VoiceOver's speech can be recorded too.

### Books playing in a reader
<!-- id: new-recording-pauses-readers; keys: playback paused, echo, audio feedback, Paused the book that was playing; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Record and Resume first pause every book playing in a reader, and keep a next book that waits from starting, so the microphone doesn't pick it up, and say so first, as in "Paused the book that was playing.
Recording from AirPods Pro."; resuming the books is yours to do.

### Elapsed time and level
<!-- id: new-recording-elapsed-level; keys: level meter, decibels, peak, average, loudness, clipping; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWindowView.swift -->

Elapsed is the time recorded, pauses left out, which VoiceOver reads as "1 minute, 4 seconds".
Level is the microphone's peak and average in decibels and how loud that is: silent, quiet (below minus 36 decibels), good, loud (from minus 6 decibels), or too loud (above minus 1 decibel); VoiceOver reads it as "minus 12 decibels, good".
Both change once a second and are read when you move to them, never spoken on their own.
A drawn meter beside the level, for sighted helpers, is hidden from VoiceOver.

### Announcing the level
<!-- id: new-recording-announce-level; keys: RecordingLevelAnnouncements, level announcements, interval, stepper, config.json; src: TextMouth/Services/RecordingPreferences.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Announce level every 10 seconds, off by default, has VoiceOver speak the level while recording, as in "Level minus 12 decibels, good", and the stepper after it sets how often, from 5 to 60 seconds in steps of 5.
TextMouth remembers both, and config.json keeps them too.

### A recording with no sound
<!-- id: new-recording-no-sound; keys: muted microphone, silence, warning, no signal; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

When a recording has held no sound at all for five seconds, as a muted microphone gives, the window says once "No sound from", the microphone's name, and "Check that the microphone is on and not muted."

## Saving
<!-- id: new-recording-saving; keys: save recording, M4A, audiobook, Stop; src: TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/FileImportService+Recording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

### What Stop saves
<!-- id: new-recording-what-stop-saves; keys: M4A, AAC, mono, 64 kbps, Open in Reader, author Unknown; src: TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/FileImportService+Recording.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Stop saves without asking: an M4A audiobook (AAC, one channel, at most 64 kilobits a second, tagged with its title, its author Unknown) in the chosen folder.
VoiceOver says "Saved Recording as" and the title, after "Saving the recording…" when saving takes more than a second, and Open in Reader opens the book.
If part of the recording is missing from the audiobook, VoiceOver says so, and the original take stays with the book, whatever the original audio policy.
It plays, keeps its place and bookmarks, and syncs like any other audiobook.
If you hear "The audiobook is missing markers", you can play the book and save the recording again from [Recovered recordings](#recovered-recordings).
TextMouth keeps the recording with its markers on that device even if you chose not to keep originals.
Saving it again makes another audiobook, titled for when you recorded it.

### A recording that stops on its own
<!-- id: new-recording-stops-on-its-own; keys: microphone disconnected, low disk space, 512 megabytes, device error; src: TextMouth/Services/RecordingCaptureBackend.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

When recording stops on its own, because the microphone was disconnected, the disk has less than 512 megabytes free, or the microphone reported a problem, the window says why and saves what was recorded.

### A save that fails
<!-- id: new-recording-save-fails; keys: Save Again, Discard Recording, encoding failure, kept take; src: TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/RecordingService.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

A save that fails keeps the recording, with Save Again and Discard Recording.
A recording whose file can't be opened at the end stays on your device, and you hear that it couldn't be finished.
A recording your library already has counts as saved only after Keep Both or Replace Existing; until then, and after Cancel, it is kept, with Save Again, and later under Recovered recordings.

### Closing the window
<!-- id: new-recording-closing-window; keys: close window, unsaved recording, Stop and Save, Discard, Cancel; src: TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

On the Mac, Escape closes the New Recording window, just as Command-W does.
Closing the window while recording asks "Stop and save the recording?", with Stop and Save, which Return presses, Discard, and Cancel, which Escape presses.
Closing it while a recording waits unsaved asks "Save the recording?", with Save, Discard, and Cancel.

### Quitting TextMouth
<!-- id: new-recording-quitting; keys: quit, Command-Q, unsaved recording, terminate; src: TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

Quitting TextMouth asks the same question, the window brought forward: saving or discarding then quits, and Cancel keeps TextMouth open with the recording as it was.
A save that fails keeps TextMouth open, the window saying why, and the next quit asks again; a quit while a recording is starting or being saved waits for it, then asks if anything is left to ask.

## Recovered recordings
<!-- id: new-recording-recovered; keys: crash recovery, leftover take, power cut, Recordings folder, orphaned take; src: TextMouth/Services/RecordingTake.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

### Where recovered recordings are listed
<!-- id: new-recording-recovered-list; keys: crash recovery, leftover take, forced quit, Recordings folder; src: TextMouth/Services/RecordingTake.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift -->

A recording cut off by a crash, a forced quit, or a power cut stays in this Mac's Recordings folder, readable up to where it stopped, as does one whose save failed after its window closed.
The New Recording window lists them first, under Recovered recordings, each by when it was recorded and how long it lasts, as in "Recording of", the date and time, and the length, "1 minute, 4 seconds", and says how many it found when it first lists them.
When TextMouth starts and finds any, it opens the window on them, VoiceOver starting on the first one's Save as Audiobook.
A recording an audio editor is making is never listed.

### Saving or discarding a recovered recording
<!-- id: new-recording-recovered-save-discard; keys: Save as Audiobook, Discard, empty recording, unsaved take; src: TextMouth/Services/RecordingTake.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

Save as Audiobook saves one as Stop does, titled for when it was recorded, as in "Recording YYYY-MM-DD HH:MM", in the Save in folder; Discard deletes it.
Each button's label names its recording; one that holds no sound can only be discarded, and both wait while a recording is under way, being saved, or waiting to be saved.
Nothing is deleted on its own: a recording neither saved nor discarded is listed again next time.

## The original take
<!-- id: new-recording-original-take; keys: lossless, PCM, CAF, original-take.caf, 345 megabytes; src: TextMouth/Services/RecordingTake.swift, TextMouth/Models/AudioOriginalPolicy.swift -->

### The original audio policy
<!-- id: new-recording-original-policy; keys: recordingOriginalPolicy, recordingOriginalDays, Storage settings, Audio Editing, undo edits; src: TextMouth/Models/AudioOriginalPolicy.swift, TextMouth/Views/Settings/AudioEditingSettingsSection.swift, TextMouth/Services/RecordingPreferences.swift -->

A recording is first made as its original take, lossless audio of about 345 megabytes an hour, from which the audiobook's audio is encoded.
What happens to it follows the original audio policy of [Editing audio](editing-audio.md).
Original audio, in the Storage tab's Audio Editing group, offers Keep, Don't keep, and Keep for a number of days, the default, with Days to keep an original, from 1 to 365, 1 by default, counted from when the recording was saved, or from its last edit.
A change applies to the recordings you save from then on (see [The original audio](editing-audio.md#the-original-audio)).

### Deleting old originals
<!-- id: new-recording-delete-originals; keys: expired originals, cleanup at launch, cloud library, sync; src: TextMouth/Models/AudioOriginalPolicy.swift, TextMouth/Services/RecordingTake.swift -->

Originals whose time is up are deleted when TextMouth starts and after each recording or edit is saved, and nothing is downloaded to do it.
In a library in the cloud, an original syncs with its book.

## On the iPhone
<!-- id: new-recording-iphone; keys: iPhone recording, New Recording screen, Add to Library, magic tap, FR53; src: TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift, TextMouth/Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift -->

The iPhone records into the same kind of audiobook as the Mac, in the Mac's words.
The Library's Add to Library button opens a sheet whose New Recording… row opens the New Recording screen over the Library, saving into the folder the Library showed unless Save in says otherwise.
One screen is open at a time, the screen stays awake while it is open, and every book playing is paused first, as on the Mac, with the same sentence.
VoiceOver starts on Microphone, or, when recordings were left behind, on the first of them.
Its order is the heading New Recording, Close, the recordings left behind under their own heading when there are any, Microphone, Title, Save in, Record, Stop, Add Marker, the elapsed time, Level, the level switch and interval, the sentence saying what is happening, and, once saved, Open in Reader.
With a hardware keyboard, the hints of Record, Pause, Resume, Stop, and Add Marker end with their keys, and Command-Slash lists the recording shortcuts.
The two-finger double tap, VoiceOver's magic tap, does what the first button does: Record, then Pause, then Resume.

### Microphone and permission
<!-- id: new-recording-iphone-microphone; keys: AirPods, call quality, Bluetooth, hands-free, wired headset, USB microphone, Open Privacy Settings, Settings app; src: TextMouth/Phone/PhoneRecordingInputs.swift, TextMouth/Phone/PhoneRecordingInputCatalog.swift, TextMouth/Services/AudioInputPermission.swift, TextMouth/Views/Recording/RecordingWording.swift -->

Microphone opens a list of the microphones iOS offers, under iOS's own names, as in "iPhone Microphone" or "AirPods Pro", and following them as they connect and disconnect; TextMouth remembers the choice, which the audio editor's punch-in uses too.
A Bluetooth headset that can record only in the narrow sound of a phone call says so, as in "AirPods Pro, call quality"; headsets that offer high-quality recording, recent AirPods, are named plainly.
The choice can't change while a recording is under way.
The first recording asks iOS's permission to use the microphone, once.
After a no, the screen says where to turn it on, Settings, Privacy & Security, Microphone, and Open Privacy Settings opens TextMouth's page in Settings.
A profile or Screen Time that forbids the microphone says so instead.

### Level, time, and markers
<!-- id: new-recording-iphone-level-markers; keys: Add Marker, Marker 1, chapters, level button, Announce level; src: TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift, TextMouth/Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift, TextMouth/Services/RecordingService.swift, TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/RecordingTake.swift -->

For automatic readings, turn on the switch after Level, "Announce level every 10 seconds", which is off at first.
Its hint reads "Keep headphones connected until speech ends.
  Announcements over speakers can be recorded"
The stepper after it, "Seconds between level announcements", sets the wait from 5 to 60 seconds in steps of 5, and works with the switch off.
Before asking VoiceOver to speak a level, TextMouth checks that iOS reports only headphones, Bluetooth or USB audio, or hearing aids.
Otherwise it skips the reading.
Beside Level a line then reads "Level announcement skipped.
  Check your headphone connection", which VoiceOver says once after the recording pauses or ends.
A Bluetooth or USB speaker can look like a headphone to iOS, and a reading already queued may still play after headphones are unplugged; both can end up in the recording.
The elapsed time is read when you move to it, and Level is a button whose value is the level, as in "minus 12 decibels, good"; pressing it requests a reading with the same headphone check.
[Add Marker](#adding-markers) follows Stop on both devices.
It is dimmed until a take is under way, and its hint says what a marker becomes and ends with its key in force, as in "Shortcut: Command + K".
When you have given Command-K to another action, the hint names no key.

### Calls and interruptions
<!-- id: new-recording-iphone-interruptions; keys: phone call, Siri, AirPods case, headphones plugged in, media services reset, Resume, pause for system; src: TextMouth/Phone/PhoneRecordingEventPolicy.swift, TextMouth/Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift, TextMouth/ViewModels/RecordingWindowModel.swift, TextMouth/Views/Recording/RecordingWording.swift -->

A call never ends a recording: it pauses it and keeps everything recorded, and it resumes only when you press Resume.
If a call comes while recording is starting, TextMouth waits for the start, however long you take to answer the microphone permission question.
If the call is still going when recording starts, the recording pauses.
If the call has ended, TextMouth checks that the microphone is recording again.
- A call, Siri, or another app taking the microphone pauses the recording; when that ends, the screen says "A call or another app interrupted the recording", that it is paused, and how much is kept, "12 minutes, 4 seconds".
  Another app that begins to play pauses the recording the same way but never says it is over, so the screen says why once you come back to TextMouth; an interruption that ends while you are in another app is said on your return too, never while you are away, and each pause is said once.
  If Resume can't start the microphone yet, the screen says "The recording can't continue yet", that a call or another app is using the microphone, and that it stays paused; Resume can be pressed again.
- The microphone going away, as AirPods put back in their case do, pauses and keeps the recording, and the screen says so at once, as in "AirPods Pro was disconnected, so the recording is paused with 12 minutes, 4 seconds kept", and that Resume continues with another microphone.
  Resume goes on with the same microphone if it is back, and otherwise with the one iOS gives.
- Plugging in or removing headphones, with the microphone still there, changes nothing; the recording starts the microphone again if iOS stopped it.
- If iOS resets its audio services under a recording, the recording is paused and kept, and the screen says so at once.
While paused, the microphone is not listened to.
A recording that takes the microphone at another sample rate, as AirPods do, is converted, so one recording holds both.

### Saving, free space, and recovery
<!-- id: new-recording-iphone-saving-recovery; keys: 200 MB, low disk, force quit, left behind, Save as Audiobook, Discard, Actions rotor, background save; src: TextMouth/Services/AudioEngineRecordingBackend.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift, TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift -->

Stop saves as on the Mac, in the chosen folder, and Open in Reader opens the book; leaving the app or locking the phone meanwhile doesn't stop the save.
If the [audiobook is missing markers](#what-stop-saves), press the recording under Recovered recordings to save it again.
The iPhone stops a recording on its own, keeping and saving what it has, when less than 200 megabytes is free on the phone, where the Mac's limit is 512; an hour of recording takes about 350 megabytes while it is made and about 28 once encoded.
A recording that iOS cut off, by ending the app, a crash, or a force quit, stays in the Recordings folder with its markers.
The next launch opens the New Recording screen once, on Recovered recordings, each one element named for when it was recorded and how long it lasts, as on the Mac.
Pressing one saves it as an audiobook with its markers as chapters; Discard is in its Actions rotor, and a swipe.
One with no sound can only be discarded, and pressing it does that.
The recordings are listed again whenever the screen opens, until each is saved or discarded.

### Closing the screen
<!-- id: new-recording-iphone-closing; keys: Close, swipe down, Stop and Save, unsaved recording; src: TextMouth/Platform/iOS/Views/Recording/PhoneRecordSheet.swift, TextMouth/Views/Recording/RecordingCloseQuestion.swift -->

Close asks the Mac's questions while a recording is under way ("Stop and save the recording?") or waiting unsaved ("Save the recording?"), and the screen can't be swiped away then; otherwise Close takes it away.
Close is dimmed while a recording is starting or being saved.
When your library already has the recording, the screen closes for the question, so after Cancel there is no Save Again: the recording waits under Recovered recordings.
