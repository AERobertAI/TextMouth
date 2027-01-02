# Shared helpers: values, ordering, and wording
<!-- id: shared-helpers-values; keys: numbers, wording, ordering, time, strings, sorting; src: -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

## AudioSegment and AudioClipChain
<!-- id: audiosegment-audioclipchain; keys: chapter time, file time, split audio, offset; src: TextMouth/Parsers/AudioSegment.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/Parsers/AudioBookParser.swift -->

AudioSegment and AudioClipChain (Parsers/AudioSegment.swift, Services/AudioPlaybackService.swift): a segmented chapter's clips, never an empty list, and the one conversion between a time in the chapter and a time in a clip's file.
A section also carries its heading's `level` (clamped to 1 to 6), a `nameClip` (the audio that speaks the heading's name), and `headingsBefore` (`AudioSectionHeading`s that begin where it does, which a part whose first chapter starts with it needs); nothing plays a `nameClip` yet.
`bookTitle` is the name the book gave a section, kept when the import named it from its audio and put the name heard in `title` (FMT63, D2): nil for every other section, encoded only when present, and read back as nil when absent or of another kind, so a manifest written before it reads as before.
Nothing puts `bookTitle` back yet: it is for D3.
`AudioBookParser.headings(of:chapterIndex:)` makes a section's headings at the chapter's start, dropping an earlier one with the identity of a later, since the Headings list keys by `Heading.id` and traps on a repeat.

## TimeLeftEstimate and WorkTiming
<!-- id: timeleftestimate-worktiming; keys: ETA, time remaining, rounding; src: TextMouth/Models/TimeLeftEstimate.swift, TextMouth/Models/ImportProgressWording.swift -->

TimeLeftEstimate and WorkTiming (Models/TimeLeftEstimate.swift): what the finished items of a run took, each by its size where that tells its time, and the time the items still to come should take, rounded as it is said.
It is the one estimate the import overlay and the feed downloads section share, worded by ImportProgressWording.timeLeft(_:).

## PlaceClock
<!-- id: placeclock; keys: timestamp, position to time, words per minute; src: TextMouth/Models/PlaceClock.swift -->

PlaceClock (Models/PlaceClock.swift): the clock that names a book's places by times, an audiobook's recording or a text book's words at its speed, and finds the place a time names (P08).
Go to Time, the Headings sheet's Time In, and Copy Reading Position's place count on it (see [The reader](state/reader.md)).
PlaceClock.end is its last chapter at its full length, at the clock's length; span(from:to:) adds a span chapter by chapter, so whole chapters last exactly their durations, where subtracting two times carries the rounding of the running total before them (the Headings sheet's Durations).

## TimeEntry
<!-- id: timeentry; keys: parse time, hh:mm:ss, time field, text input, seconds; src: TextMouth/Models/TimeEntry.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift -->

TimeEntry (Models/TimeEntry.swift): reads a time typed or pasted into one field as people write it, "1:02:03", "62:03", "3723", or "12:04.3", for the audio editor's Go to Time and Insert Silence and the reader's Go to Time (JumpInputValidator.time(_:length:count:)).
Its colons may be full-width ones, and its numbers are read through InterfaceLanguage.decimalInput.

## JSONLines
<!-- id: jsonlines; keys: line number, hand-written JSON, JSONDecoder error, NSJSONSerializationErrorIndex, line to mend; src: TextMouth/Base/JSONLines.swift, TextMouth/Models/TranscriptCleanupRules.swift, TextMouth/Parsers/AudioManifestCheck.swift -->

JSONLines (Base/JSONLines.swift): which line to mend of a JSON text a person wrote by hand, after JSONDecoder refused it (lineToMend(after:)), or the line a value begins on (line(ofValueAt:)).
The decoder names a value but no line, and stops past a comma or quotation mark left out at a line's end, so JSONLines steps over the text to the mistake itself.
It gives no line when no one line is at fault, as for a file without its rules.
The transcript cleanup's rules use it, and the audiobook manifest's check reads Foundation's place through it.

## ProgressObserver
<!-- id: progressobserver; keys: progress bar, ObservableObject, SwiftUI, observation; src: TextMouth/Views/ContentView.swift, TextMouth/Views/Feeds/FeedDownloadProgressSection.swift -->

ProgressObserver (Views/ContentView.swift): a view that observes one progress object alone and draws what its caller makes of it, so the window around it, and the library model, are never redrawn for the progress.
The text cache's overlay and Storage rows, the import overlay, and the feed downloads section (FeedDownloadProgressObserver) use it.

## FeedDownloadWait.reason
<!-- id: feeddownloadwait-networkwait; keys: cellular, low data mode, constrained network, waiting, download reason; src: TextMouth/Services/Feeds/FeedDownloadManager.swift -->

`FeedDownloadWait.reason` (Services/Feeds/FeedDownloadManager.swift) says on an item's row why its download waits: "it downloads once this Mac is on a network without data limits", or the room it needs.
A download refused on a network with data limits says the same in its own message (`FeedFetchError`, FR14).

## Book.hasOwnSettings
<!-- id: book-hasownsettings; keys: per-book settings, kept package, listener state, overrides; src: TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Views/Feeds/FeedWording.swift, TextMouth/Views/Feeds/FeedCommands.swift, TextMouth/Models/Book+OwnSettings.swift -->

Book.hasOwnSettings (Models/Book+OwnSettings.swift): whether a book keeps a setting of its own, a voice, speed, or pitch, skipped headings, its end-of-book choice, or a skip unit.
It is the one rule by which a feed item's package is kept once its file goes (FeedItemPackage.holdsListenerState) and by which Delete Download and the library's Remove name its "own settings" (FeedWording.KeptParts).

## CountWording
<!-- id: countwording; keys: pluralization, count text, grammatical number, plural forms, localized list; src: TextMouth/Base/CountWording.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Views/ContentView.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/TextExtractionProgress.swift -->

CountWording (Base/CountWording.swift): a count with the right singular or plural word, so the screen and VoiceOver say the same thing:
- hours(_:), minutes(_:), and seconds(_:), as in "1 minute", for a count in a setting (a length of time, a reader's or the audio editor's, is the system's own form for a language, from `Base/InterfaceText/InterfaceFormatting.swift`, B151);
- a time kept in tenths of a second (secondsToTheTenth(_:), "0.5 seconds" or "2 seconds", for the gesture time window and the double-press time);
- how far a batch has got, as in "3 of 10 books processed" and "0 of 1 book processed" (part(_:of:), given the total's own line, whose noun agrees with it: ImportProgressWording.count, TextExtractionProgress.count, and OggConversionProgress.count, the progress overlays' counts, REV13);
- and the library's books with its feeds beside them, as in "743 books, 2 feeds" (booksAndFeeds(books:feeds:), FR11), which every count of the library's books uses.

Where episodes and articles are listed beside books, as in Recently Opened and the Reading List, each kind is counted apart, "9 books, 1 article" (listItems(books:episodes:articles:feeds:) and listItems(of:feeds:), of which booksAndFeeds is the case without feed items).
A section is headed the same way, "Books (9), Articles (1)" (booksHeader(of:)).
CountWording.list(_:) is the one "a, b, and c" joiner, which the cloud, removal, feed, shortcut, and filter wording use.
`CountWording.quotedNames(_:)` lists file names in curly quotes, five at most, then "and 2 more".
The named counts are localized plural strings: books, feeds, bookmarks, hours, minutes, seconds, episodes, and articles.
Each is one `InterfaceText.line` call with a number interpolation, and has its English `one` and `other` forms in the catalog (written with `l10n.py plural`), so each language counts by its own rules.
The number is written for the region, so 1,000 books has its separator.
A list of two reads "A and B", and a count of one reads "1 item", since every counted string has a `one` form.
list(_:), listItems, and booksAndFeeds join through the interface locale's list style (`.list(type: .and)`), so the English follows the region too.
In en_US that is "A, B, and C", and in en_GB "A, B and C".
booksHeader and the decimal of secondsToTheTenth are localized strings of their own.
phrase(_:singular:plural:) is English, for the debug log only.
How a count becomes a plural line is in [Localizing TextMouth's code](../developer/localization.md#plural-lines).

## ManualBookOrder and LibraryBookSorter
<!-- id: manualbookorder-librarybooksorter; keys: drag reorder, library sort, tie-break; src: TextMouth/Models/LibraryBookSorter.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Models/ReadingList.swift, TextMouth/Models/LibrarySortState.swift -->

ManualBookOrder and LibraryBookSorter (ViewModels/LibraryViewModel+SortAndOrder.swift, Models/LibraryBookSorter.swift): the library's orderings.
Manual order (by position, then title, then book ID) is the one order a folder's list, Move Book Up and Down, dragging, and Continue to Next Book all follow.
The reading list keeps an order of its own (ReadingList), which Move Book Up and Down and dragging rearrange at the Reading List through the same LibraryReorderTarget.

## Stable sort helpers
<!-- id: stable-sort-helpers; keys: stable sort, code size, generic specialization, binary size; src: TextMouth/Base/StableSort.swift, TextMouth/Models/LibraryBookSorter.swift, TextMouth/Services/Feeds/FeedIndex.swift, TextMouth/Models/LibrarySortState.swift -->

sortedStably, sortStably (Base/StableSort.swift, audit C10, merged as perf/sort-helper): the one copy of the standard library's sort for the app's small and occasional sorts.
Use them in place of sorted(by:), sorted(), sort(by:), and sort().
There are four: `sortedStably(by:)` and `sortedStably()` on a Sequence (the second where Element is Comparable), and `sortStably(by:)` and `sortStably()` on a MutableCollection that is a RandomAccessCollection (the second where Element is Comparable).
The parsers, services, models, view models, and views all use them.

- What each does: it calls the standard library's own sort, so the order is the standard library's, equal elements included.
- Why it is stable: Swift's sort is a stable merge sort in every current release, so equal elements keep their order, and the helpers' comments promise it; replacing a call with a helper changes no order.
- Why it is not specialized: each `sorted { … }` the compiler specializes copies the standard library's merge sort (`_stableSortImpl`, `_merge`, `_mergeTopRuns`, `_insertionSort`) for that closure and element type, 87 copies in all.
  The helper keeps every call to one: each function is `@inline(never)` and carries `@_semantics("optimize.sil.specialize.generic.never")`, which stops the compiler cloning its body for each caller.
  That made the executable 378 KB smaller.
  What it costs is that a comparison goes through the closure's generic entry, which is slower for each comparison.
- Which sorts keep the standard library's: a sort on a hot path or of a whole list.
  LibraryBookSorter's sorts of the whole library (`sorted(_:by:ascending:fileSizes:articles:)` and `latestOpened`, which sort the positions of rows in keys read once) keep it.
  So does FeedIndexFiles.encoded, which sorts every row of a feed's index (`ordered.books.sort(by: isInIndexOrder)`) at each library save.
  The performance baselines time the first, and FeedIndexFiles.encoded says in a comment why it keeps the standard sort.
  Write the helper for a new sort unless it is such a sort.

## One copy of a loop
<!-- id: loops-in-one-copy; keys: dictionaryKeepingFirst, firstByID, grouped(by:), mapPairs, keepingEntries, code size, specialization, TL125; src: TextMouth/Models/Library.swift, TextMouth/Models/LenientFields.swift, TextMouth/Models/ReadingList.swift, TextMouth/Services/OffMainWork.swift -->

At the top of `Library.swift` stand four more loops that the whole app shares, kept to one copy as the sorts above are:
- `dictionaryKeepingFirst(_:)` indexes rows by a key, and the first of two with one key counts, as in a search from the start; `firstByID` does it for folders and bookmarks;
- `grouped(by:)` gives the rows of each key in their own order;
- `mapPairs(with:_:)` goes through two sequences together;
- `keepingEntries(where:)` filters a dictionary.

They cost several times as much for each element as the plain call.
What goes through a whole library as its rows are shown or moved, or through every clip of a recording, keeps the plain call; `[Book]` has a `firstByID` of its own for that.
`LenientFields`, `UnreadableFields` and `OffMainWork` are one copy for every type too, and a field that is missing or fine takes no step that only a repair needs.

## Large values that are shared
<!-- id: shared-large-values; keys: Boxed, indirect case, final class, copy-on-write, LoadedContent, ContentAnalysisSummary, code size, TL125; src: TextMouth/Models/AudioEditPlaces.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/TranscriptCleanup.swift -->

A struct with many fields costs code in every type that holds it, for each copies the fields one by one.
So a large value that travels whole is one reference:
- **Never changed once it is made:** a final class with constants only, as `ContentAnalysisSummary`, `TMBImportSource`, `TranscriptCleanup.Preview` and the reading inside `ReaderViewModel.LoadedContent`.
- **The payload of an enum's case:** an `indirect` case, as in `BookTextEdit.Text`, `BookExportFile.Source` and `AudioEditSetAside.Item`; it stays a plain value.
- **Changed in place:** `@Boxed`, which copies the storage at the first change of a shared one, as `AudioEditPlaces.Mark` and [Book's fields](state/library-index.md#a-books-row-in-memory).
  The mark's fields and their keys stand in its private `Fields`: a property stored beside them would compile and be lost at the next save.

## ListNeighbors
<!-- id: listneighbors; keys: next book, previous book, following element; src: TextMouth/Models/ListNeighbors.swift -->

ListNeighbors (Models/ListNeighbors.swift): the one search for the element beside another in an ordered list, going down or up, which the reading list, a plain folder's books, and a feed's items all use to find what follows a finished book (FR19).

## EndOfBookRule
<!-- id: endofbookrule; keys: end of book, after book, what happens at end, stop, behavior order; src: TextMouth/Models/EndOfBookRule.swift -->

EndOfBookRule (Models/EndOfBookRule.swift): the one place the order of the settings that decide what a book does at its end is written, and what that gives: the behavior, the direction, and the two options that go with it.
The reader's behavior and the settings sheet's picker come from it (see [The reader's moves between books, and search](state/reader-navigation.md)).

## Wording types for sentences
<!-- id: wording-types-sentences; keys: UI strings, localization, SentenceWording, PhoneAppWording, messages, user-facing text, tested wording; src: TextMouth/Models/RemovalWording.swift, TextMouth/Models/EndOfBookWording.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/Models/SpeechRefusalReport.swift, TextMouth/Models/OperationOutcome.swift, TextMouth/Models/ImportDecision.swift, TextMouth/Models/ReadingStatsTile.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/Models/TranscriptCleanupWording.swift, TextMouth/Models/AudioEditWording.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/Models/ReadingListReaderWording.swift, TextMouth/Models/ListeningOptionsWording.swift, TextMouth/Models/FolderSettingsWording.swift, TextMouth/Models/AddToLibraryWording.swift, TextMouth/Models/ReaderTimeWording.swift, TextMouth/Models/FeedDownloadProgressWording.swift, TextMouth/Base/SentenceWording.swift, TextMouth/Phone/PhoneAppWording.swift -->

The wording of each of these is built once for both the screen and VoiceOver, by a type in Models/ (FeedDownloadRemovalWording is in RemovalWording.swift, and SpeechRefusalWording in SpeechRefusalReport.swift):
- RemovalWording: removals;
- FeedDownloadRemovalWording: the Remove of a feed's downloads;
- OperationOutcome: operation results;
- ReadingStatsTileWording: statistics;
- ImportDecisionWording: import questions;
- BookExportWording: Export;
- BookTextEditWording: Edit Text;
- TranscriptionWording: transcription;
- TranscriptCleanupWording: the transcript cleanup;
- AudioEditWording: audio edits;
- ReadingListWording: the reading list;
- ReadingListReaderWording: a book read from it;
- ListeningOptionsWording: the listening options' controls, which Feed Settings and Folder Settings share;
- FolderSettingsWording: the Folder Settings sheet;
- AddToLibraryWording: the Add to Library button and sheet;
- EndOfBookWording: the end of a book, with the one word, "Finished" (EndOfBookWording.finishedProgress, P07), that the library row, Speak Info, Where Am I?, and Copy Reading Position say of a book resting at its end, while the reader's status row keeps its percent and time;
- ReaderTimeWording: the reader's times (its jump fields' labels, refusals, and announcements, the copied place, and the speed named beside time left and total);
- ImportProgressWording: an import's progress;
- FeedDownloadProgressWording: the feed downloads' progress, which says its sizes, its time left, and its lines to VoiceOver as an import's progress does (ImportProgressWording.spokenStatus(title:lines:));
- SpeechRefusalWording: the report of a speech refusal;
- SentenceWording: `joined(_:)`, the one way to put whole sentences, each ended with its own full stop, into a longer text;
  an empty list is "", one sentence is returned as it is, and each pair is joined by a localized pattern (a space in English), so Japanese and Chinese can join with none;
- PhoneAppWording (Phone/PhoneAppWording.swift): the iPhone's shared words (the alert's title and button, Cancel, Close, Save, OK, Play, and the like), each a line whose ID begins with common (common.cancel, common.ok), so one translation serves both apps.

## LibraryInfoWording
<!-- id: libraryinfowording; keys: info sentence, full info, folder info, feed info; src: TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Feeds/FeedWording.swift, TextMouthProductionTests/LibraryInfoWordingTests.swift, TextMouth/Base/CountWording.swift -->

LibraryInfoWording (Models/LibraryInfoWording.swift): every sentence Speak Info says of a book, a folder, or a feed, brief or full, made from facts alone (BookInfoFacts, FolderInfoFacts, and FeedInfoFacts) and pinned by LibraryInfoWordingTests without a window.
It words counts through CountWording, times through TimeFormatting, dates through FeedWording.moment, and a feed's counts through its row's own phrase, FeedWording.countsPhrase.

## TextEncodingWording
<!-- id: textencodingwording; keys: charset, Text Encoding pop-up, Latin-1, code page; src: TextMouth/Models/LibraryInfoWording.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouthProductionTests/TextEncodingChoiceTests.swift -->

TextEncodingWording (Models/LibraryInfoWording.swift, beside LibraryInfoWording): every word of a text book's encoding, made once for the decoder, Speak Info, and Book Settings' pop-up (encodingchoice):
- the label "Text Encoding";
- the notes that say what decided an encoding (describe(name:basis:): guessed, chosen, from its byte order mark, recognized by its bytes, declared in the file, the default);
- the pop-up's hint and values;
- the confirmation's title and message;
- the announcement when a book is read again;
- and the refusals, among them notValid(in:subject:), which the decoder's error (TextEncodingError.invalidForChosenEncoding) and Book Settings' refusal both say, and readingAgainRefusal(bookTitle:), which every entry point that waits for a re-read says.

TextEncodingChoiceTests pins the words.

## Text TextMouth did not write
<!-- id: text-textmouth-did-not-write; keys: kept copy, edited by user, backup, KeptCopyWording; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/TranscriptInstallation.swift, TextMouth/Phone/PhoneKeptCopy.swift -->

- DuplicateReplacement.holdsUnwrittenText(_:of:hasher:) (Services/DuplicateReplacement.swift): the rule for text TextMouth did not write, which is kept beside the text that replaces it (by Replace Existing and by a re-read in another encoding);
- `KeptCopyWording.kept` and `KeptCopyWording.keeps` (Phone/PhoneKeptCopy.swift): the sentences that say where a replaced or refused text was saved, and beforehand that edited text will be saved under Kept Copies;
- and PackageFileBeforeInstall (Services/TranscriptInstallation.swift): the helper that puts back a file a failed step replaced, its bytes and its dates, while the file still holds what that step wrote (a transcript's install or edit, a re-read, and Replace Existing).

## Cloud, recording, editor, and settings wording
<!-- id: cloud-recording-editor-settings-wording; keys: iCloud message, download wording, recording sheet, audio editor strings, book settings strings; src: TextMouth/Models/LibraryCloudWording.swift, TextMouth/Views/Library/DataDirectoryUnavailableView.swift, TextMouth/Views/Recording/RecordingWording.swift, TextMouth/Views/AudioEditor/AudioEditorWording.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift -->

The wording of each of these is built once for both the screen and VoiceOver:
- LibraryCloudWording (Models/LibraryCloudWording.swift): the list's cloud commands, and the refusal of books only in the cloud by operations that never download (LibraryCloudWording.downloadFirst(count:) and notDownloaded(titles:), which a move of the library, Export, and Edit Text share);
- ReaderCloudWording (ViewModels/ReaderViewModel+CloudDownload.swift): a reader's download;
- DataDirectoryUnavailableText (Views/Library/DataDirectoryUnavailableView.swift): the Library Not Available screen;
- RecordingWording (Views/Recording/RecordingWording.swift): the Record window;
- AudioEditorWording (Views/AudioEditor/AudioEditorWording.swift): the audio editor window;
- BookSettingsWording (Views/Reader/ReaderView.swift): a book's own settings, their sheet, toolbar button, and the saving and resetting of its voice, speed, and pitch, which the playback bar and the sheet share.
- PlaybackScopeWording (Models/PlaybackScopeWording.swift): [a place's own voice, speed, and pitch](state/voices.md#a-places-own-voice-speed-and-pitch), on both apps.

## FeedWording
<!-- id: feedwording; keys: RSS strings, podcast, feed interface, labels; src: TextMouth/Views/Feeds/FeedWording.swift -->

FeedWording (Views/Feeds/FeedWording.swift and the files beside it): every word of the feed reader's interface, its rows, sheets, commands, notifications, and announcements, each label made by a function so the hosted tests can pin it.

## FeedItemPackage.removeWhole
<!-- id: feeditempackage-removewhole; keys: delete package, remove folder, idempotent removal, feed item delete; src: TextMouth/Services/Feeds/FeedItemPackage.swift -->

FeedItemPackage.removeWhole(_:in:remove:) (Services/Feeds/FeedItemPackage.swift): the one whole-package removal; a package already gone counts as removed.

## Unopened books and a folder's tree
<!-- id: unopened-books-folder-tree; keys: folder contents, descendants, subfolder, recursive; src: TextMouth/Models/Book.swift, TextMouth/Models/Library.swift -->

Book.isUnopened (Models/Book.swift) and Library.booksInFolderTree(_:) (Models/Library.swift) are the one definition of "never opened" and of "a folder's tree of books" (the library's own books in the folder and below it, never a feed's items).
Book.isUnopened is read by the Unopened category, a row's New badge, Speak Info, a feed item's New and its kept package's test, and the recently opened sort.
Library.booksInFolderTree is read by a folder's emptiness test (hasBooks(inFolderTree:), which stops at the first book), its book counts, and its Speak Info.
Delete Folder… lists the books it removes with booksInFolderTree, and Library.removeFolderAndContents(id:) removes the same books, so a feed's item that names a folder is neither deleted nor dropped.
Library.isPath(_:inTreeAt:) is the one "is this path the folder or below it" rule, by whole path components, which the folders, their sort settings, and the books all follow.

## Array subscript(safe:) in tests
<!-- id: array-subscript-safe-tests; keys: out of bounds, index safety, XCTest helper, optional element, test support; src: TextMouthProductionTests/CollectionTestSupport.swift -->

Array's subscript(safe:) (TextMouthProductionTests/CollectionTestSupport.swift) is the tests' one way to read an element they have not proven is there, so a break in the code under test fails an assertion rather than trapping the test host.

## Audio manifest location and reading
<!-- id: audio-manifest-location-reading; keys: manifest.json, track file names, folder layout, JSON; src: TextMouth/Parsers/AudioManifest.swift -->

AudioManifestLocation and AudioManifest.read(inAudioFolder:) (Parsers/AudioManifest.swift): where an audiobook's manifest lies, at the top of its audio folder or inside its one folder, and how its names are spelled from there.

## AudioTrackPlan
<!-- id: audiotrackplan; keys: track order, chapter levels, pause after track; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/ChapterPauses.swift -->

AudioTrackPlan (Parsers/AudioManifest.swift): the one arrangement of a multi-file audiobook's tracks, their order, titles, group headings and levels, and the pause after each, used by the parser and by ChapterPauses.

## ChapterPauses
<!-- id: chapterpauses; keys: silence between chapters, gap, pause after chapter, manifest pauses, equality; src: TextMouth/Parsers/ChapterPauses.swift, TextMouth/Services/BookManifestEditing.swift -->

`ChapterPauses.pause(afterChapter:headingPause:)` gives the reader one wait at each boundary.
`init(afterEachChapter:)` drops trailing zeros so that manifests with the same pauses compare equal.
`beginsGroup` checks for body text since the previous title, even across chapter files.
The reader and spoken export share that check so consecutive titles have one pause.
The manifest TextMouth writes for a book that had none (pauseBetweenTracksMs 0) is therefore no edit when BookManifestEditSessions.manifest(_:at:arranges:as:tracks:showingPauses:owed:) compares its pauses with an open reader's.

## Heading announcement
<!-- id: heading-announcement; keys: VoiceOver, next heading, announce heading, outline levels, spoken heading; src: TextMouth/ViewModels/ReaderViewModel+Navigation.swift -->

ReaderViewModel.headingAnnouncement(arrivingAt:in:): what a heading jump says, every heading at the place it reaches, the outermost first.

## PackageFileEditing
<!-- id: packagefileediting; keys: external editor, file watcher, NSWorkspace; src: TextMouth/Platform/macOS/Services/PackageFileEditing.swift -->

PackageFileEditing (Platform/macOS/Services/PackageFileEditing.swift) holds what Edit Text and Edit Manifest share:
- the first-use explanation, worded for each kind;
- the app chooser;
- the workspace opener;
- the watcher of a file in a book's package;
- TextMouth becoming active;
- and the announcements kept until it does.

## ObjCException.catching
<!-- id: objcexception-catching; keys: NSException, try catch, Objective-C bridge, crash guard, ObjCException.making, Raised; src: TextMouth/Services/ObjCException.swift -->

ObjCException.catching(_:) (Services/ObjCException.swift) runs a framework call that may raise an Objective-C exception and returns it, so a raise cannot end the app.
It wraps the ObjCExceptionCatcher static library in Vendor/, built as LAME is, with a module map; it is the only Swift file that imports it (B08).
ObjCException.making(_:) runs a call that makes a value through an API that raises for arguments it refuses (the initializers of AVAssetWriterInput and AVAssetReaderAudioMixOutput do, for a sample depth they don't take), and throws ObjCException.Raised instead.
Raised holds the exception's name and reason, and its summary is `<name>: <reason>` for the debug log and for AudioEditError.renderFailed ([The sample depth of a render](state/audio-edits.md)).

## BinaryInteger.zeroPadded
<!-- id: zeropadded; keys: leading zeros, hexadecimal, fixed width, stored keys, locale; src: TextMouth/Base/StringSpelling.swift -->

`BinaryInteger.zeroPadded(toDigits:hexadecimal:)` (Base/StringSpelling.swift) writes ASCII digits for file formats and stored keys, whatever the locale.
A number with more digits keeps them all.

## XMLEscaping
<!-- id: xmlescaping; keys: ampersand, EPUB export, entity, markup injection; src: TextMouth/Base/XMLEscaping.swift -->

XMLEscaping (Base/XMLEscaping.swift): the one escaper of XML text.
XMLEscaping.text(_:) is for an element's content.
XMLEscaping.attribute(_:) is for a double-quoted attribute whose line breaks must read back (tab, line feed, and carriage return as character references).
XMLEscaping.markup(_:) is for markup that an HTML or XML parser reads, in content or in a double-quoted attribute where a tab or line break may stay: it does what text(_:) does, and writes " as &quot;.
Every character XML 1.0 forbids is left out, but a vertical tab and a form feed, which are white space and each become a space, so the words they kept apart stay apart; it walks scalars, as a parser reads.
The feed, OPML, SSML, and export writers use it with [each format's rules for quotes and control characters](known-duplication.md#xml-escaping).
XMLEscaping.lengthKeepingHTML(_:) is for the formatted Book content's page (FR78, [the page](formatted-text.md)): an HTML parser reads back text exactly as long as the text, unit for unit, so offsets into the reading text are offsets into the page.
It escapes as text(_:) does, writes a carriage return as `&#13;` (a raw one becomes a line feed, and with its line feed one character), and NUL as U+FFFD, and leaves out nothing, so it is not for XML.
XMLEscaping.showsNothing(_:) is whether a scalar shows nothing: white space of any width, or a format character such as a zero-width space or a left-to-right mark.
XMLEscaping.hasVisibleText(_:) and the page writer's blank rule both ask it, so a block of em spaces or right-to-left marks is no paragraph.

## MarkdownNesting
<!-- id: markdownnesting; keys: block quote depth, list depth, stack overflow, nested lists; src: TextMouth/Parsers/MarkdownNesting.swift, TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Parsers/MarkdownTree.swift, TextMouth/Export/MarkdownNestingWording.swift -->

MarkdownNesting (Parsers/MarkdownNesting.swift) is the first layer of the guard on Markdown's nesting: one linear pass over a Markdown text's bytes that finds how deep its block quotes and lists can nest:
- a `>` opens a quote, a list marker a list item, a marker after another on the line a list inside it, each two columns of white space before a quote or marker one more level, a tab four;
- the white space after a `>` or a marker is not counted;
- a thematic break such as `* * *` opens nothing;
- lines in code fences count like any other.

The count is never less than the tree's real depth in block containers and stops as soon as it passes the limit.
MarkdownDocParser.parseChapter:
- refuses past MarkupGuard.limits.deepestNesting (128) with MarkupRefusal.nestedTooDeeply, the sentence the HTML guard gives, before anything is built;
- and then parses, walks, and releases the tree on MarkupGuard.onLargeStack, the walk stopping at the limit on the tree (PlainTextExtractor.deepestTree: Limits.deepestTree when set, else twice deepestNesting and 16, 272 levels).

A marker line's rest, which is parsed again, is counted first.
Every caller goes through parseChapter: BookParser's .md and .txt, EPUB, MOBI, DOCX, DAISY, and content.md.
MarkdownDocParser.parseChapterWithStructure counts and refuses the same way and runs the same parse and walk, with a MarkdownWalkObserver told of each element and text run; the chapter it gives is parseChapter's, field for field (FR78 phase 3, [the page](formatted-text.md#the-books-structure)).
Only the formatted Book content calls it, through ContentMarkdown.chapterWithStructure.
Markdown is parsed with cmark-gfm directly (MarkdownTree), which the reader's walk and ExportDocumentWalker both read.
ExportDocumentWalker holds the same limit, through MarkdownTree.read(_:within:insideLevel:_:), so that one limit serves every walk:
- a text whose quotes and lists pass 128 is refused before anything is parsed, and a tree deeper than 272 levels, which inline emphasis, links, and images also make, is refused before the walk begins, measured with cmark's iterator (MarkdownNode.levels(stopAbove:)), which does not recurse;
- a table's body rows count one level more, as the reader counts them, which levels(stopAbove:) and PlainTextExtractor.readTable each do, and MarkdownDepthLimitTests pins together;
- a marker line's rest is counted on top of its HTML block's level (insideLevel), as the reader counts it;
- the walk runs on MarkupGuard.onLargeStack, whose stack holds a tree at the limit however small the stack of the thread that asks;
- the refusal is ExportWalkError.nestedTooDeeply(chapter:limit:), naming the chapter by its number, and the phrase of its sentence and of Edit Text's is one, MarkdownNestingWording.nestsTooDeeply(limit:).
Because the count includes lines in code fences and every two columns of indentation, a code line of 129 `>` or of 258 spaces before `- ` blocks an export and an edit too, which is the cost of one limit.

## AsyncBridge
<!-- id: asyncbridge; keys: semaphore, timeout, synchronous wait, Task.detached, priority inversion, audio tags; src: TextMouth/Base/AsyncBridge.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Services/BookContentAnalysisService.swift -->

AsyncBridge (Base/AsyncBridge.swift): lets synchronous parsing and analysis wait for async work, such as reading audio through AVFoundation.
The work runs at the waiter's priority or .medium, whichever is higher (waitPriority(for:)), so no thread waits on work of lower priority (#1581).
Of the waiter's task-local values it takes only the log's private scope along (`DiagnosticLog.protectedBookID`), so its log lines name no protected or temporary book.
waitForResult(timeLimit:cancelledBy:of:) ends the wait after a limit (ST07):
- the detached task is cancelled, so work that follows cancellation ends, and work that ignores it finishes on its own and stores its late result where nobody reads it;
- TimeLimitExceeded is thrown ("Reading the audio took longer than 5 minutes; TextMouth stopped waiting.");
- and ASYNC_TIME_LIMIT is logged, naming no file or title.

Reading an audio file's tags has AsyncBridge.audioTagsTimeLimit (30 seconds; the import's and the reader's try? fall back to empty tags, and Book Settings' LibraryBookInfoReader falls back to the metadata the library keeps).
Analyzing or parsing an audiobook's audio has AsyncBridge.audioAnalysisTimeLimit (5 minutes: BookParser and BookContentAnalysisService).
Every other user (audio-edit renders, conversions) keeps no limit, since each can honestly run for an hour and has its own cancel or watchdog.
A read of a file that passed its limit is remembered (`waitForResult(reading:timeLimit:abandoned:of:)`), and every later read of it is refused with AbandonedEarlier.
The sentence is AsyncBridgeWording.abandonedEarlier, from InProcessEngineWording.refused: "TextMouth stopped reading this audio earlier because it took too long, and won't try again until TextMouth is closed and opened again.".
It is true on both platforms: an iPhone app only switched back to keeps its process.
