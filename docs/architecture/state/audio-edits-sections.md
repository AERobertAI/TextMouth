# Audio edits in books of sections
<!-- id: audio-edits-sections; keys: DAISY, Edit Audio, sections, DR30, manifest.json; src: TextMouth/Services/AudioEditing/AudioEditorTracks.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/AudioEditorModel+Selecting.swift, TextMouth/Views/AudioEditor/AudioEditorMarkersSheet.swift, TextMouth/Phone/PhoneAudioEditor.swift, TextMouthProductionTests/AudioEditorOpeningTests.swift -->

Part of [Audio edits](audio-edits.md).

`AudioEditorTracks.of` offers the files in `segments` in order of first use.
The Mac and iPhone share the chooser's list and `AudioEditSession`.
The session derives read-only markers from the start of each clip in the selected file.
Only markers the listener drops go in the edit list.

## Section times
<!-- id: audio-section-times; keys: AudioSectionClock, silence removal, shared clip, empty clip, heading pause, pages, undo; src: TextMouth/Models/AudioEditTimeline.swift, TextMouth/Services/AudioEditing/AudioFilterProcessor.swift, TextMouth/Services/AudioEditing/AudioSectionClock.swift, TextMouth/Services/AudioEditing/AudioSectionEdit.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift, TextMouthProductionTests/AudioEditTimelineTests.swift, TextMouthProductionTests/ReaderHeadingPauseTests.swift, TextMouthProductionTests/AudioClipChainReaderTests.swift -->

`AudioSectionClock` follows sample splices and the gaps the filter actually removed.
A paste belongs to every clip playing at that point, including a clip beginning there.
An append extends the clips still playing up to the end of the file.
Words and bookmarks follow the sample, so a paste at the start of a word moves the word.
The same file can play several times, or overlap itself, with one clock for all its uses.

`AudioSectionEdit` keeps each emptied clip's number for printed pages and unrecorded passages.
`empty` holds the join in manifest.json, beside a millisecond of sound for versions that don't know it.
The reader omits empty clips from the playable chain.
Playback, heading commands and the sleep timer pass over a silent section unless the voice has a turn there.

## Words and places
<!-- id: audio-section-places; keys: transcript, SMIL, FR113, original, bookmark, places.json, sync; src: TextMouth/Models/AudioEditPlaces.swift, TextMouth/Services/AudioEditing/AudioSectionEdit.swift, TextMouth/Services/AudioEditing/AudioSectionSave.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/TranscriptTextBuilder.swift, TextMouth/Parsers/Transcript.swift, TextMouthProductionTests/AudioEditTimelineTests.swift, TextMouth/Parsers/TranscriptTextIndex.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift -->

The original's record in `audioEdits/edits.json` keeps the timings needed to recover a whole cut and expires with the sound.
`AudioSectionHistory.timing` finds them for the words of today, from which the listener can have deleted or corrected some.
Sentences cut together all stand at one join with one time, so each keeps a short digest of its words (`Sentence.words`), which tells it from one deleted beside it (B380).
A transcript made later starts with the edits already saved when it arrived, and an undo that goes further back takes it along.
A transcript of another recording stays as it is, as after a save of any other audiobook.
Save checks that the new reading text still places every sentence.
A cut sentence keeps its words at the join.
A recognized sentence begins where the one before it ended, so a heading's first sentence takes in the pause before the heading.
An edit follows only what the sentence's own section plays of it (`Sentence.heard`), so that none of the words of a cut or moved section stay behind.
A move seldom begins and ends exactly between two sentences.
Each keeps its words in one piece and goes with its longer part (`AudioSectionClock.speech`).
A move that puts a sentence where no section plays it stops the save.

`audioEdits/places.json` identifies each edition by the book's checksum and each use of a file by its chapter, clip number and span.
`AudioEditPlaces.Sections` follows a place from its origin and cancels inverse steps on each file independently.
That recovers a place inside an undone cut while another file still has edits.
A passage mark distinguishes words sharing a time, including sentences left by a cut.
The last chapter's end offset identifies a finished book even on a device receiving the edit later.

## Saving and recovering
<!-- id: audio-section-publish; keys: interrupted save, cancel, package exchange, conflicting recording, unfinished save; src: TextMouth/Services/AudioEditing/AudioSectionSave.swift, TextMouth/Services/AudioEditing/AudioEditBookRender.swift, TextMouth/Services/ImportStaging.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouthProductionTests/AudioSectionSaveTests.swift -->

`AudioSectionSave` stages the entire package, verifies the recording and preview, and rebuilds the manifest, transcript, text and index together.
A converted track's old name is removed only in the private copy, so a later recording under that name survives.
The editor flushes the copy and exchanges it with the unchanged book under both package locks.
Only APFS can exchange two folders (`SavedFile.canSwapItems`), so a save on exFAT or HFS+ is refused before anything is rendered.
Cancellation or failure before the exchange leaves the pending edits in the old package.
After the exchange the unfinished save tells the library which places still need moving.
The editor checks both packages after the exchange.
If another writer changed the displaced book, the editor tries to exchange it back only over its own untouched copy.
If the installed recording has changed, it leaves that recording alone and keeps the displaced book under a quarantine name.
