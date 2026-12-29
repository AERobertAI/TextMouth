# Audio edits in books of sections
<!-- id: audio-edits-sections; keys: DAISY, Edit Audio, sections, DR30, manifest.json; src: TextMouth/Services/AudioEditing/AudioEditorTracks.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/AudioEditorModel+Selecting.swift, TextMouth/Views/AudioEditor/AudioEditorMarkersSheet.swift, TextMouth/Phone/PhoneAudioEditor.swift -->

Part of [Audio edits](audio-edits.md).

`AudioEditorTracks.of` offers the files in `segments` in order of first use.
The Mac and iPhone share the chooser's list and `AudioEditSession`.
The session derives read-only markers from the start of each clip in the selected file.
Only markers the listener drops go in the edit list.

## Section times
<!-- id: audio-section-times; keys: AudioSectionClock, silence removal, shared clip, empty clip, heading pause, pages, undo; src: TextMouth/Models/AudioEditTimeline.swift, TextMouth/Services/AudioEditing/AudioFilterProcessor.swift, TextMouth/Services/AudioEditing/AudioSectionClock.swift, TextMouth/Services/AudioEditing/AudioSectionEdit.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift, TextMouthProductionTests/AudioEditTimelineTests.swift, TextMouthProductionTests/ReaderHeadingPauseTests.swift -->

`AudioSectionClock` follows sample splices and the gaps the filter actually removed.
A paste belongs to every clip playing at that point, including a clip beginning there.
An append extends the clips still playing up to the end of the file.
Words and bookmarks follow the sample, so a paste at the start of a word moves the word.
The same file can play several times, or overlap itself, with one clock for all its uses.

`AudioSectionEdit` keeps each emptied clip's number for printed pages and unrecorded passages.
The `empty` flag distinguishes a join at zero from a clip open to the end of the file.
The reader omits empty clips from the playable chain.
Playback, heading commands and the sleep timer pass over a silent section unless the voice has a turn there.

## Words and places
<!-- id: audio-section-places; keys: transcript, SMIL, FR113, original, bookmark, places.json, sync; src: TextMouth/Models/AudioEditPlaces.swift, TextMouth/Services/AudioEditing/AudioSectionEdit.swift, TextMouth/Services/AudioEditing/AudioSectionSave.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/TranscriptTextBuilder.swift, TextMouth/Parsers/Transcript.swift, TextMouthProductionTests/AudioEditTimelineTests.swift -->

The original's record in `audioEdits/edits.json` keeps the timings needed to recover a whole cut and expires with the sound.
A transcript added later starts with the edits already saved when it arrived.
Save checks that the new reading text still places every old sentence, including corrections and passages without a recording.
A cut sentence keeps its words at the join.
A move that splits a phrase or hides its words in a gap stops the save.

`audioEdits/places.json` identifies each edition by the book's checksum and each use of a file by its chapter, clip number and span.
`AudioEditPlaces.Sections` follows a place from its origin and cancels inverse steps on each file independently.
That recovers a place inside an undone cut while another file still has edits.
A passage mark also identifies the words at its time.
Save refuses to reuse an earlier checksum for a different set of splices.

## Saving and recovering
<!-- id: audio-section-publish; keys: interrupted save, cancel, package exchange, conflicting recording, unfinished save; src: TextMouth/Services/AudioEditing/AudioSectionSave.swift, TextMouth/Services/AudioEditing/AudioEditBookRender.swift, TextMouth/Services/ImportStaging.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/Phone/PhoneAudioEditorHub.swift, TextMouthProductionTests/AudioSectionSaveTests.swift -->

`AudioSectionSave` stages the entire package, verifies the recording and preview, and rebuilds the manifest, transcript, text and index together.
A converted track's old name is removed only in the private copy, so a later recording under that name survives.
The editor flushes the copy and exchanges it with the unchanged book under both package locks.
Cancellation or failure before the exchange leaves the pending edits in the old package.
After the exchange the unfinished save tells the library which places still need moving.
If another writer changed the displaced book, the editor tries to exchange it back while its own copy is unchanged.
It leaves an unverified copy under a quarantine name.
