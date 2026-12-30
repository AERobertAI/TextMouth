# Duplicate books and Replace Existing
<!-- id: duplicate-books-replace-existing; keys: duplicate, Replace Existing, Keep Both, import question; src: TextMouth/Models/ImportDecision.swift, TextMouth/Services/DuplicateReplacement.swift -->

Part of [TextMouth's documentation](../../README.md).

How books are added is in [Adding books](adding-books.md).

## A book that is already in the library
<!-- id: book-that-already-library; keys: Duplicate Book Found, Keep Both, Cancel, same content, hint; src: TextMouth/Models/ImportDecision.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift -->

- When a book's content is already in the library, TextMouth asks whether to keep both, replace the existing book, or cancel.
  The iPhone asks too, in a sheet of its own, and Replace Existing works there as below.
- TextMouth checks the file in your library.
  If you edited a recording in version 0.6.16 or later and add the original again from another folder, TextMouth asks about it too.
  The original still counts as a separate file when TextMouth checks whether it can skip a copy in a ZIP.
- It asks the same when a book was added from the very file you chose, though the file has changed since, or from the same web address.
- A ZIP is kept, whatever After Importing a Book says, when a book in it was skipped and TextMouth couldn't make sure that your library has all of it.
  That holds when the copy in your library is in the cloud or can't be read, or when the ZIP holds a TextMouth package (.tmb), whose place, bookmarks and edits may differ.
  It holds for a DAISY or BARD braille book too, since TextMouth compares most of its files by name and size only.
  The alert at the end says so.
- After Keep Both or Replace Existing, VoiceOver waits for the last question to close before saying that the import finished.
  The same announcement includes any details about earlier text kept, a transcript left out or chapters named.
  You may hear a count for several books, as in "Imported 2 books."
  The question's Cancel discards the new copy without a finish announcement.
- A feed's episode or article holding the same file doesn't count.

### What the duplicate question says
<!-- id: duplicate-question-words; keys: matches, Replacing keeps, Trash, hint, transcript file, recording, incomplete copy; src: TextMouth/Models/ImportDecision.swift, TextMouth/Views/Library/ImportDecisionSheet.swift -->

- The question says which file matches which book, as in "“Moby-Dick.epub” matches “Moby-Dick”, already in your library.
  Replace the existing copy, or keep both as separate books?", and then, after a blank line, what Replace Existing keeps of the existing copy and where its files go:
  - For a text book: "Replacing keeps the existing copy's reading position and bookmarks, moved to their words in the new text where found, and its settings, folder, and place on the reading list.
    TextMouth saves the edited text in Book Settings under Kept Copies.
    It won’t apply those edits to the new text."
  - For an audiobook: "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list, and its transcript when the audio is the same.
    Edits of its audio or of its manifest are not kept."
  - For an audiobook whose new copy came with a transcript file beside its audio (see [Transcribing an audiobook](transcribing.md)), the sentence says which transcript will stay:
    - Kept: "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list, and its transcript when the audio is the same, rather than the transcript file found beside the new copy's audio.
      Edits of its audio or of its manifest are not kept."
    - Replaced: "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list.
      The transcript file found beside the new copy's audio replaces the existing copy's transcript.
      Edits of its audio or of its manifest are not kept."
  - For a book read aloud from text whose new copy is an EPUB [imported as its narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration), or a DAISY audio book with timed words: "The new copy plays the book's recording.
    Replacing the text copy moves your reading position and bookmarks to matching words or estimated times.
    You keep your bookmark notes, folder and place on the reading list.
    Settings for this book don't carry over."
  - In the other direction, "The text replaces the recording.
    You keep your bookmark notes, folder and place on the reading list.
    Settings for this book don't carry over.
    Your reading position and bookmarks move to matching words or estimated places in the text."
  - For any other pair of a recording and a text, you hear this warning.
    "One copy is played from a recording and the other is read aloud from text, so replacing keeps only the existing copy's folder and place on the reading list, not its reading position, bookmarks and their notes, or settings."
  - Look for replaced edits in [Kept Copies](kept-copies.md).
  - One more sentence follows, by Move to Trash instead of deleting, under Removal Behavior in the Storage tab of the Mac's Settings.
    "The existing copy's files go to the Trash, but putting them back won't return that copy to your library." while it is on, and "The existing copy's files are deleted permanently and cannot be recovered." while it is off, and always on the iPhone.
    When [another book uses the same files](removing-books.md#two-books-that-use-the-same-files), it is "The existing copy's files stay because another book in your library uses them."
  - An incomplete copy adds "The copy just imported is incomplete." and what it lacks.
- The Replace Existing button's hint says "Puts the new copy in place of the one already in the library, keeping the existing copy's reading position, bookmarks, and settings."
  For a recording in place of its text, it says "Replaces the copy in your library with the recording.
  Your reading position and bookmarks move to matching words or estimated times."
  For text in place of its recording, the hint repeats the sentence about matching words or estimated places in the text.
  For any other recording and text, it promises only the folder and place on the reading list.

## What Replace Existing keeps
<!-- id: what-replace-existing-keeps; keys: same ID, carried over, new copy, replaced book; src: TextMouth/Services/DuplicateReplacement.swift -->

### Which transcript an audiobook keeps
<!-- id: replace-keeps-which-transcript; keys: transcript file, sidecar, Attach Transcript, recognition, TranscriptOutcome; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/TranscriptPairing.swift -->

Which transcript an audiobook keeps (0.4.2), when both copies have one and the new copy's came from a file beside its audio:
- The existing copy's transcript stays when recognition made it, when you edited it or cleaned it up, or when this TextMouth can't tell, as for one made by a later version or one only in the cloud.
  It stays only when the audio is the same, as below.
- The existing copy's transcript gives way to the file when it came from outside, from an attached file or a podcast, and you never edited or cleaned it up.
- The transcript of an [EPUB imported as its narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration), or of a DAISY audio book, is the book's own text, not a file.
  A corrected edition brings its new words, unless you edited or cleaned up the existing copy's transcript, or made it by recognition.
  Such a transcript stays when the audio is the same, and the question doesn't tell you which will happen.
- For a file, the question tells you which of the two will happen before you answer.
- After the answer, when a file was not used, VoiceOver hears "“lecture.vtt” beside the audio wasn't attached: Replacing kept the existing copy's transcript.
  To use it, open the book and choose Attach Transcript… from the Book menu."
  On the iPhone it ends "choose Attach Transcript… in Book Actions."
- When each of several tracks brought a file, one sentence names them together and gives no Attach Transcript… advice, since that command takes one file for the whole book.
  "The transcript files beside the audio weren't attached: Replacing kept the existing copy's transcript."

### What else the new copy keeps
<!-- id: replace-keeps-details; keys: date added, manual order, last opened, Book Info edits, voice, speed, pitch; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/Book+OwnSettings.swift -->

Replace Existing makes the new copy the same book as the existing one, under the same ID, so it keeps more than the question names:
- It keeps the existing copy's date added, manual order in its folder, last opening and the details you edited by hand in Book Settings.
  Two recordings or two text books also keep the book's own voice, speed, pitch, end-of-book choice and skip units.
  - A book that shows its formatted text [one page at a time](reader-pages.md#one-page-at-a-time-in-formatted-text) goes on doing so, and one from a web address reloads as often as before.
  - A web page you set to [Article only or Whole page](book-information.md#web-address-and-reading) is read that way again.
  - Everything else is the new copy's: its file and text, and its title and author where you edited neither.
- It keeps [the descriptions of the book's pictures](describing-pictures.md), the computer's and those you changed, wherever the new file holds the same picture.
  A new copy that came with descriptions of its own keeps those instead, and a password-protected document can hold none.
- It keeps the original audio TextMouth kept for the existing copy, though its audio edits are not kept: the files as they were before their import converted them, the audio as it was before its first edit, and a recording's original take.
  - Export copies them out (see [Exporting books](exporting-books.md)).
  - They stay as long as the book: the setting Original audio doesn't delete them.
  - Where the new copy has other originals of its own, the existing copy's go into a folder beside them, with letters and digits for its name.
  - If the copies have different original takes, TextMouth stops and tells you why.
    Choose Keep Both to keep both books with their own takes.

### Places in a text book
<!-- id: replace-keeps-places-text; keys: bookmarks, reading position, skipped headings, PlaceRelocator, words moved; src: TextMouth/Models/PlaceRelocator.swift, TextMouth/Services/DuplicateReplacement.swift -->

- The reading position, the bookmarks with their notes, and the skipped headings of a text book [move to their words](reader-book-end.md#places-follow-their-words) in the new text, as when a book's text is read again, and a place whose words are not found stays where it was saved.
  - They move from the existing copy's text only when that is the text they were saved in.
  - From text saved in an editor without TextMouth's taking the edit, they are found by their words in the new text alone.

### Places in an audiobook
<!-- id: replace-keeps-places-audio; keys: tracks, PlaceClock, TrackPlaces, time on recording, skipped headings; src: TextMouth/Models/TrackPlaces.swift, TextMouth/Models/PlaceClock.swift, TextMouth/Services/DuplicateReplacement.swift -->

- An audiobook's places count time in its recording.
  - Where the new copy has other chapters than the existing one, a book of tracks keeps each place at the same time into the same track, and a skipped heading follows its track.
  - Any other audiobook keeps each place at the same time on the recording, never cut short at the old chapter's end, and keeps its skipped headings aside, skipping nothing (see [When a book ends, and your saved places](reader-book-end.md)).

### Places moved from a text into its recording
<!-- id: replace-keeps-places-narration; keys: narrated EPUB, estimated times, bookmarks moved, approximate position; src: TextMouth/Services/NarratedPlaces.swift, TextMouth/Services/DuplicateReplacement.swift -->

- When a narrated EPUB, or a DAISY audio book with timed words, replaces the same book read from its text, each place goes to the start of the sentence that reads its words.
  In a passage [without a recording](reads-transcripts-and-feeds.md#what-the-narrator-left-out) it stays at its word.
  A place whose words are in neither goes to the nearest words that are.
  Where the recording reads none of the text, as in some picture books, each place goes as far into the recording as it was into the text.
  A skipped heading stays skipped where the recording has a heading of the same words.
- VoiceOver names the bookmarks whose words weren't found, as in "2 bookmarks moved to estimated times in the recording.
  Bookmark 2 and Bookmark 5."
  For your place it says "Your reading position in the recording is approximate."
  If a heading you chose to skip can't be found, you hear "TextMouth will play any recorded parts of “Notes”.
  It couldn't find where to skip them."
- When TextMouth can't work out where the places are, it replaces nothing and says "TextMouth couldn't find your saved places in the recording.
  Both copies are unchanged."

### Places moved from a recording into its text
<!-- id: replace-recording-with-text; keys: recorded words, estimated places, bookmark notes, skipped headings; src: TextMouth/Services/NarratedPlaces.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouthProductionTests/NarratedPlacesTests.swift -->

- When you replace a narrated EPUB or DAISY book with its text, TextMouth looks for the words saved with each place or the sentence you heard there.
  Your bookmarks keep their numbers and notes.
  A book you finished stays finished.
- If TextMouth can only estimate your place from the time, you hear "Your reading position in the text is approximate."
  You also hear which bookmarks moved to estimated places.
- A skipped heading stays skipped if TextMouth finds one matching heading.
  You hear which headings it couldn't match, and those sections play again.
- If TextMouth can't move your places, it leaves both copies unchanged.

### Copies of edited text
<!-- id: replace-keeps-edited-text; keys: content.md.edited, Edit Text, saved edit, kept copy; src: TextMouth/Services/DuplicateReplacement.swift -->

- The copies of edited text that Edit Text kept for the existing copy go with it into the new copy's package.
  And so does the existing copy's own text, kept as a content.md.edited- copy beside the new text, when it holds an edit you made or a save that no edit took (see [A book's package](book-packages.md)).
  - When such a copy is kept, VoiceOver says, after the answer, "Replaced “X”.
    A copy of the text was saved in Book Settings under Kept Copies.", with X the book's title.

### An audiobook's transcript
<!-- id: replace-keeps-audio-transcript; keys: same audio, proven the same, path size date, cloud only, offer to transcribe; src: TextMouth/Services/DuplicateReplacement.swift -->

- An audiobook's transcript comes along only when the new copy's audio is proven to be the same, without reading the audio whole:
  - A book of one audio file that is the very file transcribed, under the same name or another.
  - The same archive or folder imported again, with every audio file at the same path and of the same size.
    A track whose accented name an earlier TextMouth misread counts as the one with the right name, and its places and transcript stay with it.
  - Every audio file the same by path, size, and date.
  - A file only in the cloud proves nothing.
  - A transcript you edited that stays behind, because the audio is not proven the same, leaves its text beside the new copy as a content.md.edited- copy too, and an audiobook that kept its transcript is not offered for transcription afterwards.

### Braille file characters
<!-- id: replace-keeps-braille-characters; keys: BRF, BRL, Eurobraille, six-dot, braille ASCII, Book Information; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Parsers/BrailleFileCode.swift -->

- A BRF or BRL book keeps the braille file characters it is read with (see [Book Settings](book-information.md)).
  - When the new copy is the very same file, TextMouth reads it again in those characters if the copy was read in others and its bytes are not certainly Unicode braille patterns.
  - When the copy can't be read so, nothing is replaced, and the question stays, with the reason, as in "“Ledger” can't be read as Eurobraille, six-dot (German-speaking countries): Line 3 holds “é”, which is not Eurobraille.
    Nothing was changed."
  - A copy with other bytes keeps what its import read.

### Braille code
<!-- id: replace-keeps-braille-code; keys: Braille Code pop-up, UEB, liblouis table, Braille setting; src: TextMouth/Services/DuplicateReplacement.swift -->

- A braille book keeps the braille code its existing copy is read with: when the new copy is the very same file and was translated with another code, TextMouth reads it again with the existing copy's.
  A BRF or BRL book whose characters and code both differ is read again once, with both.
  A book's code does not record whether you chose it in Book Settings' Braille Code pop-up or it was only the Braille setting when the book was added, so after changing the setting, importing the same file again and choosing Replace Existing keeps the old code.
  Choose the new one in Book Settings afterwards.
  A code this Mac no longer offers, as one of VoiceOver's tables a macOS update removed, stops the replacement by name, so the code is never lost without a word.
  Nothing is replaced and the question stays, and choosing another code for the existing copy in Book Settings, or Keep Both, is the way on.
  A copy with other bytes, such as a second edition, keeps the code its import read it with.

### Text encoding
<!-- id: replace-keeps-text-encoding; keys: Text Encoding pop-up, charset, byte order mark, Shift JIS, guessed encoding; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Parsers/TextEncodingGuesser.swift -->

- A book with a [Text Encoding](book-information.md#text-encoding) choice in Book Settings keeps the encoding you chose there, when the new copy is of the same format and both of these hold:
  - The choice was yours.
    Automatic, and an encoding TextMouth guessed, are what the new copy's own import does, so there is nothing to carry.
  - The choice is about this file: the new copy is the very same file, or its bytes name no encoding of their own (no byte order mark, no valid UTF-8, no declaration) and every byte reads in the encoding you chose.
  - A new copy that names its encoding, or that your choice can't read, is not the file the choice was made about: it keeps what its import read, and Replace Existing goes ahead.
    The very same file that your choice can't read is refused, with the reason, as in “Moby-Dick” can't be read as Shift JIS (Japanese): it holds bytes that are not valid in that encoding.
    Nothing was changed.

### When the old copy's files are removed
<!-- id: replace-keeps-old-files-removed; keys: ORPHAN_ID_LISTED, put back from Trash, package, old copy left beside; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/FileImportService.swift -->

- The existing copy's files are removed only once the library holds the new copy, so a stop at any moment leaves the old book whole, or the new copy with everything carried over.
  - An old copy left beside the new one, or put back from the Trash with Finder, is never added to the library as a second book: its package names the book the new copy now is, and the debug log records an ORPHAN_ID_LISTED line for it at the launch that finds it.
- When another book uses the same files, they stay for it, as the question says.

## While Replace Existing works
<!-- id: while-replace-existing-works; keys: spinner, Replacing, off the main thread, still carrying out your last answer, changed while being replaced; src: TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Models/ImportDecision.swift -->

- Replace Existing makes the new copy ready off the main thread, so TextMouth's windows and VoiceOver stay responsive while a long braille book is read again in the code its old copy was read in.
- The question's sheet dims its buttons, shows "Replacing “X”.
  This can take a moment." with a spinner, and, if the work is still going after a second, VoiceOver hears the same words once.
- Another answer to the same question meanwhile does nothing and says "TextMouth is still carrying out your last answer.
  Wait until it finishes."
- When the work ends, TextMouth checks that nothing changed under it: the question is still the one being asked, the library is not moving, the existing copy is the one the work was made from, and it is still free to replace.
  If anything changed, the new copy is put back as its import published it, both copies stay as they were, and the question stays with the reason, as in "“X” changed while it was being replaced, so TextMouth left both copies as they are.
  Choose Replace Existing again."
- Quitting waits for the work, as it waits for a text that is read again.

## When Replace Existing waits
<!-- id: when-replace-existing-waits; keys: open in a reader, being transcribed, being exported, audio editor, cloud, Error; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/FeedBookUse.swift -->

- Replace Existing waits
  - while the existing copy is in use,
  - while its text is being read again in another encoding or with another braille code (see [Book Settings](book-information.md)),
  - while something it would keep is only in the cloud, where nothing is downloaded for it,
  - with sync on, while a file besides the book itself is only in the sync folder or TextMouth can't tell which files need downloading,
  - and while TextMouth moves books between folders or rebuilds its data directory.
- After Remove Download, you can still use Replace Existing or Reload from Web if only the book's own file or tracks are away.
  If a transcript, an edit or a saved original is away too, download the book first.
- The question stays open, nothing has changed, and the reason appears above its buttons, which VoiceOver reads as "Error: " and the sentence, and speaks once as it appears.
- Once the cause is gone, choose Replace Existing again.
- With X the title of the existing copy, the sentences are:
  - Open in a reader, on the Mac: "“X” is open in a reader.
    Close it, then choose Replace Existing again."
    On the iPhone, Replace Existing closes the book itself and saves your place, and its hint ends with "“X” stops playing." while the book plays.
  - Being transcribed: "“X” is being transcribed, and replacing it now would lose the transcript.
    Wait until the transcription ends, or cancel it, then choose Replace Existing again."
  - Being exported: "“X” is being exported, and replacing it now would stop the export.
    Wait until the export ends, then choose Replace Existing again."
  - Its audio being edited in the audio editor, or saved from it: "The audio of “X” is being edited.
    Close the audio editor or wait for it to save, then choose Replace Existing again."
  - Its text being read again in another encoding, from the Text Encoding pop-up in Book Settings: "TextMouth is reading “X” again in another encoding.
    Try again when that finishes."
  - Its text being read again with other braille file characters, from the Braille File Characters pop-up in Book Settings: "TextMouth is reading “X” again with other braille file characters.
    Try again when that finishes."
  - Its text being read again with another braille code, from the Braille Code pop-up in Book Settings: "TextMouth is reading “X” again with another braille code.
    Try again when that finishes."
  - Being replaced already: "TextMouth is replacing “X” with the new copy.
    Try again when that finishes."
    Edit Text, Redo Text Extraction, a re-read from Book Settings, and a reader opening the book say it too, until the replacement ends.
  - Files only in the cloud: "Some files of “X” are only in the cloud, and replacing it now would leave them behind.
    Download the book, then choose Replace Existing again."
  - Books moving between folders: "TextMouth is moving books between folders.
    Wait until that finishes, then choose Replace Existing again."
  - The data directory being rebuilt: "TextMouth is rebuilding its data directory.
    Wait until that finishes, then choose Replace Existing again."

## When a replacement fails
<!-- id: when-replacement-fails; keys: Could not replace duplicate, edited text, library index; src: TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/DuplicateReplacement.swift -->

- A replacement that fails leaves the question open with "Could not replace duplicate: " and the reason, and both copies as they were, the new copy as it was imported.
- Beside the one about [a recording's places](#places-moved-from-a-text-into-its-recording), two reasons are TextMouth's own words:
  - "TextMouth couldn't keep the edited text of the copy in your library beside the new copy's text, so it left both copies as they are."
  - "TextMouth couldn't save the library's index, so it left both copies as they are."
- Any other failure gives the system's own reason.
- When a replacement is undone, TextMouth puts back only the files it wrote itself: a change you saved meanwhile stays, and so do the earlier copies.

## When the replaced copy's files can't be removed
<!-- id: when-replaced-copy-files-cant; keys: could not be moved to the Trash, Move to Trash instead of deleting, hidden name; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/RemovalWording.swift -->

- When the new copy has taken the place of the existing one but the existing copy's files cannot be removed, the replacement stands.
  And the library's alert says "The new copy replaced “X”, but the old copy's files could not be moved to the Trash and stay in its folder: " and the system's reason.
  With "deleted" in place of "moved to the Trash" while Move to Trash instead of deleting is off.
- With the Trash off, TextMouth first renames the old package to a hidden name, then deletes it, and what cannot be deleted stays hidden until the next import into that folder removes it.

## A replaced book open in Edit Text
<!-- id: replaced-book-open-edit-text; keys: Edit Text has stopped, Edit Manifest, editor session; src: TextMouth/Models/BookTextEditWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift -->

- If the replaced book was open in Edit Text, VoiceOver says, once, "Edit Text has stopped for X, since a new copy replaced it.
  Choose Edit Text again to edit the new copy's text.", with X the book's title, so that you are not left saving into an editor nothing listens to (see [Editing a book's text](editing-book-text.md)).
- An Edit Manifest session for the replaced book ends without a word.

## Offer to transcribe after importing
<!-- id: offer-transcribe-after-importing; keys: Offer to transcribe, Playback tab, No Thanks, Not Now; src: TextMouth/ViewModels/TranscriptionOffers.swift, TextMouth/Models/TranscriptionWording.swift -->

- With Offer to transcribe after importing an audiobook on, in the Playback tab of Settings, TextMouth asks after each audiobook it imports, on a Mac that can transcribe, whether to transcribe it, after that import's other questions (see [Transcribing an audiobook](transcribing.md)).
- The iPhone asks too, once the switch is on in its Settings, Transcription.

## Questions about imports wait their turn
<!-- id: questions-about-imports-wait-their; keys: queue of questions, ImportDecisionQueue, Return, Escape, Duplicate Book Found 2 of 5; src: TextMouth/Models/ImportDecisionQueue.swift, TextMouth/Models/ImportDecision.swift -->

- These questions wait their turn.
- They are asked one at a time, in the order they arose, in the Library window where the import started, or in another Library window if that one has closed.
- When there is more than one, each title gives its place, as in "Duplicate Book Found, 2 of 5".
- Return chooses Keep Both, Create Folder, or Transcribe, and Escape chooses Cancel, Keep, No Thanks, or Not Now.
- Replace Existing and deleting an original file are never on a key.
- A question that appears while you are working in another window, such as a reader, waits in its Library window without taking focus or speaking.

### A duplicate's new copy waits in the library
<!-- id: duplicate-new-copy-waits-library; keys: .awaitingDuplicateAnswer, Duplicate Copies Moved to the Trash, Put Back, unanswered, Recently Deleted, Recover; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/ImportDecision.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Phone/RecentlyDeletedWording.swift -->

- A duplicate's new copy waits in the library, in a package marked with a hidden file, .awaitingDuplicateAnswer, until you answer.
- If TextMouth closes before you answer, the copy stays out of the library's lists for at least a day, since another Mac sharing the library may be asking the question.
- On the iPhone, the first launch more than a day after the question moves the new copy to [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone).
  Choose Recover there to add it to your library.
  The copy stays until you recover it or delete it yourself, whatever Keep Removed Books For says.
- On the Mac, that launch moves the copy to the Trash, whatever Settings says about the Trash, and says so in an alert titled "Duplicate Copies Moved to the Trash".
  As in "TextMouth moved the new copy of “Moby-Dick” to the Trash, because the question whether to keep it as a duplicate was never answered before TextMouth closed.
  To get it back, open the Trash and choose Put Back."
- For two or three copies it says, with the titles listed as “A” and “B” for two and “A”, “B”, and “C” for three, "TextMouth moved the new copies of “A”, “B”, and “C” to the Trash, because the questions whether to keep them as duplicates were never answered before TextMouth closed.
  To get them back, open the Trash and choose Put Back.", and for more, "TextMouth moved 4 new copies of duplicate books to the Trash, because the questions whether to keep them as duplicates were never answered before TextMouth closed.
  To get them back, open the Trash and choose Put Back."
- The file the copy came from is never deleted.

### When Keep Both and Replace Existing keep the question
<!-- id: when-keep-both-replace-existing; keys: library can't be reached, files gone, waiting mark, Choose Cancel; src: TextMouth/Models/ImportDecision.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift -->

- Keep Both and Replace Existing keep the question, and say why, when they cannot keep the new copy, each sentence naming the book:
  - While the library can't be reached, as when its drive dropped off: "The library can't be reached, so TextMouth can't keep the new copy of “Moby-Dick”.
    Answer again once it is back."
    The copy is intact, so there is nothing to cancel.
  - When the copy's files are gone, taken by another Mac's launch or in Finder: "The files of the new copy of “Moby-Dick” are no longer in the library, so it can't be kept.
    Choose Cancel, then import the file again."
    The original file is kept.
  - When Keep Both cannot take the waiting mark off the copy: "TextMouth could not keep the new copy of “Moby-Dick”.
    Choose Cancel to discard the copy, then import the file again."

### A book opened from Finder
<!-- id: book-opened-from-finder; keys: Finder, Open With, opens after questions; src: TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A book opened from Finder opens once it is in the library and its questions are answered.

### Cancel and the questions
<!-- id: cancel-questions; keys: withdrawn questions, discard copy, offer dropped, ZIP books stay; src: TextMouth/Models/ImportDecisionQueue.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- The progress overlay's Cancel button also withdraws the questions of the imports started before it was pressed, those waiting and any still to come:
  - A duplicate's new copy is discarded.
  - An original file is kept.
  - A ZIP's books stay where they are.
  - An offer to transcribe is dropped.
