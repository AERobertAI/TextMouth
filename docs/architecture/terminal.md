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
The general overview keeps its original bytes, with `delete`, `import` and `open` after them.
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
`info` and `convert` take separate author names from the document's metadata or the record inside an unlocked package.
`Book.authorNames(first:listed:)` applies the saved first name without splitting a credit at its commas.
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
`Shelf.locked` checks the record's source before using saved text, headings, bookmarks or coauthors.
If the source is missing it checks for a wrapper ahead of the record or the exact name of an offline wrapper for this ID.
A protected file can reach a device before the index loses the private names, so `list` and `search` drop those names before showing the row or checking it for a match.
The title and first author can still match.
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

## The channel to the running app
<!-- id: terminal-channel; keys: FR132, Unix socket, AppRequest, AppAnswer, getpeereid, version, notYet, bringToFront; src: TextMouth/Platform/macOS/Terminal/AppChannel.swift, TextMouth/Platform/macOS/Terminal/AppRequest.swift, TextMouth/Platform/macOS/Terminal/AppCaller.swift, TextMouth/Base/MachineLocalPaths.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift -->

Only the app writes its library, so a command that changes it asks the app that runs.
`AppChannelListener` listens on the Unix socket `Terminal/app` below `MachineLocalPaths.root`, from the first Library window until the app quits.
The folder is the user's own with mode 0700, and each side asks `getpeereid` for the other's user.
There is no further protection: a program that runs as the listener can delete the files itself.

A connection carries one `AppRequest` and one `AppAnswer`, and for an import the [talk that follows](#importing-from-terminal).
Each message is a frame of four bytes of length and at most 1 MiB of JSON, `{"version": 2, "body": …}`.
Raise `AppChannel.version` with any change to a message: each side reads the version first and refuses another one.
A request is named after what it asks, so that `findBooks` can serve other commands too.
`AppConnection` gives a frame five seconds, and the listener serves 16 commands at once, so one that hangs holds up nobody.
The TextMouth that started last takes the socket over.
None removes the file as it quits, since it may be the next one's.
If it can't listen, `TERMINAL_CHANNEL` in the debug log says why, and the next Library window tries again.

`AppCaller.ask` opens the app if none runs, and asks again for a minute while there is no answer or `notYet`.
It asks macOS to leave the app in the background.
While nothing but Finder has been opened since login, macOS brings the app to the front all the same; with the command typed in Terminal it never did (B391).
It sends a removal or an import only once, since a lost answer doesn't tell whether the library has changed.
An app that has long been open without listening, unless the command opened it, or that answers in another version, is from before an update.

## Removing a book from Terminal
<!-- id: terminal-delete-code; keys: tmouth delete, RemovalOffer, offerRemoval, removeBook, removalWaits, RemovalMode, takeOutOfLibraryOnly, --yes; src: TextMouth/Platform/macOS/Terminal/TMouthDelete.swift, TextMouth/Platform/macOS/Terminal/LibraryViewModel+AppRequests.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/RemovalWording.swift -->

`TMouth.delete` first asks for all the names, holds what the app found against them, and goes on only if each fits one book.
For each book the app then makes a `RemovalOffer`: the book, the way its files go, and the app's own question about it.
The command asks that question and sends the offer back unchanged.
`LibraryViewModel.answer(_:trash:isWanted:)` makes the offer again from its own row and removes the book only if the two are equal.
So a book whose title, named authors, package or consequences have changed since the question stays.
Private books are never found, nor removed by their ID, and an ID that two rows have removes neither.

The answer is one uninterrupted step on the main actor.
It removes with the functions of [the Library's own removal](state/removals.md), but the way comes from the offer and never from the preference.
What the Library would close, stop or ask about first refuses the removal instead (`removalWaits(for:)`), so a command changes nothing the listener has open.
A list whose last save failed is saved again before the question, since the old one would bring the book back without its files.

The book keeps its row, with the listener's place, until the disk shows its package gone, and in the Trash if it was to go there.
Then the list is saved, once for each book, and only then does the app report the removal.
If that save fails, the answer is `notSaved` and says where the files are, while the Library window offers to save again.
The app removes nothing for a command that has ended meanwhile.

The question goes to standard error, which keeps it out of the results, and only what is typed after it counts.

## Importing from Terminal
<!-- id: terminal-import-code; keys: tmouth import, ImportOrder, ImportNews, ImportReply, ImportChoice, settleKnown, waitsForTerminal, giveUp; src: TextMouth/Platform/macOS/Terminal/TMouthImport.swift, TextMouth/Platform/macOS/Terminal/TerminalImport.swift, TextMouth/Platform/macOS/Terminal/ImportTalk.swift, TextMouth/Platform/macOS/Terminal/LibraryViewModel+AppRequests.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/FileImportService+FolderBooks.swift -->

`TMouthImport` sends an `ImportOrder` for each file, on a connection of its own, and waits for it to end before the next.
The app answers `importing` at once, and after that `ImportTalk` carries its `ImportNews` and the command's `ImportReply` until `over`.
How far the import is, the app says only when the command asks (`howFar`), which it does where a terminal shows the answer.

`TerminalImport` takes its turn on the app's import queue and reads the books in with the functions that the app's own imports call.
It passes no original on to After Importing a Book, offers no folder and no transcript, and puts no question and no alert in the app's window.
While it waits for an answer the import overlay says "Waiting for an answer in Terminal...", and `waitsForTerminal` lets an idle Mac sleep.
Each import has a cancellation of its own, so Control-C ends no other, while Cancel Import in the window reaches it too.
A command that has gone counts as Control-C.

A file's checksum settles whether the library has its book before anything is copied, and the finished copy is compared once more.
A copy joins the library in `commitOnceSaved`, so the command names it only when the list on the disk has it.
Until then a failure, a refusal or a cancel deletes the copy's package (`giveUp`), and `DuplicateQuestionMarker` has the next launch put it aside if the app quits at the question.
The books of an archive or a folder join with one save.

Two steps of an import can't wait for storage work, since they are part of one and a library move may be waiting for it.
So a TextMouth package goes to its `--folder` in `commitLibraryTransition`, and `replaceBook` gets a `prepare` without `StorageBoundary.perform`.
A replacement needs the same question as was answered: if the copy finished later changes it, the command asks again.
The file given never replaces a book whose package it lies in, since it would go along with that package.

## Opening from Terminal
<!-- id: terminal-open-code; keys: tmouth open, openBook, readerOpener, bringToFront, FoundBook, activate; src: TextMouth/Platform/macOS/Terminal/TMouthOpen.swift, TextMouth/Platform/macOS/Terminal/TMouthTalk.swift, TextMouth/Platform/macOS/Terminal/AppCaller.swift, TextMouth/Platform/macOS/Terminal/LibraryViewModel+AppRequests.swift -->

`TMouth.open` finds the book by its name, or lets `TMouthImport` bring the file in and takes the one book that came of it, new or known.
The app then opens the book through `LibraryViewModel.readerOpener`, as for a file from the Finder, and refuses while its files are moved or repaired.
Only after that `AppCaller.bringToFront` asks macOS to put TextMouth in front, since every question before it stands in Terminal.
It waits until macOS has done so, as the request of a command that ends at once can get lost.

## Checking a build
<!-- id: terminal-tests; keys: TMouthTests, launch time, microseconds, TestData, attachments, random orders; src: TextMouthProductionTests/TMouthTests.swift, TextMouthProductionTests/AppChannelTests.swift, TextMouthProductionTests/AppRequestTests.swift, TextMouthProductionTests/TMouthDeleteTests.swift, TextMouthProductionTests/TMouthTestSupport.swift, TextMouthProductionTests/TMouthImportTests.swift, TextMouthProductionTests/TMouthOpenTests.swift, TextMouthProductionTests/ImportTalkTests.swift, TextMouthProductionTests/TerminalImportTests.swift, TextMouthProductionTests/TerminalImportOrderTests.swift, Scripts/agents/probes/tmouth-app/run.py, Scripts/l10n/tests/test_pack.py -->

`TMouthTests` keeps two attachments in the hosted test results.
`tmouth TestData output` holds the command output for the sample EPUB, its library copy and a local feed.
`tmouth launch time` gives the time per ordinary launch decision.
The timing excludes the app's own initialization and the link resolution that only a command performs.
The read-only test checks every file in a private library copy after all commands run.
Separate tests use a writable copy so a permission failure cannot hide a missing destination check.
Fixed single-input examples check the output bytes, including the JSON keys and final newline.
A ten-file batch checks the order, names of both failures, eight saved files and final status.
Another test saves two later outputs during the first password prompt and checks that both survive `--force`.

`AppChannelTests` has both ends of the channel in a temporary folder, `AppRequestTests` the app's answers and removals, and `TMouthDeleteTests` the command as it is typed.
A folder stands in for the Trash, and no test looks for the app that runs.
`TMouthImportTests` and `TMouthOpenTests` have the command and the app in one process, `TerminalImportTests` the app's half alone.
`TerminalImportOrderTests` gives imports, removals, failures, cancels, quits and a library move in random orders and compares the library, its saved list and its folder with a small model.
A failure names the seed and everything that happened up to there.
`Scripts/agents/probes/tmouth-app/run.py`, a [program of a shared list](../developer/testing-github-list.md#time-limits-and-logs-of-a-part), runs the built command and app on GitHub's Macs.
Only it shows that a command finds or opens the app, and only once, that `open` brings it to the front, and that files reach the real Trash.
At a terminal of its own it answers the questions and types a password and Control-C, and it ends the app or the command in the middle of an import.
It opens TextEdit before it checks that the same app stays in front (B391).
`Scripts/agents/probes/older-mac/run.py` reads a book and converts it to every format with the built command, and runs on macOS 15 for each push to main (Q108).
