# Web sources: Add from URL, Reload, and reader mode
<!-- id: web-sources; keys: FR67, Add from URL, web address, Reload from Web, reader mode, WebSource, SwiftReadability; src: TextMouth/Services/Web/WebFetcher.swift, TextMouth/Models/WebSource.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
Phases 1 and 2 of FR67 are built (FR69); rendering with scripts is not.

## A web address becomes a book
<!-- id: web-address-becomes-book; keys: Add from URL, AddFromURLModel, WebFetcher, WebDownload, importWebDownload, Web Downloads, duplicate address; src: TextMouth/Views/Library/AddFromURLSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift, TextMouth/Services/Web/WebFetcher.swift, TextMouth/Services/Web/WebPageText.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+WebSource.swift, TextMouth/Models/WebSourceWording.swift, TextMouth/Services/Web/WebContentType.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Feeds/WebAddressKind.swift -->

- Owner: `AddFromURLModel`, which the Mac's sheet (Library menu, Add from URL…, no key until one is given in Settings) and the iPhone's (a row of Add to Library) share.
  An address a book came from (`LibraryViewModel.bookAdded(fromWebAddress:)`; addresses compare by `WebSource.comparisonKey`: scheme and `www.` ignored, no trailing slash or fragment) is fetched all the same.
  The import asks the duplicate question of a file (Replace Existing, Keep Both, or neither; FU24), and reads the page as that book's own `htmlReading`.
- Both apps use `WebAddressDrop` to fill the sheet, preferring a link to its caption.
  Only Add starts the fetch.
  [Paste on the iPhone](../platforms-phone-interface.md#pasting-a-web-address) and a drop both capture the Library visit.
  `PhoneLibraryRows.addressDestination` rejects a late answer after Edit Mode, a view change, or a change of folder identity.
  `PhoneAddFromURLHub.offer` leaves an open draft alone.
- `AddFromURLModel` checks the folder ID and path at Add and again before handing a download to the importer.
  If the folder has changed it discards the download and keeps the address for the listener.
- `WebFetcher.fetch` makes one GET on the feed engine's network (`FeedNetwork.fetchFile`) into a folder of its own under `MachineLocalPaths.webDownloads`: no cookie, cache, or Referer, TextMouth's own User-Agent, and `acceptHeader`.
  A folder an interrupted import left is swept when the next fetch begins, after 24 hours (`staleAfter`).
- The answer's kind is decided by `WebContentType`, the first of these that names a file TextMouth imports: the Content-Type, the Content-Disposition's name, the address's extension (not .php and its like), then the first 64 KB sniffed.
  `application/octet-stream` and `text/plain` say nothing and are passed over.
  `text/xml` and `application/xml` say only that it is XML (B156): then a name or an ending counts only when it is an XML format's (`xmlImportableExtensions`), so a feed at an .html address stays XML.
  Else the root element decides, `.ttml`, `.ssml` or `.fb2` (`XMLDocumentSniffer`), and any other XML is `.xml`.
  The file name comes from the suggested name or host, without paths, control characters or leading dots.
  The stem takes at most 80 characters and 200 UTF-8 bytes, and the name with its extension at most 255 UTF-16 units as Foundation passes it, with at most 31 consecutive combining marks (see [FileNameLength](../shared-helpers.md#filenamelength)).
- `admission(of:savingIn:limits:)` checks the headers and the incoming body for unreadable kinds, pages over the feed limit, files over 2 GB (`maximumFileBytes`) and disks without room above the reserve (`noRoom`).
  `fileTooLarge` names the final host.
  A disk already at the reserve stops it before the body arrives, and the refusal of a body of unknown length never names a size.
  A body of unknown length is held to the room left, so it cannot fill the disk, and an error page is never saved.
- A file's transfer uses the feed network's download session, which allows 24 hours in all and 30 seconds without data.
  On a slow transfer, Cancel in Add from URL stops the request and discards any file that arrives after it.
- `importWebDownload` imports the file as Open Book… does, with the import's progress, duplicate question, and failure alert, and removes the download's folder after.
  The book records `Book.webSource`.
  A page starts in reader mode, named by its own `<title>`.
  `WebDownload.page` keeps the title read for the digest through import and any reload question.
  A file compressed alone keeps its address, and a reload fetches the compressed file and compares its bytes' digest.
  An archive keeps its address too, except on a TextMouth package which keeps its own record.
  Its working folder waits for the sweep.
  The archive's working file skips After Importing a Book (`ImportRequest.appliesAfterImportingBehavior` is false).
  The download folder's own cleanup still applies.
- Logged: WEB_ADDED and WEB_ADD_FAILED, naming the host alone.

## What is kept of a web address
<!-- id: web-source-record; keys: webSource, etag, lastModified, digest, lastProblem, unknownKeys, bookInfo.json, removal marker; src: TextMouth/Models/WebSource.swift, TextMouth/Models/Book.swift, TextMouth/Models/RemovedFromLibraryMarker.swift, TextMouth/Services/FileImportService.swift -->

- `WebSource` is in the book's row and its package record (`bookInfo.json`), and in neither for a book added any other way.
  It holds the address (the one every permanent redirect led to), the last answer's address, the ETag and Last-Modified exactly as the server wrote them, a digest, and when it was last checked and last changed.
  `lastProblem` is the sentence Book Settings shows for why the last reload kept the old copy.
- The digest is of the file's bytes, or, for a page, of the text it reads as (`WebPageText`), since a page's bytes change with every load.
- It holds the reload interval (`reload`), the count of failures and when the last was (`failedReloads`, `lastFailed`), and `awaitsFirstLoad` for a book another device schedules that this device has yet to fetch, or one whose package is gone from this device.
  It keeps the keys it does not know (`KeepsUnknownKeys`), so an older TextMouth passes `runsScripts` through.
- Sync carries the address, `archiveMember` and reload hours in the book's `source` register.
  Another address or path drops what the earlier server said, the ETag among it (`WebSource.takeLocation`).
  The digests tell which file this device holds, so only another path drops them.
  A book on a schedule stays off the backup and each device fetches it itself (`Book.staysOffSyncBackup`, see library-sync.md).
- Remove from Library Only deletes `bookInfo.json`, so the removal marker (`RemovedFromLibraryMarker`) carries `htmlReading` and `webSource`, and a book added back is read as it was and can still be reloaded; an unreadable value is none, never an unreadable marker.

## Reloading a book in an archive
<!-- id: web-archive-members; keys: FU37, archiveMember, nested archive, archive reload; src: TextMouth/Services/FileImportService+Collections.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/WebSource.swift, TextMouth/Models/Sync/SyncApplier.swift -->

- A DAISY or tracks archive imported as one book has an empty `WebSource.archiveMember`.
  A batch records each book's relative path in each enclosing archive, outermost first (`ImportCandidates.member`).
  A standalone file has no such key.
  Sync and duplicate detection distinguish books at one address by this list.
- `FileImportService.reloadArchive` uses the ordinary archive search and limits, without questions.
  It compares the stored list only with the paths the search found, never opening a path from the record.
  A missing or ambiguous match, a change between a whole archive and a member, or a locked or incomplete copy keeps the old book.
- `ArchiveCompanions.origin` leaves the book alone (`UnchangedArchiveBook`) when the member has the checksum of the held copy (`WebImportOrigin.heldBook`) and the files beside it are the same too.
  A DAISY or BARD package's checksum leaves out its files' contents, so it never settles this.
  `WebSource.companionDigests` holds the SHA-256 digest of each such file: a Kindle book's page file, a recording's captions, and a WavPack correction, where an empty one counts as none.
  A copy without that record is compared by its installed pages or timed words, and takes a correction once to learn its digest.
  A file that the held copy came with and the archive lacks keeps the book and its validators.
  A new one makes a whole new copy, so a book whose text or sound is edited stays instead.
  The Mac waits for the reader to close before it replaces a text book from an archive, and the iPhone closes it (`webReloadRefusal`).
- An archive that turns out the same is marked as checked in each of its books that came from that file (`othersFromTheArchive`), so a turn of the schedule fetches it once.
  A changed archive is fetched for each scheduled book, on each device.

## Reload from Web
<!-- id: web-reload; keys: Reload from Web, reloadFromWeb, conditional GET, 304, Keep My Copy, replaceBook, WebReloadChoice, WebReloadScheduler; src: TextMouth/ViewModels/LibraryViewModel.swift, TextMouthProductionTests/LostWebBookTests.swift, TextMouth/ViewModels/LibraryViewModel+WebSource.swift, TextMouth/ViewModels/LibraryViewModel+LostWebBooks.swift, TextMouth/Services/Web/WebReloadSchedule.swift, TextMouth/Services/Web/WebPageText.swift, TextMouth/Views/Library/BookWebRows.swift, TextMouth/Models/WebSourceWording.swift -->

- Book Settings' Web Address row and Reload from Web button (`BookWebRows`, on the Mac and the iPhone) call `LibraryViewModel.reloadFromWeb`.
  It sends the validators the book holds (If-None-Match, If-Modified-Since), and a 304, or a copy with the same digest, is "hasn't changed".
- `LibraryViewModel.reloadingWebBooks` reserves one reload per book through import and replacement.
  A pending question keeps its turn through a weak reference in `webReloadQuestions`, until answered or dismissed.
  `webDownloads` holds the cancellable request until the reply is taken.
  The same button becomes Cancel Download, and repeating the menu command also stops the request, even on a scheduled reload.
  Cancel discards a late reply and leaves the book's web record alone (`LostWebBookTests`).
- A reload never replaces the copy with an error: any status but a success, a failed connection, and a file of another kind (a sign-in page, a moved file) keep the book and record why in `lastProblem`.
  A copy's kind is told as the import tells it, so a book kept as braille reloads from an eBraille `.epub` (see [The eBraille import](imports-ebraille.md#the-ebraille-import)).
  A page holding a quarter of the book's words or less (`WebPageText.isFarLess`), or whose title reads as an error's while the book's does not (`readsAsError`), is asked about first (Replace or Keep My Copy), and the copy waits in its folder for the answer.
- A new copy that is locked or was not read whole (`ExtractionReport.isComplete`) is refused before it replaces anything, by the staged import (`WebImportOrigin.isReload`) and by an open book's re-read (`BatchWrite.reloadedFrom`).
  What the book's own copy lacks too may be missing: the same chapters of an EPUB by their paths, or a scan's pages without a word in the book's text (`requireCompleteForReload(of:readFrom:)`, B515).
  A first load has no copy to protect and takes what can be read, as Add does.
- A replacement is Replace Existing's (`replaceBook`): places move to the new text, the same announcement reports the update and where any edited text was kept.
  The previous source file is discarded.
  A page is compared with the book's own copy read the same way.
  Both a closed and an open page keep their library title, except on the first fetch for a placeholder (`wasNeverFetchedHere`).
- A text book open in a reader is reloaded in place, read again as Redo Text Extraction reads an open book (`reloadInPlace`, `Book.reloadsInPlace`).
  A book being transcribed or exported, and a book while storage work is held or its text is read again, wait (`webReloadRefusal(of:)`).
  So does an audiobook open in a reader on the Mac.
  The iPhone closes its reader once a changed copy is here (`replaceBook`, B192).
- Logged: WEB_RELOADED for a changed copy, and WEB_RELOAD_KEPT, with the reason, for one kept.
- A book that reloads by itself and whose package is gone waits for its address again (`LibraryViewModel.lookForWebBook(_:)`, B196, WEB_BOOK_LOST).
  Opening it, Reload from Web, and the scheduled reload fetch it without the validators of the copy that is gone, and only as the kind of file it was (`Book.wasNeverFetchedHere`).
  A package that may be elsewhere is left alone: in another folder of the library, on its way, or in a library in a cloud folder.
  A download can't ask, so it fails for a doubtful page, with `BookCloudError.webAddress`.
  A page whose title and digest are neither the recorded ones is asked about first (`doubt(about:replacing:)`, FU111), and on the Mac the answer that changes nothing (Keep My Copy, or Cancel when the copy is gone) has both Return and Escape (`alertWithSafeKeys`).
  Where sync was never set up, a book with an address and no package is fetched by hand too (`isBroughtByItsAddress(_:)`), staying on that device until sync is switched on, when each device keeps its own text without saying so.
- Reload from Web is also in the Library's and the reader's Book menus, a Library row's menu and VoiceOver actions on the Mac, and the iPhone's Book Actions, offered by one rule (`Book.offersWebReload`: a web address, and no feed's item).
  A menu asks nothing, so a doubtful copy is given up and the listener hears why.
- Scheduled reloads: Book Settings' Reload pop-up (`WebReloadChoice`) offers only when asked, every hour, 6, 12, or 24 hours, or weekly, stored as `WebSource.reloadHours`.
  `WebReloadScheduler` runs on the feed engine's loop (`ScheduleLoop`, `FeedEnvironment`): it looks a minute after launch (`firstLookDelay`) and every 15 minutes (`lookInterval`), never in Low Power Mode, never in a process hosting tests, and reloads the due books one at a time.
  A book is due a whole interval after its last check or failure, kept in the record, so a failure is not retried at the next launch (`WebSource.isDue(at:)`).
  A book that is open, edited, exported, or transcribed waits for a later look (`isBookBusyForSync`); offline or a network with data limits puts a turn off with nothing recorded.
  The reload asks no question and says nothing aloud (`WebReloadOrigin.scheduled`): a doubtful copy is kept with its reason in `lastProblem`, and three failures in a row mark the book's row (`couldNotBeReloaded`).
  Cancel Import also puts off the turn (`WebReloadOutcome.kept("")`) and leaves earlier failures and the retry time alone.
- A web address already held by a book counts as a duplicate when added again, whether by the sheet or by a file (`duplicateMatch(for:)`, FU24).

## Reader mode
<!-- id: reader-mode; keys: HTMLReading, HTMLReaderMode, SwiftReadability, ReaderArticle, Reading pop-up, Article only, Whole page, ExtractorWork; src: TextMouth/Parsers/HTMLReaderMode.swift, TextMouth/Models/WebSource.swift, Vendor/SwiftReadability/Sources/SwiftReadability/Readability.swift, TextMouth/Views/Library/BookWebRows.swift, TextMouthProductionTests/MarkupGuardTests.swift, TextMouthProductionTests/ReaderModeSpeedTests.swift -->

- Reader mode finds a page's article with the vendored SwiftReadability, a port of Firefox's Reader View compiled inside the SwiftSoup module, so it can reach SwiftSoup's internals; its notices are in `Licenses/SwiftReadability`.
  TextMouth's edits to it are a patch, `Scripts/vendor/swiftreadability/textmouth.patch`, applied by the vendor script (`Vendor/SwiftReadability/README.md`).
- `Book.htmlReading` is nil (the whole page, as every HTML book was read), `.article`, or `.wholePage`; a page added from the web starts on `.article`, and Book Settings' Reading pop-up offers the choice for any HTML book or web archive that is no feed's item.
- The book's file stays the page as fetched.
  Both readers of an HTML book (`BookParser.parse` and the Markdown cache's `extractCache`) pass it through `HTMLReaderMode.reading(of:as:)`, so changing the choice re-reads the file with no network.
  The article starts with "From host" and ends with a link to the address.
- A page with no article of at least 140 characters is read whole, and Book Settings says so.
- A page over any of the limits below is read whole.
  Only a local file set to Article only gets the longer search (`HTMLArticleRequest.searchesLongPages`).
  `ExtractorWork.fits(pagesUpTo:)` scales the work limits with the text limit.
  Blank text between the blocks of a div comes out in one pass (FU36).
  Removing pairs of `<br>` or runs of inline elements can still shift the same siblings repeatedly, so the limit on sibling steps stays.
  The finder measures each link's text once while the tree is unchanged and uses that length wherever the link counts towards a candidate's score (FU36).
  SwiftSoup's tree and its text mutation counter say when to forget the lengths.
  The page is parsed through `MarkupGuard` first, so a page nested too deeply never reaches the extractor, which walks the tree recursively.
  Once the page fits the work limits, the extractor checks once whether it looks like an article (`onlyIfReaderable`) and leaves the tree untouched if it fails.
- `HTMLReaderMode.webReading(of:as:)` takes the title from the original page before the extractor changes it.
  If extraction fails, conversion starts from the original HTML so that anything the extractor removed is still read.

| Reader mode limit | Web page or feed | Local file set to Article only |
|---|---:|---:|
| Body text in UTF-16 units | 2,000,000 | 5,000,000 |
| Body elements | 100,000 | 250,000 |
| Sibling steps | 1,000,000,000 | 2,500,000,000 |
| Nested text in bytes | 30,000,000 | 75,000,000 |

The measurements in `research/READER-MODE-SPEED-2026-11-30.md` predate the longer search and SwiftSoup's smaller attribute arrays.
After that change the news page of two million characters took 15.8 MB for the tree and 51 MB at its peak in a build like Release (5905f4489).
The page of links with 4.9 million characters peaked at 357 MB (f01a6d698).
Both measurements were on a Mac.

## The network's rules
<!-- id: web-network-rules; keys: FeedFetchError, FeedHostWaits, Retry-After, 403, 429, WebAddressKind, local network, FU19; src: TextMouth/Feeds/FeedNetwork.swift, TextMouth/Models/WebSourceWording.swift, TextMouth/Feeds/WebAddressKind.swift, TextMouth/Base/BuildIdentity.swift -->

- One wording of a fetch's failure serves a feed, a feed item's file, and an address the listener gave: `FeedFetchError.message(for:isPhone:)` with a `FeedFetchSubject`, so the sentences are written once and name the server by its host alone.
- A 403 reads "refused the request (error 403)", then "Some sites block apps like TextMouth", since for a web page it usually is a block.
  A 429 says the server gets too many requests and, when it sent a Retry-After, when to try again.
- `FeedHostWaits` keeps such a host's wait in memory for the network, at most an hour (`longestWait`), and every request to it, a refresh, a download, or Add from URL, fails at once with the same sentence.
- The User-Agent names the device it runs on, so the iPhone no longer calls itself a Mac.
- A server beyond the listener's own network is never followed to an address on it: `FeedNetwork.refusingRedirect` refuses the redirect, for page fetches, file fetches, and episode downloads alike.
  `WebAddressKind.isLocal` is the one table of those addresses: localhost, names ending in .local or with no dot, and IPv4 and IPv6 ranges that never leave a network, in every form the system's resolver reads (`127.1`, `0x7f.1`, `2130706433`).
  An address typed on the listener's own network is allowed, and the sheet says so, as it does for plain http; a feed whose episode names a local address directly is still fetched.
- The sheet's warnings about a typed address are spoken once typing pauses (one second), so VoiceOver's echo of the first letters says none.
