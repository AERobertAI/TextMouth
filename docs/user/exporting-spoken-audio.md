# Exporting text as spoken audio
<!-- id: export-spoken-audio; keys: speech export, M4B, M4A, MP3, audiobook from text, synthesize; src: TextMouth/Models/SpeechExportWording.swift, TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/Views/Export/SpeechExportOptionsView.swift -->

Part of [TextMouth's documentation](../../README.md).

You can make one audio file of a whole text book, a range of headings, or the words you select in the reader.
TextMouth uses the book's voice.
The iPhone does it too, from its Export sheet's "Text as spoken audio" switch (see [Exporting on the iPhone](exporting-on-iphone.md#spoken-audio)).

## The options
<!-- id: export-spoken-audio-options; keys: Format, Selected text, Plain Text, Formatted Text, From, To, playing time, file size; src: TextMouth/Views/Export/SpeechExportOptionsView.swift, TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/Models/SpeechExportWording.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/SpeechExport/SpeechExportText.swift -->

- To export a passage, select it in Plain Text or Formatted Text before you open Export from the reader.
  On the Mac, pause reading to select words in Plain Text.
  Select a whole [equation](what-textmouth-reads.md#equations) to keep its reading, such as `a/b` for a fraction.
  If a book's own page gives you only the letters, select the passage in Plain Text.
- Check "Text as spoken audio".
  The dialog reads the book's headings and counts the words to speak.
  While it reads, it says "Reading the book's headings…".
  If the text can't be read, it says "This book's text can't be read, so it can't be spoken into an audio file."
- The options follow the checkbox, in this order.
  They are dimmed while an export runs.
  - After an export that was cut short, a line about the chapters it spoke, and a button that discards them (see [Going on with an export](#going-on-with-an-export)).
  - Format, a pop-up with M4B, M4A, MP3, Apple Lossless, FLAC, WAV, AIFF, and CAF.
    See [Formats and chapters](#formats-and-chapters).
  - "Selected text", a checkbox offered when the selection has words to speak.
    Check it for just those words in one chapter.
    Uncheck it to return to the range you chose.
  - From, a pop-up of the book's beginning, "Beginning of the book", and each heading.
    Its hint is "Where the audio begins: the book's beginning, or a heading."
  - To, a pop-up of each heading and "End of the book".
    Its hint is "The heading whose section ends the audio, with its subheadings, or the end of the book."
  - Speed, a slider, read as a value such as "200 words per minute".
    Its hint is "How fast the voice speaks in the file."
  - Pitch, a slider, read as "Normal (1.0x)" or "1.5x".
    Its hint is "How high the voice sounds in the file."
  - The estimated playing time and size of the finished file, as in "About 1 hour of audio, 50 MB."
    The time changes with the passage and speed, and the size also depends on the format.
    The estimate uses the actual length of any chapters already spoken that it can use again.
  - A line naming the voice, as in "Voice: Moira", and a line about Apple's licence.
- A heading is listed as the headings panel says it, as in "Chapter 3 - level 1", or "Skipped, Notes - level 2" for one you skip.
- With "Selected text" on, From and To go away.
  With it off and no headings, the options say "This book has no headings, so all of it is exported."
- The options have no group of their own.
  VoiceOver reaches them one after another, right after the checkbox, as it does the braille options (see [Exporting braille files](exporting-braille.md)).
- The voice, speed, and pitch start from what the book is read with: its own, [its feed's or its folder's](own-voice-and-speed.md), or the global ones.
  Only after an export that was cut short do the speed and pitch start as that export's.
  While the system finds the voice, you can still choose which files to export.
  Export waits for the voice unless you uncheck "Text as spoken audio".

## Formats and chapters
<!-- id: export-spoken-audio-mp3-chapters; keys: 255 chapters, 999 chapters, chapter marks, M4B, MP3, FLAC, Apple Lossless, CAF; src: TextMouth/Models/SpeechExportWording.swift, TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift, TextMouth/Services/SpeechExport/SpeechExportEncoder.swift, TextMouth/Services/SpeechExport/SpeechExportText.swift, TextMouth/Services/SpeechExport/SpeechExportJob.swift -->

Each heading with something to speak starts a chapter.
An introduction before the first heading gets a chapter of its own.
Empty sections and headings you skip take no chapter.
On both the Mac and the iPhone, the recording includes your punctuation pauses and the book's [Pause between headings](book-information.md#pause-between-headings).
At None, the export keeps its usual half second between chapters.
If you choose a length, it replaces that half second and comes just once before a group of consecutive headings.
The estimate includes this silence at every speed.
Selected text makes one chapter, with no pause added at either end.
In a selection or a whole book, the voice joins words across [soft hyphens](what-textmouth-reads.md#soft-hyphens), just as in the reader.

- M4B is an audiobook.
  M4A and MP3 play in more apps.
  M4B and M4A mark every chapter.
- Apple Lossless and FLAC keep the voice's sound in larger files.
  Apple Lossless makes an M4A with every chapter marked.
- MP3 marks the first 255 chapters and FLAC the first 999.
  You still hear the whole passage.
  If it has more chapters, a line follows Format, as in "MP3 marks the first 255 chapters out of 300.
  M4B marks them all."
- WAV, AIFF, and CAF make the largest files.
  TextMouth reads their markers as chapters, though many players ignore them.

## While it runs
<!-- id: export-spoken-audio-while-running; keys: Speaking chapter, Encoding, Stop, kept chapters, Speech Export folder, Quitting TextMouth, Command-Q; src: TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/Services/SpeechExport/SpeechExportEncoder.swift, TextMouth/Services/SpeechExport/SpeechExportStore.swift, TextMouth/Services/SpeechExport/SpeechExportsUnderWay.swift -->

- While the voice speaks the next chapter, TextMouth writes the finished one into the file.
  Progress follows the voice, as in "Speaking chapter 2 of 12…".
  After the last chapter it says "Encoding the audio file…" while TextMouth finishes the file.
- The file is named after the book and the range, as in "Middlemarch - Audio", "Middlemarch - Chapter 2 to End", or "Middlemarch - Selected text".
- Stop keeps the chapters already spoken for a week.
  Its hint is "Stops the export and keeps the chapters already spoken for a week, until a different spoken audio export starts, or until the book's voice, text, substitutions, or pauses change.
  Exporting the same range at the same speed and pitch goes on from them."
- The end says what was kept: "Chapters kept for a week: 5 of 12.
  They stay until a different spoken audio export starts, or until the book's voice, text, substitutions, or pauses change.
  To go on from chapter 6, export the same range at the same speed and pitch."
  There is a form for all chapters and one for a single chapter.
- Kept chapters live in this Mac's Caches folder, in a folder named Speech Export.
  TextMouth deletes those older than a week as it launches, and macOS may empty the folder when the disk runs low.
- Quitting TextMouth during an export stops it as Stop does, then quits.
  It waits at most 5 seconds.
  - A small window titled "Quitting TextMouth" appears, and VoiceOver says: "TextMouth is finishing up before it quits: stopping a speech export with the chapters it finished kept.
    It quits when that is done."
    With several exports it says "stopping 2 speech exports with the chapters they finished kept".
  - Pressing Command-Q again, or choosing Quit in the Dock again, says the same words again and does not cut the export off (0.4.4).
  - Logging out, restarting, or shutting down waits for the export to stop, up to 5 seconds, and is not cancelled.
- The spoken chapters are deleted only after the finished file is in the chosen folder, so a file that can't be put there loses no chapters.

## Going on with an export
<!-- id: export-spoken-audio-go-on; keys: resume, cut short, quit, already spoken, Discard Spoken Chapters, kept chapters, a week; src: TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/SpeechExportWording.swift, TextMouth/Services/SpeechExport/SpeechExportStore.swift -->

- An export that Stop, a quit, a crash, or a chapter the voice can't speak has cut short can go on within a week.
  Check "Text as spoken audio" for the same book to get that export's format, range, speed, and pitch.
  TextMouth builds the file again from the kept chapters and speaks only the missing ones.
  A chapter interrupted partway starts from its beginning.
- For "Selected text", select the same words again before opening Export.
  The note beside the recording remembers the choice without storing the selected words.
  If you change the selection, check what the first line says before you export.
- The first line after the checkbox says how much is spoken, as in "Chapters already spoken: 5 of 12, 310 MB."
  It isn't announced; VoiceOver reads it on the way to the options.
- The line goes on with what Export does with these chapters, and changes with the options:
  - "With these options, the export goes on from chapter 6."
    So it does in another format too.
  - "With these options, only the audio file is left to make."
  - "With these options, the export deletes them and starts over.", for another range, speed, or pitch.
  - "The book's text or the way it is spoken has changed, so the export deletes them and starts over.", for a new text, voice, substitution rule, or pause.
- If an update of the voice changed the form of its sound, the kept chapters can't be joined to new ones.
  The export then speaks all of them again.
- The button after the line, Discard Spoken Chapters, asks no question.
  Its hint is "Deletes them at once.
  The next export starts over."
  VoiceOver goes on to Format, where you hear "Spoken chapters discarded."
- Only one export's chapters are kept.
  In another book's dialog the line says "Exporting this book deletes the chapters already spoken of “Middlemarch”: 5 of 12, 310 MB."
- While spoken audio is being exported in any window, there is no such line.

## When a book can't be spoken
<!-- id: export-spoken-audio-refusals; keys: Personal Voice, no voice, disk space, 4 GB, 2 GB, silence, -60 dBFS, spoken chapters folder; src: TextMouth/Services/SpeechExport/SpeechExportError.swift, TextMouth/Services/SpeechExport/SpeechExportSpace.swift, TextMouth/Services/SpeechExport/SpeechExportVoice.swift, TextMouth/Services/SpeechExport/SpeechChapterRenderer.swift, TextMouth/Services/AudioExport/AudioExportConversion.swift -->

- If the estimate is over 4 GB for WAV or 2 GB for AIFF, the line after Pitch gives the limit and the size needed.
  Choose CAF or a compressed format.
  If the actual recording grows past the limit, the completed chapters stay for a retry in another format.
- Leave room for the spoken chapters as well as the finished file and any copy needed to save it.
  A refusal for lack of space before speech starts leaves an earlier export's chapters alone.
- Before speaking, Export checks for these problems.
  - A Personal Voice: "“Ana” is a Personal Voice, which macOS can't record to a file.
    Choose another voice with the Book Settings button in the reader, then export again."
  - No voice: "No voice is installed.
    Add one in System Settings, Accessibility, Spoken Content, then export again."
  - Too little disk: "The disk lacks room: this needs about 400 MB, and TextMouth keeps 1 GB free.
    Free some space, then export again."
  - A second export: "TextMouth exports one spoken audio file at a time.
    Export this once the current one has finished."
  - Nothing to speak: "The part of the book chosen has no words to speak."
  - Headings that changed: "The book's headings changed after the dialog opened.
    Reopen it and choose the range again."
- A chapter the voice can't speak fails the whole export:
  - "The voice made no sound for “Chapter 3”.
    Check that it speaks the book's language."
  - "The voice stopped partway through “Chapter 3”, and TextMouth stopped waiting."
  - Sound counts when the chapter's loudest sample rises above 0.001, which is -60 dBFS.
    The chapters spoken before the failing one are kept.
- Export refuses the folder where spoken chapters are kept, for any kind of export, and anything inside it: "Export can't write into the folder where TextMouth keeps spoken chapters, which it empties.
  Choose another folder."

## A caution about listening
<!-- id: export-spoken-audio-caution; keys: listening during export, reading jumps back; src: TextMouth/Services/SpeechExport/SpeechExportJob.swift -->

- While a spoken-audio export runs, listening to a book in TextMouth hasn't been tested.
  If the reading jumps back to words it has already said, stop the export or pause the reading.

## What is not done yet
<!-- id: export-spoken-audio-not-done; keys: time ranges, premium voices, neural voices, hand checks; src: TextMouth/Services/SpeechExport/SpeechChapterRenderer.swift, TextMouth/Views/Export/SpeechExportOptionsView.swift; status: incomplete; issues: DR28 -->

- You can't choose a passage by its playing time.
- Premium and neural voices were not measured.
- Reading the options, estimates, and refusals with VoiceOver and a braille display, and the return from Discard Spoken Chapters, still need a hand check.
