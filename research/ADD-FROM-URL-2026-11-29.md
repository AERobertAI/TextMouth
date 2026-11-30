# Adding to the library from a web address: research and design

Research, November 29, 2026, for the user's request to add books and web pages from a URL on the Mac and the iPhone.
No code is written yet; where this design and the code differ later, the code wins.
Line numbers are those of main at 23d495592.

## What the user asked

- "Add from URL…" in the Add to Library sheet on the Mac and the iPhone, with feature parity from the start.
- A URL that points at any format TextMouth reads (EPUB, Word, PDF, and so on) imports that file; a web page imports as a page.
- TextMouth in the share sheet, as Safari and Chrome offer it for a URL.
- Reload: ask the server whether the item changed, update the local copy if so, and warn on a 404 or any other error without replacing the copy with the error page.
- A reload schedule in the book's own settings, as feeds have.
- Sync: manual items sync as normal books; scheduled items sync only their URL and their existence, as feeds do, and each device loads its own copy.
- Web pages read in "reader mode" by default, with the same choice for local HTML books.
- Little space spent on the feature.

## Summary of the recommendations

1. Build on the feed engine's network code, which already does conditional GETs, size limits, safe redirects, and spoken errors (`FeedNetwork`).
2. Detect the type from the response (Content-Type, then Content-Disposition, then the address, then the bytes), save the file under that extension, and import it through `FileImportService` unchanged.
3. Keep the page as fetched as the book's file, and make reader mode a re-read choice in Book Information ("Article only" or "Whole page"), so local HTML books get the same choice for free.
4. For the extraction, vendor a trimmed copy of SwiftReadability (BSD-3-Clause, pure Swift over the SwiftSoup TextMouth already ships), after a size spike; fall back to a small heuristic of our own if it costs more than 400 KB.
5. Change detection: a conditional GET with the stored ETag and Last-Modified; on a 200, compare a SHA-256 digest (of the file, or of the extracted text for a page); never HEAD.
6. Never replace a copy with an error, a page of another type, or a page with far less text; say why in one shared wording.
7. JavaScript-built pages: an opt-in "Run the page's scripts" re-read through an off-screen `WebPage` (iOS 26, macOS 26) or `WKWebView` (macOS 14 and 15), suggested only when the plain fetch reads as almost nothing.
8. The share sheet in two steps: first an App Intent and a `textmouth:` URL scheme (no extension, no app group, works with a free team), then real share extensions once an app group is proven on the user's free team.
9. A `webSource` record on the book; manual items sync as books (which needs a "changed content" path the sync lacks today); scheduled items skip the backup and each device fetches its own.

## 1. What TextMouth has to reuse

### The feed engine's network

`TextMouth/Services/Feeds/FeedNetwork.swift` is already most of the fetch:
- two ephemeral sessions with no cache and no cookies, a 30-second request timeout and a 2-minute or 1-day resource timeout (FeedNetwork.swift:76-92);
- TextMouth's own User-Agent, and `allowsExpensiveNetworkAccess`/`allowsConstrainedNetworkAccess` off for discretionary work (FeedNetwork.swift:94-109);
- `fetch(_:etag:lastModified:discretionary:limit:)` sends `If-None-Match` and `If-Modified-Since`, returns `.notModified` on a 304, and returns the body with its ETag, Last-Modified, MIME type, encoding, final URL, and permanent-redirect URL (FeedNetwork.swift:357-425);
- the delegate refuses a body larger than the limit before or while it arrives, and follows redirects only to http and https (FeedNetwork.swift:468-512);
- `FeedFetchedBody.digest` (SHA-256) and `.text` in the server's encoding (FeedNetwork.swift:331-347);
- `FeedFetchError` with spoken sentences for offline, host not found, timeout, 404, 401/403, 410, other statuses, too large, connection failures, non-web addresses, and constrained networks (FeedNetwork.swift:142-277);
- `FeedNetworkRefusal` refuses every request in a hosted test, so tests use stubbed protocols (FeedNetwork.swift:117-135).

Downloads of big files go through `FeedNetwork.download` to disk, with resume data (`TextMouth/Services/Feeds/FeedTransfer.swift:6-25`, `FeedTransfer.swift:73`).
`FeedAddress.normalized(_:)` reads a typed or pasted address, adding https when none is given (`TextMouth/Services/Feeds/FeedDiscovery.swift:80-106`); `FeedTransport.isWebAddress` and `isInsecure` gate schemes (`TextMouth/Models/Feed.swift:162-174`).
`FeedCenter` compares addresses with `comparisonKey(_:)` (FeedCenter.swift:1227), which a duplicate check can reuse.
`NetworkReachability` answers "online?" before any fetch (`TextMouth/Services/NetworkReachability.swift:14`).

Two gaps to fix while generalizing it:
- the wording speaks of "the feed" or "the file" in two copies of the sentences (`FeedFetchError.message`, FeedNetwork.swift:173-215, and `downloadMessage`, FeedDownloadManager.swift:132-176);
  a third copy for pages would repeat them, so the messages should take a subject (feed, file, page) once;
- 403 reads as "needs a password", but a 403 from a web page is usually a bot block; it deserves its own sentence, and 429 (Too Many Requests) and `Retry-After` have none.

The User-Agent says "Macintosh" on the iPhone too (FeedNetwork.swift:95-97), a small bug to fix in the same change.

### Articles: the only extraction today

A feed article whose own text runs under 200 words fetches its page and keeps "its first `article` element, else its `main` element, else its body" (`FeedEpisodeImporter.readablePart(ofPage:)`, `TextMouth/Services/Feeds/FeedEpisodeImporter.swift:412-447`).
`articleHTML(for:of:body:)` writes the book's HTML with a title, a byline, the body, and a "Read on the web:" link (FeedEpisodeImporter.swift:380-410), and `downloadArticle` imports it as an HTML book (`TextMouth/Services/Feeds/FeedDownloadManager.swift:929-960`).
So a better extractor improves feed articles too, with one call site to change.

### HTML and web archive books

`HTMLParser.parse(html:title:)` reads the whole body, dropping scripts, styles, and duplicate navigation (`TextMouth/Parsers/HTMLParser.swift:6-28`, `HTMLToMarkdownConverter.removeDuplicateNavigation` at HTMLToMarkdownConverter.swift:95, `HTMLReadingText.swift:188-192`).
There is no reader mode: headers, footers, sidebars, and comments are read as text.
`WebArchiveReader` reads only a .webarchive's main page and never uses WebKit, since the archive is untrusted (`TextMouth/Parsers/WebArchiveReader.swift:12-16`).
All markup is parsed through `MarkupGuard`, with its depth and stack limits (`TextMouth/Parsers/MarkupGuard.swift:83`, `:167`).

### Import and format detection

`FileImportService.importFileWithReport(from:checksum:…)` is the one import path (`TextMouth/Services/FileImportService.swift:1139-1200`).
`BookFormat.detect(from:)` decides by extension, with content checks only for XML, Keynote's .key, BARD braille, and DAISY ZIPs and folders (`TextMouth/Models/Book.swift:354-401`).
So a downloaded file must be saved under the right extension before it is imported; nothing else in the import needs to change.
The import already enforces the size and archive limits (`ArchiveEntryLimits.standard`, 64 MB of text and 256 MB of audio per entry, `TextMouth/Parsers/ArchiveEntryReader.swift:27`).

### The Add to Library sheet

`AddToLibraryChoice` (`TextMouth/Models/AddToLibraryChoice.swift:22-61`) was made so that "a later Import from URL… is one more choice" (TODO-2026-09-04.md, FR20 entry).
The Mac's sheet is `AddToLibrarySheet` (`TextMouth/Views/Library/AddToLibrarySheet.swift:82`).
The iPhone's is `PhoneAddToLibrarySheet` (`TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift:21-133`), which already closes and opens another sheet for Add Feed (`PhoneFeedsHub.requestAddFeed`).
Add Feed's address field and its failure-in-the-sheet pattern (`AddFeedModel`, `TextMouth/Views/Feeds/AddFeedSheet.swift:21`; `PhoneAddFeedSheet`, `TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift:28`) is the model for an Add from URL sheet.
The Mac takes files opened from Finder or the Dock in `AppDelegate.application(_:open:)` (`TextMouth/Platform/macOS/App/AppDelegate.swift:339`); the iPhone in `TextMouthSceneDelegate.scene(_:openURLContexts:)` (`TextMouth/Platform/iOS/App/TextMouthSceneDelegate.swift:42`).
Neither app accepts a dragged or pasted URL in the library today.

### Book Information, re-reads, and places

Book Information is `LibraryBookInfoSheet` on the Mac (`TextMouth/Views/Library/LibrarySheetViews.swift:230`) and `PhoneBookInfoSheet` on the iPhone (`TextMouth/Platform/iOS/Views/Library/PhoneBookInfoSheet.swift:17`).
Its re-read pop-ups (`BookRereadPopUp`, LibrarySheetViews.swift:494) run `LibraryViewModel.readTextAgain(bookID:choosing:access:)` with a `TextRereadChoice` (`TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift:11-36`, `:222-282`).
That path already refuses a busy book, keeps text TextMouth did not write, moves places with `PlaceRelocator` (`TextMouth/Models/PlaceRelocator.swift:3`), commits in one write, and announces the result.
Reader mode for HTML is one more case of that enum, and a reload is the same work with new bytes.
A feed article downloaded again keeps the earlier text beside the new one when they differ (`FeedItemPackage.keepEarlierText`, `TextMouth/Services/Feeds/FeedItemPackage.swift:499`).

### Scheduling

Feeds refresh on one global interval in hours (`FeedSettings.refreshIntervalHours`, `TextMouth/Models/FeedSettings.swift:23`, `:49-51`), in a loop that runs while TextMouth runs and skips Low Power Mode (`FeedCenter.startSchedule`, `TextMouth/Services/Feeds/FeedCenter.swift:602-624`).
`FeedRefreshOrigin` marks launch and scheduled refreshes as discretionary (`TextMouth/Services/Feeds/FeedRefresher.swift:54-67`).
The iPhone uses `BGTaskScheduler` only for exports (`TextMouth/Platform/iOS/Services/PhoneExportBackgroundTask.swift:57-64`); feeds refresh there only while the app is open.

### Sync and what stays local

A feed item is a book row with a `feedLink` (`Book.isFeedItem`, `TextMouth/Models/Book.swift:1248`).
The projection leaves feed items out (`SyncProjection.of`, `TextMouth/Models/Sync/SyncProjection.swift:320-321`), the applier skips them (`TextMouth/Models/Sync/SyncApplier.swift:123`), and feeds sync only what a person decides (`SyncFeedField`, `TextMouth/Models/Sync/SyncInterfaces.swift:103-124`).
That is the "keep auto-loaded items local, sync only the address" rule the user describes.

One gap matters for manual items:
- the backup uploads a book only while the registers hold no `content` for it (`SyncCenter.scanBooksForBackup`, `TextMouth/Services/Sync/SyncCenter.swift:883`);
- the applier reads `content` only for books a device lacks (`SyncApplier.addNewBooks`, SyncApplier.swift:236-262).
So a book whose file changes after its first upload (a reload, and today also Redo Text Extraction) never reaches another device's copy.

## 2. Fetching and change detection

### The request

- One GET, with the stored `If-None-Match` (ETag) and `If-Modified-Since` (Last-Modified), as `FeedNetwork.fetch` sends them ([RFC 9110, 13.1.1 and 13.1.3](https://www.rfc-editor.org/rfc/rfc9110#section-13.1)).
- A 304 means unchanged ([RFC 9110, 15.4.5](https://www.rfc-editor.org/rfc/rfc9110#section-15.4.5)): record the check time and stop.
- No HEAD: it doubles the round trips, some servers answer it wrongly, and a conditional GET already returns no body when nothing changed ([RFC 9110, 9.3.2](https://www.rfc-editor.org/rfc/rfc9110#section-9.3.2)).
  The response's expected length arrives before the body, so a file over the limit is refused without downloading it (FeedNetwork.swift:469-481).
- A server that sends neither validator: compare the SHA-256 of the new bytes with the stored one.
- A page whose bytes change on every load (a clock, an ad, a token) would always look changed, so a page compares the digest of its extracted text, not of its bytes.
- An ETag is kept as the server wrote it, weak (`W/`) or strong; either works for `If-None-Match` ([RFC 9110, 8.8.3](https://www.rfc-editor.org/rfc/rfc9110#section-8.8.3)).
- `Accept` names what TextMouth reads; `Accept-Language` follows the interface language; no cookies, no `Referer`.

### Redirects

- Follow http and https redirects only, as now.
- When every redirect was permanent (301, 308), keep the final address as the source, as feeds do (`permanentURL`, FeedNetwork.swift:409).
- A temporary redirect keeps the typed address.

### What the response is

The type is decided in this order, and the file is saved under that extension:
1. `Content-Type`, mapped through a table like `FeedEpisodeImporter.extensionsByMIMEType` (FeedEpisodeImporter.swift:31-67), widened to every format TextMouth reads (`UTType(mimeType:)` gives the rest);
2. the `filename` of `Content-Disposition` ([RFC 6266](https://www.rfc-editor.org/rfc/rfc6266));
3. the final address's extension, ignoring .php, .asp, .aspx, .jsp, and .cgi, which say nothing about the content;
4. the first bytes, for a server that says `application/octet-stream` or `text/plain` about anything, by the [WHATWG MIME Sniffing](https://mimesniff.spec.whatwg.org/) signatures:
   `%PDF-`, `PK` plus an EPUB `mimetype` entry or Word's `[Content_Types].xml`, `{\rtf`, the OLE header of Word 97-2003, `<!DOCTYPE html` or `<html`, and the audio signatures `AudioContentSniffer` knows.

A type TextMouth does not read is refused with the type named, before anything is saved.

### Limits

- A page: 25 MB, as a feed (`FeedParser.maximumBytes`).
- A file: the import's own limits, and room on the disk checked before the download (as `FileImportService.requireRoom(forCopying:onVolumeOf:)` does, FileImportService.swift:1731).
- Timeouts: the feed session's 30 seconds without an answer; a download's 30 seconds without data.

### Cookies, passwords, paywalls

Out of scope: no cookie store and no sign-in, as for feeds.
A page behind a sign-in or a paywall arrives as its teaser or its sign-in form; the soft-error check below catches the usual case.

### Errors, and never replacing a copy with one

A reload replaces the copy only when all of these hold:
- the status is 2xx (any other is a `FeedFetchError`, worded once for feeds, files, and pages);
- the type is the book's own format (an EPUB that now answers with a web page is a captive portal, a login, or a moved file, and is refused with "The address now gives a web page, not an EPUB book");
- for a page, the new text reads as at least a quarter of the old text's words, or the listener confirms;
- for a page, the title does not read as an error ("404", "Not Found", "Page not found", "Access denied") while the old one did not.

On a manual reload, VoiceOver hears the reason and the copy stays; on a scheduled one, the reason goes in Book Information and the debug log, and the copy stays.
A captive portal is usually a redirect to another host answering with HTML; `NWPath` cannot tell it apart, so the type check is the guard.

## 3. Reader-mode extraction

### Apple's APIs

- Safari Reader is not public API.
- `SFSafariViewController.Configuration.entersReaderIfAvailable` opens Safari's own reader inside the app, on iOS only, and the app never sees the page, so it cannot make a book (see Sources).
- WebKit has no extraction API, in the macOS 27.2 SDK either; its only "reader mode" names are for apps that host web extensions (`WKWebExtensionTab isReaderModeAvailable`), which the app itself must implement.
- `NSAttributedString` HTML import parses in-process through WebKit, and Apple discourages it ([Apple](https://developer.apple.com/documentation/foundation/nsattributedstring/documenttype/html)); it also keeps every sidebar.
- `LPMetadataProvider` fetches a title and an icon, no text ([Apple](https://developer.apple.com/documentation/linkpresentation/lpmetadataprovider)); TextMouth's own fetch gives the title already.
- `WebPage` (iOS 26, macOS 26) loads a page without a view and runs JavaScript in a content world ([Apple](https://developer.apple.com/documentation/webkit/webpage)); useful for section 4, not an extractor.

### Libraries

- [Mozilla Readability](https://github.com/mozilla/readability) 0.6.0, Apache-2.0: Firefox's reader view; `Readability.js` is 91 KB of source and `Readability-readerable.js` 4 KB.
  It needs a DOM, so it cannot run in bare JavaScriptCore; it would need a `WKWebView` or `WebPage`, on the main actor, with a web content process per run.
- [SwiftReadability](https://github.com/lake-of-fire/swift-readability), BSD-3-Clause: a Swift port of Readability 0.6.0 over SwiftSoup, tested with Mozilla's fixtures; 12 Swift files, about 206 KB of source.
  Last commit November 6, 2026, 13 stars, no releases; its package tracks SwiftSoup's master branch, while TextMouth vendors SwiftSoup 2.13.9.
- Our own heuristic over SwiftSoup: `readablePart(ofPage:)` widened to `role="main"`, removing `nav`, `header`, `footer`, `aside`, `form`, and elements whose class or ID says comment, share, related, promo, or cookie.
  It then picks the block with the most text and the fewest links per word; about 250 lines.

### Recommendation

Vendor SwiftReadability in `Vendor/SwiftReadability`, as SwiftSoup is vendored (`project.yml:290-309`), with its JavaScript resources and benchmark left out, compiled against the vendored SwiftSoup.
- Pure Swift, off the main actor, no WebKit, no web content process, and the same extraction on the Mac and the iPhone.
- Its output is SwiftSoup HTML, which `HTMLParser` and `HTMLToMarkdownConverter` read as now, so headings, lists, and tables survive.
- Size: unmeasured; about 206 KB of source should compile to roughly 150 to 350 KB at `-Osize` with LTO. A spike measures it on GitHub (`--ios-size`) before anything else is built.
- If it costs over 400 KB, or will not build against SwiftSoup 2.13.9 without large changes, build the heuristic instead (about 30 KB).
- Mozilla's fixture pages are real sites' pages; use them in a scratch benchmark, not in the public repository.

### Reader mode as a re-read choice

The book's file is the page as fetched, so the choice never needs the network:
- a new `TextRereadChoice.htmlReading(.article | .wholePage)`, shown as a "Reading" pop-up in Book Information for every HTML book, web archives included;
- web-address books start on Article; local HTML books start on Whole page, which is today's reading and keeps every test;
- the article reading puts the page's title as a heading and a "From example.com" line first, and the source link last, as `articleHTML` does;
- when the extractor finds no article (`isProbablyReaderable` false, or under 140 characters), the reading falls back to the whole page and Book Information says so;
- the choice raises the HTML reader's version, as a reading change must.

## 4. Pages built by JavaScript, and PHP

PHP, ASP, and other server languages run on the server: a fetch receives their HTML, like any page.
A page built in the browser (a single-page app) gives a plain fetch a near-empty body and a script; no extractor can read what is not there.

Rendering it first, off screen:
- `WebPage` on iOS 26 and macOS 26, and `WKWebView` without a window on macOS 14 and 15 (the Mac's target is 14.0, the iPhone's 26.0, `project.yml:604`);
- a non-persistent `WKWebsiteDataStore`, TextMouth's User-Agent name, and a `WKContentRuleList` that blocks images, media, fonts, and pop-ups ([Apple](https://developer.apple.com/documentation/webkit/wkcontentrulelist));
- wait for the load, then until the body's text stops growing for 2 seconds, at most 20 seconds; take `document.documentElement.outerHTML` through `callJavaScript` and pass it to the same extractor;
- WebKit is a system framework, so the app grows by only the glue code, about 400 lines; the web content process costs 100 to 300 MB while it runs;
- on the iPhone only while the app is open, since a web view does not run in the background.

The page's own scripts run, trackers included, so this is never the default:
- Book Information offers "Run the page's scripts", off by default, per book;
- when a plain fetch reads as under 50 words and the page holds a `<noscript>` or a script-only body, the add sheet says "This page builds itself with scripts" and offers to run them once.

## 5. The share sheet and the ways in

### Add from URL… on both platforms

- One new `AddToLibraryChoice.addFromURL`, so the Mac's sheet, the iPhone's sheet, and a File menu item come from one place.
- One shared sheet model, like `AddFeedModel`: an address field (pasted text prefilled when it is a web address), the folder picker, Add, and Cancel; failures stay in the sheet, spoken.
- When the address is already a book's source: "This page is already in your library as TITLE", with Open and Reload.
- A URL dropped or pasted onto the Mac's library list, or pasted on the iPhone's (Edit menu or `pasteDestination`), opens the same sheet with the address filled.

### Without an extension: an App Intent and a URL scheme

- An App Intent, "Add Web Page to TextMouth", with a URL parameter, on both platforms; Shortcuts lists it, and a person can make a shortcut that shows in the share sheet.
  It costs no App ID, no app group, and no extension.
- A `textmouth://add?url=…` scheme in `CFBundleURLTypes`, reaching `application(_:open:)` and `scene(_:openURLContexts:)`; the iOS Info.plist is generated from the Mac's (`Scripts/ios/sync-info-plist.py`).
  The app opens the Add from URL sheet filled in, never adding by itself, so a link on a web page cannot fill the library.

### Share extensions

- iOS: a Share extension activated by `NSExtensionActivationSupportsWebURLWithMaxCount` = 1 ([Apple](https://developer.apple.com/documentation/bundleresources/information-property-list/nsextension/nsextensionattributes/nsextensionactivationrule/nsextensionactivationsupportsweburlwithmaxcount)).
- Apple's engineers say a share extension may not open its app ([forum 776488](https://developer.apple.com/forums/thread/776488)), and the responder-chain trick stopped working in iOS 18 ([forum 764570](https://developer.apple.com/forums/thread/764570)).
  So the extension shows a small SwiftUI card ("Add to TextMouth", the folder, Add), writes the URL to a queue in an app group's container, and finishes; the app adds it at its next launch or return, and says so.
- The extension never fetches: extension memory is tight (often reported near 120 MB, unverified), and a large file would end it.
- macOS: a Share extension appears in Safari's and Chrome's Share menus; extensions are always sandboxed, while TextMouth is not (`TextMouth/Resources/TextMouth.entitlements`), which is allowed; an app group with the team prefix needs no profile on the Mac.
- Cost per extension: one target, about 250 lines, a few hundred KB, and one more App ID.
- The user's free team: each extension needs its own App ID, the 7-day profile covers it, and whether the free team may use App Groups is not confirmed by Apple's pages ([capabilities](https://developer.apple.com/support/app-capabilities/)); a spike on the user's iPhone decides it.
- VoiceOver: the card is plain SwiftUI with labels; focus lands on Add.

## 6. The model, sync, and reloading

### The record on a book

`Book.webSource: WebSource?`, beside `feedLink`, kept in the row and the package record with unknown keys kept (V04):
- `address` (the source, a permanent redirect's target once followed), and `finalAddress` (the last response's URL);
- `etag`, `lastModified`, `digest` (of the file, or of a page's extracted text);
- `lastChecked`, `lastChanged`, and `lastProblem` (the last failure's sentence, shown in Book Information);
- `reload`: `.manual` (the default) or `.every(hours)`, 1 to 168;
- `runsScripts` (section 4).

This adds a key to library.json and the package record, against the sync campaign's rule R5 (`docs/architecture/state/library-sync-store.md`, "R1 to R9"); feeds' `feedLink` set the precedent, and the policy tests (`ContentAnalysisMergeTests`, `BookBoxTests`, `OnDiskContractTests`) change with it.

### Reloading

- Reload is a command in the library's book menu, the reader's book menu, and Book Information, on both platforms.
- It fetches as in section 2; unchanged says "TITLE hasn't changed since DATE"; changed writes the new file through the re-read path, moving places with `PlaceRelocator`, keeping Edit Text's edits beside it as Replace Existing does, and says "TITLE was updated".
- A book open in a reader reloads as Redo Text Extraction does today, with the reader moved to the relocated place.
- No version history: the old file is replaced; only text TextMouth did not write is kept (`DuplicateReplacement.holdsUnwrittenText`).

### Scheduled reloads

- They ride on the feed engine's loop and its rules: discretionary, skipped in Low Power Mode and on constrained networks, at most one at a time, and never while the book is open or being edited.
- On the iPhone they run while the app is open; a `BGAppRefreshTask` could add opportunistic runs later ([Apple](https://developer.apple.com/documentation/backgroundtasks/bgapprefreshtask)), at the system's discretion.
- A failure keeps the copy, sets `lastProblem`, and says nothing aloud; three failures in a row mark the book in the library row ("couldn't be reloaded").

### Sync

- A new `SyncBookField.source` register carries `address`, `reload`, and `runsScripts`; validators, digests, and check times stay on each device.
- Manual items sync as books: their files are backed up and fetched as now.
  A reload must reach other devices, which needs the missing "changed content" path: the backup uploads again when the package's digests differ from the recorded manifest, and a device holding the book fetches the new manifest and re-reads with relocation.
  It serves Redo Text Extraction too, so it belongs to the sync team.
- Scheduled items skip the backup, as feed items do; their row, folder, details, settings, places, and bookmarks sync as a book's do.
  A device lacking one makes the row from the registers and fetches the address itself; until it has, the book is a placeholder that says "Not loaded on this iPhone yet".
- Places land in each device's own copy through their saved words (`TextPlace`, `PlaceRelocator`), so a slightly different copy still finds the place.
- Changing a book from manual to scheduled stops its backup on the next sync and leaves the uploaded copy for the store's own clean-up; scheduled to manual backs it up.

## 7. Risks

- Privacy: no cookies, no cache, no Referer, TextMouth's honest User-Agent (a browser-like one would be pretending); the address goes in sync, never in a log line beyond its host, as `FeedHost` does.
- Hostile files: everything goes through the import's own readers and limits; nothing a page names is fetched, except in the opt-in script run, which loads no images or media.
- Plain http: App Transport Security already allows it (`NSAllowsArbitraryLoads`, `TextMouth/Resources/Info.plist:75-79`); the sheet warns "This address isn't private (http)" as feeds flag it (`FeedTransport.isInsecure`).
- Local addresses: a URL on the home network (192.168…, `.local`) puts up the iPhone's Local Network permission prompt; say so in the sheet, and never fetch one synced from another device without asking.
- Huge files: the expected length is checked before the body; room on the disk before a download.
- Paywalls and sign-ins: no cookies, so the teaser is what arrives; the soft-error check refuses a reload to less text.
- Robots: [RFC 9309](https://www.rfc-editor.org/rfc/rfc9309) is for crawlers; a fetch a person asks for is not one, and a schedule of one address every hour or more is modest; honour 429 and `Retry-After`.
- Legal: a personal copy of a page, as a browser's Save does; TextMouth never shares or republishes it; no paywall is worked around.

## 8. Phases

Estimates are lines of Swift without tests, then the app-size cost; tests add about as many lines again.

### Phase 0: two spikes (a day)

- Vendor SwiftReadability on a scratch branch and measure both apps' sizes on GitHub with `--ios-size`; compare its output with our heuristic on 30 pages.
- Build a one-target share extension with an app group and install it on the user's iPhone with the free team (the user installs).

### Phase 1: Add from URL and Reload, on both platforms

- The Add from URL choice and sheet, paste into the field, the duplicate check;
- the fetch with type detection and the import of any format;
- reader mode on by default for web pages, with the Reading choice in Book Information for every HTML book;
- `webSource`, Reload with the never-replace rules, and the shared error wording;
- about 1,500 lines; 150 to 350 KB (SwiftReadability) or about 30 KB (heuristic).

### Phase 2: schedules and sync

- Reload every N hours in Book Information, on the feed engine's loop;
- the `source` register, scheduled items kept off the backup and fetched on each device, and (with the sync team) the changed-content path for manual items;
- drag and paste of a URL onto the library list;
- about 1,000 lines; under 50 KB.

### Phase 3: the share sheet

- The App Intent and the `textmouth:` scheme (about 200 lines, under 30 KB);
- the iOS and Mac share extensions, if phase 0 proved the app group (about 500 lines, a few hundred KB, two App IDs).

### Phase 4: pages built by scripts

- The off-screen `WebPage` or `WKWebView` render, opt-in per book; about 400 lines; under 30 KB.

## 9. Questions for the user

Each has the recommended answer.

1. Reader mode by default for web-address pages, and Whole page for local HTML (today's reading), each changeable in Book Information? Recommended: yes.
2. May TextMouth vendor SwiftReadability (BSD-3-Clause, about 150 to 350 KB) for the best extraction, or keep a smaller heuristic of our own (about 30 KB, rougher)? Recommended: measure first; vendor it if under 400 KB.
3. Keep no earlier versions on a reload, only your own edits? Recommended: yes.
4. A reload that would bring far less text (a quarter or less): ask on a manual reload, and keep the old copy on a scheduled one? Recommended: yes.
5. The schedule's choices: every 1, 6, 12, or 24 hours, or weekly? Recommended: those five, default manual.
6. Scheduled items: sync places and bookmarks too, though each device's copy may differ a little? Recommended: yes; anchors relocate them.
7. Running a page's scripts: offered only when a page reads as almost nothing, off by default, per book? Recommended: yes.
8. The share sheet: an App Intent shortcut first, and real share extensions only if they work with your free team? Recommended: yes.
9. A web address opened from a `textmouth:` link fills the sheet and waits for you to press Add, never adding by itself? Recommended: yes.
10. Should feed articles use the new extractor too? Recommended: yes, in phase 1, raising the article reader's version.

## Sources

- [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110): conditional requests (13), 304 (15.4.5), HEAD (9.3.2), validators (8.8).
- [RFC 6266, Content-Disposition](https://www.rfc-editor.org/rfc/rfc6266); [RFC 9309, robots](https://www.rfc-editor.org/rfc/rfc9309); [WHATWG MIME Sniffing](https://mimesniff.spec.whatwg.org/).
- [Mozilla Readability](https://github.com/mozilla/readability) (Apache-2.0, 0.6.0); [SwiftReadability](https://github.com/lake-of-fire/swift-readability) (BSD-3-Clause).
- Apple's documentation:
  - [WebPage](https://developer.apple.com/documentation/webkit/webpage);
  - [callJavaScript](https://developer.apple.com/documentation/webkit/webpage/calljavascript(_:arguments:in:contentworld:));
  - [WKContentRuleList](https://developer.apple.com/documentation/webkit/wkcontentrulelist);
  - [entersReaderIfAvailable](https://developer.apple.com/documentation/safariservices/sfsafariviewcontroller/configuration-swift.class/entersreaderifavailable);
  - [NSAttributedString HTML](https://developer.apple.com/documentation/foundation/nsattributedstring/documenttype/html);
  - [LPMetadataProvider](https://developer.apple.com/documentation/linkpresentation/lpmetadataprovider);
  - [BGAppRefreshTask](https://developer.apple.com/documentation/backgroundtasks/bgapprefreshtask);
  - [NSExtensionActivationSupportsWebURLWithMaxCount](https://developer.apple.com/documentation/bundleresources/information-property-list/nsextension/nsextensionattributes/nsextensionactivationrule/nsextensionactivationsupportsweburlwithmaxcount);
  - [capabilities by membership](https://developer.apple.com/support/app-capabilities/).
- Apple Developer Forums: [a share extension may not open its app](https://developer.apple.com/forums/thread/776488).
- The macOS 27.2 SDK's WebKit headers and Swift interface, read on this Mac.
