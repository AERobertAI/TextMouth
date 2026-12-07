# Imports: temporary names of audio conversions
<!-- id: imports-audio-temporary-names; keys: temporary file, conversion name, exFAT, long file name; src: -->

Part of [Imports: audio](imports-audio.md).

## Temporary names of conversions
<!-- id: temporary-names-conversions; keys: temporary file, .audio-conversion.m4a, long file name, exFAT, 255 units, Ogg book conversion, name collision, rename; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/Services/BookContentAnalysisService.swift -->

A conversion is written under the hidden name ImportAudioConverter.temporaryURL(beside:) makes, "`.<UUID>.audio-conversion.m4a`", built from the UUID alone (58 characters), so a track whose name is as long as the file system allows can be converted.
Still, removeLeftovers(in:) finds it, and a downmix's CAF and an earlier version's .ogg-conversion.m4a, by isTemporaryName(_:).
Then givingFinalName takes the track's stem with .m4a, else "STEM 2.m4a" and on, each by one RENAME_EXCL rename (renameWithoutReplacing).
Also candidateName(stem:number:) drops whole characters from the end of the stem until the name is at most 255 UTF-16 units (maximumNameLength), each candidate fitted on its own.
A file system that refuses RENAME_EXCL (exFAT answers ENOTSUP) is served by reserving the name with an exclusive create and renaming over the empty reservation.
The library's one-time conversion of its Ogg books (convertOggBooksOnce), convertOggBookAudio(ofBook:), reads a folder book's saved index (BookContentAnalysisService.load) before it converts anything, so a book whose index the commit would refuse waits with no minutes spent and no hidden file made.
Also commitTracks discards the converted files (ImportAudioConverter.discard) when it throws.
