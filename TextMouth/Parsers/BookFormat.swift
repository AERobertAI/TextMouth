import Foundation
import TextMouthArchives
import TextMouthBase

/// The formats TextMouth reads. Each case's raw value is written into the
/// library index and each package's record, and is never changed. A case
/// added later is unknown to an older TextMouth: one from 0.2.1 on opens a
/// library that holds such a book without that book, keeping its row as it
/// was written (`UnreadableLibraryRow`, V03), while one before 0.2.1 cannot
/// decode the index and refuses the whole library. The changelog cautions the
/// user each time a case is added.
package enum BookFormat: String, Codable, CaseIterable {
    case epub
    case txt
    case markdown
    case html
    // A Safari web archive and an SSML file are read as text through the
    // HTML path (FMT03, FMT07). Like every raw value here, these are written
    // into the library index and never changed.
    case webarchive
    case ssml
    case docx
    // The next five are read by TextMouth's own document readers
    // (`OwnDocumentReaders`, FMT13). Their raw values are written into the library index, so they
    // are never changed.
    case rtf
    case rtfd
    case doc
    case odt
    case wordml
    // Braille books (FMT20): a BRF, a BRL, and a PEF, read through liblouis
    // in the braille helper (FMT21). Like every raw value here, written into
    // the library index and never changed: a TextMouth built before this case
    // refuses a library that holds a braille book. It keeps library.json and
    // a copy of it as they are, but still writes each book's package record,
    // which loses the fields it does not know (the records of edits and
    // pages, PLAN-0.2.0-2026-10-23.md, 1.1 and 1.2). The documentation
    // warns the user before they go back to an older build.
    case braille
    case daisy
    case pdf
    case audio
    // A Kindle book (MOBI 6, FMT42), read by TextMouth's own reader
    // (`MOBIParser`) on the Mac and on iOS. Added after V03 (see above):
    // TextMouth 0.2.1 to 0.2.6 opens a library that holds one without it,
    // and one before 0.2.1 refuses the library.
    case mobi
    // A DRM-free Kindle KFX book (FMT52), read by TextMouth's own reader
    // (`KFXParser`) on the Mac and on iOS. Added after V03 (see above):
    // TextMouth 0.2.1 to 0.3.2 opens a library that holds one without it,
    // and one before 0.2.1 refuses the library.
    case kfx
    // A picture of a page (FMT34): a PNG, JPEG, HEIC, or TIFF photograph or
    // scan, read by text recognition (`PageImageReader`), a chapter for each
    // page of a TIFF of several. Added after V03 (see above): TextMouth 0.2.1
    // to 0.4.11 opens a library that holds one without it, and one before
    // 0.2.1 refuses the library.
    case picture
    // A comic book archive (FMT34): a ZIP of pictures named .cbz, read as a
    // book of pages by the same reader. The same holds for older builds.
    case comic
    // A slide deck (FMT33, FMT36): a PowerPoint or an OpenDocument
    // presentation, read by TextMouth's own readers (`SlideDeckReader`) on
    // the Mac and on iOS as a book of its slides. One case serves every
    // kind of deck, as `.audio` serves every kind of audio file: the file's
    // bytes say which reader reads it. Added after V03 (see above):
    // TextMouth 0.2.1 to 0.6.2 opens a library that holds one without it,
    // and one before 0.2.1 refuses the library.
    case slides
    // A spreadsheet (FMT35, FMT36): an Excel workbook or an OpenDocument
    // spreadsheet, read by TextMouth's own readers (`SpreadsheetReader`) as
    // a heading for each sheet and a paragraph for each row. Added after V03
    // (see above): TextMouth 0.2.1 to 0.6.2 opens a library that holds one
    // without it, and one before 0.2.1 refuses the library.
    case spreadsheet
    // Comma-separated or tab-separated values (FMT15), read as one table
    // the same way (`DelimitedTextReader`). The same holds for older builds.
    case csv
    // A Pages document, a Keynote presentation, and a Numbers spreadsheet,
    // read by TextMouth's own reader (`IWorkDocumentReader`) on the Mac and
    // on iOS. Added after V03 (see above): TextMouth 0.2.1 to 0.6.2 opens a
    // library that holds one without it, and one before 0.2.1 refuses the
    // library.
    case iworkPages
    case iworkKeynote
    case iworkNumbers
    // Standalone caption books keep their source format through every re-read.
    case webVTT
    case subRip
    // The same of an LRC and of a TTML file (FMT37). Added after V03 (see
    // above): TextMouth 0.2.1 to 0.6.10 opens a library that holds one
    // without it, and one before 0.2.1 refuses the library.
    case lrc
    case ttml
    // A FictionBook (FMT26): one XML file, read by TextMouth's own reader
    // (`FictionBookParser`) on the Mac and on iOS. Added after V03 (see
    // above): TextMouth 0.2.1 to 0.6.10 opens a library that holds one
    // without it, and one before 0.2.1 refuses the library.
    case fictionBook
    // One message or a mailbox. This name is stored in the library (FMT45).
    case email

    /// The caption reader of a standalone book, never a podcast's JSON.
    package var captionFormat: TimedTextFormat? {
        switch self {
        case .webVTT: return .webVTT
        case .subRip: return .subRip
        case .lrc: return .lrc
        case .ttml: return .ttml
        default: return nil
        }
    }

    /// The format's name as the interface shows it: a name that is a product
    /// or standard ("EPUB", "PDF") reads the same in every language, and the
    /// rest are localized.
    package var displayName: String {
        switch self {
        case .webVTT: return TimedTextFormat.webVTT.name
        case .subRip: return TimedTextFormat.subRip.name
        case .lrc: return TimedTextFormat.lrc.name
        case .ttml: return TimedTextFormat.ttml.name
        case .epub: return "EPUB"
        // Translators: Name of the book format of a plain text file (.txt), shown in a book's information, the format column, and the duplicate finder.
        case .txt: return InterfaceText.line("bookFormat.displayName.txt", "Plain Text")
        // Translators: Name of the book format of a Markdown file (.md), shown in a book's information, the format column, and the duplicate finder.
        case .markdown: return InterfaceText.line("common.markdown", "Markdown")
        case .html: return "HTML"
        // Translators: Name of the book format of a Safari web archive (.webarchive), shown in a book's information, the format column, and the duplicate finder.
        case .webarchive: return InterfaceText.line("bookFormat.displayName.webarchive", "Web Archive")
        case .ssml: return "SSML"
        // Translators: Name of the book format of a Microsoft Word document (.docx), shown in a book's information, the format column, and the duplicate finder.
        case .docx: return InterfaceText.line("bookFormat.displayName.docx", "Word Document")
        // Translators: Name of the book format of a Rich Text Format file (.rtf), shown in a book's information, the format column, and the duplicate finder.
        case .rtf: return InterfaceText.line("bookFormat.displayName.rtf", "Rich Text")
        // Translators: Name of the book format of a Rich Text Format package with attachments (.rtfd), shown in a book's information, the format column, and the duplicate finder.
        case .rtfd: return InterfaceText.line("bookFormat.displayName.rtfd", "Rich Text with Attachments")
        // Translators: Name of the book format of an old Microsoft Word document (.doc), from Word 97 to 2003, shown in a book's information, the format column, and the duplicate finder.
        case .doc: return InterfaceText.line("bookFormat.displayName.doc", "Word 97-2003 Document")
        // Translators: Name of the book format of an OpenDocument text file (.odt), shown in a book's information, the format column, and the duplicate finder.
        case .odt: return InterfaceText.line("bookFormat.displayName.odt", "OpenDocument Text")
        // Translators: Name of the book format of a Word 2003 XML document, shown in a book's information, the format column, and the duplicate finder.
        case .wordml: return InterfaceText.line("bookFormat.displayName.wordml", "Word 2003 XML")
        // Translators: Name of the book format of a braille file (.brf or .brl), shown in a book's information, the format column, and the duplicate finder.
        case .braille: return InterfaceText.line("common.braille", "Braille")
        case .daisy: return "DAISY"
        case .pdf: return "PDF"
        // Translators: Name of the book format of an audiobook, a book made of audio files, shown in a book's information, the format column, and the duplicate finder.
        case .audio: return InterfaceText.line("common.audio", "Audio")
        // Translators: Name of the book format of a Kindle book in the MOBI format (MOBI is a format name), shown in a book's information, the format column, and the duplicate finder.
        case .mobi: return InterfaceText.line("bookFormat.displayName.mobi", "Kindle Book (MOBI)")
        // Translators: Name of the book format of a Kindle book in the KFX format (KFX is a format name), shown in a book's information, the format column, and the duplicate finder.
        case .kfx: return InterfaceText.line("bookFormat.displayName.kfx", "Kindle Book (KFX)")
        // Translators: Name of the book format of a picture of a page (a PNG, JPEG, HEIC, or TIFF photograph or scan) that text recognition reads, shown in a book's information, the format column, and the duplicate finder.
        case .picture: return InterfaceText.line("bookFormat.displayName.picture", "Picture")
        // Translators: Name of the book format of a comic book archive (.cbz), a ZIP of pictures (CBZ is a format name), shown in a book's information, the format column, and the duplicate finder.
        case .comic: return InterfaceText.line("bookFormat.displayName.comic", "Comic Book Archive (CBZ)")
        // Translators: Name of the book format of a presentation, a slide deck (a PowerPoint .pptx or an OpenDocument .odp file), shown in a book's information, the format column, and the duplicate finder.
        case .slides: return InterfaceText.line("bookFormat.displayName.slides", "Presentation")
        // Translators: Name of the book format of a spreadsheet (an Excel workbook or an OpenDocument spreadsheet), shown in a book's information, the format column, and the duplicate finder.
        case .spreadsheet: return InterfaceText.line("bookFormat.displayName.spreadsheet", "Spreadsheet")
        case .csv: return "CSV"
        // Translators: Name of the book format of a document made with Apple's Pages app (Pages is the app's name), shown in a book's information, the format column, and the duplicate finder.
        case .iworkPages: return InterfaceText.line("bookFormat.displayName.iworkPages", "Pages Document")
        // Translators: Name of the book format of a presentation made with Apple's Keynote app (Keynote is the app's name), shown in a book's information, the format column, and the duplicate finder.
        case .iworkKeynote: return InterfaceText.line("bookFormat.displayName.iworkKeynote", "Keynote Presentation")
        // Translators: Name of the book format of a spreadsheet made with Apple's Numbers app (Numbers is the app's name), shown in a book's information, the format column, and the duplicate finder.
        case .iworkNumbers: return InterfaceText.line("bookFormat.displayName.iworkNumbers", "Numbers Spreadsheet")
        case .fictionBook: return "FictionBook"
        case .email: return EmailWording.format
        }
    }

    /// The format's name in English, for the debug log, which stays English
    /// whatever language the interface speaks.
    package var logName: String {
        switch self {
        case .txt: return "Plain Text"
        case .markdown: return "Markdown"
        case .webarchive: return "Web Archive"
        case .docx: return "Word Document"
        case .rtf: return "Rich Text"
        case .rtfd: return "Rich Text with Attachments"
        case .doc: return "Word 97-2003 Document"
        case .odt: return "OpenDocument Text"
        case .wordml: return "Word 2003 XML"
        case .braille: return "Braille"
        case .audio: return "Audio"
        case .mobi: return "Kindle Book (MOBI)"
        case .kfx: return "Kindle Book (KFX)"
        case .picture: return "Picture"
        case .comic: return "Comic Book Archive (CBZ)"
        case .slides: return "Presentation"
        case .spreadsheet: return "Spreadsheet"
        case .iworkPages: return "Pages Document"
        case .iworkKeynote: return "Keynote Presentation"
        case .iworkNumbers: return "Numbers Spreadsheet"
        case .email: return "Email" // l10n: no (debug log)
        // The names that read the same in every language.
        case .epub, .html, .ssml, .daisy, .pdf, .csv, .webVTT, .subRip, .lrc, .ttml, .fictionBook: return displayName
        }
    }

    /// The extensions of the files imported in this format. An audiobook
    /// may be a video file too (MPEG-4, M4V, or QuickTime), whose sound
    /// alone plays, as a video podcast's episode does (FR03): Open Book
    /// takes one, and a video episode's package imports again.
    ///
    /// Ogg audio (.ogg, .oga, and .opus, the extensions Core Audio itself
    /// lists for its Ogg file type) and the formats macOS decodes that
    /// TextMouth does not play as they are
    /// (`ImportAudioConverter.coreAudioExtensions`: AC-3, AMR, MP2, CAF,
    /// AIFC, AU, Wave64, 3GPP audio, and the like) are converted at import
    /// to an .m4a file, by afconvert in a child process
    /// (`ImportAudioConverter`), and only the converted file is played. A
    /// Mac whose afconvert cannot read a format (Ogg before macOS 15.4, for
    /// one) refuses such a file by name at "Converting its audio".
    ///
    /// The formats only ffmpeg reads (`FFmpegAudioConverter.extensions`:
    /// Windows Media, Speex, Musepack, Matroska and WebM, AVI, Flash video,
    /// and RealMedia, FMT31 and FMT32) are converted at import the same way,
    /// by the installed ffmpeg; a Mac without it refuses them at "Converting
    /// its audio" with what to install, and the iPhone refuses them.
    ///
    /// A Word template (.dotx), a macro-enabled document (.docm), and a
    /// macro-enabled template (.dotm) are the same Office Open XML package
    /// as a .docx, only the main part's content type differs, so they share
    /// the `.docx` case and its reader. That reader opens only the XML parts
    /// it needs, so a macro project (word/vbaProject.bin) is never opened
    /// and no macro can run.
    package var fileExtensions: [String] {
        switch self {
        case .epub: return ["epub"]
        case .txt: return ["txt"]
        case .webVTT: return TimedTextFormat.webVTT.fileExtensions
        case .subRip: return TimedTextFormat.subRip.fileExtensions
        case .lrc: return TimedTextFormat.lrc.fileExtensions
        case .ttml: return TimedTextFormat.ttml.fileExtensions
        case .markdown: return ["md", "markdown"]
        case .html: return ["html", "htm", "xhtml"]
        case .webarchive: return ["webarchive"]
        case .ssml: return ["ssml"]
        case .docx: return ["docx", "dotx", "docm", "dotm"]
        case .rtf: return ["rtf"]
        case .rtfd: return ["rtfd"]
        // A .dot is a .doc with its template bit set, read exactly as one.
        case .doc: return ["doc", "dot"]
        // A template (.ott) differs from a document only by its mimetype
        // entry, and the flat form (.fodt) is the same markup in one XML
        // file. The bytes decide in the end (`ODTDocumentReader`).
        case .odt: return ["odt", "ott", "fodt"]
        // WordML is an .xml file, known by its root element through
        // `XMLDocumentSniffer` (see `detect(from:)`), never by an extension.
        case .wordml: return []
        // .bopf is an NLS BARD braille book's package file, which stands for
        // its BRF volumes (FMT56). .ebrl is an eBraille book, a ZIP package
        // of Unicode braille in HTML (FMT40), read by `EBrailleReader`.
        case .braille: return ["brf", "brl", "pef", "bopf", EBraillePackage.fileExtension]
        case .daisy: return ["daisy", "opf"]
        case .pdf: return ["pdf"]
        // The archives' library keeps the list, as an archive's budget asks
        // whether an entry is audio (`ArchiveEntryLimits`).
        case .audio: return AudioFormatExtensions.bookAudio
        // .prc is a Palm database, which a Kindle book of the first
        // generation was named, .azw is an Amazon Kindle book, and .azw3 is
        // one in the newer KF8 format (FMT48); all are read by the book's own
        // headers (`MOBIPalmDatabase`), not by the name.
        case .mobi: return ["mobi", "prc", "azw", "azw3"]
        // .kfx is a KFX container; .azw8 is the same container as Kindle for
        // iOS and Mac name it; .kfx-zip is calibre's bundle of a book's
        // containers. .kpf is a Kindle Create package, which is taken only
        // to be refused with its own sentence (`KFXError.kindleCreatePackage`)
        // rather than as an unknown type. An `.azw` file holding KFX bytes is
        // a MOBI-named file read by its bytes (`MOBIParser`), not listed here.
        case .kfx: return ["kfx", "kfx-zip", "azw8", "kpf"]
        // The pictures text recognition reads as pages (FMT34). The bytes
        // decide in the end: a file of another kind under one of these names
        // is refused by its kind (`PageImageDecoding.readableTypes`).
        case .picture: return ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff"]
        // Comics kept as ZIP, RAR (.cbr, FMT58), 7z (.cb7, FMT60), and tar
        // (.cbt, FMT61) archives. The bytes decide in the end (`OwnArchives.kind`).
        case .comic: return ["cbz", "cbr", "cb7", "cbt"]
        // PowerPoint's presentation, show, and template, each with its
        // macro-enabled kind (whose macros are never opened), and
        // OpenDocument's presentation, template, and flat XML form, and
        // PowerPoint 97-2003's presentation, show, and template. The
        // bytes decide in the end (`SlideDeckReader`).
        case .slides: return ["pptx", "ppsx", "potx", "pptm", "ppsm", "potm", "odp", "otp", "fodp", "ppt", "pps", "pot"]
        // Excel's workbook, macro-enabled workbook, template, and
        // macro-enabled template are one Office Open XML package, and an
        // OpenDocument spreadsheet, its template, and its flat form one
        // markup; the bytes say which a file is (`SpreadsheetReader`). A
        // macro project is never opened, so no macro can run. Excel
        // 97-2003's workbook and template are a compound file.
        case .spreadsheet: return ["xlsx", "xlsm", "xltx", "xltm", "ods", "ots", "fods", "xls", "xlt"]
        // The delimiter is found in the file, whichever name it has.
        case .csv: return ["csv", "tsv"]
        // Apple's three apps' documents (`IWorkDocumentReader`). The bytes
        // decide which app wrote one, whatever its name says.
        case .iworkPages: return ["pages"]
        case .iworkKeynote: return ["key"]
        case .iworkNumbers: return ["numbers"]
        // A .fb2.zip is an archive that holds one, opened as every archive
        // of books is.
        case .fictionBook: return ["fb2"]
        case .email: return ["eml", "mbox"]
        }
    }

    /// Whether a book of this format can be a folder when it is imported,
    /// without being unpacked first: a DAISY book or an NLS BARD braille book
    /// kept as loose files, and an RTFD. Every other format's source is one
    /// file; a folder only named like one holds no book of that format
    /// (`PublicationFolder` finds the folders that do, FR79).
    package var canBeKeptAsFolder: Bool { self == .daisy || self == .braille || self == .rtfd }

    /// Whether a book of this format is a Pages, Keynote, or Numbers
    /// document, read by `IWorkDocumentReader`.
    package var isIWork: Bool { IWorkKind(self) != nil }

    /// Whether a file of this format found among other files, in a ZIP
    /// archive of books or in a DAISY book's archive, is a book of its own
    /// (beside an audiobook's tracks the rule is `isBookBesideTracks`). A
    /// picture is not: there it is a cover, artwork, or a page of the book
    /// beside it, so only a picture chosen on its own is read as a book of
    /// its text (FMT34), and an archive's pictures stay among its files
    /// passed over. Every other format is, a comic book archive among them.
    package var isBookAmongOtherFiles: Bool { self != .picture }

    /// The format of the file at `url` when, found among other files, it is
    /// a book of its own (`isBookAmongOtherFiles`); nil for a picture there
    /// and for a file of no format TextMouth reads.
    package static func detectBookAmongOtherFiles(from url: URL) -> BookFormat? {
        detect(from: url).flatMap { $0.isBookAmongOtherFiles ? $0 : nil }
    }

    /// Whether a file of this format beside an archive's audio tracks makes
    /// the archive a batch of books rather than one audiobook
    /// (`LibraryViewModel.isAudioZip(url:)`). A picture does not, as among
    /// any other files, and neither does a comic book archive: such an
    /// archive imported as one audiobook, its comic passed over, before
    /// TextMouth read comic book archives (FMT34), and so it still does.
    /// The same holds for a spreadsheet and for delimited text (FMT35,
    /// FMT36, FMT15): a track list kept as a .csv beside the tracks never
    /// made an archive a batch, and does not now. Nor does a FictionBook
    /// (FMT26), often the audiobook's own text. Every other format TextMouth
    /// reads does.
    package var isBookBesideTracks: Bool {
        isBookAmongOtherFiles && captionFormat == nil && self != .comic && self != .spreadsheet && self != .csv && self != .fictionBook
    }

    /// The extensions, in lowercase, that a package's track scan takes as
    /// tracks: the audio list without the formats added on October 18, 2026
    /// (`ImportAudioConverter.coreAudioExtensions`: AIFC, AU, AC-3, CAF, and
    /// the rest of the formats macOS decodes that the import converts). A
    /// package holds the converted file of each such track, so one of them
    /// found in it is a stray, an older ZIP import's leftover or a file put
    /// there by hand, and is neither played nor counted as a chapter, as
    /// taking it would fail the book or shift the chapters after it under
    /// the listener's places. What Open Book, an import, a playlist, a feed,
    /// and Export accept is the whole audio list (`fileExtensions`), not
    /// this one. TextMouth's own CAF, the one of those formats it also
    /// writes, is taken by its name and place
    /// (`AudioBookParser.isOwnCAF(atPath:)`), never by this list.
    ///
    /// Ogg (`ImportAudioConverter.oggExtensions`) stays in the list, as it
    /// was before October 18: the library converts the Ogg books it already
    /// holds, and that conversion reads a book's index before converting it,
    /// which needs the book's Ogg tracks found. The reader's guards refuse
    /// an Ogg track by name and by content.
    ///
    /// The formats only ffmpeg reads (`FFmpegAudioConverter.extensions`,
    /// FMT31) are left out too: a package holds the .m4a made from each, and
    /// no TextMouth before them ever kept one.
    package static var packageTrackExtensions: Set<String> {
        Set(BookFormat.audio.fileExtensions)
            .subtracting(AudioFormatExtensions.importOnly)
            .subtracting(AudioFormatExtensions.ffmpeg)
    }

    package var isAudio: Bool { self == .audio }

    /// Whether the book's file is plain text that `TextFileDecoder` reads in
    /// an encoding the file may not name (FMT16): plain text, captions,
    /// Markdown, HTML, and delimited text (FMT15). The other formats are read
    /// through their own readers, which know their encodings, as a TTML file's
    /// XML names its own, so a recorded text encoding means nothing to them.
    package var usesTextFileDecoder: Bool {
        switch self {
        case .txt, .markdown, .html, .csv, .webVTT, .subRip, .lrc: return true
        default: return false
        }
    }

    /// Whether the book is a spreadsheet, whose rows can be read with their
    /// columns' names (`TableReading.columnNames`, FR58): an Excel or
    /// OpenDocument one, delimited text, or a Numbers one.
    package var isSpreadsheet: Bool { self == .spreadsheet || self == .csv || self == .iworkNumbers }

    /// Whether the tables of a book of the format can say their columns' names
    /// (`TableReading.columnNames`): a spreadsheet's (FR58), and those of a
    /// format whose files may declare a table's header (FR25).
    package var mayNameColumns: Bool {
        switch self {
        case .epub, .html, .webarchive, .daisy, .mobi, .kfx, .fictionBook, .markdown, .docx, .rtf, .rtfd, .doc, .odt, .wordml,
             .slides, .iworkPages, .iworkKeynote:
            return true
        default: return isSpreadsheet
        }
    }

    /// Whether a comma stands between the cells of a row in every book of the
    /// format, also in one that doesn't record it (B26): in rich text and
    /// OpenDocument. A cell was a paragraph of its own there until a row
    /// became one (FR125), so nothing else would keep its cells apart.
    package var alwaysReadsTableCommas: Bool { self == .rtf || self == .rtfd || self == .odt }

    /// Whether a content.md of the format doesn't say that its tables read
    /// with commas: a deck's, and a Pages or a Keynote document's, whose
    /// readers have always joined a row's cells so. A text of any other format
    /// that has a table says it in its first line (`ContentMarkdown.TableLines`),
    /// unless it was read before B26.
    package var leavesTableCommasUnsaid: Bool { self == .slides || self == .iworkPages || self == .iworkKeynote }

    /// What the reader of this format can read of a document's margins: its
    /// headers and footers (DR16) and its comments (DR15). It has neither for
    /// a format whose file doesn't say which of its words they are, as a PDF
    /// and a scan don't, or that has none, as a web page and an EPUB.
    package var margins: MarginReading {
        switch self {
        case .docx, .rtf, .rtfd, .doc, .odt, .wordml, .iworkPages:
            return .both
        // All slide readers can omit the number from the heading. Only
        // PowerPoint and OpenDocument also identify headers and footers.
        case .slides:
            return .headersWithoutNumbers
        case .iworkKeynote:
            return .skipSlideNumbers
        case .spreadsheet:
            return .headersAndFooters
        case .epub, .txt, .markdown, .html, .webarchive, .ssml, .braille, .daisy, .pdf, .audio, .mobi, .kfx,
             .picture, .comic, .csv, .iworkNumbers, .webVTT, .subRip, .lrc, .ttml,
             .fictionBook, .email:
            return .neither
        }
    }

    /// Whether the reader of this format checks for an import's Cancel as it
    /// reads the book's text, so Cancel stops the book at once and it is not
    /// imported (`ImportCancellation.throwIfCancelled()`): the readers that
    /// run a conversion or walk a package part by part, which are the
    /// Rich Text, OpenDocument, Word 97-2003, and Word XML readers, Word, braille (whose
    /// translation helper Cancel stops), DAISY, slides, spreadsheets and
    /// delimited text (a row at a time, `SheetBookWriter`), iWork documents,
    /// Kindle books, FictionBooks, TTML (an element at a time), and pictures
    /// of pages. A PDF checks before every page, even before it knows
    /// whether OCR is needed. The others read a file whole and finish it.
    package var stopsAtCancelWhileReadingText: Bool {
        switch self {
        case .rtf, .rtfd, .doc, .odt, .wordml, .docx, .braille, .daisy, .slides, .spreadsheet, .csv,
             .iworkPages, .iworkKeynote, .iworkNumbers, .mobi, .kfx, .ttml, .picture, .comic, .fictionBook, .email, .pdf:
            return true
        case .epub, .txt, .webVTT, .subRip, .lrc, .markdown, .html, .webarchive, .ssml, .audio:
            return false
        }
    }

    /// Whether Cancel stops the book in the file named `name` at any step
    /// up to the reading of its text, the import checking for it at that
    /// reading or at a step before it, while the overlay knows only
    /// the file name (B60): a format whose reader checks
    /// (`stopsAtCancelWhileReadingText`), audio the import converts, whose
    /// conversion Cancel stops (`AudioFormatExtensions.converted`), and an
    /// archive or compressed file (`ArchiveInspection.isArchiveOrCompressedFile(named:)`), whose one
    /// book, a DAISY book or an audiobook's tracks, is converted, read, or
    /// extracted checking for it.
    package static func readingStopsAtCancel(fileNamed name: String) -> Bool {
        if ArchiveInspection.isArchiveOrCompressedFile(named: name) { return true }
        let fileExtension = (name as NSString).pathExtension.lowercased()
        return AudioFormatExtensions.converted.contains(fileExtension)
            || format(forExtension: fileExtension)?.stopsAtCancelWhileReadingText == true
    }

    /// The format whose files bear the extension `ext`, in lowercase, or nil
    /// when none does. The one lookup of a file's name, for the format
    /// `detect(from:)` finds by extension and for a book known only by its name.
    package static func format(forExtension ext: String) -> BookFormat? {
        BookFormat.allCases.first { $0.fileExtensions.contains(ext) }
    }

    /// The format a book imported from `url` has: from its extension, or
    /// for a DAISY book kept as loose files, from its navigation file's
    /// name or its folder's contents (TODO I02).
    package static func detect(from url: URL) -> BookFormat? {
        // A DAISY 2.02 book's navigation file is always named ncc.html (or
        // ncc.htm). It stands for its whole book, not for one HTML page.
        if DAISYParser.isNCCFileName(url.lastPathComponent) {
            return .daisy
        }
        let ext = url.pathExtension.lowercased()
        // A loose XML file is read by what its root element says it is
        // (including DTBook and FictionBook), never by its extension alone.
        // A folder named like an XML file falls through to the folder check.
        if ext == "xml", let format = XMLDocumentSniffer.bookFormat(ofFileAt: url) {
            return format
        }
        // A private key and a licence are named .key too: such a file,
        // which plainly is no archive, is no Keynote presentation, and is
        // passed over as any file TextMouth does not read.
        if BookFormat.iworkKeynote.fileExtensions.contains(ext), isPlainlyNoArchive(fileAt: url) {
            return nil
        }
        if let format = format(forExtension: ext) {
            return format
        }
        // An NLS BARD braille book (FMT56) has a package of the DAISY 3 form
        // and is told from a DAISY book by it: a ZIP holding one, or a folder
        // with one at its top level, is a braille book, as a `.bopf` file is
        // by its extension above.
        if ext == "zip" && BardBraillePackage.isPackageZip(url: url) {
            return .braille
        }
        if ext != "tmb", ext != "zip", BardBraillePackage.isPackage(at: url) {
            return .braille
        }
        // A book kept unpacked in a folder (an EPUB, a Word or OpenDocument
        // file) is the format it unzips from, told by its marker files
        // (FR79), before the DAISY check below can take its package
        // document for a DAISY book's. An eBraille folder is a braille book.
        if let publication = PublicationFolder.detect(at: url) {
            return publication.bookFormat
        }
        // Check if a ZIP file is actually a DAISY package
        if ext == "zip" && DAISYParser.isDAISYZip(url: url) {
            return .daisy
        }
        // A folder with a DAISY book's package or navigation file at its top
        // level is that book. A TextMouth package is never imported as one:
        // it holds a book TextMouth already describes.
        if ext != "tmb" && DAISYParser.isDAISYDirectory(url: url) {
            return .daisy
        }
        return nil
    }

    /// `detected`, the format `detect(from:)` gave the file at `url`, with an
    /// EPUB that is an eBraille book (FMT40) made a braille book. An eBraille
    /// publication packaged as `.epub` "might not be recognized as an
    /// eBraille publication" (eBraille 1.0 §4.7), so its package document's
    /// `dc:format` decides, which opens the file: `detect(from:)` itself, asked
    /// of every file, never does, and an import asks this once. The format
    /// alone decides (`EBraillePackage.namesEBraille(at:)`), so a damaged
    /// eBraille book is refused by the braille reader, never read as an EPUB.
    /// A folder named like an EPUB is never opened to find out (a real
    /// eBraille folder is told by `PublicationFolder`).
    package static func promotingEBraille(_ detected: BookFormat, at url: URL) -> BookFormat {
        detected == .epub && !FolderContents.isFolder(url) && EBraillePackage.namesEBraille(at: url) ? .braille : detected
    }

    /// Whether the item at `url` is a file that is there, can be read, and
    /// does not begin as a ZIP archive does: what tells a private key named
    /// `.key` from a presentation. A folder, a file that is missing or
    /// cannot be opened, and an empty file's name are left to decide.
    /// (Moved from `IWorkPackage`, FR76: `detect(from:)` is its one caller.)
    private static func isPlainlyNoArchive(fileAt url: URL) -> Bool {
        guard !FolderContents.isFolder(url), let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), !head.isEmpty else { return false }
        // Every ZIP archive that holds a file begins with a local file header.
        return head != Data([0x50, 0x4B, 0x03, 0x04])
    }
}
