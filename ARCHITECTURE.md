# TextMouth architecture

This document explains how TextMouth is put together and, above all, which part of the app owns each kind of state: who keeps it, who may change it, and how everything else finds out about a change.
When a change moves the ownership of some state, update its page in the same branch.

README.md indexes the pages on building, testing, the files in the data directory, and keeping the library in the cloud.
In these pages, paths are relative to the TextMouth source folder unless they start with the name of another top-level folder, and names in the text are the names of Swift types, functions, and properties.

Each part below is a page of its own under docs/architecture, so an agent can read only the parts its task touches.

- [The parts of the app](docs/architecture/parts-of-the-app.md)
- [The libraries](docs/architecture/libraries.md): the six libraries, their layers, and their rules.
- [The two apps and the platform folders](docs/architecture/platforms.md)
  - [The iPhone interface: announcements, text, and sheets](docs/architecture/platforms-phone-interface.md)
  - [The iPhone reader's controls: Book Actions, the timer, skips, and search](docs/architecture/platforms-phone-reader.md)
  - [Feeds on the iPhone: rows, the hub, and focus](docs/architecture/platforms-phone-feeds.md)
  - [Recording and the audio editor on the iPhone](docs/architecture/platforms-phone-recording-editing.md)
- [Launch](docs/architecture/launch.md)
- [Terminal commands in the Mac executable](docs/architecture/terminal.md)
- [Actions for Shortcuts and Siri](docs/architecture/app-actions.md), and the link for Add from URL

## Who owns each kind of state

Each entry names a kind of state, then its owner, who may write it, how others observe it, and the files involved.

### The library, its files, and its caches

- [The library index](docs/architecture/state/library-index.md)
  - [The reading list and feed items](docs/architecture/state/library-index-reading-feeds.md)
  - [Removing books](docs/architecture/state/removals.md): the question, unsaved edits, conversions, and windows.
  - [Books that share a package](docs/architecture/state/shared-packages.md): two rows of one package.
- [Package records](docs/architecture/state/package-records.md)
  - [Package records: places, transcripts, origin, manifests](docs/architecture/state/package-records-places-and-files.md)
- [Audio edits](docs/architecture/state/audio-edits.md)
- [Audio edits in books of sections](docs/architecture/state/audio-edits-sections.md)
- [Audio edits set aside](docs/architecture/state/audio-edits-set-aside.md)
- [Audio edits from another device](docs/architecture/state/audio-edits-two-devices.md)
- [Picture descriptions](docs/architecture/state/picture-descriptions.md): the evidence, the model sentence, descriptions.json, and the marker.
- [Text caches and content indexes](docs/architecture/state/text-caches.md)
  - [Page markers and the page reader's version](docs/architecture/state/page-markers.md)
  - [Kept texts and re-reads](docs/architecture/state/text-caches-rereads-edits.md)
  - [Edited text and Kept Copies](docs/architecture/state/edited-text.md)
- [The data directory](docs/architecture/state/data-directory.md)
- [Cloud state](docs/architecture/state/cloud-state.md)
- [Library sync](docs/architecture/state/library-sync.md): the folder, outbox, and merge.
  - [Library sync: removals](docs/architecture/state/library-sync-removals.md): receipts, held removals.
  - [Library sync: books and rules](docs/architecture/state/library-sync-store.md): blobs, folder access, R1 to R9.
  - [Library sync: what each device holds](docs/architecture/state/library-sync-devices.md): lost, kept, freed books.
- [Preferences](docs/architecture/state/preferences.md)
  - [Preferences: keyboard shortcuts](docs/architecture/state/preferences-shortcuts.md)

### Reading, playback, and windows

- [The reader](docs/architecture/state/reader.md)
  - [The reader's playback and speech](docs/architecture/state/reader-playback.md)
  - [The reader's moves between books, and search](docs/architecture/state/reader-navigation.md)
- [Media playback](docs/architecture/state/media-playback.md)
  - [Speech starts after a stop or a pause](docs/architecture/state/media-playback-speech-stops.md)
  - [The speech engine's queue](docs/architecture/state/media-playback-engine-queue.md)
  - [Audiobook playback, failures, and pitch](docs/architecture/state/media-playback-audio-pitch.md)
  - [Voices](docs/architecture/state/voices.md), and a feed's or folder's own speed
- [The formatted Book content](docs/architecture/formatted-text.md): the web page and its map.
  - [Focus and VoiceOver](docs/architecture/formatted-text-focus.md)
  - [Web links and a text of its own](docs/architecture/formatted-text-links.md)
  - [A book's own document](docs/architecture/formatted-text-own.md)
- [Timers and statistics](docs/architecture/state/timers-and-statistics.md)
- [Windows](docs/architecture/state/windows.md)
  - [Keys: what a press does, and what menus name](docs/architecture/state/key-presses.md)
  - [Windows: sheets and Speak Info](docs/architecture/state/windows-sheets.md)
  - [Book Settings](docs/architecture/state/book-settings.md): the sheet, and reading a book again from it.
  - [Windows, screens and sheets: where VoiceOver lands](docs/architecture/state/voiceover-landing.md)
  - [What VoiceOver does, and how sure we are](docs/architecture/state/voiceover-behavior.md)
  - [Search Library: the window and its search texts](docs/architecture/state/search-library.md)
- [Interface text and language](docs/architecture/state/interface-text.md): the engine, the pack, and the switch.
- [Saving failures](docs/architecture/state/saving-failures.md)

### Imports

- [Imports](docs/architecture/state/imports.md): the import itself, its progress, and pictures.
  - [Folders](docs/architecture/state/imports-folders.md): tracks, unpacked books, room, and originals.
  - [Duplicates](docs/architecture/state/imports-duplicates.md): import questions, duplicates, and Replace Existing.
  - [Web sources](docs/architecture/state/web-sources.md): Add from URL, Reload from Web, and reader mode.
  - [DAISY 3 books](docs/architecture/state/imports-daisy.md): DTBook files, SMIL clocks, and narrated EPUBs.
  - [Audio](docs/architecture/state/imports-audio.md): manifests, conversion, playlists, and Ogg.
  - [Chapters in audio files](docs/architecture/state/imports-audio-chapters.md): lists, markers, cue sheets, and labels.
  - [Audio only FFmpeg reads](docs/architecture/state/imports-audio-ffmpeg.md): the helper, its sandbox, and its limits.
  - [Library books converted](docs/architecture/state/imports-audio-temporary-names.md): a conversion's hidden files, and its commit.
  - [The document formats](docs/architecture/state/imports-documents.md): web archives, SSML, and DTBooks.
  - [Rich text and Word](docs/architecture/state/imports-rtf-and-word.md): the RTF, Word 97-2003, and Word 6 readers.
  - [DOCX, OpenDocument, and Word 2003 XML](docs/architecture/state/imports-office-xml.md): the readers' policies.
  - [Slides, sheets, and iWork](docs/architecture/state/imports-slides-sheets.md): the slide, sheet, compound-file, and iWork readers.
  - [Column names before table cells](docs/architecture/state/table-column-names.md): the switch, headers, marks, and places.
  - [Saved mail](docs/architecture/state/imports-email.md): messages, mailboxes, and the types pickers offer.
  - [RAR archives](docs/architecture/state/imports-rar.md): the RAR decoders, passwords, and the stand-in ZIP.
  - [7z archives](docs/architecture/state/imports-7z.md): the 7z container, coders, filters, and passwords.
  - [Tar archives](docs/architecture/state/imports-tar.md): tar, gzip, bzip2, xz, and Zstandard, and their stand-in paths.
  - [Zstandard](docs/architecture/state/imports-zstd.md): the decoder, its memory bound, its callers, and what it refuses.
  - [Password-protected books](docs/architecture/state/protected-books.md), encrypted readings and recovery after a stopped save.
  - [Kindle books and FictionBook](docs/architecture/state/imports-kindle.md): KFX, MOBI 6, KF8, and FB2.
  - [Braille files](docs/architecture/state/imports-braille.md): BRF, BRL, PEF, and BARD braille books, and their records.
  - [Braille layout](docs/architecture/state/braille-layout.md): headings, paragraphs, page numbers, and running heads.
  - [Braille tables](docs/architecture/state/imports-braille-tables.md): the translator helper, the table check, and the guess.
  - [Braille reading passes](docs/architecture/state/braille-reading-passes.md): emphasis, and what liblouis misreads.
  - [eBraille books](docs/architecture/state/imports-ebraille.md): the eBraille reader and its import.
  - [Index files](docs/architecture/state/imports-index-files.md): Open Book… on a book's index file.
  - [Braille table pack](docs/architecture/state/braille-table-pack.md): the catalog, the pack, the unpacker, and the lists.
  - [Text in other encodings](docs/architecture/state/imports-text-encodings.md): finding and guessing the encoding.
  - [Choosing the encoding](docs/architecture/state/imports-text-encoding-choice.md): the listener's way to mend a guess.

### Feeds, recordings, exports, logs, and the test sandbox

- [Feeds](docs/architecture/state/feeds.md)
  - [Feed options, interface, and arrivals](docs/architecture/state/feeds-interface.md)
- [Recordings](docs/architecture/state/recordings.md)
- [Transcription](docs/architecture/state/transcription.md)
  - [Clean Up Transcript](docs/architecture/state/transcript-cleanup.md): the sheet, and the rules' file.
- [Exports](docs/architecture/state/exports.md)
  - [Exports: the text's formats](docs/architecture/state/exports-writers.md): the walk, and each format's writer.
  - [Exports: braille](docs/architecture/state/exports-braille.md): BRF and PEF, their layout, and equations.
  - [A chapter nested too deeply](docs/architecture/state/exports-deep-chapter.md): the question, and the lines as written.
  - [Exports on the iPhone](docs/architecture/state/exports-iphone.md): the delivery seam, kept folder, memory check.
- [Logs](docs/architecture/state/logs.md)
- [The hosted-test sandbox](docs/architecture/state/hosted-test-sandbox.md)
  - [Hosted tests: views and waits](docs/architecture/state/hosted-test-views.md): controls read as VoiceOver does, redraws, waits.

## The rest

- [Reading a book: the path from library row to spoken audio](docs/architecture/reading-a-book.md)
- [Shared helpers](docs/architecture/shared-helpers.md)
  - [Shared helpers: values, ordering, and wording](docs/architecture/shared-helpers-values.md)
  - [Shared helpers: readers and markup guards](docs/architecture/shared-helpers-parsers.md)
- [Known duplication](docs/architecture/known-duplication.md)
