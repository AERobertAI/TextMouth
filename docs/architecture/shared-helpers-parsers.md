# Shared helpers: readers and markup guards
<!-- id: shared-helpers-parsers; keys: SwiftSoup, XML, Kindle, parser, guard, untrusted markup; src: -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

## ImportCancellation.throwIfCancelled
<!-- id: importcancellation-throwifcancelled; keys: cooperative cancellation, abort import, long loop, cancel check, finishingImport; src: TextMouth/Parsers/PackageSAXParser.swift, TextMouth/Parsers/PageImageArchive.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouthProductionTests/PackageImportCancellationTests.swift, TextMouth/Base/ImportCancellation.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+ChapterNaming.swift -->

ImportCancellation.throwIfCancelled() (Base/ImportCancellation.swift): the one question a reader that starts no helper process asks to hear Cancel in the import overlay.
It throws ImportCancelled and does nothing outside an import (a reader window, startup maintenance, Redo Text Extraction).
Call it in a loop of a reader that can run long.
The rich text, DOCX, MOBI, KFX, OpenDocument, Word 2003 XML, and Word 97-2003 readers ask it.
`PackageSAXParser.stopIfCancelled(_:every:)` is the exception: it reads `ImportCancellation.current` itself and aborts parsing every 1,024 start tags in Word and ComicInfo, every 1,024 events in a FictionBook, or every 256 starts and ends in DTBook.
`parseDocument()` throws `ImportCancelled` whether the input guard or a callback stopped it.
`PageImageArchive` propagates both through the optional ComicInfo read (`PackageImportCancellationTests`).
`importDAISYAudioZipWithReport` asks it once after a DAISY book's audio is converted, so a Cancel during the conversion stops the import (FMT63, D2); before then the conversion ignored Cancel.
A Cancel that comes after, during the naming of the chapters, stops only the naming: `FileImportService.finishingImport(afterNaming:)` runs the rest of that book's import with `ImportCancellation.current` unset, which the conversion of its audio (`convertTracks`) reads as well, so both finish.
The books after it in a batch still read the Cancel.
`ImportCancellation.attempt` is a `try?` that passes `ImportCancelled` on.
`UnlockedSources.openArchive(at:orThrow:)` gives the reader's own error, but passes on `ImportCancelled`, `ArchiveBudgetError`, and a full disk (`ErrorLogDescription.isOutOfSpace`).

## Office XML readers and XMLInputGuard
<!-- id: office-xml-readers-xmlinputguard; keys: XXE, billion laughs, DTD refusal, entity expansion; src: TextMouth/Parsers/XMLInputGuard.swift, TextMouth/Parsers/OfficeXMLReader.swift, TextMouth/Parsers/PackageSAXParser.swift, TextMouth/Parsers/OfficeBlockWriter.swift, TextMouth/Parsers/OfficeStyleChain.swift, TextMouth/Services/FileImportService.swift -->

OfficeXMLReader, XMLInputGuard, OfficeBlockWriter, and OfficeStyleChain (Parsers/): the base and writer of the OpenDocument and Word 2003 XML readers.
OfficeXMLReader reads names by namespace and refuses a document type declaration and a nesting past 200 elements.
XMLInputGuard checks the raw bytes of a part before XMLParser or XMLDocument sees it, each check one linear pass.
The DOCX, EPUB, FictionBook, DAISY, SSML, and PEF readers, the ODT manifest check, the SMIL source scan, and the feed and OPML readers ask it too.
SMILTextSources.scan, which tells whether a DAISY archive holds text beyond its audio, reads the text elements of a file the guard refuses as text, one linear regular-expression pass with no XML parser, so that the archive holding the only copy of that text is still kept.
The guard checks three things:
- the document type in the prolog, found in any encoding (declaresDocumentType, which OfficeXMLReader refuses whole, and declaresInternalSubset, the definitions of its own that problem(with:) refuses, a name of an external type being read);
- the encoding the part declares, allowed only for the names the guard can see through, in any capitals (seesThrough(_:width:)):
  - UTF-8, UTF-16 and UTF-32 in a part of that shape, US-ASCII, ISO-8859-n, Windows-125n, KOI8-R and KOI8-U, Macintosh, Shift_JIS, EUC-JP, EUC-KR, GB2312, GBK, GB18030, Big5, and their aliases;
  - a list of names to refuse always misses an alias, so EBCDIC and every other name are refused;
  - and any XML white space may stand around the =;
- and the attributes of any start tag, counted outside the quotes of their values (hasTag(withMoreAttributesThan:in:), at most 1,024 = mostAttributesInATag, 27 times the most in any real tag).
  XMLParser's time grows with the square of a tag's attributes, and the length of a value costs nothing, so the 1,000,000-byte limit on a start tag is gone.

Since 0.4.5 PackageSAXParser.parseDocument asks problem(throwingWhenCancelled:isDecodedText:), whose scan stops when its import is cancelled and throws ImportCancelled, so Cancel is heard during a large part's scan and a scan cut short never counts as a pass.
XMLInputGuard.problem(with:isDecodedText:) asks the encoding first, since the other checks read the part as ASCII, then the internal subset, then the attributes, for PackageSAXParser.parseDocument and EPUBParser.readingXML.
The parts these two read are the container, package document, and navigation files, which are decoded text.
XMLInputGuard.problemLeavingDefinitions(with:) asks the encoding and the attributes only, for FeedParser.parse and the OPML reader, since old RSS feeds declare entities of their own.
XMLInputGuard.reason(for:) completes their "is damaged at line 1" sentence.
The sentences are refusalSentence(for:file:in:) for an internal subset or an encoding (SSML has its own, whose next step is a text editor) and tooManyAttributesProblem, which is damage (PackageDamage.message).
XMLInputGuard.walkStartTags is the one scan that finds the tags, shared with DOCXPictureAttribute, which empties every o:gfxdata value before DOCXSAXParser's parse, since XMLParser stops at an attribute of more than 10 MB and loses the words after it.
OfficeBlockWriter holds a paragraph until it ends and writes what is anchored in it, a text box's paragraphs, a picture's description, and the notes whose references it holds, right after it.
OfficeStyleChain walks a style's based-on chain.
Both readers write through the rich text reader's RTFBlockBuilder, RTFHTMLWriter, and RTFSizeHeadings, which they reuse unchanged: a change to those reaches the OpenDocument and Word 2003 XML readers too (see [Imports: DOCX, OpenDocument, and Word 2003 XML](state/imports-office-xml.md)).

## MarkupGuard, MarkupScanner, and tree models
<!-- id: markupguard-markupscanner-tree-models; keys: HTML parser, tokeniser, untrusted markup, crash, tree builder, depth model; src: TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/MarkupScanner.swift, TextMouth/Parsers/MarkupNesting.swift, Vendor/SwiftSoup/README.md -->

MarkupGuard (Parsers/MarkupGuard.swift), MarkupScanner (Parsers/MarkupScanner.swift), and XMLOpenElements and HTMLTreeModel (Parsers/MarkupNesting.swift): the one way markup reaches SwiftSoup, since 0.4.1.
SwiftSoup is the copy vendored in `Vendor/SwiftSoup` (see [Third-party code](../developer/third-party-code.md)), which builds the same trees as the package did.
A book's markup is untrusted, and three things in it took the whole app down, or the Mac's memory with it:

- SwiftSoup's XML parser traps on a declaration it takes apart and finds no element in, such as `<?a>` or a torn `<?xml version="1.0"`.
  The guard rewrites any such declaration as `<!---->` before the parser sees it, which SwiftSoup 2.14 does too, and changes no other byte, so no book that could be read reads differently.
- SwiftSoup walks up an element's parents by recursion, and an import runs on a 512 KiB stack, so markup nested thousands of levels deep overflows it.
- An element takes a kilobyte or two of memory however few bytes its tag has, so a limit on bytes is no limit on memory.

## MarkupGuard entry points
<!-- id: markupguard-entry-points; keys: parser entry, lenient XML, body fragment, policy test, guard bypass; src: TextMouth/Parsers/MarkupGuard.swift, TextMouthProductionTests/MarkupGuardTests.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/DocumentHTMLReader.swift -->

MarkupGuard's entry points are `parse(_:baseURI:deepestNesting:)`, which picks SwiftSoup's XML parser when the markup opens with `<?xml` (by `opensAsXML`, SwiftSoup's own idea of whitespace) and its HTML parser otherwise, `parseXML(_:baseURI:deepestNesting:)`, and `parseBodyFragment(_:)`.
`MarkupGuardTests.testEveryParseGoesThroughTheGuard` fails on any `SwiftSoup.parse`, `Parser.parse`, `Parser.xmlParser`, `Parser.htmlParser`, `.parseInput(`, or `XmlTreeBuilder(` in the app's sources outside MarkupGuard.swift, so a new reader cannot leave the guard behind.
The readers that ask it are the EPUB, HTML, DAISY, Kindle (through HTMLToMarkdownConverter), and DocumentHTMLReader paths, the portable XML tree's lenient reader, and the feed code's discovery, article, and title reads.

## MarkupGuard's two layers of depth guard
<!-- id: markupguard-two-layers-depth-guard; keys: nesting depth, HTML5 tree builder, stack overflow, linear pass; src: TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/MarkupNesting.swift, TextMouth/Parsers/MarkupScanner.swift -->

The two layers hold the depth, so that one slip of the first cannot crash the app:

- Before the parse, `inspect(_:as:limits:)` makes one pass over the bytes, linear in their size.
  MarkupScanner finds the tags SwiftSoup 2.13.9's tokeniser finds, in the same places (a map of `TokeniserState`, MIT, with its oddities: a declaration ends at its first `>`, quoted or not).
  XMLOpenElements follows `XmlTreeBuilder` exactly: a start tag that does not close itself pushes its name, and an end tag pops to the nearest open element of the same name and letter case.
  HTMLTreeModel follows `HtmlTreeBuilder` and `HtmlTreeBuilderState`, mode by mode, with the open elements, the formatting list, foster parenting, the adoption agency, and the form and head pointers, and counts the depth of the deepest element, `html` at 1, never less than the real tree.
  It copies SwiftSoup's own slips and not the HTML standard: the body has no `frameset` rule, `generateImpliedEndTags()` with nothing to exclude does nothing, and the body reads the current node once as a start tag begins.
  `p` is in button scope whenever one stands above the last `button` while every open element has a tag id, and an end tag of `applet`, `marquee`, or `object` does nothing while an element named "name" is in scope.
  `InTableBody` asks for `tfoot` in the ordinary scope, `InSelect` serves every select, and the adoption agency looks only at the first 64 stack entries.
  Where the markup cannot say which way the parser goes (a character reference that may decode to whitespace), the model takes the deeper way; where it cannot follow tags (a head's `noscript` holding raw-text tags), `tagsAreCertain` is false and the pass counts every tag ahead as open.
- After the parse, `MarkupGuard.requireDepth(of:atMost:)` walks the parsed tree with a stack of its own and throws `MarkupRefusal.nestedTooDeeply` when an element is deeper than the limit, before the converter or any other reader that calls itself for each level sees the tree.
  `parse`, `parseXML`, and `parseBodyFragment` all end with it.

## MarkupGuard's big stack
<!-- id: markupguard-big-stack; keys: stack overflow, stack memory, SwiftSoup recursion; src: TextMouth/Parsers/MarkupGuard.swift -->

The big stack (0.4.2): `MarkupGuard.onLargeStack(_:)` runs SwiftSoup's parse, the depth walk after it, and the release of a refused tree on a `pthread` of its own, so that a wrong count in the first layer cannot overflow SwiftSoup's recursion up a tree's parents.
All three entry points use it.

- The size: `stackBytes(forTreeDepth:)` gives 512 bytes (`stackBytesPerLevel`) for each of 1,000,000 levels (`deepestTreeParsed`, the most the memory limit lets through, since every node counts as at least one unit of 1,000,000) and a megabyte more, in whole megabytes, which is 490 MiB.
  The worst shape measured, an inline element or a list closed again, touches about 200 bytes a level in a debug build and 160 to 190 in Release; the release of a tree touches none, because SwiftSoup 2.13.9's `Node.deinit` takes a deep tree apart in a loop.
  512 is two and a half times the worst, measured on 12 shapes and not on all.
- If the system refuses a stack, the size drops to a quarter, in whole megabytes, while it is at least 8 MiB (`smallestStack`): with today's limits 490, 122, and 30 MiB, the last holding about 59,000 levels.
  Then the body runs on the caller's thread, with the first layer's count as the only guard, and XML nested deeper than the usual 128 levels is refused first (B300).
  The sizes below 30 MiB are never tried, since 7 MiB is under the floor.
- Waiting: the caller blocks in `pthread_join` until the thread ends, as it was blocked while the parse ran on its own stack.
  The thread takes no lock and waits for nothing the caller holds.
  It has the caller's quality of service.
  `pthread` is used, not `Thread`, because a failed `pthread_create` with no fallback would leave the caller waiting for ever.
- The job and its result cross the C interface as an address, so Swift 6 does not check them.
  `outcome` is written by the thread alone before it ends, and read by the caller alone after the join.
  `withExtendedLifetime(job)` keeps the job alive until then.
  There is no `@unchecked Sendable`.
- The task-local limits are read on the caller's thread and passed in as constants, since a task-local does not follow a `pthread`.
- `MarkupGuard.Limits.deepestTree` (nil in the app) sets the second layer's limit apart from `deepestNesting`, which `deepestParsedTree` falls back to.
  Without it, lifting the first layer's count lifted the second layer too, and the second layer could never be seen refusing a tree the count let through.
- Cost: about 55 microseconds more a chapter in a Release build (`alice.epub`: 266 to 321 microseconds a chapter), and about 22 microseconds more for each of 20,000 short feed fragments.
  A 300-chapter book costs about 7 ms more.
  Peak memory is the same.
- Not checked: shapes beyond the 12 measured; HTML trees past 50,000 levels, because the lifted first-layer count is quadratic (the stack use of HTML was measured to 20,000 levels, and of XML to about a million, where it showed none); and iOS.
  The iOS stack is described under The portable XML tree in [The two apps and the platform folders](platforms.md).

## MarkupGuard's four limits
<!-- id: markupguard-four-limits; keys: thresholds, hostile markup, memory limit, 128 levels; src: TextMouth/Parsers/MarkupGuard.swift -->

The four limits are set from 3,236 documents of 327 real files and from how deep a tree each reading path survives on the 512 KiB stack of an import.
A test binds others with `MarkupGuard.$limits.withValue(_:operation:)`, a task-local that changes only the reading that operation does:

- Nesting, 128 (`deepestNesting`).
  The deepest real book nests 12 levels and the deepest web page tried 36.
  The converter's recursion reads at least 552 levels in a Release build (nested quotes, where the Markdown parser runs out), 862 of lists, and about 1,190 of most other shapes, and a tree can go twice as deep as the count, and two more, so the deepest tree at 128 is 258 levels.
  A debug build reads only 108 levels of lists and 117 of divisions, so a hostile file nested 108 to 128 deep can overflow a developer's debug build and never the app.
- Memory, 1,000,000 units (`mostMemoryUnits`), counted as `tags + 2 * tagsWithAttributes + attributes / 3`.
  Three links with one attribute each count as ten units.
  Since FU23 SwiftSoup makes room for attributes as they come, so a unit on a page of links can take much less memory than one on a page of plain paragraphs.
  The most in a real document is 431,296, Webster's Unabridged Dictionary as one 32 MB HTML file.
- Attributes on one tag, 1,000 (`mostAttributesOnATag`).
  No real tag has more than 7; SwiftSoup's time grows with the square of them.
- Work, 30,000,000,000 (`mostWork`), what SwiftSoup spends where its time grows with the square of the markup, about half a minute.
  The most in a real document is 1,300.

## Feed discovery's nesting limit
<!-- id: feed-discovery-nesting-limit; keys: feed autodiscovery, link rel alternate, HTML page, discover feeds, web page; src: TextMouth/Feeds/FeedDiscovery.swift -->

Feed discovery (`FeedDiscovery.deepestNesting`) has a limit of its own, 512, passed as `deepestNesting`, because it walks the page with a stack of its own and converts nothing.
What still calls itself for each level is SwiftSoup's own recursion, which reads at least 3,002 levels in Release and 2,002 in debug, so at 512 the deepest tree is 1,026.

## MarkupRefusal cases
<!-- id: markuprefusal-cases; keys: refusal message, damaged file, error sentence, LocalizedError, import error; src: TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/XMLInputGuard.swift -->

MarkupRefusal has four cases, each a sentence a listener can act on that never calls the file damaged: `nestedTooDeeply(limit:)`, `tooMuchMarkup`, `tooManyAttributes(limit:)`, and `tooMuchWork` (the sentences are in [Import errors by format](../user/import-errors-formats.md)).
The pass costs 13% of an HTML parse and under 2% of an XML one, and 0.133 seconds on Webster's 32 MB against the parse's 0.944.

## DOCX list counting and number formats
<!-- id: docx-list-counting-number-formats; keys: Roman numerals, list numbers, Word lists, page number format, lowerLetter; src: TextMouth/Parsers/DOCXParser+Numbering.swift, TextMouth/Parsers/DOCXParser.swift, TextMouth/Parsers/DOCXParser+Sections.swift -->

DOCXListCounter, DOCXNumbering, and DOCXPageNumberFormat (Parsers/DOCXParser+Numbering.swift and DOCXParser+Sections.swift): the one counting of a list's numbers and the one writing of Roman, letter, and decimal formats.
The Word 97-2003 reader builds a DOCXNumbering from Word's list tables and counts with the DOCX counter, so the two agree; DOCXListCounter.startLevels(moreSignificantThan:numId:) is the one accessor that only the Word 97-2003 reader calls.

## MarkdownEmphasis
<!-- id: markdownemphasis; keys: asterisk, tilde, strikethrough, style runs, emphasis markers; src: TextMouth/Parsers/MarkdownEmphasis.swift -->

MarkdownEmphasis (Parsers/MarkdownEmphasis.swift) is how the DOCX converter, as the braille reader, writes bold and italic, so no `*` or `~` is ever a spoken mark: runs are gathered as raw text with a style for each scalar, and the marks are written around a stretch only where Markdown allows them.

## KFX and MOBI preparedBook
<!-- id: kfx-mobi-preparedbook; keys: AZW3, shared ending, Amazon, ebook format; src: TextMouth/Parsers/KFXParser.swift, TextMouth/Parsers/MOBIParser.swift -->

KFXParser and MOBIParser.preparedBook (Parsers/KFXParser.swift, Parsers/MOBIParser.swift): a KFX book ends in the same function a MOBI book ends in, so a Kindle book of either format is cut into the same chapters, headings, and Markdown.

## KF8Book and the guard
<!-- id: kf8book-guard; keys: Kindle KF8, AZW3, fuzz, big stack policy; src: TextMouth/Parsers/KF8Book.swift, TextMouth/Parsers/KF8Layout.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/MOBIParser.swift -->

KF8Book and the guard (Parsers/KF8Book.swift, Parsers/KF8Layout.swift): a KF8 book's sections reach SwiftSoup only through HTMLToMarkdownConverter.convert, which calls MarkupGuard.parse, so the guard settles the nesting, declaration, and size inputs of a KF8 part as it does a MOBI 6 section's.
KF8Book and KF8Layout call no SwiftSoup parse of their own, which the policy test that holds each parse to the big stack needs.
KF8 also ends in MOBIParser.preparedBook, where a section that continues the chapter before it (Section.continuesPrevious) is joined to it.
The ASCII words KF8Book looks for in a document's bytes (kindle:pos:, kindle:flow:, <svg, calibre_pb_, </p, <title, </title, href, src, type, and id) are static byte arrays made once, which attribute(_:in:tag:) and find(_:in:from:) take as bytes (R30).
MOBIMarkup compares a comment's opening, <!--, with a static commentOpen, byte for byte.
An SVG flow's source is found by "svg" anywhere after its number, in any letter case, by a byte search: find(_:in:from:)'s rule that a name ends after the word would refuse "svg+xml".

## ByteSearch and String.forEachCharacter
<!-- id: bytesearch-foreachcharacter; keys: memchr, containsUTF8Byte, containsByte, splitAtLineFeeds, white space count, import speed-up, Character stepping; src: TextMouth/Parsers/ByteSearch.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/TextEncodingGuesser.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouthProductionTests/ByteSearchTests.swift, TextMouthModuleTests/ImportSpeedUpPinTests.swift -->

`ByteSearch.contains(_:in:count:)` (Parsers/ByteSearch.swift) is the C library's `memchr`, and three extensions give its answer the shape a reader needs: `String.containsUTF8Byte(_:)`, `Data.containsByte(_:)`, and `String.splitAtLineFeeds()`.
Each gives exactly the answer of the plain walk it replaces (`utf8.contains`, `contains`, and `split(separator: "\n", omittingEmptySubsequences: false)`); a string that is not contiguous UTF-8 is walked as before, so the answer never depends on how the text is stored.
Callers: the text decoders' ESC (0x1B) and carriage return (0x0D) tests, the plain text reader's form feed (0x0C) test, and the DOCX converter's split of each run.
`splitAtLineFeeds()` relies on a line feed Character being a 0x0A byte that no carriage return precedes, so a string with no 0x0A byte is the one line it is.

`String.containsUTF8Byte(_:followedBy:)` looks for two adjacent bytes, such as C2 AD for a [soft hyphen](shared-helpers.md#soft-hyphens-left-out-of-a-books-words).
After a miss it tries the second byte as a possible start, so it finds `![` in `!![`.
On a bridged string without contiguous UTF-8 it searches the UTF-8 view directly.

`String.forEachCharacter(_:)` (Parsers/DocumentContent.swift) steps a string's Characters over its UTF-8 bytes and gives each one's first scalar and whether it is white space.
An ASCII byte followed by another ASCII byte, or by the end, is a whole Character and is judged alone; CR LF is stepped as one; any other Character is read whole from its first byte.
The word count of a book's text and the RTF heading census use it.
The census gives the count the Character split gives; the word count does so only in text with spaces between its words.
`ByteSearchTests` and `ImportSpeedUpPinTests` compare each with the plain expression on random texts, and on the edge cases by name.

## BigEndianBytes and FileHandle.exactBytes
<!-- id: bigendianbytes-exactbytes; keys: big-endian, byte order, chunk walk, box walk, seek and read, hand-walked readers; src: TextMouth/Parsers/BigEndianBytes.swift, TextMouth/Parsers/NeroChapterReader.swift, TextMouth/Parsers/FLACCueSheetReader.swift, TextMouth/Parsers/CAFMarkerReader.swift -->

`FileHandle.exactBytes(at:count:)` (Parsers/BigEndianBytes.swift) reads exactly the bytes asked for at an offset, or gives nil, and `BigEndianBytes.uint16(_:at:)`, `uint32(_:at:)`, and `uint64(_:at:)` read a big-endian whole number out of them.
The readers that walk a file's own boxes or chunks on a FileHandle share both: NeroChapterReader (MPEG-4 boxes), FLACCueSheetReader (FLAC metadata blocks), and CAFMarkerReader (CAF chunks).
Each checks the bounds before it reads a number, since `BigEndianBytes`, like an array index, traps on an offset past the bytes.

Bytes held as `[UInt8]` have three checked readers in the same file, which the audio, Ogg, and Office readers use:

- `bigEndian(_:at:)` and `littleEndian(_:at:)` give nil when the field runs past the bytes;
- `holds(_:at:)` compares a file signature in place, without a copy.

`StringProtocol.whitespaceCollapsed` (Parsers/ParserUtilities.swift) trims a text and makes each run of white space one space.
A reader whose rule for white space differs passes its own to `collapsingWhitespace(minimumPrefix:where:)`.

## PlainTextLines
<!-- id: plaintextlines; keys: newlines, trimming, line split, plain text import, CharacterSet.newlines; src: TextMouth/Parsers/PlainTextLines.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouthModuleTests/PlainTextLinesTests.swift -->

`PlainTextLines.trimmedLines(of:)` (Parsers/PlainTextLines.swift) splits a plain text book into its trimmed lines in one pass over its UTF-8 bytes.
It makes what `components(separatedBy: .newlines)` and `trimmingCharacters(in: .whitespaces)` made: a line ends at each scalar of `CharacterSet.newlines` (U+000A to U+000D, U+0085, U+2028, and U+2029), each by itself, and the text always has a last line, empty when it ends with a line ending.
The space and the tab are trimmed as bytes; a line with any other byte at an edge is trimmed by Foundation, so the whitespace set is not restated.
`PlainTextLines.referenceLines(of:)` is the Foundation form, which the tests hold the pass to on each edge and on 20,000 random texts (`PlainTextLinesTests`).

## XMLElementIndex
<!-- id: xmlelementindex; keys: XPath, local-name, XMLDocument, EPUB package, NCX, page list, childElements, firstNavLabelText; src: TextMouth/Parsers/XMLElementIndex.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouthProductionTests/EPUBXMLIndexTests.swift -->

`XMLElementIndex` (Parsers/XMLElementIndex.swift) lists a document's elements by local name in one walk, in document order, with the local name of each one's parent.
`elements(named:)` is what `//*[local-name()='name']` returned, and `elements(named:insideParentNamed:)` what `//*[local-name()='parent']/*[local-name()='name']` returned.
`XMLElement.childElements(localName:)` and `firstNavLabelText` replace the two relative paths the NCX entries used.
The EPUB reader indexes the package document, each NCX and each page list once.
`EPUBParser.authorNames(in:)` uses the first source with usable names, in order of `dc:creator`, `dcterms:creator` metadata and `dc:contributor` with role `aut`.
The first creator marked `aut` takes priority, followed by the remaining authors and creators without a role in document order.
When every named creator has another role, the reader tries the metadata and contributor credits before using a translator or illustrator.
If no source names an author and no author credit was explicitly cleared, the reader takes the first creator without a narrator role, or the first narrator if all are narrators.
Repeated names count once, and a comma inside one element stays part of the name.
The walk keeps its own stack, since a document may nest thousands deep and an import runs on a worker thread's small stack.
An index is a picture of the tree when it was made, so it is made again after any change.
The [XPath reference for the tests](../developer/testing-goldens.md#import-speed-up-tests) also recognizes an explicitly cleared credit.

## EPUBPackageEditor
<!-- id: epubpackageeditor; keys: EPUB metadata save, write-back, package document, OPF, byte-identical, PackageMarkup, EPUBPackageWriter, FR90; src: TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/EPUBPackageEditor.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Phone/PhoneEPUBDetailsSave.swift, TextMouthProductionTests/EPUBPackageEditorTests.swift, TextMouthProductionTests/EPUBMetadataKeptBytesTests.swift -->

Book Settings' "Also write to the library's copy of the EPUB file" ends in `EPUBParser.writeMetadata`, whose `packageWriter` says how the package document is rewritten (`EPUBPackageWriter`).
The Mac's `.rebuildingTree` writer edits Foundation's tree and writes the whole document without adding indentation.
Indentation can change text after an inline comment in a description, even when only the author changed.
The iPhone uses `.keepingBytes` and `EPUBPackageEditor` to preserve namespaces, comments, entities and spacing.

- Both writers first make the edits of `EPUBMetadata.fieldsToWrite`, the fields edited by hand, as splices (`editingDetails`).
  An unchanged credit's element moves as it is, with its ID, sort name and roles; a removed one goes with all that refines it.
  The result is read back, the untouched lists too.
  An edit that would change another detail or the book's identifier throws `EPUBDetailConflict` or `sharedAuthorCredit`, and the file stays as it was.
- `EPUBParser.authorEdit(in:to:)` then leaves an unchanged first author alone.
  Adding a `creator` for a name already given by a contributor would hide the remaining contributors on the next read.
- Clearing the authors takes out every author credit, those in lower priority sources too, and leaves one "Unknown" while another creator remains.
- `PackageMarkup` scans the markup alone for each element's place in the bytes, so a comment, a CDATA section, an entity, and the spacing are never decoded, and it reads any encoding whose markup is ASCII;
- clearing a series' number also takes out what refines it, and the series stays;
- each change is one splice: an element's content, an empty-element tag opened up, or new `dc:` elements on lines of their own at the end of `metadata`;
- both writers name a new element by `newElementName(in:)`: the prefix the document binds to Dublin Core there, no prefix where Dublin Core is the default namespace, and `dc:` with its own declaration otherwise.
  The Mac's `newDublinCoreElement` calls it, since a bare `dc:` failed the save's own check in such a package;
- a typed character outside ASCII is written as UTF-8 only in a document that is UTF-8, and as a character reference otherwise; a carriage return is always a reference, and a character XML cannot hold is left out;
- the result is read by the tree reader again, and is thrown away unless every changed value reads back as written, which is what proves the scanner and the tree agree on which element is which.

A save that changes nothing returns the document itself, and `writeMetadata` then leaves the file untouched.
Both writers share the ZIP step: the package entry is removed and added again at the end, deflated if it was, in a copy beside the file that then replaces it, so `mimetype` stays first and stored and every other entry keeps its bytes.
The copy has a hidden name, `.<UUID>.saving.epub`, which the sync leaves out (B182).
A launch deletes one that a stop left more than an hour before (`EPUBParser.removeLeftovers`), but only beside a book whose every file reads against its checksum, since the copy could be the last good one.
Before 0.6.11 the name was `<UUID>.epub`, and the sync sent it on: such a file goes only if the book holds all that is in it, and its deletion is noted for the listener's other devices (`StoreFetch.noteDeleted`, B203).
Before copying, `writeMetadata` refuses a listing shorter than the end record's count (`ArchiveListing`) or a compressed size or stored entry's own size larger than the whole file (`recordsMoreThanFits`).
It names the first missing or oversized entry when the directory can identify it.
The iPhone's sheet saves through `PhoneEPUBDetailsSave`, which the Mac's tests run.
`EPUBPackageEditorTests` names the exact text each edit may change and compares whole documents, and `EPUBMetadataKeptBytesTests` compares every entry of a real EPUB; both run on the Mac and in the iPhone's unit bundle.
`PackageShapes` crosses six ways of naming elements with the ways a package holds each field, about 3,000 cases with its eight edits; on the Mac each result is compared with `updateOPFMetadata`'s, as the app reads it and node for node.
On the Mac, `EPUBMetadataKeptBytesTests` also runs the ZIP step with both writers, and `epubcheck`, where installed, on an export saved into by each.
Its `FR90-SAVE-TIMING` line is the time one save into a 48 MB EPUB took, which is how long the sheet stands still: the write runs on the main thread on both apps.

## Blank chapters and EPUB types by name
<!-- id: blank-chapters-epub-types-by-name; keys: holdsOnlyWhitespaceAndPageMarkers, typeAttributeNames, ReadingFlow.typeNames, epub:type, page marker, blank chapter; src: TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/PublicationSemantics.swift, TextMouth/Parsers/MarkdownPageMarker.swift, TextMouthModuleTests/EPUBBlankChapterTests.swift, TextMouthModuleTests/PublicationSemanticsTypeNamesTests.swift -->

`EPUBParser.holdsOnlyWhitespaceAndPageMarkers(_:)` says a converted chapter is blank by reading it from its start, skipping white space and page markers, until the first other character.
A marker is `MarkdownPageMarker.prefix`, one or more characters that are neither "<" nor ">", and `MarkdownPageMarker.suffix`; a chapter with words is judged by its first few characters, and no copy of it is made.
`PublicationSemantics.typeAttributeNames(in:)` lists the attribute names of a document that end in ":type", from its markup, or nil when the markup is not plain enough to say for certain.
`ReadingFlow.typeNames` holds the list, and the page break, page list, and navigation rules ask an element for those names alone.
With nil (`ReadingFlow.unknownSource`), every attribute of the element is searched, as before.
`EPUBBlankChapterTests` compares the blank test with the old regular expression on 20,000 random texts, and `PublicationSemanticsTypeNamesTests` the names with the full search.


## Printed PDF pages
<!-- id: printed-pdf-pages; keys: PDF, outline, columns, footnote, folio, word breaks, running head; src: TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/PDFPageTextMerger.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouthModuleTests/PDFReadingOrderTests.swift, TextMouthModuleTests/PDFPageTextMergerTests.swift, TextMouthProductionTests/LegacyPDFParserTests.swift, TextMouthProductionTests/PDFTestFixtures.swift -->

`PDFTextParser` matches an outline title to as many as four complete printed lines before joining paragraphs.
An exact line takes precedence over the same title with a short section number.
When only the numbered line matches, the heading keeps its number.
Line breaks inside an outline label become spaces so that the whole title makes one heading.
The positions of the words distinguish a shadow from a repetition and can put the two halves of a title on one row back in order.
An entry with no match follows its preceding title or starts the page.
Without an outline, the size and position of the type help identify headings.
The first page can have a title missing from the outline.
At equal character counts the larger type size sets the body size.
The baseline distinguishes small capitals from raised or lowered labels.

`MarkdownLiteral` protects the print before the reader adds emphasis and protects the start of each paragraph.
Otherwise Markdown can swallow an item number or make a chart label into a heading.
A printed star keeps its escape when the reader removes emphasis from a title.
The comparison with a running head or folio uses the spelling written to the paragraph.

The parser checks the positions of lines before moving a note past the continuation of a sentence, pairing labels with values or putting a contents row back together.
It compares repeated margins across pages and checks divided words against spellings elsewhere in the book.
The [page markers](state/page-markers.md#page-markers-in-contentmd) keep their labels even when the printed numbers go.

## VisionTextRecognition
<!-- id: vision-text-recognition; keys: OCR, languages, VNRecognizeTextRequest, LostRows, PageScripts, LOST_ROWS_NOT_READ, LONG_LINES_LOST, UPRIGHT_LINES_LEFT_OUT; src: TextMouth/Parsers/VisionTextRecognition.swift, TextMouth/Parsers/PDFTextRecognizer.swift, TextMouth/Parsers/PageImageReader.swift, TextMouth/Parsers/RecognizedTextLine.swift, TextMouth/Parsers/LostRows.swift, TextMouth/Parsers/LetterRows.swift, TextMouth/Parsers/RowSheet.swift -->

VisionTextRecognition is the one text recognition TextMouth runs: Vision's accurate recognizer with language correction.
It names no language, since the first one named chooses the recognizer for the whole page: with Japanese named, a German page loses letters.
With none, Vision reads the Latin alphabet, and Cyrillic too on macOS 27, and passes over any other script without an error.
A scanned PDF's pages (VisionPDFTextRecognizer) and pictures of pages (PageImageReader) both read through it, so both read text in the same order.
It returns RecognizedTextLine values, each with a box as fractions of the picture, the origin at the bottom left.

- **Order:** `RecognizedTextLine.inReadingOrder(_:)` puts them in rows from the top, and each row from the left.
  A page photographed askew is measured as if it were level, by the lean of the lines near each one.
- **Lines Vision loses without a word** (B56), those whose letters touch and small print, are read once more by `LostRows`.
  It finds each row of letters in the page's ink (`PagePrint`), and sets the rows that no line holds whole apart on sheets, at most 12 a page (`RowSheet`).
  The second reading takes the first one's place only when Vision is sure of it and it holds more letters.
  One that fails takes nothing from the page, and logs LOST_ROWS_NOT_READ.
- **Long lines** (B56): Vision keeps a copy of its models for each program, in the program's Caches folder, and in some copies a table names the wrong network for lines of about 50 to 100 letters or more, which then come back empty.
  So long lost rows have sheets of their own, and one of which nothing is found is read once more in parts of about 40 letters (`LetterRow.partings(in:)`), joined into one line again.
  LONG_LINES_LOST says how many needed it.
  A sheet is at most 3,600 pixels high, since Vision reads higher ones badly.
- **The model cache** (`com.apple.e5rt.e5bundlecache` in the program's Caches folder): macOS compiles the models at the first reading, which takes a minute or more, and the languages' own at the first look for them.
  When the disk is nearly full, macOS empties the folder under a running program, and every reading then fails until the program starts again, with an error that names `e5rt_execution_stream_operation`.
- **Other scripts** (B224): a page of which that reading leaves most unread, and the rows of any page of which it finds nothing, are read once more with `automaticallyDetectsLanguage`.
  That reading sees letters in drawings and in a table's dots, so it counts only where `PageScripts.othersAre(in:)` finds it mostly in another script, with 4 different letters Vision is sure of, or 10 in all.
  `PageScripts` learns from a book's pages: a book in another script is read so at once, and in one known to be Latin a page with hardly a word isn't looked at twice.
  Which scripts there are depends on the system's version, so the code lists none.
  Chinese and Japanese set down the page come back only in scraps, which are left out: UPRIGHT_LINES_LEFT_OUT says how many.
- **Cancel** is asked before each second reading in a picture's or a comic's reading, and not in a PDF's, which finishes its book.

Error codes that mean recognition cannot run in the process at all (unavailableCodes) are told apart from a failure on one picture.
