# Logs
<!-- id: logs; keys: diagnostics, logging, log files, console output; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The diagnostic logs
<!-- id: diagnostic-logs; keys: logging, DiagnosticLog.File, event, trace, console echo, log levels; src: TextMouth/Base/DiagnosticLog.swift, TextMouth/Services/LogWriter.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/LogLocation.swift -->

The diagnostic logs.

### Who owns the logs
<!-- id: who-owns-logs; keys: log rotation, .previous, serial queue, maxLogFileSize, log size cap, File Provider; src: TextMouth/Base/DiagnosticLog.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/LogWriter.swift, TextMouth/Models/CloudStorageContract.swift -->

- Owner: DiagnosticLog, the one policy for what a log line may say and which lines are written.
  It alone calls TextMouthPaths.appendLog, which hands each line, by its log's name (DiagnosticLog.File), to LogWriter.shared.
  The writer writes on one serial queue, never blocking or crashing the app, opens each file for its line only, and keeps each file to two generations of at most 2 MB.
  A full log becomes its .previous by one rename(2) that replaces the older generation in the same step.
  A rename refused twice, as a File Provider folder can refuse one, starts the log over in place with a LOG_ROTATION line.
  And a log only in the cloud is never downloaded (every write runs inside DatalessFiles.withoutDownloading), but kept as the older generation while a fresh file starts.

### Where the logs are written
<!-- id: where-logs-are-written; keys: Logs folder, Library/Logs/TextMouth, log fallback, log location setting, LogDestination; src: TextMouth/Services/LogWriter.swift, TextMouth/Models/LogLocation.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/DataDirectoryAvailability.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

- Where they are: TextMouthPaths.logDestination(for:dataDirectory:thisMacsFolder:isUnavailable:), the one resolution of the logs' folder, which the writer runs for every line (LogWriter.Environment.app) and Storage settings run to show it.
  Under the default choice (LogLocation.dataDirectory) it is the data directory's Logs folder, in the current storage generation's root; under the other (LogLocation.machine), this Mac's ~/Library/Logs/TextMouth (MachineLocalPaths.logs).
  While the data directory can't take lines (its gate is closed, its folder or its Logs folder is missing, as FolderState reads them without downloading, or a write there fails), lines go to this Mac's folder with the reason (LogDestination, LogFallback), and back once it can.
  Each time lines change place, the writer begins the debug log they arrive in with one LOG_LOCATION line saying why, a change of the choice included.
  It never makes a folder in the data directory: ensureDirectoryStructure makes Logs with the data directory's other folders, so a line never brings back a data directory that is gone.
  A move copies Logs with the rest, and lines go into the moved folder once the move publishes; a line written during the copy, after Logs was copied, stays in the old folder, which the move leaves where it was.

### Who may write a log line
<!-- id: who-may-write-log-line; keys: event vs trace, TRACE_SUPPRESSED, traceLinesPerSecond, log privacy, DiagnosticLog.Category, source scan, BuildIdentity, temporary book; src: TextMouth/Base/DiagnosticLog.swift, TextMouth/Models/FeedBookLink.swift, TextMouth/Models/Book+Protection.swift, TextMouth/Services/OffMainWork.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/LibraryWindowRouter.swift, TextMouth/Services/ImportScratchSpace.swift, TextMouth/Services/DataDirectoryAvailability.swift, TextMouth/Parsers/BookContentIndex.swift, TextMouth/Base/BuildIdentity.swift, TextMouthProductionTests/LogContentPolicyTests.swift, TextMouthProductionTests/SourceScanTestSupport.swift, Scripts/test/source_rules.py -->

- Who may write it: any code, through DiagnosticLog.event, for a line that is always written and echoed to the console, or DiagnosticLog.trace, for routine lines written only while tracing is on and at most 20 a second in each category; DiagnosticLog.log takes the level as an argument.
  Every call names its category: playback, focus, import, storage, statistics, feeds, or app.
  The app category, for the app as a whole, holds the BUILD_IDENTITY line written at launch (which also goes to the unified log) and LibraryWindowRouter's routing, whose failures are events and whose routine waits are trace.
  Trace lines are marked with their category.
  A line goes to the debug log unless it is one of the sleep timer's or speech's own (DiagnosticLog.File).
  Lines never hold book text or substitution rules,
  - name files by their place inside the data directory or this Mac's own TextMouth folder (ImportScratchSpace.loggablePath),
  - name a data directory by its folder and the one holding it (DataDirectoryPaths.shortName(of:)),
  - name a feed by its host, never its whole address, which can carry a private feed's token,
  - and give a book's title only in event lines, as Book.diagnosticTitle gives it.

  The log doesn't tell what a podcast's episode or a temporary book (FR131) was: each is named by the start of an ID (Book.opaqueLogTag), and an error about it by its domain and code (Book.loggable(_:as:)).
  A file in a temporary book's folder is "a temporary book's file" to loggablePath.
  Work whose own lines can quote a book's files or words, such as a reader, a converter, or an export, runs in Book.withBookLogging.
  For a protected or a temporary book it cuts each line to PROTECTED_BOOK, the start of the ID, and the category.
  That scope is a task local (DiagnosticLog.protectedBookID), which AsyncBridge and OffMainWork.run carry along.
  TemporaryBookEditingTests works on temporary books and then looks for their names and words in the log.

  A line is English in every interface language: a count or a number is written plainly (`CountWording.englishSeconds(_:)`), never as the interface writes it, and only an error's own description is logged as it comes.

  LogContentPolicyTests scans the source, read through AppSourceFile (TextMouthProductionTests/SourceScanTestSupport.swift) as UncheckedConcurrencyPolicyTests reads it, for calls that break these rules, and fails when
  - any file but DiagnosticLog.swift calls TextMouthPaths.appendLog,
  - an event of another category than import and feeds holds a book's title,
  - or any file but TextMouthPaths.swift calls LogWriter.shared.append.

  No file is exempt from any of these checks.
  A CONTENT_INDEX_REJECTED line carries the reason BookContentIndex gives, out of the scan's sight, which names a relabeled heading by where its labels first differ and how long each is, never by its words (alignmentFailure(with:countingWords:)).

### How the logs are observed
<!-- id: how-logs-are-observed; keys: log tags, event tags, Logs settings, Show Logs in Finder, LogsSettingsWording, tag catalogue, BOOK_RECORD_DAMAGED; src: TextMouth/Services/StoppableSynthesizer.swift, TextMouth/Base/DiagnosticLog.swift, TextMouth/Services/LogWriter.swift, TextMouth/Views/Settings/LogsSettingsSection.swift, TextMouth/Platform/macOS/Views/LogsInFinder.swift, TextMouthProductionTests/LogContentPolicyTests.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/FeedSettings.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorLauncher.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/AudioEditing/AudioFilterPresets.swift, TextMouth/Services/AudioEditing/AudioOriginalSweep.swift, TextMouth/Services/BookCloudStorageService.swift, TextMouth/Services/BookExportService.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/Feeds/FeedCenter+DeleteFeed.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/Services/Feeds/FeedEpisodeExtras.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/Services/Feeds/FeedFetchState.swift, TextMouth/Services/Feeds/FeedIndex.swift, TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Services/Feeds/FeedLifecycle.swift, TextMouth/Services/Feeds/FeedNewestRule.swift, TextMouth/Services/Feeds/FeedRefresher.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/KeptBooks.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/LibrarySessionLease.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/ReaderWorkingCopy.swift, TextMouth/Services/ReadingStatsService.swift, TextMouth/Services/RecordingCaptureBackend.swift, TextMouth/Services/RecordingService.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Search/LibrarySearchPreparer.swift, TextMouth/Services/TextSubstitutionService.swift, TextMouth/Services/TranscriptCleanupRuleFile.swift, TextMouth/Services/TranscriptCleanupStore.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/AudioEditorModel+Saving.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/ViewModels/LibraryViewModel+DeleteFeed.swift, TextMouth/ViewModels/LibraryViewModel+FeedDownloadReturn.swift, TextMouth/ViewModels/LibraryViewModel+FeedItemMove.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+MoveToLibrary.swift, TextMouth/ViewModels/LibraryViewModel+Recording.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouth/ViewModels/ReaderViewModel+OggConversion.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Views/Library/LibrarySheetViews.swift -->

- How others observe it: by reading textmouth_debug.log, textmouth_timer.log, and textmouth_transition.log in the folder in use.
  Storage settings' Logs group (LogsSettingsSection, worded by LogsSettingsWording):
  - names that folder,
  - says why while the logs fall back,
  - and opens it in Finder through LogsInFinder.show(for:) (Platform/macOS/Views/LogsInFinder.swift), which the speech refusal report also calls and which prepares the folder first (TextMouthPaths.preparedLogsFolder).

  These groups of events have tags of their own, which LogContentPolicyTests pins with every other event tag:
  - The logs themselves: LOG_LOCATION, each time lines change place, and LOG_ROTATION, for a log started over.
  - LET_GO_START_STOPPED in textmouth_debug.log records a late start after a stop or the owner's release, with the text length and milliseconds since release but no words.
    It ends with "synthesizer stopped" or "synthesizer said it stopped nothing".
  - The book service's downloads and removals: CLOUD_DOWNLOAD_STARTED, CLOUD_DOWNLOAD_FINISHED, CLOUD_DOWNLOAD_FAILED, CLOUD_DOWNLOAD_STOPPED, CLOUD_DOWNLOAD_REMOVED, and CLOUD_DOWNLOAD_REMOVAL_FAILED.
  - The list's commands: DOWNLOAD_NOW_STARTED, DOWNLOAD_NOW_FINISHED, DOWNLOAD_NOW_FAILED, REMOVE_DOWNLOAD_STARTED, REMOVE_DOWNLOAD_FINISHED, and REMOVE_DOWNLOAD_REFUSED.
  - Keep on This Mac:
    - KEEP_ON_MAC, for keeping and stopping and for a Kept Books.json or Keep Reading List Books.json that can't be read or saved,
    - and KEPT_BOOK_DOWNLOAD_STARTED, KEPT_BOOK_DOWNLOAD_FAILED, and KEPT_BOOK_DOWNLOAD_FINISHED, for the downloads a keep or a refresh starts,
    - and DOWNLOAD_SKIPPED_NO_ROOM, once for each book a download plan left out for want of free space (the origin and the title; logged again only after the book next starts), the only record of a book the listener kept themselves, since VoiceOver hears of the reading list's alone.
  - The reader: READER_DOWNLOAD_STARTED, READER_DOWNLOAD_FINISHED, READER_DOWNLOAD_FAILED, READER_DOWNLOAD_CANCELLED, READER_WAITS_FOR_CONVERSION, READER_READ_REFUSED, READER_SAVED_TEXT, and READER_SAVED_TEXT_REFUSED.
    For working copies: WORKING_COPY_MADE, WORKING_COPY_SKIPPED, WORKING_COPY_REMOVED, WORKING_COPY_LEFT, and WORKING_COPIES_SWEPT.
  - Library audio conversion: OGG_CONVERSION_CANCELLED and OGG_CONVERSION_STOOD_STILL (only when a reader waited), each with the title alone.
  - Maintenance: MAINTENANCE_SKIPPED_IN_CLOUD, one line for each pass that left books in the cloud.
  - Package records: BOOK_RECORD_IN_CLOUD, once for each book whose saves go to library.json alone while its record is only in the cloud, and BOOK_RECORD_DAMAGED, for each damaged record set aside before a save wrote a new one, with the copy's name.
  - The data directory: DATA_DIRECTORY_FOUND, DATA_DIRECTORY_AVAILABLE, DATA_DIRECTORY_UNAVAILABLE, DATA_DIRECTORY_UNMOUNTED, DATA_DIRECTORY_LOST, DATA_DIRECTORY_MOVE, DATA_DIRECTORY_SWITCH, LIBRARY_IDENTITY, and LIBRARY_SESSION.
    Beside them are LIBRARY_COMPARED (the differences, and the files and index rows it could not read, B97), CONFLICT_COPY_FOUND, SUBSTITUTIONS_FILE, and READING_STATS_FILE.
    SANDBOX_MIGRATED and SANDBOX_MIGRATION_FAILED tell how the copy of a sandboxed version's library ended, without a path.

### Log tags for recovery and sync
<!-- id: logs-repair-610; keys: package, baseline, registers, WEB_BOOK_LOST; src: TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/ViewModels/LibraryViewModel+LostWebBooks.swift, TextMouth/Services/Sync/SyncLocalFiles.swift -->

- `PACKAGE_FOLLOWED` names the package found after its row still pointed to the old folder.
- `ORPHAN_RECORD_UNREADABLE` names a package no row lists whose record is there and can't be read, and why.
- `ASTRAY_BOOKS_STAY` counts the books left at a folder's old path, with the failure's domain and code (see [The library folder an import goes into](imports-folders.md#the-library-folder-an-import-goes-into)).
- `WEB_BOOK_LOST` names a scheduled web book whose package is gone from this device and that now waits for its address again (B196).
- `AUTHORED_PACKAGE_LEFT` gives the path and reason cleanup failed for a typed book or recording.
- `LIBRARY_INDEX` reports folder IDs taken from sync and, when the list was restored too, its book count.
- `SYNC_RUN` counts keys from a later version by kind and file (see [Reading a sync run in the log](../../developer/testing-sync.md#reading-a-sync-run-in-the-log)).

### Log tags: transcripts, recordings, and audio editing
<!-- id: log-tags-transcripts-recordings-audio; keys: TRANSCRIPT_FILE, TRANSCRIPTION_STARTED, RECORDING_STARTED, AUDIO_EDITS_SAVED, AUDIO_EDITOR, AUDIO_CONVERTED_SHORT, RECORDING_ENCODED_SHORT, AUDIO_EDITS_LEFT_UNFINISHED; src: TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorLauncher.swift, TextMouth/Platform/macOS/Views/Recording/RecordingWindowController.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/AudioEditing/AudioFilterPresets.swift, TextMouth/Services/AudioEditing/AudioOriginalSweep.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/ImportAudioConverter+Tags.swift, TextMouth/Services/RecordingEncoder.swift, TextMouth/Services/RecordingTake.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- Transcripts:
  - TRANSCRIPT_FILE, for a transcript.json that can't be used, preserved beside itself;
  - TRANSCRIPT_STALE, for a transcript whose audio changed since it was made;
  - TRANSCRIPT_TEXT_REBUILT, for content.md and its layer written again from transcript.json;
  - TRANSCRIPT_CLEANUP_RULES, for the user's copy of the cleanup rules, only in the cloud or preserved beside itself;
  - TRANSCRIPT_CLEANED_UP, for a cleanup saved, with its counts and its rules' source and version;
  - TRANSCRIPT_CLEANUP_UNDONE, for a cleanup undone;
  - and TRANSCRIPTION_STARTED, TRANSCRIPTION_FINISHED, TRANSCRIPTION_CANCELLED, and TRANSCRIPTION_FAILED, for a transcription's start and its end.

  None quotes the transcript or a rule.
- Recordings:
  - RECORDING_STARTED, RECORDING_START_FAILED, RECORDING_STOPPED, RECORDING_STOP_FAILED, RECORDING_INTERRUPTED, RECORDING_CAPTURE_FAILED, and RECORDING_FORMAT_FALLBACK, for a take starting, stopping, or ending on its own, and a capture in the microphone's own format;
  - RECORDING_SAVED, for a take saved as a book, and RECORDING_ENCODED_SHORT, when an encoded recording came out shorter than its take;
  - RECORDING_MARKERS_NOT_KEPT, when the recorder cannot write or repair the list beside the take, and RECORDING_CHAPTERS_NOT_WRITTEN, when adding chapters to the audiobook throws an error,
  - RECORDING_TAKES_RECOVERED, for the takes left in the Recordings folder that launch found;
  - and RECORDING_WINDOW_REFUSED, for a Record window asked for before there was a library to save into.
- Audio editing:
  - AUDIO_EDITS_FILE, for an edit history that can't be used, preserved beside itself, which never quotes the history, since it can hold chapter titles;
  - AUDIO_EDITS_SAVED, for edits saved into a book's audio, and AUDIO_EDITS_LEFT_UNFINISHED, when a launch couldn't finish a stopped save;
  - AUDIO_ORIGINALS_SWEPT and AUDIO_ORIGINAL_REMOVAL_FAILED, for the originals of recordings and edited audiobooks the policy deleted or couldn't, the first also for the half-written files of stopped edits;
  - AUDIO_FILTERS_FILE, for the filter presets' file, unusable or only in the cloud;
  - AUDIO_EDIT_CACHES_SWEPT, for the folders a crash, or a quit with editors open, left in this Mac's audio editing caches, removed at launch;
  - AUDIO_MARKERS_NOT_WRITTEN, for a render whose WAVE, AIFF, or CAF file could not be given its chapter markers, naming the file and an error, never a folder;
  - AUDIO_CHAPTERS_NOT_KEPT, for a converted .m4a whose source's chapters could not be written into it, naming the file and an error's domain and code;
  - AUDIO_TAGS_NOT_KEPT, when the converted .m4a kept its audio without the book's tags, with the error domain and code.
  - AUDIO_CONVERTED_SHORT, for a converted audio file that came out more than 0.2 seconds shorter than its source (B266);
  - and AUDIO_EDITOR, for a book the editor couldn't open, a command it couldn't carry out, a save or an export it couldn't finish, and markers it couldn't keep, naming an error by its kind, never by a path.

### Log tags: feeds
<!-- id: log-tags-feeds; keys: FEED_SUBSCRIBED, FEED_DOWNLOAD_STARTED, FEED_ITEM_PLAYED, FEED_RULE_DOWNLOADS, FEED_DELETED, Delete Feed; src: TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedCenter+DeleteFeed.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/Services/Feeds/FeedIndex.swift, TextMouth/Services/Feeds/FeedNewestRule.swift, TextMouth/Services/Feeds/FeedRefresher.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- Feeds, every one pinned:
  - FEED_RECORD_IN_CLOUD, FEED_RECORD_SAVE_FAILED, FEED_RECORD_UNREADABLE, FEED_FETCH_STATE_SAVE_FAILED, and FEED_ITEM_POLICY_MOVED, for the records, this Mac's fetch details, and the move to the List and download choice;
  - FEED_SUBSCRIBED, FEED_UNSUBSCRIBED, FEED_RESUBSCRIBED, FEED_REFRESHED, FEED_REFRESH_FAILED, FEED_MOVED, and FEED_PARSE_REPAIRED, for subscribing, unsubscribing, and refreshing;
  - FEED_DOWNLOAD_STARTED, FEED_DOWNLOAD_FINISHED, FEED_DOWNLOAD_FAILED, FEED_DOWNLOAD_CANCELLED, FEED_DOWNLOADS_CANCELLED, FEED_DOWNLOAD_WAITING, FEED_DOWNLOAD_RESTORED, FEED_DOWNLOAD_DISCARDED, FEED_DOWNLOAD_LEFT, and FEED_ARTICLE_TEXT_KEPT, for downloads;
  - FEED_PACKAGE_SWAP_FAILED, FEED_PACKAGE_PUT_BACK, FEED_PACKAGE_SET_ASIDE_REMOVED, and FEED_PACKAGE_SET_ASIDE_LEFT, for the kept package a download replaces;
  - FEED_ITEM_PLAYED, FEED_DOWNLOAD_DELETED, FEED_DOWNLOAD_DELETE_FAILED, FEED_DOWNLOAD_DELETE_REFUSED, FEED_DOWNLOAD_CACHE_LEFT, FEED_DOWNLOAD_HELD_ASIDE,
  -  FEED_HELD_ASIDE_SWEPT, FEED_HELD_ASIDE_LEFT, FEED_DOWNLOAD_FORGOTTEN, FEED_LIBRARY_BOOK_GONE, FEED_SWEEP_LEFT_IN_CLOUD, FEED_SWEEP_PUT_OFF, FEED_KEPT_PACKAGE_DELETE_FAILED, and FEED_KEPT_PACKAGES_PUT_OFF, for played items and the removal of downloads and kept packages;
  - FEED_RULE_DOWNLOADS, FEED_RULE_LEFT_IN_CLOUD, and FEED_RULE_PUT_OFF, for the newest-N rule;
  - FEED_INDEX, FEED_INDEX_IN_CLOUD, FEED_INDEX_NEWER, and FEED_INDEX_UNREADABLE, for the feeds' own indexes;
  - FEED_DOWNLOADS_MOVE, FEED_DOWNLOADS_MOVED, FEED_DOWNLOAD_MOVE_FAILED, FEED_DOWNLOAD_MOVE_REFUSED, FEED_ITEMS_KEPT, FEED_ITEMS_DOWNLOADED_AGAIN,
  -  FEED_ITEM_MOVED_TO_LIBRARY, FEED_MOVE_TO_LIBRARY_FAILED, FEED_MOVE_TO_LIBRARY_PUT_OFF, FEED_DOWNLOADS_RETURN, FEED_DOWNLOADS_RETURNED, FEED_DOWNLOAD_RETURN_FAILED, FEED_RECORD_ABSENT, and FEED_RECORD_BACK, for moves of downloads into their feeds, into the library, and back from a gone feed;
  - and FEED_DELETED, FEED_DELETE_PUT_OFF, FEED_DELETE_STOPPED, FEED_DELETE_REFUSED, FEED_DELETE_FOLDER_LEFT, and FEED_DELETE_FOLDER_KEPT, for Delete Feed… (FR14), the folder left also when a gone feed's downloads return.

### Log tags: the formatted Book content
<!-- id: log-tags-formatted-text; keys: FORMATTED_RULES_FAILED, FORMATTED_LOAD_FAILED, FORMATTED_MAP_MISMATCH, FORMATTED_SCRIPT_FAILED, FORMATTED_WALK_MISMATCH, FORMATTED_LINK_NOT_OPENED, FORMATTED_FOCUS, FORMATTED_ALIGNMENT; src: TextMouth/Services/FormattedText/FormattedChapterStructure.swift, TextMouth/Views/Reader/FormattedTextLinks.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- The formatted Book content (FR78; [the page](../formatted-text.md)), every tag pinned:
  - FORMATTED_RULES_FAILED, in the app category, for content rules that WebKit gave no list for or failed to compile: no page loads, and the view says it can't be shown;
  - FORMATTED_LOAD_FAILED, in playback, for a page whose load failed, or whose web content process ended;
  - FORMATTED_MAP_MISMATCH, in playback, for a block whose text in the page is not as long as the writer's map says, with the counts only (block, expected, found, blocks) and whether the script answered, so the highlights stop;
  - FORMATTED_SCRIPT_FAILED, in playback, for a call of the page's script that failed, with a system error's words;
  - FORMATTED_WALK_MISMATCH, in playback, for a chapter shown without its lists and tables because its Markdown, read again, did not give the reader's text, or gave a structure that does not fit it.
    It holds the chapter's number and two lengths, `walked` (-1 when the file has no such chapter or the structure did not fit) and `expected`, never a word of the book.
    A book with a password, an audiobook, a chapter the reader refused, and a content.md that cannot be read take the same route with no line (see [the page](../formatted-text.md#reading-the-structure));
  - FORMATTED_LINK_NOT_OPENED, in the app category, for a web link that a test's process was asked to open and did not (`WebLinkOpener`, phase 4): fixed words, never the address (see [the page](../formatted-text-links.md#web-links));
  - FORMATTED_FOCUS, in focus, which the interface tests read: `block=` for the page's focus reaching a block, with its number, never its text, and `moved=` for a landing of the iPhone's VoiceOver in the text.
    As traces, `asked=` tells where the app sent VoiceOver, `stays=` that it was there already, and `untold=` that no landing was told on a new page.
    `outside` is a landing beside the text, `early` one in it while a page loads, and `unplaced` one whose element has no frame the app can read;
  - and FORMATTED_ALIGNMENT, in playback, for a chapter's own document (phase 5) lined up with its reading text: `chapter= aligned= words= span= pageWords= blocks= ms= good=`, counts of words and the time in milliseconds.
    When the chapter is shown as TextMouth writes it instead, a line `chapter=N generated=WHY` says why in one fixed word: `document`, `load`, `script`, `score`, `setup`, or `process` (see [A book's own document](../formatted-text-own.md#loading-a-chapters-own-document)).
- Tests print other FORMATTED_ lines that are not log lines (see [Tests of the formatted Book content](../../developer/testing-formatted-text.md)).

### Log tags: VoiceOver
<!-- id: log-tags-voiceover; keys: VOICEOVER_NOT_FOLLOWED, VoiceOverMiss, missWriter, B240; src: TextMouth/Services/VoiceOverArrival.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- VOICEOVER_NOT_FOLLOWED, in focus, for a request to come to a control that VoiceOver didn't follow in time ([Where VoiceOver lands](voiceover-landing.md)).
  It holds roles or traits, never an element's words, and "none" for what isn't known.
  - `request=` is 1 or 2, and `place=` is window, sheet or screen.
  - On the Mac, request 1 can also be the keyboard's move to the control.
  - `landed=` says where VoiceOver landed last: here, elsewhere, or on the Mac beneath, in the window under the sheet.
  - On the Mac, `on=` is that element's role, and `openedFrom=` the role of the element VoiceOver stood on as the sheet began, each with `/AXToolbar` for one in a toolbar.
  - On the Mac, `seenBeneath=` says whether VoiceOver was seen under the sheet, and `listed=` whether the window names the sheet among its elements.
  - On the iPhone, `traits=` is the number of the element's accessibility traits.
  - A `request=2` line can also mean that the listener moved on before the check.

### Log tags: export, edited text, nesting, search, and encodings
<!-- id: log-tags-export-text-encodings; keys: BOOK_EXPORT, TEXT_EDIT_ADOPTED, TEXT_CACHE_FAILED, MOVE_SHEET_SHOWN, MARKDOWN_NESTING_KEPT_RAW, LIBRARY_SEARCH_PREPARATION, TEXT_ENCODING_CHANGED, FB2_TAGS_MENDED; src: TextMouth/Services/BookExportService.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/FictionBookParser.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- Export and edited text:
  - BOOK_EXPORT and BOOK_EXPORT_FAILED, for how an export ended and each file it couldn't write;
  - BOOK_EXPORT_PICTURES, for the pictures an EPUB was written without, each with why;
  - TEXT_EDIT_ADOPTED, TEXT_EDIT_REFUSED, TEXT_EDIT_SOURCE_CHANGED, and TEXT_EDIT_FAILED, for an edit taken, refused, left because the book's own file or its transcript changed too, or one that couldn't be read or committed;
  - TEXT_EDIT_HELD, for a rebuild refused over an edit not taken;
  - `TEXT_CACHE_FAILED`, with the title, the reason the text couldn't be made and, for a launch failure, when to retry;
  - and TEXT_EDIT_KEPT, for text kept aside before a rebuild, or a transcript's text written again, replaced it.
- The Move sheet: MOVE_SHEET_SHOWN, each time the Move to Folder or Move to Library sheet appears (MoveFolderSheet.shownLine(command:places:items:)), with the command, how many places it lists, and how many items it moves, never a title or a path.
- Markdown nesting: MARKDOWN_NESTING_KEPT_RAW, once for each parse of a content.md in which chapters nest too deeply to read and are kept as written, with counts only ("2 of 40 chapters nest too deeply to read and are kept as written").
  An import of such a file is refused with the guard's sentence and logs only the import's own failure line (see Markdown parsed from content.md, in [Text caches](text-caches.md)).
- Search Library: LIBRARY_SEARCH_PREPARATION, one line each time a background pass of the search texts ends (LibrarySearchPreparer.logPassEnded),
  - saying how it ended
  - and counting the books it was given, already prepared, prepared, in the cloud, without text, and unreadable, with its seconds,
  - and naming no book or title (see Search Library's search texts, in [Search Library](search-library.md)).
- FictionBook tags: `FB2_TAGS_MENDED`, with the file's name, how many closing tags were put right, and the parser's error description, never the book's text.
- Text encodings (FMT16):
  - TEXT_ENCODING_GUESS, for a plain text, Markdown, or HTML file read in the encoding an import guessed, with the file's name and the encoding's identifier, once for the import;
  - and TEXT_ENCODING_FALLBACK, for a file read as Windows-1252 because nothing named its encoding, on every such read.

  Neither quotes the file's text (Text files in other encodings, in [Imports](imports-text-encodings.md)).
  A book read again in another encoding from Book Settings (encodingchoice) writes TEXT_ENCODING_CHANGED, with:
  - the book's title,
  - how it was read ("read again as koi8-r, chosen", "read again automatically, as windows-1251, guessed", or "read again automatically, with no encoding to record"),
  - and the copy of its earlier text that was kept, if any.

  The same tag names a content.md that could not be put back after a failed re-read.
  A braille book read again with other braille file characters writes BRAILLE_FILE_CODE_CHANGED and with another braille code BRAILLE_TABLE_CHANGED (the table's stored value, as "BRAILLE_TABLE_CHANGED: Ledger: read again with en-ueb-g1.ctb", and the kept copy, if any).
  The two in that order for a re-read of both.
  A web page read again in another reading writes HTML_READING_CHANGED, a book whose tables are read another way TABLE_READING_CHANGED, and a document that follows a Documents switch MARGIN_READING_CHANGED.
  The last two also say why a book was not read again.
  It quotes none of the book's text (Reading a book again in another encoding, in [Text caches](text-caches-rereads-edits.md)).

### Log tags: the speech engine's queue and remote commands
<!-- id: log-tags-speech-engine-queue; keys: AUDIO_ENGINE_STUCK, AUDIO_ENGINE_START_BEGAN, AUDIO_ENGINE_START_ENDED, REMOTE_COMMAND_RECEIVED, REMOTE_COMMAND_PERFORMED, ENGINE_LET_GO, RESUME_SWITCH_FAILED, B48; src: TextMouth/Services/AudioEngineService.swift, TextMouth/Services/SpeechService.swift, TextMouth/Services/NowPlayingService.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouthProductionTests/LogContentPolicyTests.swift -->

- The speech engine's queue (B48; [the page](media-playback-engine-queue.md)), every tag pinned, all in textmouth_transition.log but the reader's:
  - AUDIO_ENGINE_START_BEGAN and AUDIO_ENGINE_START_ENDED, for each start of the audio engine, "for a play" or "for a resume", the end with its milliseconds and ", failed" or ", once the engine was let go of" when no engine plays.
    A failed start also writes AUDIO_ENGINE_START_FAILED with the system error's words;
  - AUDIO_ENGINE_STUCK, once for a call into the hardware that did not return within 5 s, with the call's name and the seconds it had been under way, after which the engine was let go of;
  - AUDIO_ENGINE_CONFIGURATION_CHANGED, for the engine stopping itself over a change of hardware format, on both platforms, with whether it runs, plays, and is paused;
  - SPEECH_PAUSED_AUDIO_OUTPUT_STUCK, for speech on the engine that paused at an offset because of it, and ENGINE_LET_GO, for speech that was off the engine and went on as it was;
  - RESUME_SWITCH_FAILED, for a resume's switch to rendered audio that did not start, after which speech goes on directly;
  - and PLAYBACK_PAUSED_AFTER_AUDIO_OUTPUT_STUCK, in the debug log, for the reader making that pause its own, with the chapter and offset.
- Remote commands, from the AirPods, a media key, or Control Center, in the transition log:
  - REMOTE_COMMAND_RECEIVED, with the command and the answer MediaPlayer was given, written when the command is accepted;
  - and REMOTE_COMMAND_PERFORMED, with the result, the milliseconds it waited for the main queue, and the milliseconds it took there.

  A received line with no performed line after it is a command the main thread never finished, as B48's Play was.
  None of these lines holds book text: they name calls, offsets, and milliseconds.

### Log tags: an audiobook's pitch
<!-- id: log-tags-audio-pitch; keys: AUDIO_PITCH_BYPASSED, AUDIO_PITCH_FAULTS, pitch tap, FR81, FU47; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouthProductionTests/LogContentPolicyTests.swift, TextMouthProductionTests/AudioPitchTapTests.swift -->

An audiobook's pitch tap ([the page](media-playback-audio-pitch.md)) writes two event tags to the debug log, both pinned in `LogContentPolicyTests`, and neither names a file.
- AUDIO_PITCH_BYPASSED: the book plays at its own pitch, since there is no time-pitch unit (`AudioPlaybackService`) or the unit could not be set up for the audio's format (the tap's prepare, which names the format or the unit's status).
- AUDIO_PITCH_FAULTS: written once as a tap is finalized when it met faults, with the counts of failed fetches, failed renders, short pulls, and pulls unlike their calls, and the calls rendered.
  The real-time thread only counts them: it may not log.
  `testAnyOneFaultCountIsAFaultForTheLog` pins what counts and the words; no test can make a fault happen offline, so the call that writes the line has none.
