# Editing audio
<!-- id: editing-audio; keys: audio editor, Edit Audio, no waveform, VoiceOver editing; src: TextMouth/Views/AudioEditor/AudioEditorView.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift -->

Part of [TextMouth's documentation](../../README.md).

TextMouth edits an audiobook's audio, a recording's or an imported one's, in an editor window made for the keyboard, VoiceOver, and a braille display; nothing in it needs a waveform.

## Opening the editor
<!-- id: audio-editor-opening; keys: Edit Audio…, Book menu, context menu, one editor per book, several tracks, DAISY; src: TextMouth/Views/AudioEditor/AudioEditorWording.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorLauncher.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift -->

Opening the editor:

- Edit Audio… is in a reader's Book menu, after Describe Pictures…, and first among the audio commands of a library row's context menu and its actions in VoiceOver's Actions menu, for one audiobook kept in a package of its own.
  A feed's episode can't be edited while it belongs to its feed: its row has no Edit Audio…, and in its reader the command is dimmed.
  Move to Library… makes it a book of the library's own, and so editable.
- A book of several tracks asks which one to edit, in a pop-up listing them by chapter name: the editor works on one track at a time.
  For a [DAISY audiobook](#tracks-and-the-manifest), choose the file whose sound you want to change.
- A book open in a reader is closed there first, VoiceOver saying why, and opens again when the editor closes.
- Each book has one editor window, titled "Edit Audio:" and the book's title, followed by the track's name for a book of several; choosing Edit Audio… again brings it forward.
- When the book's edit history can't be read, or its edits no longer fit the audio, as after another program shortened the file, the editor asks whether to start over.
  Start Over leaves the audio as it is now, with no edits or markers of your own.
  The earlier edits, and the sounds recorded or pasted for them, go to [Kept Copies](kept-copies.md), where you can hear them and put edits back that fit the audio.
  After a history that can't be read, that is so for every track of the book; after edits that no longer fit, only for the track you are editing.
  A history that can't be read stays in [the book's package](book-packages.md#audioedits-the-audio-editors-folder) on this device: its edits can't be put back, but its sounds are in Kept Copies too.
  If an edit on another device still uses that sound and hasn't synced yet, it can go on using it.

## The editor window
<!-- id: audio-editor-window; keys: Position, Status, Last message, button groups, Shortcuts tab, Audio Editor shortcuts; src: TextMouth/Views/AudioEditor/AudioEditorView.swift, TextMouth/Views/AudioEditor/AudioEditorCommandViews.swift, TextMouth/Views/AudioEditor/AudioEditorCommands.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift -->

The window:

- VoiceOver starts on Position, which says where the cursor is in words, as in "12 minutes, 4.3 seconds of 48 minutes", and shows it as a clock, as in "12:04.3 of 48:00".
  Status says the same with the chapter and the selection, and Last message repeats the last announcement, for a braille display.
  Nothing is announced while the audio plays unless you ask, as with Where Am I.
- Every command is also a button, in four groups under the headings Listen and Move, Select and Mark, Edit, and Save and Export, and each button's hint says what it does and its shortcuts in words, as they are set and as the Shortcuts tab says them, as in "Shortcut: Shift + J."
  A command that needs a selection, or something to paste, is dimmed without one.
- The editor's shortcuts are a group of their own, Audio Editor, in the Shortcuts tab of Settings.
  They work only while an editor window is in front, never in a sheet over it, so they can share keys with the reader.
  The keys below are the defaults.

## Listening and moving
<!-- id: audio-editor-listening; keys: play, pause, skip, jump, Go to Time, chapter marker, next pause; src: TextMouth/ViewModels/AudioEditorModel+Listening.swift, TextMouth/Services/AudioEditing/AudioEditorPlayer.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift -->

Listening and moving:

- Space or K plays and pauses; S stops, and goes back to where playing began.
- J or Comma moves back one second, and L or Period forward one; Shift-J and Shift-L move ten seconds; Option with J, Comma, L, or Period moves a tenth of a second.
- Command-Up Arrow and Command-Down Arrow go to the start and the end; G goes to a time you type, such as 12:04.3, 1:02:03, or 75.5.
- Option-Command-Up Arrow and Option-Command-Down Arrow go to the previous and the next chapter marker.
- N and Shift-N go to where the sound after the next or the previous pause begins, saying how long the pause was; W says where the cursor is.
  Pressed again within five seconds while the audio plays, a move back to a marker or a pause goes one further.
- While the audio plays, a move carries it on from the new place; otherwise a move plays half a second there, when "Play half a second after each move", in the Audio Editing group and on by default, says so.
  The small steps say nothing, since Position and the half second tell where they went; every jump says where it landed.

## Selecting and marking
<!-- id: audio-editor-selecting; keys: selection, markers, pauses, silence detection, Markers sheet, Rename marker; src: TextMouth/ViewModels/AudioEditorModel+Selecting.swift, TextMouth/Services/AudioEditing/AudioEditorLevels.swift, TextMouth/Views/AudioEditor/AudioEditorMarkersSheet.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift -->

Selecting and marking:

- I and O mark the selection's start and end at the cursor.
- Option-N selects from the cursor to the next pause, and Option-Shift-N back to the previous one: that is how a phrase is selected.
- C selects the chapter the cursor is in, Command-A selects everything, and Escape clears the selection.
- Shift-W says where the selection starts and ends, and how long it is; P plays it.
- A pause is at least 0.4 seconds, longer than a breath between words, quieter than a level 15 decibels above the recording's background (the level of its quietest tenth), that level kept between minus 60 and minus 30 decibels.
  The editor measures each pause by the number of samples it read, so a jump to a pause stays in time even late in a long recording.
- M drops a marker at the cursor, even while playing.
  Shift-M lists the markers, the chapter markers, and the pauses, each row read whole, once, as in "Marker 3, Intro, at 1 minute, 4 seconds".
  Each button names its row, as in "Delete Marker 3".
  A marker you dropped has Go To, Rename, and Delete, a chapter marker has Go To, Rename, and Remove, and a pause has Go To and Select.
  A marker for the start of a section has Go To.
  The buttons are also the row's VoiceOver actions.
  Rename opens a field in the row, with Save Name, which Return presses, and Cancel; while a name is being typed, Escape presses that Cancel, and Close takes Escape only while no name is being typed.
  The markers you drop follow the sound through edits and are kept with the edits of that file, so you find them again when you open it.
  Revert to Original deletes the markers you dropped, saying so before and after, and Redo doesn't bring them back.

## Editing
<!-- id: audio-editor-editing; keys: cut, copy, paste, trim, insert silence, punch in, filter preset, undo; src: TextMouth/ViewModels/AudioEditorModel+Editing.swift, TextMouth/ViewModels/AudioEditorModel+PunchIn.swift, TextMouth/ViewModels/AudioEditorModel+Filters.swift, TextMouth/Views/AudioEditor/AudioEditorFilterSheet.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorEditMenu.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift -->

Editing:

- Delete or Command-X cuts the selection, Command-C copies it, and Command-V pastes at the cursor or over the selection.
  A Paste right after a Cut, with nothing selected, moves the audio, as one edit.
  Up to ten minutes is kept for Paste, while the disk keeps a gigabyte free; a longer cut can still be moved by a Paste right after it.
- T trims to the selection, as one edit.
  Shift-S inserts silence of a length you type.
  Shift-C sets a chapter marker at the cursor with a title you type, renaming one already there.
  Both go where the cursor was as you pressed the key, though the audio plays on while you type.
  In Go to Time, Insert Silence, Insert Chapter Marker, and a rename row, one press of Return runs the command once.
- F applies a filter preset to the selection or the whole file.
  Its Preview plays up to 20 seconds of it filtered without applying anything, and while "Preview filters before applying", on by default, says so, the first Apply previews and the second applies.
  With the cursor at the very end, a preview of the whole file begins at its start.
  Apply's hint says what a press does now: that it plays the filtered audio first, until that preset has been previewed on that target, through Apply or Preview, since the sheet opened; or that it applies the filter.
  With every preset deleted in Settings, Apply Filter starts VoiceOver on Cancel, since there is no preset to start on.
- R punches in: it pauses any book that plays, says what it will record and from which microphone, beeps, and records over the selection, or, with nothing selected, inserts at the cursor.
  R, S, or Space ends the recording and selects it, and Escape discards it.
  If the microphone disconnects just as a punch-in starts, the editor keeps what it recorded.
  If the editor can't add it to the book, open New Recording and look under [Recovered recordings](recording.md#recovered-recordings).
  Microphone for Punch In chooses the microphone, the one the New Recording window remembers too, apart from the input macOS uses for everything else.
- Command-Z and Shift-Command-Z undo and redo; their buttons are named for the edit, as in "Undo Cut 2.5 Seconds".
- The main Edit menu's Undo, Redo, Cut, Copy, Paste, and Select All are the editor's own while its window is in front, Undo and Redo named as their buttons are, and each available when its button is; in a sheet over the editor, and in every other window, they keep their usual meaning.

## Saving and exporting
<!-- id: audio-editor-saving; keys: save, revert to original, Audio Info, bookmarks move, close window, quit with unsaved edits; src: TextMouth/ViewModels/AudioEditorModel+Saving.swift, TextMouth/Views/AudioEditor/AudioEditorFileSheets.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift, TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/OwnAudioConverter.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift -->

Saving and exporting:

- Command-S saves into the book's file, in the format it keeps, saying the length and the format first; a save that takes a while announces each quarter.
- If TextMouth is stopped while it writes the new audio, the book's audio stays as it was, and your edits wait to be saved.
  TextMouth clears an unfinished audio file when it starts an hour or more later.
  An interruption while it puts a [book of sections](#tracks-and-the-manifest) back can leave a separate copy of the book.
  If TextMouth stops once the new audio is in the book, it finishes the save at the next launch without making the edits twice.
  A book already open in a reader or the editor then waits for the editor to save it or for a later launch.
- A save moves the book's bookmarks and its saved reading position with the sound: one before every edit stays, one after an edit moves with the sound, and one inside a stretch cut or trimmed away goes to where that stretch was.
  Where each track is a chapter, only places in the track saved move.
  In a section that plays several tracks, a cut in one brings the next one closer to the start of that section.
  A bookmark keeps its number and note.
- Shift-Command-E exports to a file and a format you choose.
- A save or an export writes the chapter markers into every format the editor writes: an MPEG-4 file's chapter track, an MP3's chapter frames, a FLAC file's tags, and a WAVE, AIFF, or CAF file's marker list.
  - A WAVE, AIFF, or CAF file's markers are read back as the book's chapters.
  - If the markers can't be written into the file, the file keeps its audio without them, and the save says "Its 3 chapter markers couldn't be written into the file, so it has none."; the debug log records AUDIO_MARKERS_NOT_WRITTEN.
  - An MP3 holds at most 255 chapters, and a FLAC file 999.
    With more, the save or export first says how many it left out: "1 chapter marker was left out because the file reached its chapter limit."
- Option-Command-Z, after asking, reverts to the original audio, when the original is kept; Redo brings the edits back.
  If that fails, your edits and markers stay as they were.
- A save or an export into an MPEG-4 file, a FLAC file, or an MP3 keeps the narrator, series, and number in the series that the book's audio file names.
  In an .m4a or .m4b file, TextMouth writes the number only with a series name and only for whole numbers from 1 to 32,767.
- Command-I shows Audio Info: the length, the file, the format a save writes, the edits, whether the original is kept, and Original audio for this book, which gives the book a policy of its own (below).
- Closing the window with edits not saved asks Save, Discard, or Cancel.
  Discard returns to the audio as saved, and the next time you edit the book, Redo brings the edits back.
  The window stays open while a change is under way or a punch-in records, saying so.
  Quitting TextMouth asks the same about each editor with edits not saved, one at a time, in the order of their books' titles, its window brought forward: Discard there undoes the edits, which Redo brings back the next time you edit the book.
  Cancel, or a save that fails, keeps TextMouth open, and an editor still working, or recording a punch-in, keeps it open and says so.

## The waveform
<!-- id: audio-editor-waveform; keys: sighted helpers, drawing; src: TextMouth/Views/AudioEditor/AudioEditorWaveform.swift -->

A waveform of the audio, with the cursor, the selection, the chapter markers, and the markers, is drawn for sighted helpers; VoiceOver never meets it, and no command needs it.

## Kinds of edit
<!-- id: audio-editor-edit-kinds; keys: edit list, chapter markers follow, refused edit; src: TextMouth/Models/AudioEdit.swift, TextMouth/Models/AudioEditTimeline.swift, TextMouth/Models/AudioEditWording.swift, TextMouth/ViewModels/AudioEditorModel+Editing.swift, TextMouth/Services/AudioEditing/AudioEditError.swift -->

Edits: trimming either end, cutting, moving a stretch, inserting silence or audio (a paste, or a recording at the cursor), replacing a stretch with a new take (punch-in), adding, renaming, and removing chapter markers, filters, and volume changes.
Every edit lands on the same sample however often it is applied.
Cut refuses a selection of all the audio, Insert Chapter Marker the very end of the audio, and Insert Silence a length shorter than one sample, each with a sentence saying why.
An edit saved earlier that no longer fits, because the audio file has changed since, says "An edit doesn't fit the audio.", and the debug log gives the reason.
Chapter markers follow the sound: a marker where sound is inserted, replaced, or filtered stays at the stretch's start, markers inside a cut move to where it was, and markers inside a replaced or filtered stretch move in proportion.

## Podcast chapters when edits are saved
<!-- id: audio-editor-podcast-chapters; keys: podcast, episode chapters, Start Over, feed episode; src: TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Parsers/PodcastChapters.swift -->

A podcast episode's own chapters are set aside when edits are saved (0.4.3).
Its chapters were timed to the audio as it was downloaded, and an edited file no longer fits them, so they are kept out of sight in the book's package and the episode has none while it holds edits.

- Saving with every edit undone brings the chapters back, since the original audio they were timed to is back.
- Start Over does not bring them back.
  When the editor asks whether to start over with no edits, the chapters set aside are discarded with the old history, since the audio they fit can no longer be reached.
  Edits made after that, and undone, do not restore them.
- The set-aside chapters go with the episode, and stay while the policy for original audio deletes the original (a file of at most 1 MB).
- A book of several files has no podcast chapters to set aside.

## Undo, redo, and saving
<!-- id: audio-editor-undo-redo; keys: edit history, save formats, FLAC, AAC, Apple Lossless, m4b; src: TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift -->

Undo and redo go back through every edit of a file, across launches and Macs, since the edits are kept in the book's package.
If another device edits the same file while your editor is open, your next command, also Copy or Export, does nothing, and you hear that the audio was edited elsewhere.
The editor then has the other device's edits, and your cursor and selection are still at their sound, so you can give the command again.
If the other device has also saved, the selection is cleared and the cursor keeps its time.
Save doesn't wait for that: it saves the other device's edits with yours.
Saving writes the edits into the book's file, in its own format where TextMouth can write it: AAC in .m4a or .m4b, MP3, which TextMouth writes itself (below), Apple Lossless, WAVE, AIFF, or uncompressed CAF.
An MP3 cut is saved with no short silence at the cut and without the occasional refusal ("The edited audio couldn't be written.") that earlier versions had.
To remove an old gap from a book saved before, choose Revert to Original, redo the edits, and save.
A FLAC book becomes Apple Lossless when saved, and any other becomes AAC in .m4a; Export also writes FLAC.
Its chapters, length, and index are measured afresh.
A book open in a reader can't be saved; close it there first.
A 24-bit Apple Lossless or FLAC book keeps its 24 bits when saved, and so does a WAVE or AIFF export of it.
A book of 64-bit floating point samples, which AVFoundation's writers refuse, can be edited, saved, and exported: its samples are written as 32-bit floats, or as 32-bit integers in WAVE and AIFF.
If AVFoundation still refuses to write the audio, TextMouth goes on, and the editor says why:

- Save says "The edits couldn't be saved." followed by "The edited audio couldn't be written."
- Export says "The audio couldn't be exported." followed by the same sentence.

## The original audio
<!-- id: audio-editor-original-audio; keys: Keep, Don't keep, Keep for days, Storage settings, retention, Audio Info policy; src: TextMouth/Services/AudioEditing/AudioOriginalSweep.swift, TextMouth/Services/AudioEditing/AudioEditingPreferences.swift, TextMouth/Views/Settings/AudioEditingSettingsSection.swift -->

The original audio: unless the policy below keeps none, the first save keeps a copy of the audio the edits started from, and a recording keeps its original take, so every edit can be undone while the original is kept.
Original audio, in the Storage tab's Audio Editing group, decides how long:

- Keep.
- Don't keep, which edits the book's file in place, so undo then stops at the audio as last saved.
- Keep for a number of days, the default (1 to 365, 1 until you change it) after the last edit, or, for a recording never edited, after it was saved.

A change applies to the recordings and edits you save from then on: an original already kept follows the choice in force when its book's audio was last saved.
A book whose audio was last saved by version 0.6.4 or older holds no such choice.
Its original follows the choice that kept originals longest on this device, and in a library that syncs it is kept until you save the book's audio again or give the book a policy of its own.
A book can also have a policy of its own, set in the editor's Audio Info, which wins.
Originals whose time is up are deleted when TextMouth starts, after a recording or an edit is saved, and when a book's own policy changes, never while the book is open in a reader or being edited, nor while undone edits or edits not yet saved need them, and nothing is downloaded to do it.

## Filters and ffmpeg
<!-- id: audio-editor-filters; keys: highpass, equalizer, loudnorm, Use ffmpeg for filters, Remove Rumble, Audiobook Loudness; src: TextMouth/Services/AudioEditing/AudioFilterProcessor.swift, TextMouth/Services/AudioEditing/AudioFilterRunner.swift, TextMouth/Services/AudioEditing/FFmpeg.swift, TextMouth/Services/AudioEditing/AudioFilterPresets.swift -->

Filters are written as ffmpeg writes them, such as highpass=f=80,equalizer=f=3000:t=q:w=1:g=3.
Without ffmpeg, TextMouth runs volume, highpass, lowpass, equalizer, afade, atempo, loudnorm, silenceremove, acompressor, and areverse itself, as ffmpeg does, though its loudnorm applies one gain, as ffmpeg's two-pass normalization does, where ffmpeg in one pass changes its gain as it goes.
It says which filters it runs when a chain asks for another.
A filter given no value for an option it needs is refused, with the filter and the option named and what to give, as in "The equalizer filter needs its frequency: give a number from 0.0001 to 999999."
A width that makes no usable filter at its frequency is refused too, as in "The equalizer filter's width can't be “5000”: give a narrower width, since this one makes no usable filter at 3000 Hz.".
With ffmpeg installed (Homebrew's, MacPorts', or one on PATH), Use ffmpeg for filters, in the Audio Editing group and on by default, runs every filter ffmpeg has; the switch's help names where TextMouth found ffmpeg, and without one, a line says that it isn't installed.
A filter has as long as the part you filter lasts, and a minute more; if TextMouth stops ffmpeg, the message says which limit it reached.
The converter inside TextMouth has no filters, so the switch never involves it.
The iPhone has no such switch and runs TextMouth's own filters only, since iOS lets an app start no other program.
The switch covers filters only: importing WMA, Matroska, and the other formats only ffmpeg reads uses the converter inside TextMouth whatever it says (see [What TextMouth reads](reads-audiobooks.md)).
Twelve premade presets, such as Remove Rumble, Audiobook Loudness, and Shorten Long Pauses, can be edited, reordered, removed, added to, and reset, in Filter Presets… (below), and work with or without ffmpeg.

## MP3 without ffmpeg
<!-- id: audio-editor-mp3; keys: LAME, ID3 chapters, gapless, bit rate; src: TextMouth/Services/AudioEditing/AudioEditRenderer+MP3.swift, TextMouth/Services/MP3/MP3Encoder.swift, TextMouth/Services/MP3/MP3Tag.swift -->

MP3 needs no ffmpeg: TextMouth writes it with the LAME encoder built into the app (see [Third-party code](../developer/third-party-code.md)).
It writes a constant bit rate, an MP3 book's own or 64 kilobits a second a channel for speech.
It tags the file with the title and author, and writes the chapter markers as ID3 chapter frames (at most 255, the most one table of contents lists; past that, the 255th runs to the end).
A chapter's title with a Windows line break in it, a carriage return and a line feed, is written whole.
It writes the iTunes gapless numbers too, so TextMouth and Apple's players measure the file exactly as long as its sound.
Export lists it as MP3.
Should that encoder ever fail to start, an installed ffmpeg the switch allows writes MP3 instead.

## Export
<!-- id: audio-editor-export; keys: Shift-Command-E, export to a file, save a copy; src: TextMouth/ViewModels/AudioEditorModel+Saving.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift -->

Export writes the edits as they stand, saved or not, to a new file in any of those formats, with its chapter markers where the format holds them, leaving the book's file alone.
On the Mac, when you export over an existing file, that file stays until the new one is finished, so a failed or interrupted export leaves it as it was.
Only the file you chose to replace is replaced.
If another file takes the name during the export, it stays, and the export says "The audio couldn't be exported." and why.

- The Export sheet has a checkbox, "Also write the markers as Audacity labels", off when the editor opens, and kept as set until its window closes.
  Its hint is "Writes chapter markers and markers beside the audio, in an Audacity label file of the same name."
  - The label file is the audio's name with .txt, beside it, or "name 2.txt" and on when that name is taken, so no file is replaced.
  - A marker with no name is called "Marker" and its number.
  - The export says "Exported “name.wav” and its labels, “name.txt”."
  - When the labels failed, it says "Exported “name.wav”, but its labels couldn't be written." and why.
  - With no marker of either kind, the hint says "No chapter markers or markers, so no label file would be written."
  - The export then says "Exported “name.wav”."
    It adds "It has no markers, so no label file was written."

## Audio editor settings
<!-- id: audio-editor-settings; keys: Storage tab, Audio Editing group, Filter Presets, config.json, audioEditorPreviewsFilters, audioEditorPlaysAfterMoves; src: TextMouth/Views/Settings/AudioEditingSettingsSection.swift, TextMouth/Views/Settings/AudioFilterPresetsView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneFilterPresetsView.swift, TextMouth/Services/AudioEditing/AudioEditorPreferences.swift -->

Settings: "Preview filters before applying" and "Play half a second after each move", in the Audio Editing group of Storage settings, are on by default, and config.json keeps them as audioEditorPreviewsFilters and audioEditorPlaysAfterMoves.
Filter Presets…, in the same group, lists the presets, to edit, add, reorder, delete, or reset them, each command a button of the preset's row and, when it can act, one of the row's VoiceOver actions and context menu items.
The presets are saved in the library in use: a preset saved while the library is being moved is saved again in the moved library, even if the list was closed meanwhile, and a list left open through a move writes to the moved library afterwards.
On the iPhone, Original audio, the two switches and Filter Presets… are in the Storage section of Settings, under Audio Editing.
There, double-tapping a preset edits it, and its actions, also in a menu that a long press opens, are Reset, Move Up, Move Down, and Delete.
In the Chain field the iPhone keyboard keeps straight quotes as you type them.
Reset All to Defaults asks first, on the Mac and the iPhone.
If you close Filter Presets right after the reset, VoiceOver skips the confirmation so you can hear where you landed.
The presets don't sync: each device has its own.

## Tracks and the manifest
<!-- id: audio-editor-tracks; keys: DAISY, section markers, manifest order, renamed track, Ogg to m4a, Cancel; src: TextMouth/Services/AudioEditing/AudioEditBookRender.swift, TextMouth/Services/AudioEditing/AudioEditorTracks.swift, TextMouth/Services/AudioEditing/AudioSectionClock.swift, TextMouth/Services/AudioEditing/AudioSectionSave.swift, TextMouth/Services/AudioEditing/AudioFilterProcessor.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift -->

When each track is a chapter, the editor lists the tracks in the manifest's order with its titles.
For a [book of sections](audiobook-manifest.md#the-older-keys), such as a DAISY audiobook, the editor opens the file if there is only one.
If there are several, the list gives each file once, in the order the sections first use it.
Open Markers and Pauses… (Shift-M on the Mac) to hear each clip's section name and start time in that file.
Go To puts the cursor there.

An edit changes every section that plays that stretch of the file.
A paste where one section ends and the next begins goes into the next section.
An addition at the very end goes into the sections still playing up to that end.
If you cut a whole section, its heading, pages, words and notes stay in the book.
Playback, Next Heading and Previous Heading pass over it unless the voice has words to read there.
You can still choose it in the list of headings.
A bookmark in the cut stays at the join in that section.
Undoing the cut and saving brings the bookmark back with the sound.
You can still bookmark individual words in the text left by a cut.
If you finished the book, it stays finished.

Save needs room for a copy of the book and the new recording.
If your library is on another disk, that disk must have the APFS format.
It puts the sound, section times and timed text in the book together.
Choose Cancel while the copy is being prepared to leave the book as it was and keep the edits in the editor.
When you move a sentence, its words in the reading text move with it.
A sentence you split goes with its longer part.
If a move would put a sentence where no section plays it, the save stops.
Undo that move and try again.
TextMouth keeps the transcript you have, including corrections, without transcribing new sound.

For these books, both devices use TextMouth's own filters.
Use one silence removal per edit.
The editor refuses a reversal, a change of speed, or a filter that needs ffmpeg.

A track saved under a new name, as an Ogg track saved as .m4a, is renamed in the manifest too, so it keeps its place, title, and group.

## On the iPhone
<!-- id: audio-editor-iphone; keys: iPhone audio editor, Edit Audio, Position, Step, VoiceOver rotors, magic tap, FR53; src: TextMouth/Phone/PhoneAudioEditor.swift, TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouth/Platform/iOS/Views/AudioEditor/PhoneAudioEditorView.swift, TextMouth/Platform/iOS/Views/AudioEditor/AudioEditorLauncher+iOS.swift -->

The iPhone has the Mac's editor, made for VoiceOver, with every command, name, and sentence the Mac's.
What follows is how it differs.

### Opening it
<!-- id: audio-editor-iphone-opening; keys: Edit Audio…, track list, Start Over, closing the reader; src: TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouth/Platform/iOS/Views/AudioEditor/AudioEditorLauncher+iOS.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Views/AudioEditor/AudioEditorOpening.swift -->

Edit Audio… is among an audiobook's actions in the Library and in the reader's Book Actions, for the books the Mac edits, by one rule, and refuses the same ones with the same sentences.
The editor covers the whole screen, and one is open at a time.
A book of several tracks asks which to edit in a list numbered "1.", "2.", and so on, so two tracks of one name stay apart; an edit history that can't be read asks Start Over or Cancel in an alert.
Whatever book is playing is paused, since the editor plays audio of its own, and the book's reader is closed first, VoiceOver saying "Closing the reader of" the book's title.
The reader does not open again when the editor closes, whether Edit Audio… was chosen in the Library or in the reader's Book Actions; you are in the Library, and VoiceOver's focus returns to the book's row.
If the list you were in doesn't have the book, the Library shows the book's folder, or Folders for a book in none.
A book that was playing stays paused.

### The screen
<!-- id: audio-editor-iphone-screen; keys: Position, Step, time display, adjustable, Actions rotor, Headings rotor, iPad keyboard; src: TextMouth/Phone/PhoneAudioEditor.swift, TextMouth/Platform/iOS/Views/AudioEditor/PhoneAudioEditorView.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Views/ShortcutKeys.swift -->

VoiceOver's order is the title, "Edit Audio:" and the book's name, Close, Position, Step, Status, Last message, then the Mac's four groups of buttons under their headings, which the Headings rotor moves between.
VoiceOver starts on Position, which says the time as the Mac's does, and is adjustable: a swipe up or down moves the cursor by the step and reads the new time, and says "Already at the start." or "Already at the end." when it can go no further.
Pressing Position plays or pauses.
Step is adjustable too, between 0.1 seconds, 1 second, which it starts on, and 10 seconds, the Mac's three skips; pressing it chooses the next step, and from the longest the shortest.
Position's Actions rotor holds the commands used most while moving: Play/Pause, Mark In, Mark Out, Play Selection, Cut, Undo, and Add Marker, each named as its button is now, so Undo names the edit it would undo.
Position has three rotors of its own, Chapter Markers, Markers, and Pauses, each offered only while the audio has some; a flick down lands on the next and a flick up on the one before, saying where as the Mac's commands do, and VoiceOver's boundary sound means there is none that way.
The Markers rotor includes [section starts](#tracks-and-the-manifest).
When several sections start together, the list of markers names each of them.
None is offered while a punch-in records.
With a hardware keyboard, press Command-Slash to list the editor's shortcuts.
They work while no sheet or question covers the editor.
While a keyboard is connected, each button's hint ends with its keys, as in "Moves the cursor back one second.
Shortcuts: J or Comma."
A dimmed button names none, nor does a command that has no key on the iPhone, and Position's actions follow the same rule.
On the iPhone, Escape presses Close, as VoiceOver's two-finger scrub does.
It asks about unsaved edits and leaves a recording in progress alone.
To clear a selection, press Clear Selection or give it a key of its own.
The Mac's I, O, C, Option-N, Option-Shift-N, M, Delete, T, Shift-S, Shift-C, F, and R do nothing here by default.
Use the buttons, or give those commands keys with [Command or Control](settings-shortcuts.md#on-the-iphone).
Command-X still cuts the selection.
Nothing is announced while the audio plays.
The drawn waveform is hidden from VoiceOver.

### Cuts, silence, and punch-in
<!-- id: audio-editor-iphone-editing; keys: Cut, Insert Silence, Punch In, count-in tone, microphone for punch-in, Mark In, Mark Out; src: TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouth/Platform/iOS/Services/PhonePunchInCue.swift, TextMouth/ViewModels/AudioEditorModel+PunchIn.swift -->

Selecting, cutting, pasting, inserting silence, undoing, and the sheets for a time, a marker's name, the lists of markers and pauses, and filters are the Mac's, as buttons; each sheet returns VoiceOver to Position as it closes.
Punch In first pauses any book that has begun playing, then says what it will record and from which microphone, the one New Recording remembers or else iOS's own choice, waits for VoiceOver to finish speaking, and sounds a tone of the app's own, so neither the voice nor the tone is in the take.
Play/Pause or the magic tap ends the take, keeping it.
A call, Siri, or the microphone going away ends it too, keeping what was recorded in the audio, since the editor has no Resume.
If the editor can't add the take to the book, you can save it from [Recovered recordings](recording.md#saving-free-space-and-recovery).
Capture that iOS stopped, as plugging in headphones does, is started again.

### Saving, exporting, and closing
<!-- id: audio-editor-iphone-saving; keys: Save, Export, folder picker, Lock Screen, continued processing, Discard, Save Discard Cancel, escape gesture; src: TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouth/Views/AudioEditor/AudioEditorFileSheets.swift, TextMouth/ViewModels/AudioEditorModel+Saving.swift -->

Save works as the Mac's, and a save or an export goes on with the phone locked or TextMouth in the background, showing its progress on the Lock Screen as a book's export does.
If you cancel on the Lock Screen or iOS ends the task while TextMouth is preparing a copy of a book of sections, the save stops.
Export… asks for a folder in iOS's folder picker and writes a new file named for the book there, never over one that is there: "Harbour Survey 2.m4a" when "Harbour Survey.m4a" exists.
If a file with that name arrives during the export, it stays, and you hear "The audio couldn't be exported." and why.
Close, or VoiceOver's escape, the two-finger scrub, closes the editor.
With edits not saved it asks Save, Discard, or Cancel, as the Mac's window does; while a change is under way or a punch-in records, it says so and stays.
Edits are in the book's history as they are made, so leaving the app loses none.

### Playing, calls, and the magic tap
<!-- id: audio-editor-iphone-playing; keys: lock screen, background, interruption, magic tap, two-finger double tap; src: TextMouth/Phone/PhoneAudioEditorHub.swift -->

The magic tap, the two-finger double tap, plays or pauses the editor, and never the book; under a sheet or a question it does nothing.
Audio the editor plays stops where it is when TextMouth leaves the foreground or a call interrupts it.
A play the phone refuses, as during a call, ends at once with the cursor where it was.

While the editor is open, the buttons of the Lock Screen, headphones and AirPods are for the edited audio and never move or play the paused book behind it:

- Play and Pause play and pause it, and Pause ends a punch-in and keeps its take.
- Next, Previous and the skip buttons move 10 seconds.
  They do nothing during a punch-in, or while a sheet or a question is open.
