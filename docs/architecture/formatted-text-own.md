# A book's own document in the formatted text
<!-- id: formatted-text-own; keys: FR78 phase 5, own document, book's own markup, EPUB, DAISY 2.02, web archive, HTML book; src: TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift -->

Part of [The formatted Book content](formatted-text.md), which holds the lockdown, the script, and the focus rules these sections build on.
Phase 5 of FR78 shows a chapter of an EPUB, an HTML book, a DAISY 2.02 book, or a web archive as the book's own document, with its pictures, tables, MathML, footnote links, and style, when the document's words line up with the chapter's reading text.
Every other chapter and book is shown as TextMouth writes it.
The reading text and speech never change: the document is only where the highlight is painted.
Links within the book and Go Back are in [Links within the book](formatted-text-links.md#links-within-the-book).
What the person sees is in [Reader windows](../user/reader-windows.md#a-books-own-pages-in-formatted-text) and [The reader on the iPhone](../user/reader-on-iphone.md#a-books-own-pages-in-formatted-text).

## The book's files
<!-- id: formatted-text-own-files; keys: FormattedBookFiles, bookPath, isSafeName, admit, /own/, path rule, webPageType, maximumWebFileBytes; src: TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift -->

- `FormattedBookSource(book)` is nil for an audiobook, a book with a password, a book without a package, and every format but the four (`Kind`).
  A braille book has none by the user's choice: its documents hold braille cells, and the view shows the print its reading text gives.
- The coordinator gives the page a source only while the book's file is here (`ReaderViewModel.missingFiles`, FR115).
  A file that arrives gives one from the next chapter loaded, so the page shown stays, with VoiceOver's place.
- `FormattedBookFiles`, an actor, opens the book once and reads one file at a time off the main actor, under `DatalessFiles.withoutDownloading`: a file only in the cloud is no file, and nothing downloads.
- `FormattedBookSourceTests` checks the files and chapter maps on the Mac and the iPhone, including the EPUB in TestData.
- The page asks for a file at `textmouth-page://book/own/<path>`, the file's path inside the book (`FormattedBookSource.url(forPath:)`).
- `bookPath(of:)` is the one door from an address to a path.
  It takes only the page's scheme, the host `book`, and the prefix `/own/`, and undoes each name's escapes once.
  A name that is empty, `.` or `..`, or holds a slash, a backslash, or a control character (`isSafeName`) makes no path, so `%2e%2e`, `%2F`, and `%5C` are refused as their plain forms are; a name escaped twice stays a literal name, which no book holds.
- `resource(at:maximumBytes:)` checks the path again (`isInsideTheBook`) and refuses an audio file.
- An EPUB opens through `EPUBParser.openArchive`, which refuses a locked archive and one too large unpacked, and is read under `ArchiveEntryLimits`; a DAISY 2.02 book is a folder or a ZIP archive.
- In a folder, `admit(_:in:maximumBytes:)` follows symbolic links and refuses a file outside the folder, one that is no plain file, and one over its limit.
- An HTML book serves its own file alone, never what is beside it in its package.
- A web archive serves its main page as `page.html`, and its pictures and style sheets by number, as `web/<n>`, up to 32 MB in all (`maximumWebFileBytes`, an estimate).
  Nothing else of the archive is read, and no address in it is fetched.
  The script's `prepare` points each picture and style sheet link whose address the archive saved at its number; any other address stays, and the content rules block it.
  An archive whose main page is plain text has no document (`webPageType`): shown as HTML, its paragraphs would run together.
- A document is served as XHTML when its extension says so, when the book is an EPUB, or when it begins as XML (`contentType(forPath:data:kind:)`), so MathML and self-closing tags read as written.
  WebKit shows one that is not well formed only up to its first error, below a message of its own, so `prepare` refuses it and TextMouth's own page shows.
- A page has the letters that are read aloud.
  An HTML book's bytes go through `TextFileDecoder` under the book's own encoding policy, a web archive's page through `WebArchiveReader.text(of:bytes:isHTML:fileName:)`, and both are served as UTF-8.
  Any document that is valid UTF-8 says so in its type (`documentType(of:isXHTML:)`), since WebKit would follow a wrong declaration, or take a page without one for Windows-1252.

## Each chapter's document
<!-- id: formatted-text-own-map; keys: FormattedDocumentMapCache, Formatted Documents, document(forChapter:of:), chapterIndex(forDocument:of:), cache key, DAISY pairing, first look; src: TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Base/MachineLocalPaths.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+PackageInventory.swift, TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift -->

`FormattedBookFiles.document(forChapter:of:)` gives a chapter's document, for a book the reader holds as that many chapters; the map is found once and kept by the actor.
- An EPUB: its reading order's documents, as the import reads them (`EPUBParser.prepareBook`), since only that read tells which documents held no text and made no chapter.
  The read parses the whole book, as an import does (an EPUB novel's import took about 80 ms in `research/HTML-PARSER-AND-IMPORT-RESEARCH-2026-11-14.md`), so its map is kept in the Caches folder.
- An HTML book or a web archive: its one file, for every chapter.
- A DAISY 2.02 book uses its one HTML document for every chapter when there is only one.
  With several, the map follows the importer's navigation headings and SMIL links (`DAISYParser.navigation202`), counting consecutive fragments of a document together.
  Both skip a heading that names no file, a missing file or a folder.
  A damaged SMIL file or a link that leads out of the book's folder stops the map.
  The navigation file is `ncc.html` or `ncc.htm` in any case (`DAISYParser.isNCCFileName`).
  A file such as `ncc.notes.html` can hold text.
  A name that matches two files, a return to a file after another, or an unknown order gives no map.
- A map of another length than the reader's chapters is no map: the text was edited into other chapters, and each chapter shows TextMouth's page.
- `Document.isShared` holds when every chapter was read from the one file; see the section on shared documents below.
  A file only some chapters share is not marked, so each of those chapters lines up with all of it, and the span floor decides.
- `chapterIndex(forDocument:of:)` names the chapter read from a file, or none when no chapter or several were.

`FormattedDocumentMapCache` keeps an EPUB's map in this device's Caches folder, in Formatted Documents (`MachineLocalPaths.formattedDocumentMaps`), as a small JSON file named by the book's ID: never in the book's package, for the reasons `ReadingTextCache` gives.
- The file holds the map's version (`formatVersion`), the key, and the paths.
  A map of another version or key is passed over and written again.
  Version 2 follows the book's text alternatives in reading order, so a fresh extraction that adds a chapter can replace the earlier map even when the archive is unchanged.
- The key is the book file's size and modification time, read fresh from the file system at each use (`attributesOfItem`).
  A URL keeps the resource values first read through it, so a key read through one would keep a changed book's old map.
- A map read is marked as used, and one unused for 30 days (`lifetime`, an estimate) is removed when another is stored.
- Nothing depends on the file: a map that cannot be written or read is found again at the next use.
- An EPUB export asks for the same map when a picture's source names several files ([An EPUB's pictures](state/exports-writers.md#an-epubs-pictures)).

## Loading a chapter's own document
<!-- id: formatted-text-own-load; keys: OwnMarkup, OwnPage, prepareOwnPage, finishOwnPage, refuseOwnPage, ownRefused, waitSource, showsBookColors; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift -->

- A reader whose book has a source gives the coordinator `OwnMarkup`: the book's files, its chapter count, and Use the book's style.
- `ownMarkup(for:index:length:)` tries the document of a chapter that is not empty, is no longer than one page of TextMouth's (`maximumWindowLength`, 200,000 units), and was not refused before for the same text (`ownRefused`).
  A longer chapter keeps TextMouth's page and its parts; a document shows its whole chapter, or [one page of it](#one-page-of-a-document), with no parts.
- `load` finds the document off the main actor, gives the scheme handler the book's `files`, the `documentPath`, and `usesBookStyle`, and loads the document's address.
  Only that load gives the handler the book's files.
- The wait script (`FormattedTextScript.waitSource`) runs as every page starts and acts only at an `/own/` address.
  Its style keeps the page out of sight and out of VoiceOver's reach until it is set up.
  The two scripts share the style element itself in their isolated world, leaving every id free for the book.
  The script names TextMouth's viewport, which a document that names its own overrides.
  On the iPhone, `ignoresViewportScaleLimits` keeps pinch zoom available even for a book with `user-scalable=no`.
- When the load ends, `prepareOwnPage` calls the script's `prepare`, which answers the document's text and its blocks; the words are lined up off the main actor (see the next section).
  `finishOwnPage` logs `FORMATTED_ALIGNMENT`, and for a good score calls `setupAligned`, which takes the wait style out.
- A document that names no language gets the book's (`Reader.language`) on its body, so VoiceOver reads it in that language's voice, as it does TextMouth's page; `prepare` also takes an HTML page's `xml:lang`, which WebKit passes over there.
  The root names none, since its own name, the web area's, is in the interface's language.
  "Picture" and "Footnote 3", TextMouth's words among the book's, say the interface's language where the page names one.
- The page then has no HTML of TextMouth's: `chapter` holds only the alignment's blocks, each with its stretch of the reading text, and the speech is followed through them as before.
- `refuseOwnPage(why:)` logs `FORMATTED_ALIGNMENT: chapter=N generated=WHY`, remembers the chapter's text in `ownRefused`, and loads TextMouth's page of the chapter.
  `WHY` can be `document` (no map, an oversized web archive page, or no address), `load` (file missing, only in the cloud, or over 2 MB), `script` (`prepare` gave no answer), `score` (poor alignment), `setup` (`setupAligned` failed), `page`, or `process`.
  `page` is a page shown alone with none of the document's words, and refuses only that page.
  `process` is a document whose web process ended again before its reload was ready: TextMouth's lighter page takes its place, and only that page's process ending too leaves the chapter unshown.
- A failed load of a book's document is no bug, unlike one of TextMouth's pages: it logs no `FORMATTED_LOAD_FAILED`.
- A change of Use the book's style loads the document shown again (`settingsChanged`), wherever focus is.
- `showsBookColors` is set as each page commits: true for a document in the book's style, whose colors are the book's own, which are dark text on a light page unless its style names others.
  The iPhone's view, see-through for TextMouth's pages so the box behind shows, is opaque for such a page, so WebKit paints the page's own background; the Mac's view is always opaque.

## Selecting a publisher's equation
<!-- id: formatted-text-own-equation; keys: MathML, WebKit, selectedWords, selection, spoken audio, XMLSerializer; src: TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Parsers/EquationReader.swift, TextMouthProductionTests/EquationPageTests.swift -->

A publisher's fraction can give WebKit just two adjacent letters when the listener selects it for [spoken export](state/exports.md#spoken-audio-export).
`publisherSelection` divides a copy of the selected range at whole equations, keeping each element's XML alongside its literal text.
The pieces must reproduce WebKit's selection exactly, including the surrounding prose.
A cut through a fraction, a mismatch or more than 128 formulas leaves the original selection alone.

The coordinator has `Equation.readingOfSelection(_:)` read these elements off the main actor, with the [standalone reader's bounds](state/imports-documents.md#office-math-and-mathml).
Each unreadable element keeps the selected text.
The coordinator checks the page again before passing the words to Export.

## Lining the words up
<!-- id: formatted-text-own-alignment; keys: FormattedTextAlignment, chapterFloor, spanFloor, isGood, chapterScore, spanScore, FineWords, PatienceDiff; src: TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift, TextMouthProductionTests/FormattedBookSourceTests.swift -->

- `prepare` collects each text node of the body that holds a letter or a digit, with the nearest enclosing block.
  It skips [the same elements as the HTML reader](state/text-caches.md#which-html-words-count), plus `title`, `desc` and MathML annotations.
  It sets `aria-hidden` on ruby notes, their parentheses and `noscript` so VoiceOver can follow the same words without removing the printed notes.
  An element whose tag parts paragraphs in the reading text (`p`, `li`, `h4`) is a block also where the book sets it in a line, as the items of a menu.
  An element that stands in a line by its name (`span`, `b`, `a`) counts as inline where the book sets it afloat or places it, as a large first letter and a page's number: WebKit calls it a block then, but the reading text runs on through it.
  An element amid a paragraph's words that stands in no line, as a note that the book hides, is that paragraph's for the same reason.
  It passes over what the reading text leaves out (`PublicationSemantics.isExcludedFromReadingFlow`): elements with `hidden`, lists of pages, and landmarks.
- Words right in an element with more than one paragraph get a `span` for each, which is their block; its role, `paragraph`, is what a `p` has ([HTML-AAM](https://www.w3.org/TR/html-aam-1.0/)).
  Two line breaks part such paragraphs (a blog's post), or a tag that parts them in the reading text (words right in an old page's body, an item with a list inside); a heading, a link and a `pre` are never divided.
  With the element for a block, each press played from its beginning, and VoiceOver, which doesn't move to an element that holds the one it is on, stayed where it was.
  Nor could the words of another chapter be hidden there, since only an element can be.
  VoiceOver has not been measured on such a page.
- `FormattedTextAlignment.pageText(of:)` joins the nodes with a line feed between nodes of different blocks, which the script counts the same way; a word that a document splits between two elements of one block, as a raised first letter, stays one word.
  Where a node with no letter or digit (a space, a dash) or a line break stands between two nodes of a block, `prepare` gives the second a space at its start, so the words beside it stay two.
- The chapter's words and the page's are `FineWords`, lined up by a patience diff (`PatienceDiff.alignment(of:in:)`), as `PlaceRelocator` lines an old text up with a new one.
- `Result.words` holds each word that lined up as four numbers: its start and length in the reading text, then in the page's text, in UTF-16 units.
  `blocks` and `blockMap` hold each block with such a word and its stretch of the reading text; in the chapter's order a block ends where the next begins, so none overlap.
- A word that lines up with nothing gets no highlight; the sentence is painted from its first word that lined up to its last.
- The column names that a reading text says before the cells of its tables (`Chapter.columnNames`, FR25) are not in the document, so they are no words of the chapter here: it scores the same with them as without.
  A block that begins with the word after a name is read from the name on (`FormattedBlock.spokenStart`): pressing it plays from there, and while speech is in the name the block's first sentence is painted, with no word.
  So is a block whose own first words lined up with nothing, such as a formula's reading or the letter that a picture stands for: from the first of them in its line, unless the page has words of another block before it.
- `isGood` asks for a word lined up, a chapter score (`alignedWordCount` over `chapterWordCount`) of at least `chapterFloor`, 0.85, and a span score of at least `spanFloor`, 0.5.
  The span score is the words lined up over the page's words from the first that lined up to the last: low when the stretch holds much the reading text does not.
  Both floors are estimates; a reading text adds a picture's description and leaves out what a document hides, so a chapter seldom lines up to its last word.
- A chapter with no words never shows its document: an empty one is not tried, and one with no word lined up, such as a cover page that is one picture, is refused.
  Whether it should show its picture is a question for the user.
- `testTestDataBooksLineUpWithTheirOwnDocuments` holds the floors on every chapter with words of `TestData/`'s EPUB: alice.epub shows 14 of its 15 chapters, at a lowest score of 0.992, and chapter 0, its cover, has no words.

## The hidden-word rule
<!-- id: formatted-text-own-hidden-words; keys: data-tm-shown, setupAligned, important style, display none, visibility, opacity, ownStyleSheet; src: TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift -->

The book's style never hides a word that is read aloud.
Where the style forbids selecting those words, `setupAligned` sets `-webkit-user-select` to `text` so they can be copied.
- `setupAligned` looks at each element around a text node with a word that lined up, once, from the outermost in, since showing one changes those inside.
- An element the book's style hides (`display:none`, a `visibility` other than visible, or an opacity of 0) gets `data-tm-shown`, which TextMouth's style sheet, added after the book's, shows: `display:revert`, `visibility:visible`, and `opacity:1`, each important.
- A book's important rule that is more specific, such as an id's, or one set on the element itself, outranks the attribute's rule; the element then gets the same three in its own style, made important, which no rule of the book's outranks.
- A closed `details` around such a word is opened, whether or not the word is in its summary.
  A press on the summary plays from there and closes nothing (`listen`).
- The changes are made before the page's changes are counted (`state`'s `otherChanges`).
- `prepare` takes `inert` and `aria-modal` out of the page: a web page saved with a dialog open would keep VoiceOver from the text behind it.
  It takes out `contenteditable` too, so nobody types into a book's page.
- Before removing `aria-hidden` from an element around a spoken word, the script passes it to the element's children.
  This exposes every part of the word to VoiceOver while keeping pictures, labels and links in neighboring elements hidden.

## Documents several chapters share
<!-- id: formatted-text-own-shared; keys: isShared, trims, data-tm-outside, align(chapter:of:names:page:), readings(of:shown:), hideOthers, shared document; src: TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift; status: incomplete; issues: Q107 -->

A DAISY 2.02 book with one content document, and an HTML book or a web archive held as several chapters, have one document for every chapter (`Document.isShared`).
- Every chapter's words line up with the document at once, end to end, and the shown chapter's result is kept (`align(chapter:of:names:page:)`, with each chapter's text from `readings(of:shown:)`).
  Lined up alone, a chapter's common words paired with the same words of the chapters before it, since the diff pairs a word as early as it can: of ten chapters of Pride and Prejudice in one document, eight were refused, and one would have shown the chapter before it too.
  Together, all 60 of that book's chapters line up with their own stretch, in about 34 ms for each chapter shown, on a Mac.
- `setupAligned` with `trims` shows only the chapter's part.
  It keeps every node through the end of the final word, even when the book sets its ending in italics.
  Everything at or before the other chapters' last text before the part, or at or after their first text after it, gets `data-tm-outside`, which TextMouth's style sheet hides: blocks, pictures, and rules alike.
  What lies between the part and those texts, such as a picture between two chapters, shows with both.
  An element around a block of the part is never hidden, only what in it is the other chapters'.
- The trim passes once over each parent's children, after finding the child that holds each of those two texts; asking every child where it stood against them grew with the square of their count, to 1.1 s for a body of 20,000 paragraphs.
- A link to a place in a hidden part, such as a contents page's entry or a footnote at the end of the document, shows the chapter that holds it, as a link to another document does (`goToAnchor(_:from:)`, `showChapter(_:at:from:)`).
  The script answers where the place's first words stand in the document (`at`), and `Result.chapterEnds`, one number for each chapter, tells whose they are (`chapter(ofPage:)`).
  An empty mark before a heading belongs to the heading's chapter, though it shows with the one before it too.
- Where several places have one name, as when each chapter numbers its notes from 1, the one in the part shown is meant, and otherwise the first (`anchorElement`).
- A name the document lacks changes nothing, and VoiceOver says so (`BookContentWording.linkLeadsNowhere`); a page loaded for such a link takes focus at its start.
- The whole document loads for each chapter, so one over 2 MB is shown for no chapter.

## One page of a document
<!-- id: formatted-text-own-page; keys: edges(of:), part(in:), cutAfter, keepNumbers, data-tm-outside, hideOthers, goToAnchor, keepsTrying; src: TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift -->

One page at a time (FR95), the whole document is loaded and lined up at each turn, and the script hides what is not on the page.
A turn takes about 30 ms on a Mac, and lining up alone about 190 ms in a 2 MB document that ten chapters share.
- `FormattedTextAlignment.Result.part(in:)` gives the page's words and blocks, and `edges(of:)` where the last word before the page ends and the first after it begins.
- `setupAligned` then cuts the text at both edges, inside a paragraph too: words outside go into a span with `data-tm-outside`.
  A period or closing quotation mark stays with its word even when it begins the next span.
  `cutAfter` returns the index of the node holding the closing marks, so the trim keeps the span up to the cut and VoiceOver can reach the marks.
- A list whose first items are hidden would count from 1 again, so its first item shown gets its number as `value` (`keepNumbers`).
- What lined up with no word and stands between two pages, such as a picture or the printed page number, is shown on both rather than on neither.
- `goToAnchor` answers where a place it can't show stands in the document (`at`), and the coordinator shows the page that holds it.
- A page with none of the document's words is shown as TextMouth writes it, and only that page (`refuseOwnPage(why:keepsTrying:)`).

## The second policy and the script's part
<!-- id: formatted-text-own-lockdown; keys: ownContentSecurityPolicy, maximumDocumentBytes, allowsNavigation, ownDocument, awaitsLoad, meta refresh, prepare, link message; src: TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/FormattedTextLockdownTests.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift -->

The lockdown of [The formatted Book content](formatted-text.md#the-lockdown) holds for a book's document: the content rules, no page script, the non-persistent store, and the navigation rule.
- A book's file is served with its own policy, `ownContentSecurityPolicy(usesBookStyle:)`: `default-src 'none'; img-src textmouth-page: data:`, and with the book's style on `style-src 'unsafe-inline' textmouth-page:; font-src textmouth-page: data:`, off `style-src 'unsafe-inline'`.
  So no script, sound, video, frame, object, or fetch loads from anywhere; pictures, style sheets, and fonts come from the book alone.
- The reader checks the document's 2 MB limit (`FormattedBookFiles.maximumDocumentBytes`, an estimate) against the file size or ZIP entry's unpacked size before reading, then checks the bytes it read.
  A web archive gives its page's size only once the property list opens, so the reader checks it then, before keeping any pictures or style sheets.
- `allowsNavigation(to:isOwnLoad:ownDocument:)` lets the view load its page's address or the document it is loading, with no fragment, and nothing else of the book's: a link within the book is cancelled, and the coordinator moves the view itself.
  A load is the view's own only while one the coordinator asked for awaits its document (`awaitsLoad`, cleared when it commits), so a document's `meta` refresh, which comes after, is refused.
- TextMouth's style sheet for a document (`FormattedTextScript.ownStyleSheet(usesBookStyle:)`) hides form fields, the document's own buttons, sound, video, frames, objects, and embeds, keeps a picture within the view, and outlines a focused block.
  `commonRules` sets wrapping, touch gestures and the focus outline on every page.
  With the book's style off, `plainRules` supplies the same system font, colors and table rules as on a page TextMouth writes.
  With the book's style on, the iPhone's sheet gives the root the system's body font, the family set back, by a rule of no weight (`bookTextSize`): the book's sizes in `em`, `rem`, or percent follow the iPhone's text size, as TextMouth's page does, and a font the book sets on its root stands.
- `prepare(options)` takes the book's style out when it is off (style elements, style sheet links, and `style` attributes), adds TextMouth's style sheet last, and names the web area Book content.
  It names every picture by its own description, or "Picture" (`BookContentWording.pictureName`) when it has none, unless the book marks it as decoration (`aria-hidden`, or a `presentation` or `none` role); a drawing with a picture or no words in it is one picture too.
  With a `base` address, `prepare` keeps a fragment link on this page if its decoded name matches an id or name here, or it points to the top.
  An absent name keeps the base address, which can lead to another page.
  A press on a picture outside a paragraph plays from its description when it matches the reading text.
  A link enclosing the picture takes the press first.
  A footnote's link says "Footnote 3" (`BookContentWording.footnoteLink`): one marked `noteref`, one going to an element of the page marked as a note, or a raised number or mark with a place to go to.
- `setupAligned`, `goToAnchor`, and `focusLink` are the script's other new functions, and `link` its new message, sent with a pressed link's number before the navigation it asks for (see [Links within the book](formatted-text-links.md#links-within-the-book)).
  `FormattedTextScript.source`'s comment gives each function's arguments and answer.
