# Terminal commands in the Mac executable
<!-- id: terminal-entry; keys: FR76, tmouth, CLI, argv, Bundle.main, execv, Dock; src: TextMouth/Platform/macOS/App/TextMouthApp.swift, TextMouth/App/LaunchSeams.swift, TextMouth/Platform/macOS/Terminal/TMouthMenu.swift -->

The [Terminal commands](../user/terminal.md) use the app's signed executable so the readers and writers ship once.
The Mac's `@main` is `TextMouthEntry`.
It takes the last component of `argv[0]` with `strrchr` and compares its bytes to `tmouth` with `strcmp`.
Any other name calls `TextMouthApp.main()` immediately.
The names of documents passed to the app play no part in this choice.

When a link outside the bundle starts the executable, `Bundle.main` can point to the link's folder.
The command compares `_NSGetExecutablePath` with `realpath` and calls `execv` on the resolved path when they differ.
Preserving `argv[0]` keeps the second launch on the command path.
The executable now has the bundle's resources, including its interface text, and the app's preferences domain.

`LaunchSeams.installReaders()` supplies only braille translation and audio metadata.
The command exits with the dispatcher's status before SwiftUI constructs the app or creates a window or Dock icon.
There is no app delegate, library model, session lease, sync, preference observer or file log sink.
Help shows a shell command that links the current executable, leaving its execution to the listener.
`TMouthMenu` observes the language change and quotes every literal apostrophe in the path, even one with a combining mark.

## One request
<!-- id: terminal-request; keys: options, errors, streams, JSON, localization, Strings.pack, iPhone; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, Scripts/l10n/pack.py, project.yml, TextMouthProductionTests/InterfaceTextShippedPackTests.swift -->

`TMouth.Request` separates options from words and checks the command's allowed options before opening any file.
`Request.flags(in:)` expands each short group and stops at a flag that takes a value.
It reads the flag as an ASCII scalar so a combining mark at the start of the value stays with the value.
It keeps the spelling separate from the value, including after an equals sign.
Help for one command and the unknown-option error use the same list of flags.
The general overview keeps its original bytes.
The streams and the password prompt are arguments of `TMouth` so a test can capture the real dispatcher's output in process.
Plain text fields flatten embedded control characters before reaching the terminal.
`TMouth.labelled` gives a label and its value the colon of the interface's language.
It leaves out the invisible marks for right-to-left text, one of which would follow an address copied from Terminal.
A reading retains its line breaks.
Syntax errors leave out option values and positional arguments, which can include a secret.
Once a batch is valid, each failure names the file by its last path component.
`TMouth.each` processes one input at a time and streams the successfully serialized values into one JSON array.
It leaves a single input's output unchanged and returns 1 after a batch with any failures.
An output error stops the batch before another conversion can replace a file without reporting it.

Only the Mac builds the files in `Platform/macOS/Terminal`.
The string pack builder and verifier take Xcode's platform name, also part of the build stamp.
They omit the `tmouth.` IDs from device and simulator packs.

## Standard input
<!-- id: terminal-input; keys: pipe, EOF, OPML, UTF-8, binary, password; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthReading.swift, TextMouth/Platform/macOS/Terminal/TMouthFeed.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Feeds/FeedOPML.swift, TextMouth/Feeds/FeedParser.swift -->

`Request.pipeIndex` identifies the single dash before `--`, leaving later dashes as filenames.
`TMouth.pipedInput` refuses a terminal before any read or check for an existing output.
`TMouth.pipedData` follows short reads to EOF and reads at most one byte beyond `DocumentByteLimit.current`.
For a book, the command rejects binary control bytes and asks `TextFileDecoder` for strict UTF-8.
`MarkdownCacheService.standaloneText` passes the decoded text into the same extraction as a file, without staging it on disk.
The synthetic name `stdin` gives the writer a title and a default output name.

For a feed, the stream uses `FeedParser.maximumBytes` or the document limit, whichever is smaller.
At the first byte over the smaller OPML limit, `FeedOPML.hasOPMLRoot` checks the XML root and stops an oversized subscription list.
A feed can continue to its own limit.
Only a complete subscription list or a complete feed reaches the output.

## Files and saved books
<!-- id: terminal-data; keys: read, info, list, search, bookmarks, data directory, password, staging; src: TextMouth/Platform/macOS/Terminal/TMouthReading.swift, TextMouth/Platform/macOS/Terminal/TMouthLibrary.swift, TextMouth/Platform/macOS/Terminal/TMouthWriting.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Base/TextMouthRuntime.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Parsers/WorkingFolder.swift, TextMouth/Archives/ArchiveStandIn.swift, TextMouth/Parsers/SealedFile.swift, TextMouth/Services/Protection/SealedBook.swift -->

`MarkdownCacheService.standaloneText` calls the same extraction as import below the code that saves a cache.
`finishedText` applies the same table marks and picture notes in both paths.
An unpacked publication goes through `FileImportService.packPublication` in a temporary folder, with the importer's size and checksum checks.
For an exported mailbox, `FileImportService.mailboxLink` gives Mail's extensionless message file the folder's name in private scratch space.
The RTFD, BARD and DAISY readers accept their folders directly.
`TextMouthRuntime.isTerminalCommand` applies for the duration of each command.
It keeps protection checks out of the saved answers, braille scratch files out of the source folder and temporary archives out of the minute-long reuse cache.
Passwords come from `readpassphrase` with echo off and a terminal required.
For a [TextMouth file](state/protected-books.md#the-file-an-older-textmouth-sees), `SealedBook.unpack` prepares the original in a private temporary folder.
The reader releases the unlocked source on every exit.

`TMouth.Shelf` reads one saved `library.json` with `LibraryPersistenceService.decodeIndex`.
It uses the chosen data folder or asks `TextMouthPaths.root(for:)` to follow the configured folder's bookmark without recording a move.
Package paths come from that root and the library row, ignoring old absolute source paths.
`DatalessFiles.withoutDownloading` leaves unavailable cloud files alone.
A `bookInfo.json` can already hold a bookmark that the next index save will include.
If its book ID differs from the row's, `info` and a search of that package refuse to attribute it to that row.
`Shelf.locked` checks the record's source before using saved text, headings or bookmarks.
If the source is missing it checks for a wrapper ahead of the record or the exact name of an offline wrapper for this ID.
Title and author can still match.
Text headings and pages come from `content.md` when available.
For audio, that file is a searchable transcript.
The recording's headings, printed pages and any missing duration come from a current content index validated without opening a track.
Only `info` counts pictures.
In a Markdown book it counts the image elements, including those without alternative text, and ignores examples in code.
In converted text the app's own markers tell how many pictures a single note represents.

`TMouth.Shelf` compares whole folder components in the index before opening any package, even if a child's name begins with a combining mark.
As in `Library.booksInFolderTree`, a feed's items belong to the feed.
Search uses `BookSearchEngine` on each selected book's saved reading text and stops when the requested number of books has matched.
The app's library-wide search can prepare and remove search caches.
The command keeps one excerpt per matching book and writes no index.

## Outputs and archive limits
<!-- id: terminal-writing; keys: convert, extract, overwrite, force, links, OPML, RSS; src: TextMouth/Platform/macOS/Terminal/TMouthWriting.swift, TextMouth/Platform/macOS/Terminal/TMouthArchive.swift, TextMouth/Platform/macOS/Terminal/TMouthFeed.swift, TextMouth/Services/BookExportService.swift, TextMouth/Base/CompanionFiles.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Feeds/FeedOPML.swift -->

Conversions use the text writers' default options and `ExportDocumentWalker`, or the plain text exporter.
Only a single input can take the format from the output's extension, and an explicit `--to` wins.
For several inputs, `--out` must name an existing directory, and a single input's file goes into one the same way.
Before the first book is read, `TMouth.Destination` records each output's parent and the identity or absence of the previous item.
`TMouth.publish` checks both before writing in the exporter's scratch space and again before delivery.
New names use `BookExportService.moveExclusively` even with `--force`.
Only a replaceable regular file distinct from the input can take the replacement path.
The check includes every other input's file identity and the open descriptor of redirected input.
A batch reserves source paths, their contents and each successful output so equal stems cannot replace one another.
`Request.reservedPath` resolves the parent separately and uses `CompanionFiles.caseFolded` so a missing file has the same reservation through a folder link or a change of case.
`Request.protectedLibraries` looks up the configured, default and selected library folders once per command.
Outputs stay outside all three and outside book packages.

Archive listing streams the bytes to a counting sink before printing the names.
Extraction uses `ArchiveExtractor` on the same open archive that supplied the names.
Both use `ArchiveBudget` and refuse links and escaping paths.
An encrypted ZIP needs a temporary plain copy outside the library.
A local feed uses its parser's size and item limits without a base URL or network client.
A repaired or partial list would be indistinguishable from a complete response, so the command requires a complete feed or OPML file.

## Checking a build
<!-- id: terminal-tests; keys: TMouthTests, launch time, microseconds, TestData, attachments; src: TextMouthProductionTests/TMouthTests.swift, Scripts/l10n/tests/test_pack.py -->

`TMouthTests` keeps two attachments in the hosted test results.
`tmouth TestData output` holds the command output for the sample EPUB, its library copy and a local feed.
`tmouth launch time` gives the time per ordinary launch decision.
The timing excludes the app's own initialization and the link resolution that only a command performs.
The read-only test checks every file in a private library copy after all commands run.
Separate tests use a writable copy so a permission failure cannot hide a missing destination check.
Fixed single-input examples check the output bytes, including the JSON keys and final newline.
A ten-file batch checks the order, names of both failures, eight saved files and final status.
Another test saves two later outputs during the first password prompt and checks that both survive `--force`.
