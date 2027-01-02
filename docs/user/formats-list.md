# Every format TextMouth reads, and how well
<!-- id: formats-list; keys: supported formats, file types, extensions, test levels, quality of support, iPhone; src: TextMouth/Models/Book.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouth/Phone/PhoneImportRefusal+App.swift, TextMouth/Resources/Info.plist, TestData/format-samples/samples.tsv -->

Part of [TextMouth's documentation](../../README.md).

This list names every kind of file that TextMouth imports, in groups, with what it gets from each, whether the iPhone app reads it too, and how well it is tested.
The pages that begin "What TextMouth reads" describe each kind in detail, and each group below links to them (start with [What TextMouth reads](what-textmouth-reads.md)).
See [Which pictures can be described](describing-pictures.md#which-pictures-can-be-described) for the formats that let you add descriptions on the Mac and iPhone.
Both apps read [equations](what-textmouth-reads.md#equations) in Word (.docx), PowerPoint (.pptx), OpenDocument text and presentations, EPUB, HTML, DAISY 3 and Kindle KFX.
Adding a line: put it in its group, in the order name, extensions, what TextMouth gets, iPhone, level.

## How to read a line
<!-- id: formats-list-how-to-read; keys: Well tested, Tested with real files, Tested with made samples, Basic, test level; src: TextMouth/Models/Book.swift, TestData/format-samples/samples.tsv, TestData/golden, TestData/soup-corpus/manifest.tsv -->

Each line names the format and its extensions, then what TextMouth gets from it, then "iPhone", then its level.
The level is one of four, and it says how well tested a format is, not how good its reading is:

- Well tested: used every day by the developer, which is EPUB, HTML, and Markdown, and MP3 and M4B audiobooks.
- Tested with real files: tests read real-world files made by other people's programs, such as the files in `TestData/golden`, the Project Gutenberg and Standard Ebooks books, and the files taken from the LibreOffice, Apache POI, and libmobi test collections.
- Tested with made samples: tests read only small files made for them, or made on this Mac by another program from a source text.
  `TestData/format-samples/samples.tsv` says where each came from.
- Basic: the format imports, with few tests, or with limits that the line names.

"iPhone: yes" means the iPhone app imports the format with the same reader as the Mac.
"iPhone: no" means it refuses the file.

## Text files
<!-- id: formats-list-text-files; keys: TXT, Markdown, PDF, SSML, plain text, email, EML, mbox; src: TextMouth/Parsers/PlainTextParser.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/SSMLReader.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/EmailParser.swift, TextMouth/Parsers/EmailMailbox.swift, TextMouth/Parsers/MarkdownFootnotes.swift -->

Details: [Text, HTML, and PDF files](reads-text-files.md) and [Pages](reads-pages-and-limits.md).

- Email (.eml, .mbox) opens on Mac and iPhone as one book with a heading for each message, including forwarded messages attached as email.
  The heading gives the subject, sender and date when present.
  A mailbox that Mail on a Mac exports is a folder named like "Trips.mbox": choose that folder with Import Folder…, or the folder that holds several, and each mailbox becomes one book; the folder itself is never deleted.
  TextMouth reads the plain text if available, otherwise the words of the HTML, including quoted replies as written.
  It names attachments and never fetches remote pictures.
  A single message and the book’s extracted text must each fit within 64 MB.
  Test level is Basic.

- Markdown (.md, .markdown) opens on Mac and iPhone with text, headings, lists, tables, emphasis, [footnotes](reads-text-files.md#footnotes-in-markdown), and pages where it holds page lines.
  Well tested.
- Plain text (.txt): text in any common encoding, which TextMouth recognizes or lets you choose, headings from chapter lines, underlines, and capitals, and pages from form feeds; iPhone: yes; Tested with real files.
- PDF (.pdf) opens on Mac and iPhone with [text, headings, and the PDF's own page labels](reads-text-files.md#pdf-files).
  TextMouth uses text recognition for a scanned page.
  Tested with real files, including a comparison of reading order in 60 published PDFs, and with made samples.
- SSML (.ssml, or .xml): text, with the speech markup it holds, and no pages; iPhone: yes; Tested with made samples.
- Picture (.png, .jpg, .jpeg, .heic, .heif, .tif, .tiff): the words on the page, found by text recognition, with a chapter for each page of a TIFF that has text; iPhone: yes; Tested with made samples.
- Comic book archive (.cbz): the words on each picture, a chapter for each page, with the title, writer, and cover titles of its ComicInfo.xml; iPhone: yes; Tested with made samples.
- Comic book archive (.cbr, a RAR archive of pictures): the same, with a password when it has one; iPhone: yes; Tested with made samples.
- Comic book archive (.cb7, a 7z archive of pictures): the same, with a password when it has one; iPhone: yes; Tested with made samples.
- Comic book archive (.cbt, a tar archive of pictures): the same; iPhone: yes; Tested with made samples.

## Web pages
<!-- id: formats-list-web-pages; keys: HTML, XHTML, Safari web archive, webarchive; src: TextMouth/Parsers/HTMLParser.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift -->

Details: [Text, HTML, and PDF files](reads-text-files.md).

- HTML (.html, .htm, .xhtml): text, headings, lists, tables, emphasis, and pages from page-break marks; iPhone: yes; Well tested.
- Safari web archive (.webarchive): the archived page's text, read as HTML; iPhone: yes; Tested with made samples.

## Ebooks
<!-- id: formats-list-ebooks; keys: EPUB, Kindle, MOBI, AZW3, KF8, KFX, FictionBook, copy protection; src: TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/MOBIParser.swift, TextMouth/Parsers/KF8Book.swift, TextMouth/Parsers/KFXParser.swift, TextMouth/Parsers/KFXError.swift, TextMouth/Parsers/MOBIError.swift, TextMouth/Parsers/FictionBookParser.swift, TextMouth/Parsers/EPUBMediaOverlays.swift -->

Details: [EPUB books with a recorded narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration), [FictionBook files](what-textmouth-reads.md#fictionbook-files), [Kindle books](reads-kindle-books.md), and [Pages](reads-pages-and-limits.md).

- EPUB (.epub), versions 2 and 3: text, chapters and headings, page lists, title, author, and the rest of its metadata; iPhone: yes; Well tested.
- EPUB 3 with Media Overlays, a read-along book with its publisher's recorded narration: an audiobook with the book's headings, and its text as the transcript; iPhone: yes; Tested with made samples.
- FictionBook (.fb2, .xml, .fb2.zip, .fbz): text, chapters and headings, emphasis, quotations, verse, tables, notes, picture descriptions, title, author, and series; iPhone: yes; Tested with made samples.
- Kindle MOBI 6 and PalmDOC (.mobi, .prc, .azw): text, chapters, emphasis, title, and author; iPhone: yes; Tested with real files.
- Kindle KF8 (.azw3, or a .mobi that holds KF8), and a hybrid file that holds both: the same, and pages; iPhone: yes; Tested with real files.
- Kindle KFX (.kfx, .kfx-zip, .azw8): text, chapters, headings, pages, emphasis, lists, and tables; iPhone: yes; Tested with made samples.
- Kindle Create package (.kpf): refused with its own sentence, since TextMouth can't read it yet; iPhone: no.
- Copy-protected Kindle books, in any of the formats above, are refused and never read.
- TextMouth refuses the whole EPUB if it detects copy protection on a chapter.
  It still reads a book that scrambles only its fonts or protects only files outside the reading order.

## Office documents
<!-- id: formats-list-office-documents; keys: Word, DOCX, DOC, RTF, RTFD, ODT, WordML; src: TextMouth/Parsers/DOCXParser.swift, TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/RTFDocumentReader.swift, TextMouth/Parsers/ODTDocumentReader.swift, TextMouth/Parsers/WordMLDocumentReader.swift, TextMouth/Parsers/DocumentHTMLReader.swift -->

Details: [What TextMouth reads: EPUB and word-processor documents](what-textmouth-reads.md).

- Word document and its templates and macro documents (.docx, .dotx, .docm, .dotm): text, headings from styles, lists, tables, notes, emphasis, picture descriptions, and pages; no macro runs; iPhone: yes; Tested with real files.
- Word 97-2003 document and template (.doc, .dot): the same; iPhone: yes; Tested with real files.
- Word 6 and Word 95 document (.doc, .dot, told from Word 97-2003 by its bytes): the same, except headers, footers, comments, and pictures; iPhone: yes; Tested with real files.
- Word document from before Word 6 (.doc): refused, with what to do about it; iPhone: no.
- A compound Word document (.doc, .dot) that gives a version earlier than Word 6: refused as unreadable; iPhone: no.
- A compound Word document that lists two Word versions: read by whichever layout fits; iPhone: yes; Tested with made samples.
- Rich text (.rtf): text, headings, lists, tables, emphasis, picture descriptions, and pages; iPhone: yes; Tested with real files.
- Rich text with attachments (.rtfd, a package): the text file TXT.rtf in it, its pictures and the names of its other attached files; iPhone: yes; Tested with made samples.
- OpenDocument text (.odt): text, headings, lists, tables, notes, and pages; iPhone: yes; Tested with real files.
- OpenDocument text template (.ott): read as an .odt is; iPhone: yes; Tested with made samples.
- Flat OpenDocument text (.fodt): read as an .odt is; iPhone: yes; Tested with made samples.
- Word 2003 XML (.xml, known by its root element): text, headings, tables, picture descriptions, and pages; iPhone: yes; Tested with made samples.
- OpenOffice 1.x (.sxw) files are not read.
- Headers, footers, and comments are read in all of these from Word 97 on, once you [turn them on](settings.md#documents).

## Presentations, spreadsheets, and iWork
<!-- id: formats-list-slides-sheets; keys: PowerPoint, Excel, CSV, TSV, OpenDocument, Pages, Keynote, iWork; src: TextMouth/Parsers/SlideDeckReader.swift, TextMouth/Parsers/SpreadsheetReader.swift, TextMouth/Parsers/DelimitedTextReader.swift, TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouth/Models/Book.swift -->

Details: [Slides, sheets, and iWork documents](reads-slides-and-sheets.md).

- PowerPoint presentation, show, and template (.pptx, .ppsx, .potx, and the macro-enabled .pptm, .ppsm, .potm): a heading and a page for each slide, its text, tables, picture descriptions, and speaker notes; no macro runs; iPhone: yes; Tested with made samples.
- OpenDocument presentation (.odp, .otp, .fodp): the same; iPhone: yes; Tested with made samples.
- PowerPoint 97-2003 presentation, show, and template (.ppt, .pps, .pot): the same; iPhone: yes; Tested with made samples.
- Excel workbook and template (.xlsx, .xltx, .xlsm, .xltm): a heading for each sheet and a paragraph for each row, with numbers and dates as the sheet shows them; no macro runs; iPhone: yes; Tested with made samples.
- OpenDocument spreadsheet (.ods, .ots, .fods): the same; iPhone: yes; Tested with made samples.
- Excel 97-2003 workbook and template (.xls, .xlt): the same; iPhone: yes; Tested with made samples.
- Comma-separated and tab-separated values (.csv, .tsv): one table, a paragraph for each row, with the delimiter found in the file; iPhone: yes; Tested with made samples.
- Pages document (.pages): the body with its headings, tables, and footnotes, and no pages; iPhone: yes; Tested with made samples; iWork '09 files are read only from the PDF they carry.
- Keynote presentation (.key): a heading and a page for each slide, its text, and its presenter notes; iPhone: yes; Tested with made samples.
- Numbers spreadsheet (.numbers): a heading for each sheet, its tables, and a paragraph for each row; iPhone: yes; Tested with made samples.
- [Documents in Settings](settings.md#documents) lets you hear headers and footers in PowerPoint, Excel, OpenDocument, and Pages, including saved dates and page numbers.
  You can also hear comments in Pages documents from 2013 on, and leave the slide number out of headings in all three presentation formats.
- A document of these kinds saved with a password is added locked or refused, as the Word documents are.

## DAISY and braille books
<!-- id: formats-list-daisy-braille; keys: DAISY, DTBook, NIMAS, BRF, BRL, PEF, braille; src: TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/EBraillePackage.swift; status: incomplete; issues: FR135, FU171 -->

Details: [DAISY and braille books](reads-daisy-and-braille.md).

- DAISY 2.02 and 3 book (a folder, a ZIP, ncc.html, a .opf package file, or .daisy): text, headings, and pages; iPhone: yes, but choose the ZIP or the folder, since a lone ncc.html or .opf comes without the book's other files; Tested with real files.
  A ZIP that holds audio becomes an audiobook of its narration instead (see DAISY audio book in a ZIP, below); the other forms are read as text, without their audio.
- DTBook on its own (.xml whose root element is dtbook) and a NIMAS package: text, headings, and pages, read as a DAISY book; iPhone: yes; Tested with made samples.
- BRF braille file (.brf): the text, translated back from braille by liblouis, in the braille code that TextMouth guesses or you choose, with pages; iPhone: yes, with the tables the app carries for many languages; Tested with made samples.
- BRL braille file (.brl): the same, with no pages, since it has no page layout; iPhone: yes, as BRF; Basic, since its layout was inferred from a guide and not checked against real files.
- PEF braille file (.pef): the same, with pages; iPhone: yes, as BRF; Tested with made samples.
- eBraille book (.ebrl, an .epub that says it is eBraille, or an eBraille folder with Import Folder…): the text, translated back from braille by liblouis, in the braille code the book names, with pages; iPhone: yes, as BRF; Tested with made samples.
  Its braille display shows VoiceOver's braille of the print, not the book's own cells, which is planned.
  On the Mac its folder's package.opf or index.html, chosen with Open Book…, imports the whole folder; the iPhone refuses either and says to use Import Folder….
- BARD braille book (a .bopf package with its BRF volumes, its folder, or its ZIP): one braille book, a heading for each volume, its title, author, and braille code from the package; iPhone: yes for the ZIP or the folder, not for a lone .bopf; Tested with real files.
- The iPhone reads braille books with the table chosen in the Braille section of its Settings, and its Book Settings' Braille Code row reads one book again with another (see [The rows that read a book again](book-information.md#the-rows-that-read-a-book-again-on-the-iphone)).
  A book that needs one of a Mac's own tables the iPhone lacks is refused there (see [DAISY and braille books](reads-daisy-and-braille.md)).

## Audiobooks and other sound
<!-- id: formats-list-audio; keys: MP3, M4B, M4A, WAV, FLAC, Ogg, MP4, converted audio; src: TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/AudioContentSniffer.swift, TextMouth/Parsers/NeroChapterReader.swift, TextMouth/Parsers/FFmpegContainer.swift; -->

Details: [Audiobooks](reads-audiobooks.md).
Audio gets its title, author, and duration from its tags, and its chapters, where the file has them, as headings.

- MP3 (.mp3): chapters from ID3 chapter frames; iPhone: yes; Well tested.
- M4B audiobook (.m4b): chapters from its chapter track or a Nero list; iPhone: yes; Well tested.
- M4A (.m4a), AAC in MPEG-4: the same chapters; iPhone: yes; Tested with made samples.
- In an M4A, M4B, MP4, or MOV file, both apps convert any sound but AAC, Apple Lossless, and MP3 when you add it (see [What a file holds decides](reads-audiobooks.md#what-a-file-holds-decides)).
- WAV (.wav, with RF64 and BWF): sound only; iPhone: yes; Tested with made samples.
- AIFF (.aiff, .aif) and FLAC (.flac): sound only; iPhone: yes; Tested with made samples.
- AAC stream (.aac) and Apple Lossless (.alac): sound only; iPhone: yes; Basic.
- Video (.mp4, .m4v, .mov): the sound alone, with chapters; a file whose sound is not AAC, Apple Lossless, or MP3 is converted first; iPhone: yes; Tested with made samples.
- Ogg (.ogg, .oga, .opus), holding Vorbis, Opus, or FLAC: converted to .m4a at import, and never played through Apple's players; iPhone: yes, converted by the app's own converter; Tested with made samples.
- AC-3 (.ac3), E-AC-3 (.ec3, .eac3), MP2 (.mp2), AMR (.amr), 3GPP audio (.3gp), NeXT/Sun audio (.au), AIFC (.aifc), CAF (.caf), and Wave64 (.w64): converted to .m4a at import, by Apple's afconvert on the Mac and by the app's own converter on the iPhone; iPhone: yes; Tested with made samples.
- MP1 (.mp1) and the alternative extensions .mpa, .snd, .awb, .3g2, and .3ga: converted the same way; iPhone: yes; Basic.
- TextMouth converts TTA (.tta), lossless WavPack (.wv) and Monkey's Audio (.ape, version 3.99 and later) to Apple Lossless in .m4a with their tags on both devices.
  For [hybrid WavPack](reads-audiobooks.md#true-audio-wavpack-and-monkeys-audio), choose the .wv and its .wvc correction together on the iPhone.
  A lossy .wv alone becomes AAC.
  Tested with made samples.
- WMA (.wma, .asf), Speex (.spx), Musepack (.mpc, .mp+), WebM and Matroska audio (.webm, .weba, .mka), RealAudio (.ra, .rm, .rmvb), and the sound of .wmv, .avi, .flv, and .mkv videos: converted by the app's converter, keeping tags and chapters; iPhone: yes; Tested with made samples.
- Nothing needs installing for those: TextMouth carries the converter.
- TextMouth refuses .aa, .aax, .aaxc, .m4p and copy-protected ASF files.
  It also [tells you about copy protection](reads-audiobooks.md#formats-only-ffmpeg-reads) when a Matroska, WebM or RealMedia file marks every sound track as encrypted.
- Chapters come from more than tags: CUE sheets (.cue, or one in a FLAC file), markers in WAV, AIFF, and CAF files, CHAPTER comments in Ogg files, and Audacity label files (.txt) beside a folder's audio.
- What a file holds decides, not its name, so an Ogg file named .m4a is converted all the same.

## Playlists, manifests, and packages
<!-- id: formats-list-playlists-packages; keys: M3U, M3U8, ZIP, manifest.json, folder of tracks, TextMouth package, tmb, unpacked EPUB; src: TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/FileImportService.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Phone/PhoneImportCopy.swift; status: incomplete; issues: FR136 -->

Details: [Audiobooks](reads-audiobooks.md), [The audiobook manifest](audiobook-manifest.md), and [Transcripts, feeds, and packages](reads-transcripts-and-feeds.md).

- M3U and M3U8 playlist (.m3u, .m3u8): one audiobook of the files it lists, a heading for each, in its order; iPhone: yes; Tested with made samples.
- PLS playlist (.pls) and XSPF playlist (.xspf): the same, PLS in the order of its file numbers and XSPF with the playlist's title naming the book; iPhone: yes; Tested with made samples.
- A .pls that is a pronunciation lexicon is refused as a playlist; Import Rules… reads it, on the Text tab of the Mac's Settings and under Text in the iPhone's (see [Settings](settings.md#import-and-export-rules-as-a-pronunciation-lexicon)).
- A CUE sheet (.cue) makes one book with a heading for each track on either device.
  Tested with made samples.
- On the iPhone, [choose the playlist or CUE sheet with its audio](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone) in one selection.
  A missing track stops the import.
- RAR archive (.rar, and .part1.rar or .r00 volumes) of books or audio tracks: each book added, or the tracks as one audiobook, as a ZIP archive of them is; a password is asked for once; iPhone: yes, with all the volumes chosen together; Tested with real files.
- 7z archive (.7z) of books or audio tracks: each book added, or the tracks as one audiobook, as a ZIP or RAR archive of them is; a password is asked for once; a method such as Deflate64 or Brotli is refused by name; iPhone: yes; Tested with real files.
- Tar archive (.tar) of books or audio tracks, plain or compressed with gzip (.tar.gz, .tgz), bzip2 (.tar.bz2, .tbz2, .tbz), xz (.tar.xz, .txz), or Zstandard (.tar.zst, .tzst): each book added, or the tracks as one audiobook, as a ZIP archive is; no password; iPhone: yes; Tested with real files.
- File compressed alone (.gz, .bz2, .xz, .zst, such as book.epub.gz): the book inside it; iPhone: yes; Tested with made samples.
- ZIP of audio tracks (.zip): one book with a heading for each track; iPhone: yes; Tested with made samples.
- manifest.json in such a ZIP: the book's name, author, series, number, and narrator, the tracks' order and titles, groups, and pauses; iPhone: yes; Tested with made samples.
- Folder of audio files: one book of its tracks, in their order; iPhone: yes; Tested with made samples.
- Book kept unpacked in a folder, chosen with Import Folder… (an EPUB, a Word, PowerPoint, or Excel file, or an OpenDocument file, unzipped): the book the files make, as the file itself reads; iPhone: yes; Tested with made samples.
  The tests import EPUB, Word, PowerPoint, Excel, and OpenDocument text folders; OpenDocument presentation and spreadsheet folders are only recognized in them, never imported.
  Not yet: a folder holding several such books, and an unpacked talking book's audio.
- Index file of such a book, chosen with Open Book…: the whole folder, as Import Folder… imports it; iPhone: no, it refuses the file and says to use Import Folder…; Tested with made samples.
  The index files are META-INF/container.xml, an EPUB's or an eBraille book's package document, an eBraille book's index.html, a Word, PowerPoint, or Excel file's [Content_Types].xml, and an OpenDocument file's META-INF/manifest.xml.
  A folder named .epub can be chosen with Open Book… on the Mac, and a book unzipped among other files is refused (see [Adding books](adding-books.md#a-books-index-file)).
- A DAISY audio book in a ZIP opens as one audiobook on the Mac and iPhone, with headings and any [printed pages](reads-pages-and-limits.md#pages-in-daisy-books).
  TextMouth takes the transcript from words timed to the recording and names placeholder headings from the audio.
  Tested with made samples.
- TextMouth package (.tmb): a book TextMouth already describes, with its place and bookmarks; iPhone: yes; Tested with made samples.

## Transcripts and captions
<!-- id: formats-list-transcripts; keys: WebVTT, SubRip, LRC, TTML, DFXP, podcast transcript, Attach Transcript, sidecar; src: TextMouth/Parsers/WebVTTReader.swift, TextMouth/Parsers/SubRipReader.swift, TextMouth/Parsers/PodcastTranscriptReader.swift, TextMouth/Parsers/PodcastChapters.swift, TextMouth/Parsers/TimedTextReader.swift, TextMouth/Services/TranscriptPairing.swift, TextMouth/Parsers/LRCReader.swift, TextMouth/Parsers/TTMLReader.swift -->

A caption file named after a track can attach at import, or you can choose Attach Transcript… from the Book menu (Book Actions on the iPhone).
See [Transcribing an audiobook](transcribing.md).
A caption file chosen alone is a book of its own: its words, without the times (see [Caption files as books](reads-text-files.md#caption-files-as-books)).

- WebVTT (.vtt): timed text, with its speakers; as a book, its words; iPhone: yes; Tested with made samples.
- SubRip (.srt): timed text; as a book, its words; iPhone: yes; Tested with made samples.
- LRC (.lrc): timed lines; as a book, its words; iPhone: yes; Tested with made samples.
- TTML (.ttml, .dfxp, .itt, or .xml), with IMSC's text profile: timed text, with its speakers; as a book, its words; iPhone: yes; Tested with made samples.
- Podcasting 2.0 transcript (JSON), taken from a feed with its episode: timed text, a sentence at a time; iPhone: yes; Tested with made samples.
- Podcasting 2.0 chapters (JSON), taken from a feed with its episode: chapters as headings; iPhone: yes; Tested with made samples.
- TextMouth's own transcript (transcript.json), made by Transcribe Audio on macOS 26 and later and on the iPhone, by the same code; Tested with made samples.

## Feeds
<!-- id: formats-list-feeds; keys: RSS, Atom, JSON Feed, OPML, podcast, subscription; src: TextMouth/Feeds/FeedParser.swift, TextMouth/Feeds/JSONFeedParser.swift, TextMouth/Feeds/FeedOPML.swift, TextMouth/Feeds/FeedDiscovery.swift -->

Details: [Podcasts and article feeds](feeds.md).
A feed's episode becomes an audiobook, and its article an HTML book, so each is read as the format it is in this list.

- RSS 2.0 (.xml or an address): episodes and articles, with Apple's podcast elements and Podcasting 2.0's; iPhone: yes; Tested with real files.
- Atom: the same; iPhone: yes; Tested with real files.
- RSS 1.0: the same; iPhone: yes; Tested with made samples.
- JSON Feed 1.0 and 1.1: the same; iPhone: yes; Tested with made samples.
- A web page that names its feed: TextMouth finds the feed from it; iPhone: yes; Tested with made samples.
- OPML (.opml) imports and exports [feeds and their folders](feeds.md#importing-and-exporting-opml).
  On the iPhone both commands are in Settings under Feeds.
  Tested with made samples.
  The Files picker still needs a hand check.
- A feed that is not well formed is repaired where it can be, and refused with a reason where it can't.

## What Export writes
<!-- id: formats-list-export; keys: Export, Convert to, BRF, PEF, RTF, WebVTT, SubRip, FR126; src: TextMouth/Services/BookExportService.swift, TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Export/TimedTextWriters.swift, TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/Services/Export/BookExportPictures.swift -->

Details: [Exporting books](exporting-books.md), [braille](exporting-braille.md), [captions](exporting-captions.md), [audio](exporting-audio.md), and [spoken audio](exporting-spoken-audio.md).
On the Mac and iPhone, EPUB and tagged PDF [keep pictures and their descriptions](exporting-books.md#pictures-in-an-epub) when the reading text names them and the device has the pictures.
HTML, Markdown and Word exports keep the descriptions as text.

- A book's text, from the Convert to pop-up: Markdown, HTML, RTF, Word (.docx), Word 97-2003 (.doc), OpenDocument text (.odt), EPUB 3, tagged PDF, BRF, and PEF; and as plain text.
- An audiobook's headings as a CUE sheet or Audacity labels, and its bookmarks as Audacity labels.
- A book's own files: the original file as it was imported, an audiobook's audio, and a recording's original take.
- An audiobook's audio converted to M4A, M4B, Apple Lossless, FLAC, WAV, AIFF, CAF, or MP3, as one file with chapters or track by track.
- A transcript: JSON and Markdown, any of the text writers above, WebVTT, and SubRip.
- A text book, a range of headings or the words you select, spoken into one file in any of the [eight audio formats](exporting-spoken-audio.md#formats-and-chapters).
- The audio editor saves AAC, MP3, Apple Lossless, FLAC, WAVE, AIFF, and CAF (see [Editing audio](editing-audio.md)).
- Export writes no Kindle file.

## What TextMouth refuses
<!-- id: formats-list-refusals; keys: unsupported file format, refused, advice, Attach Transcript, protected, 64 MB, empty file; src: TextMouth/Services/FileImportService.swift, TextMouth/Parsers/KFXError.swift, TextMouth/Parsers/MOBIError.swift, TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouth/Phone/PhoneImportRefusal+App.swift -->

Each refusal names the file and says what to do next (see [Import progress and errors](import-progress-and-errors.md) for the sentences).

- Any other file whose extension is none of the above: "Unsupported file format", with the extension.
- For WordPerfect, Compiled HTML Help, DjVu, XPS, and copy-protected audio, the refusal adds a sentence of advice (see [Import progress and errors](import-progress-and-errors.md)).
  So does a Pages, Keynote, or Numbers file that cannot be read: an iWork '09 file without a PDF of its pages, a package kept as a folder, or a damaged file.
- An .xml book in a format other than DTBook, FictionBook, Word 2003 XML, PEF, TTML or SSML, and a file with no text to read.
- A Kindle Create package (.kpf), a Kindle book that is copy-protected or has no flowing text, and a KFX part without its book: told apart, each with its own sentence.
- A Word document from before Word 6, a password-protected Word 6 or Word 95 document, and a Word 97-2003 document with the old XOR protection.
  A PDF, a Word (.docx or .doc) document, an OpenDocument file, or a ZIP-based book with a password is added locked and asks for its password when opened ([Import progress and errors](import-progress-and-errors.md)).
- A document, web archive, SSML file, DTBook, or Kindle book of more than 64 MB.
- On the iPhone, audio whose sound only Apple's converter decodes, such as APAC in a CAF file.
