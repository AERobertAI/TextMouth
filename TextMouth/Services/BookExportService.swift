import Foundation
import os
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - What a Book Can Export (FR05)

/// A kind of thing a book can export, in the order the Export dialog lists
/// them: the book's own content (an audiobook's audio, or a text book's own
/// file and its text, as Voice Dream offered them, and that text spoken into
/// audio), then the files a recording and a transcription keep beside it
/// (the user's answer of October 4, 2026).
///
/// Export lists whatever files a book's package holds, by kind
/// (`BookExportService.offer(for:access:)`), so a kind appears for every
/// book whose package holds its file, whichever feature put it there.
enum BookExportKind: String, CaseIterable, Sendable {
    /// An audiobook's audio: its one file, or every file of its folder of
    /// tracks in the order the book plays them. For a recording, the audio
    /// the book plays, which is the edited audio once the audio editor has
    /// written one.
    case audio
    /// An audiobook's headings: each chapter's title and where it begins,
    /// written as a chapter list another program reads, a CUE sheet
    /// (FMT24), which names the audio as `audio` exports it, or Audacity
    /// labels (FMT06). It is never copied: only a `.chapterList` conversion
    /// makes its file.
    case headings
    /// An audiobook's bookmarks, each its name and place, written as
    /// Audacity labels (FMT06) for an audio editor; made as the headings
    /// are, by a `.chapterList` conversion.
    case bookmarks
    /// A text book's own file as it was imported: its EPUB, Word document,
    /// PDF, HTML, Markdown, or text file, a DAISY book's ZIP, or every file
    /// of a DAISY book kept as loose files.
    case originalFile
    /// A text book's text as Markdown, written from its text cache,
    /// content.md, with only the escapes Markdown needs
    /// (`MarkdownExportWriter`); it holds no chapter marker line.
    case markdown
    /// A text book's reading text, chapter by chapter, each under its
    /// title: the words TextMouth reads aloud, as plain text.
    case plainText
    /// A text book's reading text, or a range of its headings, spoken by its
    /// voice into one audio file with a chapter per heading (FMT43), made by
    /// `SpeechExportJob`. It is never copied: a book offers it only with its
    /// text cache, and only a `.speech` conversion makes its file.
    case spokenAudio
    /// A recording's original take, kept beside the audio the book plays
    /// (`BookOrigin.originalTakeFileName`).
    case originalRecording
    /// An audiobook's audio as it was before its first edit, which the
    /// audio editor keeps in the package's originals folder while the
    /// original policy keeps it (`AudioEditPackage.originalFile(forAudioFile:)`):
    /// a book's file, or the files of the tracks edited in a book of several.
    case originalAudio
    /// A transcription's transcript (`TextMouthPaths.transcriptFileName`)
    /// and, for an audiobook, the text written from it, its content.md.
    case transcript

    /// The kind's place in the dialog's list.
    var order: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

/// One file an export writes: where its bytes come from, and its name.
struct BookExportFile: Equatable, Sendable {
    /// Where an exported file's bytes come from.
    enum Source: Equatable, Sendable {
        /// A file in the book's package, copied byte for byte.
        case copy(URL)
        /// The book's reading text, made from the text cache (content.md)
        /// at the URL (`BookExportService.plainText(of:)`), its tables read
        /// as the book records them (`Book.tableReading`), nil for a book
        /// that records nothing.
        case readingText(fromMarkdown: URL, tables: TableReading? = nil)
        /// The text cache (content.md) at the URL, which a speech export reads
        /// (FMT43): what a book offers for "Text as spoken audio". It is a
        /// placeholder, planned only through a `.speech` conversion, which
        /// makes it a `.converted` file; it has no bytes of its own to write.
        case spoken(fromMarkdown: URL)
        /// The file at `from`, made into another by the conversion `by`, for
        /// the book `book` (FMT18): a text book's content.md, walked and
        /// written by a text writer, or spoken into one audio file by a speech
        /// export (FMT43). An audiobook's transcript.json, written as
        /// captions, is one too (FMT23). (Every kind is written to a scratch
        /// file and moved into place once whole, so no half-written file is
        /// ever left in the folder chosen.)
        ///
        /// Keep the conversion and its book details in one shared payload.
        /// A file and its plan then need no copying code for every kind of
        /// conversion, and a plain copy needs no extra allocation (TL125).
        indirect case converted(from: URL, book: ExportBookDetails, by: BookExportConversion)

        /// The package file whose bytes are read.
        var url: URL {
            switch self {
            case .copy(let url), .readingText(let url, _), .spoken(let url), .converted(let url, _, _):
                return url
            }
        }
    }

    /// Where the file's bytes come from.
    let source: Source
    /// The file's place among its item's files: its name, after any
    /// folders it keeps inside the item's folder, with "/" between them,
    /// as in "Moby-Dick.md" or "OEBPS/chapter1.html".
    let path: String
    /// The file's size in bytes. For reading text, the size of the Markdown
    /// it is made from, which the text comes close to; for spoken audio, 0,
    /// as its size is not known before it is spoken.
    let byteCount: Int64
    /// For a plain audio copy or a one-file book, what occupied this path
    /// when Export opened.
    var audioTrack: AudioExportSource.Track?
}

/// One kind of thing one book can export, with the files it is made of.
struct BookExportItem: Equatable, Sendable {
    /// What the item is.
    let kind: BookExportKind
    /// The folder the item's files are exported in, named after the book,
    /// for an item that keeps its files together (an audiobook's tracks, a
    /// DAISY book's loose files); nil for an item whose files stand alone.
    let folderName: String?
    /// The files the item is made of, in order.
    let files: [BookExportFile]
    /// The first of the item's files, or the folder holding them, that is
    /// only in the cloud (FR02); nil when every one is on this Mac. Such an
    /// item is never exported, since copying it would download it.
    let fileInCloud: URL?
    /// A transcript's transcript.json when it is only in the cloud (FMT23):
    /// its Markdown, on this Mac, is offered and exported as text, but
    /// captions are made of the transcript.json, so captions of this book
    /// are refused as an item in the cloud is, never left out in silence
    /// (`BookExportService.plan`). Nil for every other item.
    var transcriptInCloud: URL? = nil
    /// The tracks of a folder, in the order and with the headings offered.
    var audioSource: AudioExportSource?

    /// Missing files named in the book's record, by their paths inside the
    /// folder. The dialog and the export result both name them (B301).
    var missingTracks: [String] { audioSource?.missingTracks ?? [] }

    /// A notice to keep in the offer when none of the tracks can be
    /// exported. Such an item contributes no checkbox or chapter list.
    var hasOnlyMissingTracks: Bool {
        files.isEmpty && !missingTracks.isEmpty
    }

    /// The item's size in bytes: its files' sizes together.
    var byteCount: Int64 {
        files.reduce(0) { $0.clampedPlus($1.byteCount) }
    }

    /// Whether the item is only in the cloud, in part or in whole.
    var isInCloud: Bool {
        fileInCloud != nil
    }

    /// The name the item is exported under: its folder, or its first file.
    var suggestedName: String {
        folderName ?? files.first?.path ?? ""
    }
}

/// What one book can export.
struct BookExportOffer: Equatable, Sendable {
    /// The book, as the library listed it when the offer was made.
    let book: Book
    /// What the book's package holds, by kind, in the dialog's order.
    let items: [BookExportItem]
    /// Whether the book's package itself is only in the cloud (FR02), so
    /// what it holds could not be listed without downloading it.
    let isPackageInCloud: Bool

    /// The book's item of `kind`, when it has one.
    func item(_ kind: BookExportKind) -> BookExportItem? {
        items.first { $0.kind == kind }
    }
}

/// One file an export could not write, and why.
struct BookExportFailure: Equatable, Sendable {
    /// The file's name, as the export would have called it.
    let name: String
    /// Why, in the words the system gives, or TextMouth's own in the
    /// interface language.
    let reason: String
    /// Why, for the debug log, which never holds the interface language
    /// (FR34): `reason` itself unless the caller names an English one.
    let logReason: String

    /// A failure with `reason`, and `logReason` for the log (`reason` when
    /// none is given).
    init(name: String, reason: String, logReason: String? = nil) {
        self.name = name
        self.reason = reason
        self.logReason = logReason ?? reason
    }

    /// A failure reported beside its file name. The log always gets
    /// the full diagnostic, even when the spoken reason can be shorter.
    init(name: String, error: Error) {
        let audio = error as? AudioExportError
        let reason = audio.map { AudioExportWording.reason(for: $0, after: name) } ?? error.localizedDescription
        self.init(name: name, reason: reason, logReason: Self.logReason(of: error))
    }

    /// Two failures are the same when they name the same file and give the
    /// same reason; the log's wording of it does not tell them apart.
    static func == (lhs: BookExportFailure, rhs: BookExportFailure) -> Bool {
        lhs.name == rhs.name && lhs.reason == rhs.reason
    }

    /// `error` in words for the debug log. An error that words itself in
    /// English for the log says so (`LogDescribing`); one of TextMouth's own
    /// error types, whose description is in the interface language, is
    /// named by its type; any other (the system's) is described as it
    /// describes itself.
    static func logReason(of error: Error) -> String {
        if let described = error as? any LogDescribing { return described.logDescription }
        let typeName = String(reflecting: type(of: error))
        // A type's full name begins with the module that declares it:
        // TextMouth's own are the app's ("TextMouth.") or one of its
        // modules' ("TextMouthExport.", "TextMouthParsers.", ...).
        let module = typeName.prefix { $0 != "." }
        return module.hasPrefix("TextMouth") ? typeName : error.localizedDescription
    }
}

/// What an export did.
struct BookExportOutcome: Equatable, Sendable {
    /// The folder the export wrote into.
    let destination: URL
    /// Every file written, in the order written.
    var exported: [URL] = []
    /// The files that could not be written, with why.
    var failures: [BookExportFailure] = []
    /// The books with chosen items only in the cloud (FR02), each once, in
    /// the order met: nothing of theirs that is in the cloud was exported.
    var booksInCloud: [BookExportBookName] = []
    /// The files of `exported` that were written without a picture their book's
    /// text names, or without any (DR22), in the order written.
    var pictureLosses: [BookExportPictureLoss] = []
    /// The files of `exported`, converted audio, that hold not every chapter
    /// they were to have (FMT30), in the order written.
    var chapterLosses: [BookExportChapterLoss] = []
    /// Books whose delivered text includes a chapter exported as
    /// written (FR30), each once in the order of the files.
    var booksWithPlainChapters: [BookExportBookName] = []
    /// Whether the export stopped early because it was cancelled.
    var wasCancelled = false

    /// Notes that `book` has chosen items only in the cloud, once.
    mutating func noteInCloud(_ book: BookExportBookName) {
        if !booksInCloud.contains(where: { $0.id == book.id }) {
            booksInCloud.append(book)
        }
    }
}

// MARK: - Converting Instead of Copying (FMT18)

extension BookExportKind {
    /// Whether the kind's file is a text book's content.md, which a text
    /// writer can convert: "Text as Markdown" alone, whose Convert to choice
    /// is Markdown, written by `MarkdownExportWriter`, unless another is
    /// chosen.
    var convertsText: Bool {
        self == .markdown
    }

    /// Whether the kind's file is a chapter list its picker names the format
    /// of (FMT24, FMT06): an audiobook's headings or bookmarks, which have
    /// no form of their own to copy.
    var writesChapterList: Bool {
        chapterListSource != nil
    }

    /// What the kind's chapter list is made of; nil for a kind that writes
    /// none.
    var chapterListSource: ChapterListSource? {
        switch self {
        case .headings: return .headings
        case .bookmarks: return .bookmarks
        default: return nil
        }
    }
}

/// How an export makes one kind's files instead of copying them (FMT18).
///
/// Each case names the extension its files take and how a file is made, so
/// the job runner keeps one shape whatever the kind:
/// - Text: a text book's content.md, walked into an `ExportDocument` and
///   written by the writer chosen in the Convert to picker.
/// - Speech (FMT43): a text book's content.md, or a range of its headings,
///   spoken by its voice into one audio file with a chapter per heading by
///   `SpeechExportJob`, as the request asks.
/// - Captions (FMT23): an audiobook's transcript.json, written as WebVTT or
///   SubRip, one file for the book, timed from the start of its audio.
/// - Headings (FMT24): an audiobook's chapters, written as a chapter list
///   (a CUE sheet) that names the audio as Export writes it.
/// - Audio (FMT30): an audiobook's audio, encoded again in another format by
///   the audio editor's renderer, its tracks joined into one file or each
///   converted (`AudioExportJob`).
enum BookExportConversion: Sendable, Equatable {
    /// content.md, walked and written by a text writer with its options.
    case text(TextExportConversion)
    /// content.md spoken into one audio file by `SpeechExportJob`, as the
    /// request asks: the book, the range of its headings, the voice, speed,
    /// and pitch, the format, and the file's name and tags (FMT43). It makes
    /// the file of "Text as spoken audio" alone.
    case speech(SpeechExportRequest)

    /// A transcript's transcript.json, written as captions in the format
    /// (FMT23): one file for the book, timed from the start of its audio
    /// (`Transcript.bookTimelineCues`).
    case timedText(TranscriptExportFormat)

    /// An audiobook's headings (FMT24) or bookmarks (FMT06), as the source
    /// says, written as a chapter list in the format: made from its audio
    /// and its saved record (`BookExportService.chapterListEntries`).
    case chapterList(ChapterListFormat, of: ChapterListSource)

    /// An audiobook's audio in another format (FMT30): the whole book, or the
    /// one track the conversion names.
    case audio(AudioExportConversion)

    /// The Markdown an export writes of a text book (and of an audiobook's
    /// transcript): written afresh from the walk of its content.md with only
    /// the escapes Markdown needs (`MarkdownExportWriter`), where content.md
    /// itself escapes every ASCII punctuation character for TextMouth's own
    /// reader.
    static let markdown = BookExportConversion.text(TextExportConversion(MarkdownExportWriter(), options: NoTextExportOptions()))

    /// Whether the conversion keeps the book's pictures, for which it looks in
    /// the book's own file (`BookExportPictures`): a text writer whose walk does.
    var keepsPictures: Bool {
        if case .text(let conversion) = self { return conversion.walkOptions.keepsPictures }
        return false
    }

    /// The extension, without its dot, of the files the conversion makes: a
    /// speech export's is its format's ("m4b").
    var fileExtension: String {
        switch self {
        case .text(let conversion):
            return conversion.fileExtension
        case .speech(let request):
            return request.format.fileExtension
        case .timedText(let format):
            return format.fileExtension
        case .chapterList(let format, _):
            return format.fileExtension
        case .audio(let conversion):
            return conversion.format.fileExtension
        }
    }

    /// Whether the conversion can make the files of `kind`: a text
    /// conversion makes those of a kind whose `convertsText` is true, and a
    /// transcript's text, its Markdown (TODO 3984); a speech conversion those
    /// of "Text as spoken audio" alone; captions a transcript's alone
    /// (FMT23); a chapter list of headings an audiobook's headings alone
    /// (FMT24), and one of bookmarks its bookmarks alone (FMT06); audio's
    /// Audio alone (FMT30). Each is ignored for any other kind.
    func applies(to kind: BookExportKind) -> Bool {
        switch self {
        case .text:
            return kind.convertsText || kind == .transcript
        case .speech:
            return kind == .spokenAudio
        case .timedText:
            // Captions are made of a transcript alone.
            return kind == .transcript
        case .chapterList(_, let source):
            return kind.chapterListSource == source
        case .audio:
            return kind == .audio
        }
    }

    /// The conversion's name, as the Convert to picker says it; a speech
    /// export's is its format's, as the Format pop-up lists it
    /// ("M4B Audiobook (AAC)").
    var name: String {
        switch self {
        case .text(let conversion):
            return conversion.name
        case .speech(let request):
            return request.format.title
        case .timedText(let format):
            return format.name
        case .chapterList(let format, _):
            return format.name
        case .audio(let conversion):
            return conversion.format.title
        }
    }
}

// MARK: - Listing and Exporting

/// What an export asks before it converts a book's text (FR31): whether the
/// memory left holds a conversion of that many bytes of text by the writer whose
/// `id` it is given (a braille writer holds more than a web page's). It throws, with
/// a sentence naming why (a `TextExportError`), to refuse: that book's file
/// then fails alone and the export goes on. The iPhone's is
/// `PhoneExportMemoryCheck`; the Mac asks nothing.
typealias BookExportMemoryGuard = @Sendable (_ writerID: String, _ textBytes: Int64) throws -> Void

/// Lists what a book can export and copies the chosen items to a folder
/// (FR05): an audiobook's audio, a recording's original take, the original
/// audio an edit kept, a transcript, and a text book's own file, its
/// Markdown, its reading text, and that text spoken into audio (FMT43).
///
/// Both run off the main actor, since they read and copy files that can
/// wait on a drive or the network. Neither ever downloads a file that is
/// only in the cloud (FR02): every check and read goes through a
/// `MaintenanceFileAccess`, with dataless files left in the cloud, and an
/// item with any file in the cloud is refused instead, named in the words
/// the library list uses (`LibraryCloudWording.notDownloaded(titles:)`).
enum BookExportService {
    /// What a `BookExportMemoryGuard` is given for the plain text of a book, which is no text writer's, and for a
    /// transcript's captions: names that no writer's `id` is.
    static let plainTextGuardID = "plain-text"
    static let captionsGuardID = "captions"

    // MARK: Listing

    /// What `book` can export, read from its package as it is now.
    ///
    /// Reads only what the file system says about the package's files,
    /// plus, for an audiobook of several files, its saved content index,
    /// for the chapter names its files are exported under, and, for a DAISY
    /// book kept as loose files, its navigation or package file, which
    /// lists its files. Nothing is downloaded: a package only in the cloud
    /// is offered as such, with nothing listed, and an item with a file in
    /// the cloud names it (`BookExportItem.fileInCloud`). Call it off the
    /// main thread.
    static func offer(for book: Book, access: MaintenanceFileAccess = .live) -> BookExportOffer {
        let stem = fileNameStem(for: book.title)
        // A book from the earliest releases, without a package, has only
        // its own file to export.
        guard !book.tmbDirectoryName.isEmpty else {
            return BookExportOffer(
                book: book,
                items: [ownFileItem(of: book, stem: stem, access: access)].compactMap { $0 },
                isPackageInCloud: false
            )
        }
        let package = book.tmbDirectory
        guard !access.isInCloud(package) else {
            return BookExportOffer(book: book, items: [], isPackageInCloud: true)
        }

        var items: [BookExportItem] = []
        if let own = ownFileItem(of: book, stem: stem, access: access) {
            items.append(own)
            if book.format.isAudio, !own.hasOnlyMissingTracks {
                items += chapterListItems(of: book, stem: stem, audioInCloud: own.fileInCloud, access: access)
            }
        }
        // Exporting the original leaves its password intact. Never offer
        // conversions, speech, braille, a transcript or a kept copy from
        // stale files beside it, even while another reader has the key.
        if book.isProtectedForDisplay || book.isPasswordProtected {
            return BookExportOffer(book: book, items: items, isPackageInCloud: false)
        }
        let take = package.appendingPathComponent(BookOrigin.originalTakeFileName)
        if access.presence(of: take) == .present {
            let name = BookExportWording.originalRecordingFileName(stem: stem, fileExtension: take.pathExtension)
            items.append(standaloneItem(.originalRecording, files: [copy(take, as: name)], access: access))
        }
        if let originals = originalAudioItem(of: book, stem: stem, access: access) {
            items.append(originals)
        }
        if let converted = convertedOriginalItem(of: book, stem: stem, access: access) {
            items.append(converted)
        }
        let markdown = MarkdownCacheService.cacheURL(for: book)
        let hasMarkdown = access.presence(of: markdown) == .present
        if let transcript = transcriptItem(of: book, stem: stem, markdown: hasMarkdown ? markdown : nil, access: access) {
            items.append(transcript)
        }
        // An audiobook's content.md, when it has one, is its transcript's
        // text, exported with the transcript above.
        if hasMarkdown && !book.format.isAudio {
            items.append(standaloneItem(
                .markdown,
                files: [markdownFile(of: book, from: markdown, as: "\(stem) - Text.md")],
                access: access
            ))
            let readingText = BookExportFile(
                source: .readingText(fromMarkdown: markdown, tables: book.tableReading),
                path: "\(stem) - Text.txt",
                byteCount: byteCount(of: markdown)
            )
            items.append(standaloneItem(.plainText, files: [readingText], access: access))
            // The same text spoken into audio (FMT43): a placeholder of the
            // text cache that only a speech conversion plans, by its own name
            // and format (`spokenFiles`); M4B, the dialog's first format,
            // names it until then. Its size is not known before it is spoken.
            let spoken = BookExportFile(
                source: .spoken(fromMarkdown: markdown),
                path: "\(stem) - Audio.\(SpeechExportFormat.m4b.fileExtension)",
                byteCount: 0
            )
            items.append(standaloneItem(.spokenAudio, files: [spoken], access: access))
        }
        return BookExportOffer(
            book: book,
            items: items.sortedStably { $0.kind.order < $1.kind.order },
            isPackageInCloud: false
        )
    }

    /// The book's own content: an audiobook's audio, or a text book's own
    /// file. A missing folder may still have a list of missing tracks.
    /// A file Download Now brings back is in the cloud, even when Remove
    /// Download leaves nothing in its place (FR115). An audiobook of
    /// several files is in the cloud while the
    /// sync has any of them still to bring, since the others alone would be a
    /// book with holes (B187).
    private static func ownFileItem(of book: Book, stem: String, access: MaintenanceFileAccess) -> BookExportItem? {
        let file = book.bookFileURL
        let isAudio = book.format.isAudio
        let isHere = access.presence(of: file) != .absent
        if isAudio || !isHere, SyncActivity.isOn,
           let away = SyncPlaceholder.missingContent(at: book.tmbDirectory, contentFile: file) {
            return BookExportItem(kind: isAudio ? .audio : .originalFile, folderName: nil, files: [], fileInCloud: away)
        }
        if isAudio {
            return audioItem(at: file, of: book, stem: stem, isHere: isHere, access: access)
        }
        guard isHere else { return nil }
        // A sealed ZIP, such as a DAISY book, must come back through the
        // locked-book importer, never the batch archive extractor. Keep
        // the original name and extension inside the authenticated file.
        if book.protectionScheme == .sealed {
            let name = "\(stem).\(book.originalReadingFormat.rawValue).cbz"
            return standaloneItem(.originalFile, files: [copy(file, as: name)], access: access)
        }
        if isLooseDAISYEntry(file, of: book), !book.isPasswordProtected {
            return looseDAISYItem(entry: file, of: book, stem: stem, access: access)
        }
        let original = copy(file, as: file.lastPathComponent)
        // Import saves a Kindle's page map beside its copy at the top
        // of the package. Keep both names in one new folder so a name
        // already taken at the destination cannot split the pair.
        if book.format == .mobi, !book.tmbDirectoryName.isEmpty, !book.isProtectedForDisplay, !book.isPasswordProtected,
           file.deletingLastPathComponent().standardizedFileURL.path == book.tmbDirectory.standardizedFileURL.path {
            let ending = KindlePageFile.fileExtension
            let pageName = file.deletingPathExtension().appendingPathExtension(ending).lastPathComponent
            // Use the reader's spelling rules, but never follow a link
            // or omit a cloud-only map, which a local read would skip.
            if let pages = CompanionFiles.file(
                beside: file, withExtension: ending, ownerExtensions: BookFormat.mobi.fileExtensions,
                isThere: { ItemIdentity(ofItemAt: $0)?.kind == S_IFREG }
            ) {
                let pair = [original, copy(pages, as: pageName)]
                return BookExportItem(
                    kind: .originalFile, folderName: stem, files: pair,
                    fileInCloud: pair.firstResult { access.itemInCloud($0.source.url) }
                )
            }
            // Sync lists the page map separately from the book's content.
            // An interrupted download can leave only the book here.
            if SyncActivity.isOn, let pointer = StoreFetch.pointer(in: book.tmbDirectory) {
                let folded = CompanionFiles.caseFolded(pageName)
                if let away = pointer.files.first(where: { !$0.onThisDevice && CompanionFiles.caseFolded($0.path) == folded }) {
                    let page = book.tmbDirectory.appendingPathComponent(away.path)
                    return BookExportItem(kind: .originalFile, folderName: nil, files: [], fileInCloud: page)
                }
            }
        }
        return standaloneItem(.originalFile, files: [original], access: access)
    }

    /// The transcript: its transcript.json and, for an audiobook, the text
    /// written from it, `markdown`, each when the package holds it. Nil
    /// when it holds neither.
    private static func transcriptItem(
        of book: Book,
        stem: String,
        markdown: URL?,
        access: MaintenanceFileAccess
    ) -> BookExportItem? {
        var files: [BookExportFile] = []
        let transcript = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let presence = access.presence(of: transcript)
        if presence == .present {
            files.append(copy(transcript, as: "\(stem) - Transcript.json"))
        }
        if book.format.isAudio, let markdown {
            files.append(markdownFile(of: book, from: markdown, as: "\(stem) - Transcript.md"))
        }
        guard !files.isEmpty else { return nil }
        var item = standaloneItem(.transcript, files: files, access: access)
        if presence == .inCloud {
            item.transcriptInCloud = transcript
        }
        return item
    }

    /// An item of `kind` whose `files` are exported each as itself, in the
    /// cloud when any of them is.
    private static func standaloneItem(
        _ kind: BookExportKind,
        files: [BookExportFile],
        access: MaintenanceFileAccess
    ) -> BookExportItem {
        BookExportItem(
            kind: kind,
            folderName: nil,
            files: files,
            fileInCloud: files.firstResult { access.itemInCloud($0.source.url) }
        )
    }

    /// The Markdown of `book`'s text, written under the name `name` from the
    /// walk of its content.md at `markdown` (`BookExportConversion.markdown`),
    /// where content.md itself would be copied with a backslash before every
    /// punctuation character. Its size is content.md's, which it comes close
    /// to.
    private static func markdownFile(of book: Book, from markdown: URL, as name: String) -> BookExportFile {
        BookExportFile(
            source: .converted(from: markdown, book: ExportBookDetails(book), by: .markdown),
            path: name,
            byteCount: byteCount(of: markdown)
        )
    }

    /// The file at `url`, copied byte for byte under the name `name`.
    private static func copy(_ url: URL, as name: String) -> BookExportFile {
        BookExportFile(source: .copy(url), path: name, byteCount: byteCount(of: url))
    }

    /// The size of the regular file at `url` from its metadata alone, or 0
    /// when it cannot be read: a size that only labels the dialog.
    static func byteCount(of url: URL) -> Int64 {
        FileStamp(of: url)?.byteCount ?? 0
    }

    // MARK: Audio

    /// An audiobook's audio at `file`, its one file or its folder of
    /// tracks. A folder's files are exported together in a folder named
    /// after the book, in the order the book plays them, each named for the
    /// first chapter that plays it (`audioFileOrder(listed:index:)`), as in
    /// "01 - The Harbour.mp3".
    private static func audioItem(
        at file: URL, of book: Book, stem: String, isHere: Bool, access: MaintenanceFileAccess
    ) -> BookExportItem? {
        if isHere, !file.isFolder {
            let folder = file.deletingLastPathComponent()
            let track = AudioExportSource.Track(path: file.lastPathComponent, in: folder, name: file.lastPathComponent,
                                                title: book.title, coverFiles: AudioExportCover.files(in: folder))
            let audio = audioCopy(track, in: folder)
            return standaloneItem(.audio, files: [audio], access: access)
        }
        let listed: ListedTracks
        if isHere {
            // A cloud folder whose listing was refused stays in the cloud.
            guard let found = try? access.read(file, { try audioFiles(in: file) }) else {
                return BookExportItem(kind: .audio, folderName: stem, files: [], fileInCloud: file)
            }
            listed = found
        } else {
            // The index may still name every missing track (B301).
            guard !book.tmbDirectoryName.isEmpty else { return nil }
            listed = ListedTracks([])
        }
        let record: BookInfo?
        do {
            record = try savedAudioRecord(inPackage: book.tmbDirectory, access: access)
        } catch {
            return BookExportItem(kind: .audio, folderName: stem, files: [], fileInCloud: book.tmbDirectory)
        }
        let source = folderSource(
            at: file, listed: listed, index: record?.contentIndex, title: book.title,
            details: record?.metadata.details?.over(NamedDetails()) ?? NamedDetails()
        )
        guard !source.tracks.isEmpty || !source.missingTracks.isEmpty else { return nil }
        let files = source.tracks.map { audioCopy($0, in: file) }
        return BookExportItem(
            kind: .audio,
            folderName: stem,
            files: files,
            fileInCloud: files.firstResult { access.itemInCloud($0.source.url) },
            audioSource: source
        )
    }

    /// A track for a plain export. The offered file must remain the same
    /// through the copy even if a sync or edit replaces it in the meantime.
    private static func audioCopy(_ track: AudioExportSource.Track, in folder: URL) -> BookExportFile {
        BookExportFile(
            source: .copy(folder.appendingPathComponent(track.path)), path: track.name,
            byteCount: track.byteCount, audioTrack: track
        )
    }

    /// The name Export gives each of `listed`, the audio files of a book's
    /// folder of tracks by their paths inside it, for the book whose saved
    /// content index is `index`, in the order the book plays them
    /// (`audioFileOrder(listed:index:)`): numbered, and named for the first
    /// chapter that plays it, as in "01 - The Harbour.mp3". The one naming
    /// of the tracks, which the Audio item copies them under and a chapter
    /// list names them by (FMT24).
    static func exportedTrackNames(listed: ListedTracks, index: BookContentIndex?) -> [(path: String, name: String, title: String)] {
        let ordered = audioFileOrder(listed: listed, index: index)
        let width = max(2, String(ordered.count).count)
        return ordered.enumerated().map { number, entry in
            let base = (entry.path as NSString).lastPathComponent
            let title = entry.title?.nonBlank ?? (base as NSString).deletingPathExtension
            let numberText = (number + 1).zeroPadded(toDigits: width)
            let name = "\(numberText) - \(safeFileName(title, fallback: numberText))"
            let ext = (entry.path as NSString).pathExtension
            return (path: entry.path, name: ext.isEmpty ? name : "\(name).\(ext)", title: title)
        }
    }

    /// The audio files inside `folder`, at any depth, by their paths inside
    /// it ("Disc 1/01.mp3"): every file TextMouth can play, hidden ones
    /// left out. Lists with dataless files left in the cloud when the
    /// caller runs it so (`MaintenanceFileAccess.read`): a listing that
    /// would download throws.
    static func audioFiles(in folder: URL) throws -> ListedTracks {
        // As on import, skip links and Finder metadata but keep formats that
        // may only be copied unchanged. Looking up a name reads no audio.
        let paths = try AudioBookParser.trackPaths(in: folder, scan: .importing)
        return ListedTracks(paths) { named, listed in
            DatalessFiles.withoutDownloading {
                guard let item = ItemIdentity(ofItemAt: folder.appendingPathComponent(listed)) else { return false }
                return ItemIdentity(ofItemAt: folder.appendingPathComponent(named)) == item
            }
        }
    }

    /// The files inside `folder`, at any depth, by their paths inside it, in
    /// Finder's order: no folder, and nothing hidden or inside a hidden
    /// folder. Lists as `audioFiles(in:)` does.
    private static func regularFiles(in folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            .filter { path in
                !path.split(separator: "/").contains { $0.hasPrefix(".") } && !folder.appendingPathComponent(path).isFolder
            }
            .sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// `listed`, an audiobook folder's audio files by their paths inside
    /// it, in the order the book plays them, each with the title of the
    /// first chapter that plays any of it, as `index`, the book's saved
    /// content index, records them. A chapter plays its own file, or each
    /// file its clips name, for a book whose sections run across files.
    /// Files the index does not name follow, in Finder's order of their
    /// paths, with no title; with no index, every file does. A file the
    /// index names that is not listed, being gone, is left out.
    static func audioFileOrder(listed: ListedTracks, index: BookContentIndex?) -> [(path: String, title: String?)] {
        var ordered: [(path: String, title: String?)] = []
        var placed: Set<String> = []
        for named in namedAudioFiles(of: index) {
            guard let found = listed.file(named: named.path), placed.insert(found).inserted else { continue }
            ordered.append((path: found, title: named.title))
        }
        let rest = listed.paths
            .filter { !placed.contains($0) }
            .sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
        return ordered + rest.map { (path: $0, title: nil) }
    }

    /// Every audio file the chapters of `index` play, in their order, each
    /// chapter's own file before its clips', with the chapter's title; a file
    /// comes as often as a chapter plays it.
    static func namedAudioFiles(of index: BookContentIndex?) -> [(path: String, title: String)] {
        (index?.chapters ?? []).flatMap { chapter in
            ([chapter.audioFilePath] + (chapter.audio?.clips ?? []).map(\.audioFilePath)).compactMap { path in
                path.map { (path: $0, title: chapter.title) }
            }
        }
    }

    // MARK: Headings and Bookmarks (FMT24, FMT06)

    /// The chapter lists the audiobook `book` offers, each one file made by
    /// a chapter list conversion from its audio and its saved record, its
    /// size not known until it is written: its headings (FMT24) for a book of
    /// more than one chapter, since a list of one chapter at the start says
    /// nothing, and its bookmarks (FMT06) for a book with any. Each is named
    /// for its default format, the picker's first, and each is in the cloud
    /// when the audio is, at `audioInCloud` (B187).
    private static func chapterListItems(
        of book: Book, stem: String, audioInCloud: URL?, access: MaintenanceFileAccess
    ) -> [BookExportItem] {
        let package = book.tmbDirectory
        guard let record = try? access.read(package, { try BookInfo.load(from: package) }) else { return [] }
        var items: [BookExportItem] = []
        if (record.contentIndex?.chapters.count ?? 0) > 1 {
            items.append(chapterListItem(.headings, of: book, stem: stem, audioInCloud: audioInCloud))
        }
        if !record.bookmarks.isEmpty {
            items.append(chapterListItem(.bookmarks, of: book, stem: stem, audioInCloud: audioInCloud))
        }
        return items
    }

    /// The item of `kind`, an audiobook's headings or bookmarks, of `book`:
    /// one file, "<title>.cue" for the headings, "<title> - Bookmarks.txt"
    /// for the bookmarks, by its source's first format.
    private static func chapterListItem(
        _ kind: BookExportKind, of book: Book, stem: String, audioInCloud: URL?
    ) -> BookExportItem {
        let source = kind.chapterListSource ?? .headings
        let format = ChapterListFormat.formats(for: source).first ?? .standard
        let name = source == .headings ? stem : "\(stem) - Bookmarks"
        let file = BookExportFile(
            source: .converted(from: book.bookFileURL, book: ExportBookDetails(book), by: .chapterList(format, of: source)),
            path: "\(name).\(format.fileExtension)",
            byteCount: 0
        )
        return BookExportItem(kind: kind, folderName: nil, files: [file], fileInCloud: audioInCloud)
    }

    /// The entries of a chapter list of `source` for the audiobook whose
    /// audio is at `audio`, its one file or its folder of tracks inside its
    /// package: each heading's or bookmark's title, the file it lies in, as
    /// Export names that file (`stem` is the book's folder of tracks there),
    /// and its time in that file. Read from the book's saved record, in the
    /// package (the folder `audio` lies in), with dataless files left in the
    /// cloud. A heading or bookmark whose file is gone is left out.
    ///
    /// Headings: each chapter's title. A chapter of a book of sections begins
    /// where its first clip does; one of a book of tracks at its file's
    /// start. A book of one file keeps its chapters' starts only as lengths
    /// rounded down to a tenth of a second, which add up to a start up to a
    /// tenth of a second early per chapter before it, so its starts are read
    /// again from the file's own chapter list, as its parse read them
    /// (`AudioPlaybackService.extractChapters`); when the file lists other
    /// chapters than the index (a podcast's chapters kept beside it, FMT25),
    /// the index's lengths are added up instead.
    ///
    /// Bookmarks (FMT06): each where the reader plays it (`bookmarkPlace`),
    /// named by its name, or "Bookmark N" without one, in the order of their
    /// numbers.
    /// An accompanying folder of tracks must still match `offered`. A
    /// renamed or reordered track could otherwise make a CUE point into
    /// another recording.
    /// - Throws: `ChapterListExportError.noHeadings` when the book has no
    ///   saved index, `AudioExportError.changedSource` on a mismatch, or
    ///   the error reading the package or listing the folder.
    static func chapterListEntries(
        of source: ChapterListSource,
        ofAudioAt audio: URL,
        stem: String,
        access: MaintenanceFileAccess,
        matching offered: AudioExportSource? = nil
    ) throws -> [ChapterListEntry] {
        let package = audio.deletingLastPathComponent()
        let record = try access.read(package, { try BookInfo.load(from: package) })
        guard let index = record.contentIndex, !index.chapters.isEmpty else {
            throw ChapterListExportError.noHeadings
        }
        let exportedName = try exportedFileNames(of: index, audio: audio, stem: stem, access: access, matching: offered)
        switch source {
        case .headings:
            let starts = try headingStarts(of: index, audio: audio, access: access)
            return zip(index.chapters, starts).compactMap { chapter, start in
                exportedName(chapter.audioFilePath).map { ChapterListEntry(title: chapter.title, file: $0, start: start) }
            }
        case .bookmarks:
            return record.bookmarks.sortedStably { $0.number < $1.number }.compactMap { bookmark in
                guard let place = bookmarkPlace(bookmark, in: index), let file = exportedName(place.file) else { return nil }
                let title = bookmark.label.nonBlank ?? BookExportWording.untitledBookmark(number: bookmark.number)
                return ChapterListEntry(title: title, file: file, start: place.start)
            }
        }
    }

    /// The name Export gives the audio file of the book whose saved index is
    /// `index` and whose audio is at `audio`, for a chapter's file as the
    /// index names it (`BookContentChapterIndex.audioFilePath`): the book's
    /// own file's name for a book of one file, which names none; otherwise
    /// the track's exported name inside the book's folder `stem`
    /// (`exportedTrackNames`), or nil for a file that is gone.
    private static func exportedFileNames(
        of index: BookContentIndex,
        audio: URL,
        stem: String,
        access: MaintenanceFileAccess,
        matching offered: AudioExportSource?
    ) throws -> (String?) -> String? {
        guard index.audioLayout?.namesChapterFiles == true else {
            guard offered == nil else { throw AudioExportError.changedSource(stem) }
            let name = audio.lastPathComponent
            return { _ in name }
        }
        let listed = try access.read(audio) { try audioFiles(in: audio) }
        let names: [String: String]
        if let offered {
            // Check the section starts too. A changed index can give the
            // same file a new time without changing its name.
            let current = folderSource(at: audio, listed: listed, index: index, title: offered.title, details: offered.details)
            guard current == offered else { throw AudioExportError.changedSource(stem) }
            names = offered.tracks.dictionaryKeepingFirst { ($0.path, $0.name) }
        } else {
            names = exportedTrackNames(listed: listed, index: index).dictionaryKeepingFirst { ($0.path, $0.name) }
        }
        return { path in
            path.flatMap(listed.file(named:)).flatMap { names[$0] }.map { "\(stem)/\($0)" }
        }
    }

    /// Where each chapter of the book whose saved index is `index` begins in
    /// its file, as `chapterListEntries` describes for headings.
    static func headingStarts(of index: BookContentIndex, audio: URL, access: MaintenanceFileAccess) throws -> [TimeInterval] {
        switch index.audioLayout {
        case .segmented?, .multiFile?:
            return index.chapters.map { trackStart(of: $0, layout: index.audioLayout) }
        case .singleFile?, nil:
            let listed = try access.read(audio) {
                try AsyncBridge.waitForResult(reading: audio, timeLimit: AsyncBridge.audioAnalysisTimeLimit) {
                    await AudioPlaybackService.extractChapters(from: audio)
                }
            }
            if listed.count == index.chapters.count {
                return listed.map(\.startTime)
            }
            // Each chapter begins where the lengths before it add up to.
            var starts: [TimeInterval] = []
            var running: TimeInterval = 0
            for chapter in index.chapters {
                starts.append(running)
                running += chapter.audio?.duration ?? 0
            }
            return starts
        }
    }

    /// Where the reader plays `bookmark`, in the book whose saved index is
    /// `index`: the file (as the index names it; nil for a book of one
    /// file) and the time in it. A bookmark is a place in its chapter at the
    /// reader's ten characters a second (`ReaderViewModel.audioCharsPerSecond`),
    /// after the chapter's start as the reader plays it: in a book of one
    /// file, where the index's lengths of the chapters before it add up to,
    /// which is where the reader seeks; in a book of tracks, its file's
    /// start; in a book of sections, its section's start, or, for a section
    /// of several clips, the clip its place reaches. Nil for a bookmark of a
    /// chapter the index does not hold.
    static func bookmarkPlace(_ bookmark: Bookmark, in index: BookContentIndex) -> (file: String?, start: TimeInterval)? {
        guard index.chapters.indices.contains(bookmark.chapterIndex) else { return nil }
        let chapter = index.chapters[bookmark.chapterIndex]
        let rate = ReaderViewModel.audioCharsPerSecond
        let offset = Double(max(0, bookmark.characterOffset)) / rate
        switch index.audioLayout {
        case .singleFile?, nil:
            return (nil, Double(chapter.startCharacterOffset) / rate + offset)
        case .multiFile?:
            return (chapter.audioFilePath, offset)
        case .segmented?:
            guard let clips = chapter.audio?.clips, !clips.isEmpty else {
                return (chapter.audioFilePath, (chapter.audio?.startTime ?? 0) + offset)
            }
            // The clip the place reaches, each clip passed taking its length
            // off the place; past the last clip, that clip's end.
            var remaining = offset
            for (number, clip) in clips.enumerated() {
                if remaining < clip.duration || number == clips.count - 1 {
                    return (clip.audioFilePath, clip.startTime + min(remaining, clip.duration))
                }
                remaining -= clip.duration
            }
            return nil
        }
    }

    /// An old book may have no record. A record in the cloud is different:
    /// never silently substitute Finder order for a refused index read.
    /// - Throws: The refusal to download a cloud file.
    static func savedAudioRecord(inPackage package: URL, access: MaintenanceFileAccess) throws -> BookInfo? {
        do {
            return try access.read(package) { try BookInfo.load(from: package) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            throw error
        } catch {
            return nil
        }
    }

    // MARK: Originals an Edit Kept

    /// The audio as it was before its first edit (FR04): every file in the
    /// package's originals folder, where the audio editor keeps a book's
    /// original while the original policy keeps it, named as the engine
    /// names that folder (`AudioEditPackage`). The files are copied as they
    /// are; Export never makes an original of its own from the book's audio,
    /// and a recording's take, which stays at the package root, is its
    /// Original recording. The original of a book of one file is exported as
    /// "<title> - Original Audio" with its own extension; the originals of a
    /// book of tracks, or of one file kept more than once, together in a
    /// folder of that name, each under its path inside the book's audio
    /// folder. Nil when no original is kept. A folder that can't be listed
    /// without downloading it is offered as in the cloud, with nothing
    /// listed.
    private static func originalAudioItem(of book: Book, stem: String, access: MaintenanceFileAccess) -> BookExportItem? {
        let package = book.tmbDirectory
        let folder = AudioEditPackage.folder(in: package)
            .appendingPathComponent(AudioEditPackage.originalsFolderName, isDirectory: true)
        let name = BookExportWording.originalAudioFolderName(stem: stem)
        let inCloud = BookExportItem(kind: .originalAudio, folderName: name, files: [], fileInCloud: folder)
        switch access.presence(of: folder) {
        case .absent:
            return nil
        case .inCloud:
            return inCloud
        case .present:
            break
        }
        let listed: [String]
        do {
            listed = try access.read(folder) { try regularFiles(in: folder) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return inCloud
        } catch {
            return nil
        }
        guard !listed.isEmpty else { return nil }
        if listed.count == 1, let only = listed.first, !book.bookFileURL.isFolder {
            let ext = (only as NSString).pathExtension
            let file = copy(folder.appendingPathComponent(only), as: ext.isEmpty ? name : "\(name).\(ext)")
            return standaloneItem(.originalAudio, files: [file], access: access)
        }
        // An original is kept at its file's path inside the package; in the
        // exported folder it keeps its path inside the book's audio folder.
        let audioFolder = AudioEditPackage.path(of: book.bookFileURL, in: package).map { $0 + "/" }
        let files = listed.map { path -> BookExportFile in
            let inside = audioFolder.flatMap { path.hasPrefix($0) ? String(path.dropFirst($0.count)) : nil }
            return copy(folder.appendingPathComponent(path), as: inside ?? path)
        }
        return BookExportItem(
            kind: .originalAudio,
            folderName: name,
            files: files,
            fileInCloud: files.firstResult { access.itemInCloud($0.source.url) }
        )
    }

    // MARK: Originals an Import Kept

    /// The audio files as they were before the import converted them (the
    /// "Keep originals of converted audio" setting): every file in the
    /// package's hidden kept originals folder, which only an audiobook's
    /// import fills. They are copied as bytes and never opened, so a kept
    /// Ogg file is never decoded (the October 14 rule). The original of a
    /// book of one file is exported under its own name, as a text book's
    /// Original file is; the originals of a book of tracks, in a folder
    /// named "<title> - Original Files", each under its path inside the
    /// book's folder of tracks. Nil when the book is not an audiobook or
    /// keeps none. A folder that can't be listed without downloading it is
    /// offered as in the cloud, with nothing listed.
    private static func convertedOriginalItem(of book: Book, stem: String, access: MaintenanceFileAccess) -> BookExportItem? {
        guard book.format.isAudio else { return nil }
        let folder = book.tmbDirectory
            .appendingPathComponent(ImportAudioConverter.keptOriginalsFolderName, isDirectory: true)
        let name = BookExportWording.originalFilesFolderName(stem: stem)
        let inCloud = BookExportItem(kind: .originalFile, folderName: name, files: [], fileInCloud: folder)
        switch access.presence(of: folder) {
        case .absent:
            return nil
        case .inCloud:
            return inCloud
        case .present:
            break
        }
        let listed: [String]
        do {
            listed = try access.read(folder) { try regularFiles(in: folder) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return inCloud
        } catch {
            return nil
        }
        guard !listed.isEmpty else { return nil }
        // A book of one file keeps one original, which is exported alone.
        // A book of tracks is exported as a folder, even for a single kept
        // original, so the folder tells which tracks it belongs to.
        if listed.count == 1, let only = listed.first, !book.bookFileURL.isFolder {
            return standaloneItem(.originalFile, files: [copy(folder.appendingPathComponent(only), as: only)], access: access)
        }
        let files = listed.map { copy(folder.appendingPathComponent($0), as: $0) }
        return BookExportItem(
            kind: .originalFile,
            folderName: name,
            files: files,
            fileInCloud: files.firstResult { access.itemInCloud($0.source.url) }
        )
    }

    // MARK: DAISY Books Kept as Loose Files

    /// Whether `file`, `book`'s own file, is the navigation or package file
    /// of a DAISY book kept as loose files, laid out at the top of its
    /// package as in its own folder (TODO I02), or the package file of an NLS
    /// BARD braille book kept the same way (FMT56), whose volumes are then
    /// exported with it.
    private static func isLooseDAISYEntry(_ file: URL, of book: Book) -> Bool {
        (book.format == .daisy || (book.format == .braille && BardBraillePackage.isPackageName(file.lastPathComponent)))
            && DAISYParser.isPackageEntryFile(file)
            && file.deletingLastPathComponent().standardizedFileURL.path == book.tmbDirectory.standardizedFileURL.path
    }

    /// A DAISY book kept as loose files: every file of the book, laid out
    /// as in its own folder, in a folder named after the book. The files
    /// are those its navigation or package file lists
    /// (`DAISYPackageInventory`), which never includes the files TextMouth
    /// keeps beside them; when they cannot be listed, every file of the
    /// package that can be the book's is. A package with a file in the
    /// cloud is offered as such, since listing it would read that file.
    private static func looseDAISYItem(
        entry: URL,
        of book: Book,
        stem: String,
        access: MaintenanceFileAccess
    ) -> BookExportItem {
        if let inCloud = access.fileInCloud(of: book, reading: .content) {
            return BookExportItem(kind: .originalFile, folderName: stem, files: [], fileInCloud: inCloud)
        }
        let listed: [BookExportFile]
        if let inventory = try? access.read(entry, { try DAISYPackageInventory.make(for: entry) }) {
            listed = inventory.files.map {
                BookExportFile(source: .copy($0.source), path: $0.path, byteCount: Int64($0.size))
            }
        } else {
            listed = packageBookFiles(in: book.tmbDirectory)
        }
        return BookExportItem(kind: .originalFile, folderName: stem, files: listed, fileInCloud: nil)
    }

    /// Every file in `package` that can be part of the book itself, by its
    /// path inside the package: none of TextMouth's own files, and none
    /// hidden (`DAISYPackageInventory.isBookPath`).
    private static func packageBookFiles(in package: URL) -> [BookExportFile] {
        let ownFiles: Set<String> = [BookOrigin.originalTakeFileName, TextMouthPaths.transcriptFileName]
        let paths = (try? FileManager.default.subpathsOfDirectory(atPath: package.path)) ?? []
        return paths
            .filter { path in
                DAISYPackageInventory.isBookPath(path)
                    && !ownFiles.contains(path)
                    && !package.appendingPathComponent(path).isFolder
            }
            .sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { copy(package.appendingPathComponent($0), as: $0) }
    }

    // MARK: Exporting

    /// One file an export will write: the file, where it goes, and whose.
    struct PlannedFile: Equatable, Sendable {
        /// The book it belongs to.
        let book: BookExportBookName
        /// What to write.
        let file: BookExportFile
        /// Where to write it.
        let target: URL
        /// A chapter list exported beside these tracks must name the files
        /// in the same order, even if the book is changed during export.
        var accompanyingTracks: AudioExportSource?
        /// For audio exported with a CUE sheet, the name its chapter list
        /// expects before this export chooses folders and numbers taken names.
        var audioReference: String? = nil
        /// Where the book's pictures are, for a conversion that keeps them
        /// (DR22); nil for a book whose own file holds none its text names.
        var pictureSource: BookExportPictureSource? = nil
    }

    /// Where each file of the `kinds` chosen of `offers` goes in
    /// `destination`, and the titles of the books with chosen items only in
    /// the cloud, which are left out.
    ///
    /// - With one book, its items go into `destination` itself, an item that
    ///   keeps its files together in a folder named after the book.
    /// - With several books chosen, each book's items go into a folder of its
    ///   own, named after the book, whatever they are.
    ///
    /// No name already taken in a folder is used again: a name `fileExists`
    /// finds, or one planned before, is followed by a number, as in
    /// "Moby-Dick 2.md", so an export never writes over anything.
    ///
    /// A kind with a conversion in `conversions` (FMT18) is converted, not
    /// copied: each of its files becomes a `.converted` file whose name has
    /// the conversion's extension in place of its own, as "Moby-Dick -
    /// Text.md" becoming "Moby-Dick - Text.html", and is then named uniquely
    /// like any other. A conversion given for a kind it cannot make
    /// (`BookExportConversion.applies(to:)`) is ignored. An audiobook's tracks
    /// joined into one converted file (FMT30) need no folder of their own.
    ///
    /// "Text as spoken audio" (FMT43) is never copied: its file is planned
    /// only with a speech conversion made for its own book, named by the
    /// request's file title and format, as "Moby-Dick - Audio.m4b", and then
    /// made unique like any other. Without one, nothing is planned for it,
    /// and that is no failure.
    static func plan(
        _ offers: [BookExportOffer],
        kinds: Set<BookExportKind>,
        conversions: [BookExportKind: BookExportConversion] = [:],
        in destination: URL,
        fileExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> (files: [PlannedFile], booksInCloud: [BookExportBookName]) {
        var cloud = BookExportOutcome(destination: destination)
        // Each book with something on this Mac to export, with those items.
        var exporting: [(book: Book, items: [BookExportItem])] = []
        for offer in offers where !kinds.isEmpty {
            // An offer may have been open before another window protected
            // this book. Only the source itself may still be copied.
            let protected = offer.book.isProtectedForDisplay
                || (!offer.isPackageInCloud && offer.book.isPasswordProtected)
            let chosen = offer.items.filter { item in
                guard kinds.contains(item.kind) else { return false }
                return !protected || (item.kind == .originalFile && item.files.allSatisfy {
                    $0.source == .copy(offer.book.bookFileURL)
                })
            }
            // Captions are made of a transcript.json, so one only in the
            // cloud leaves the book in the cloud for them (FMT23, S4).
            let captionsInCloud = chosen.contains { item in
                guard case .timedText? = conversions[item.kind] else { return false }
                return item.transcriptInCloud != nil
            }
            if offer.isPackageInCloud || chosen.contains(where: \.isInCloud) || captionsInCloud {
                cloud.noteInCloud(BookExportBookName(offer.book))
            }
            let onThisMac = chosen.filter { !$0.isInCloud && !$0.files.isEmpty }
            if !onThisMac.isEmpty {
                exporting.append((offer.book, onThisMac))
            }
        }

        var names = UniqueNames(fileExists: fileExists)
        var planned: [PlannedFile] = []
        let foldersPerBook = offers.count > 1
        let wantsSheet = kinds.contains(.headings)
            && conversions[.headings] != .chapterList(.audacityLabels, of: .headings)
        for (book, items) in exporting {
            let stem = fileNameStem(for: book.title)
            let pictureSource = BookExportPictureSource(book)
            let audioSource = items.first { $0.kind == .audio }?.audioSource
            let bookFolder = foldersPerBook ? names.claim(stem, in: destination) : destination
            let writesSheet = wantsSheet && items.contains { $0.kind == .headings }
            for item in items {
                /// Only audio accompanying a CUE sheet needs a spelling
                /// the sheet can name. Claim that spelling before numbering
                /// collisions and keep the original as the lookup key.
                func nameForDelivery(_ name: String) -> String {
                    item.kind == .audio && writesSheet ? CueSheetWriter.fileName(name) : name
                }
                var folder = bookFolder
                let itemFolder = becomesOneFile(item, by: conversions[item.kind]) ? nil : item.folderName
                if !foldersPerBook, let folderName = itemFolder {
                    folder = names.claim(nameForDelivery(folderName), in: destination)
                }
                for file in files(of: item, for: book, conversions: conversions) {
                    // A file inside folders of its own keeps them, below a
                    // folder that is new; a name of its own is made unique.
                    let path = nameForDelivery(file.path)
                    let target = path.contains("/")
                        ? folder.appendingPathComponent(path)
                        : names.claim(path, in: folder)
                    var plannedFile = PlannedFile(book: BookExportBookName(book), file: file, target: target, pictureSource: pictureSource)
                    if item.kind.chapterListSource != nil { plannedFile.accompanyingTracks = audioSource }
                    if item.kind == .audio, wantsSheet {
                        plannedFile.audioReference = (itemFolder.map { $0 + "/" } ?? "") + file.path
                    }
                    planned.append(plannedFile)
                }
            }
        }
        return (planned, cloud.booksInCloud)
    }

    /// Check just the chosen text conversion before Export. A folder
    /// may not yet have been chosen or granted access, so use the
    /// proposed names and never look in it or create a file there.
    /// A failure reading the text itself is the export's own error.
    static func pictureLosses(
        in offers: [BookExportOffer], convertingWith text: TextExportConversion, destination: URL,
        access: MaintenanceFileAccess, memoryGuard: BookExportMemoryGuard?, cancellation: BookExportCancellation
    ) -> [BookExportPictureLoss] {
        guard text.walkOptions.keepsPictures, !cancellation.isCancelled else { return [] }
        let planned = plan(
            offers, kinds: [.markdown], conversions: [.markdown: .text(text)], in: destination, fileExists: { _ in false }
        )
        var losses: [BookExportPictureLoss] = []
        for item in planned.files {
            guard !cancellation.isCancelled else { return [] }
            guard case .converted(let url, let details, _) = item.file.source, let source = item.pictureSource else { continue }
            let loss = try? autoreleasepool {
                try memoryGuard?(text.writerID, item.file.byteCount)
                let bytes = try access.read(url) { try Data(contentsOf: url) }
                let pictures = BookExportPictures(of: source, access: access, cancellation: cancellation)
                _ = try document(
                    from: bytes, at: url, book: details, text: text, pictures: pictures, access: access,
                    cancellation: cancellation, deepChapters: { _ in .writeAsWritten }
                )
                return pictures.loss(in: item.target)
            }
            if let loss { losses.append(loss) }
        }
        // The last picture may have used up the remaining time.
        // Never offer a partial count as the result for the selection.
        return cancellation.isCancelled ? [] : losses
    }

    /// Whether `conversion` joins the files of `item`, an audiobook's tracks,
    /// into one (FMT30).
    private static func becomesOneFile(_ item: BookExportItem, by conversion: BookExportConversion?) -> Bool {
        guard item.kind == .audio, case .audio(let audio)? = conversion else { return false }
        return audio.makesOneFile(of: item)
    }

    /// The files of `item` of `book` to write: as they are, unless the item's
    /// kind has a conversion in `conversions` that applies to it, when each
    /// copied or already converted file (the Markdown the offer lists, made
    /// from content.md) becomes one converted by it instead, named with the
    /// conversion's extension (FMT18). Reading text is left as it is, and a
    /// spoken placeholder is left out. "Text as spoken audio" is planned by
    /// its speech conversion alone (`spokenFiles`).
    /// Captions (FMT23) are made of the transcript's transcript.json alone,
    /// "Moby-Dick - Transcript.json" becoming "Moby-Dick - Transcript.vtt":
    /// the Markdown written from it is not exported with them. A text
    /// writer, the other way about, writes the transcript's text alone (TODO
    /// 3984), "Moby-Dick - Transcript.md" becoming "Moby-Dick -
    /// Transcript.html", and its transcript.json is not exported. Audio is
    /// planned by its own rules (FMT30, `convertedAudioFiles`).
    private static func files(
        of item: BookExportItem,
        for book: Book,
        conversions: [BookExportKind: BookExportConversion]
    ) -> [BookExportFile] {
        if item.kind == .spokenAudio {
            return spokenFiles(of: item, for: book, conversion: conversions[.spokenAudio])
        }
        guard let conversion = conversions[item.kind], conversion.applies(to: item.kind) else {
            return item.files
        }
        if case .audio(let audio) = conversion {
            return convertedAudioFiles(of: item, for: book, by: audio)
        }
        let details = ExportBookDetails(book)
        var toConvert = item.files
        // Captions are made of the transcript.json alone (FMT23).
        if case .timedText = conversion {
            toConvert = item.files.filter(isTranscriptFile)
        }
        // A text writer writes the transcript's text alone (TODO 3984).
        if case .text = conversion, item.kind == .transcript {
            toConvert = item.files.filter { !isTranscriptFile($0) }
        }
        return toConvert.compactMap { file -> BookExportFile? in
            let url: URL
            switch file.source {
            case .copy(let source), .converted(let source, _, _):
                url = source
            case .readingText:
                return file
            case .spoken:
                // Only a speech conversion makes a spoken file.
                return nil
            }
            // The name keeps any folders and swaps only the last extension.
            let path = (file.path as NSString).deletingPathExtension + "." + conversion.fileExtension
            return BookExportFile(
                source: .converted(from: url, book: details, by: conversion),
                path: path,
                byteCount: file.byteCount
            )
        }
    }

    /// The file of the "Text as spoken audio" `item` of `book` to write
    /// (FMT43): its text cache, spoken by `conversion` when that is a speech
    /// export made for this book, into a file named by the request's file
    /// title and its format's extension, its size unknown until it is spoken.
    /// Nothing otherwise (no conversion, another kind's, or one made for
    /// another book), since the kind is never copied.
    ///
    /// The file title is made safe as one file's name
    /// (`safeFileName(_:fallback:)`), which leaves the dialog's titles, safe
    /// already, as they are, so no request can name a file in another folder;
    /// one with nothing left is named as the offer named it.
    private static func spokenFiles(
        of item: BookExportItem,
        for book: Book,
        conversion: BookExportConversion?
    ) -> [BookExportFile] {
        guard let conversion,
              case .speech(let request) = conversion,
              request.bookID == book.id else { return [] }
        let details = ExportBookDetails(book)
        return item.files.compactMap { file -> BookExportFile? in
            guard case .spoken(let markdown) = file.source else { return nil }
            let offered = (file.path as NSString).deletingPathExtension
            let title = safeFileName(request.fileTitle, fallback: offered)
            return BookExportFile(
                source: .converted(from: markdown, book: details, by: conversion),
                path: "\(title).\(request.format.fileExtension)",
                byteCount: 0
            )
        }
    }

    /// A choice in the dialog counts only the books that offered it. If a
    /// refresh drops an item, the plan has no file left to report it for.
    /// Keep that failure alongside the files that still export in a batch.
    private static func noteMissingItems(
        from listed: [BookExportOffer],
        in offers: [BookExportOffer],
        kinds: Set<BookExportKind>,
        conversions: [BookExportKind: BookExportConversion],
        into outcome: inout BookExportOutcome
    ) {
        guard !listed.isEmpty else { return }
        /// One missing item or file, named as the original offer listed it.
        func unavailable(_ name: String) {
            outcome.failures.append(BookExportFailure(
                name: name,
                reason: BookExportWording.noLongerAvailable,
                logReason: "the selected item disappeared before export" // l10n: no (debug log, stays English)
            ))
        }
        let current = offers.dictionaryKeepingFirst { ($0.book.id, $0) }
        let refused = Set(outcome.failures.map(\.name))
        for original in listed {
            let fresh = current[original.book.id]
            guard fresh?.isPackageInCloud != true else { continue }
            // A refusal for a moved recording already covers any
            // accompanying lists withheld with it.
            let movedAudio = kinds.contains(.audio) && !refused.isEmpty
                && fresh.map { $0.book.fileLocation != original.book.fileLocation } == true
                && original.item(.audio).map { refused.contains($0.suggestedName) } == true
            for item in original.items where kinds.contains(item.kind) && !item.isInCloud {
                if movedAudio && (item.kind == .audio || item.kind.writesChapterList) { continue }
                guard let remaining = fresh?.item(item.kind) else {
                    let file = files(of: item, for: original.book, conversions: conversions).first
                    unavailable(item.folderName ?? file?.path ?? item.suggestedName)
                    continue
                }
                // A set of originals or a JSON-and-Markdown pair can lose
                // just one file. Conversions and audio have their own checks
                // below, and the plan already reports a whole cloud item.
                guard !remaining.isInCloud,
                      item.kind == .originalAudio || item.kind == .originalFile || item.kind == .transcript,
                      conversions[item.kind]?.applies(to: item.kind) != true,
                      !item.files.elementsEqual(remaining.files, by: { $0.source.url == $1.source.url }) else { continue }
                let present = Set(remaining.files.map { $0.source.url })
                for file in item.files where !present.contains(file.source.url) {
                    if remaining.transcriptInCloud == file.source.url {
                        outcome.noteInCloud(BookExportBookName(original.book))
                    } else {
                        unavailable(file.path)
                    }
                }
            }
        }
    }

    /// A transcript can have only one of its two files. Name the missing
    /// source when the chosen conversion needs it, even among successful
    /// books. The plan already reports items left in the cloud.
    private static func missingTranscriptSources(
        _ offers: [BookExportOffer],
        kinds: Set<BookExportKind>,
        conversions: [BookExportKind: BookExportConversion]
    ) -> [BookExportFailure] {
        guard kinds.contains(.transcript), let conversion = conversions[.transcript],
              conversion.applies(to: .transcript) else { return [] }
        return offers.compactMap { offer in
            guard !offer.isPackageInCloud, let item = offer.item(.transcript), !item.isInCloud,
                  files(of: item, for: offer.book, conversions: conversions).isEmpty else { return nil }
            let name = "\(fileNameStem(for: offer.book.title)) - Transcript.\(conversion.fileExtension)"
            if case .text = conversion {
                return BookExportFailure(
                    name: name, reason: BookExportWording.noTranscriptTextReason,
                    logReason: "the transcript's Markdown text is unavailable" // l10n: no (debug log, stays English)
                )
            }
            guard item.transcriptInCloud == nil else { return nil }
            return BookExportFailure(
                name: name, reason: BookExportWording.noTimedTranscriptReason,
                logReason: "the book has no timed transcript to write as captions" // l10n: no (debug log, stays English)
            )
        }
    }

    /// Whether `file` is made from a transcript's transcript.json, which
    /// captions are made of and a text writer leaves out (FMT23).
    private static func isTranscriptFile(_ file: BookExportFile) -> Bool {
        file.source.url.lastPathComponent == TextMouthPaths.transcriptFileName
    }

    /// The audio that goes with one book's lists. Audio comes first in
    /// the offer, so by the time a sheet is written we know which files
    /// really landed. A sheet exported on its own keeps the usual names.
    struct ChapterListAudio {
        /// The format and joining choice, nil for the unchanged audio.
        var conversion: AudioExportConversion?
        /// Delivered recordings by the list's original names, nil when the
        /// listener asked for the list without its audio.
        var files: [String: (url: URL, identity: ItemIdentity)]?

        /// Remember what landed, without reading the recording. Another
        /// program can replace it while later tracks are still exporting.
        mutating func record(_ reference: String, at target: URL) {
            guard files != nil else { return }
            files?[reference] = ItemIdentity(ofItemAt: target).map { (target, $0) }
        }

        /// Substitute paths relative to the sheet, keeping the converted
        /// times. A failed delivery must not point a player at a different
        /// recording that happened to take the same name.
        func named(_ entries: [ChapterListEntry], beside sheet: URL) throws -> [ChapterListEntry] {
            guard let files else { return entries }
            let folder = sheet.deletingLastPathComponent().pathComponents
            // A joined recording can have thousands of headings. Check
            // its identity and work out its path only once per sheet.
            var paths: [String: String] = [:]
            return try entries.map { entry in
                let path: String
                if let known = paths[entry.file] {
                    path = known
                } else {
                    guard let file = files[entry.file], file.identity.kind == S_IFREG,
                          file.url.pathComponents.starts(with: folder), ItemIdentity(ofItemAt: file.url) == file.identity else {
                        throw TextExportError(BookExportWording.missingCueAudio)
                    }
                    path = file.url.pathComponents.dropFirst(folder.count).joined(separator: "/")
                    paths[entry.file] = path
                }
                return ChapterListEntry(title: entry.title, file: path, start: entry.start)
            }
        }
    }

    /// Exports the `kinds` chosen of `offers` into `destination`, as `plan`
    /// lays them out, and says what it did.
    ///
    /// `conversions` (FMT18) makes a kind's files by converting them instead of
    /// copying (`plan`): each converted file is written by its writer.
    /// Every file, converted or copied, is made in a scratch folder and moved
    /// into place once whole, so Stop or a failure partway leaves nothing of
    /// it in `destination`.
    ///
    /// Each file is checked just before it is written: one that is only in
    /// the cloud by then is not written, and its book is named among those
    /// in the cloud. Every copy and read runs with dataless files left in
    /// the cloud (`MaintenanceFileAccess.read`), so a file that goes to the
    /// cloud while it is copied fails rather than downloading. A file that
    /// cannot be written is named with the reason; the others are still
    /// written. Nothing already in `destination` is ever written over, and
    /// nothing in it is ever removed, not even a file that appeared there
    /// since the plan.
    ///
    /// `cancellation` stops the export before its next file, or partway
    /// through a file, which is then not written at all; `progress`
    /// hears how many files are done after each one, out of how many. Runs
    /// on the caller's thread: call it off the main thread.
    ///
    /// `chapters` hears, inside a text conversion of several chapters, how far
    /// through them the file under way is (DR23), on the walk's own thread,
    /// and how much of an audio file under way is converted (FMT30).
    ///
    /// `speech` is what a speech conversion (FMT43) runs with: the
    /// synthesizer, the voice lookup, the power assertion, the disk checks,
    /// and the folder its spoken chapters are kept in, and where its progress
    /// goes. The app passes the live one; tests pass their own.
    ///
    /// `delivery` (FR31) is how each file is made and put in `destination`:
    /// the Mac moves it from a scratch folder, the iPhone copies it in under a
    /// file coordinator (`BookExportDelivery`).
    ///
    /// `memoryGuard` (FR31) is asked before each text conversion walks its
    /// book, with the size of the book's text; see `BookExportMemoryGuard`.
    ///
    /// `askAboutDeepChapters` (FR24) is how the export asks what to do with a
    /// chapter of a text conversion that nests quotes, lists, or emphasis
    /// past the reader's limit: it is called on the export's thread, which
    /// waits for the answer, once for each such chapter until the answer is
    /// to do the same for every one. The answer is to write the chapter as
    /// plain paragraphs of the blocks of its lines (`RawChapterLines`: lines
    /// trimmed, blank lines and markers left out of the words, backslash
    /// escapes undone), or to cancel the whole export, which ends as Stop does
    /// (`BookExportOutcome.wasCancelled`): that book's text file is not written
    /// and no later file is, and files already written stay. Without it (nil,
    /// where nobody can be asked), such a chapter fails its book's file with
    /// `ExportWalkError.nestedTooDeeply`, and the others export.
    ///
    /// `asOffered` is the listing the listener chose from before the
    /// refresh. Callers exporting directly from one listing need none.
    static func export(
        _ current: [BookExportOffer],
        kinds: Set<BookExportKind>,
        conversions: [BookExportKind: BookExportConversion] = [:],
        to destination: URL,
        access: MaintenanceFileAccess = .live,
        cancellation: BookExportCancellation? = nil,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil,
        chapters: (@Sendable (BookExportProgress) -> Void)? = nil,
        speech: SpeechExportContext = .live,
        delivery: BookExportDelivery = .standard,
        memoryGuard: BookExportMemoryGuard? = nil,
        askAboutDeepChapters: ExportDeepChapterQuestioner.Ask? = nil,
        asOffered: [BookExportOffer] = []
    ) -> BookExportOutcome {
        let (offers, moved) = keepingChosenAudio(in: current, from: kinds.contains(.audio) ? asOffered : [])
        let (files, booksInCloud) = plan(offers, kinds: kinds, conversions: conversions, in: destination)
        var outcome = BookExportOutcome(destination: destination, booksInCloud: booksInCloud)
        outcome.failures += moved
        noteMissingItems(from: asOffered, in: offers, kinds: kinds, conversions: conversions, into: &outcome)
        outcome.failures += missingTranscriptSources(offers, kinds: kinds, conversions: conversions)
        outcome.failures += missingTracks(offers, kinds: kinds, conversions: conversions)
        var audio = ChapterListAudio()
        if kinds.contains(.audio), case .audio(let conversion)? = conversions[.audio] { audio.conversion = conversion }
        var currentBook: UUID?
        // One token for the whole export, so a conversion has one to check
        // even when the caller passed none.
        let token = cancellation ?? BookExportCancellation()
        // One questioner for the whole export, so that "every such chapter"
        // holds for all its books and for no other export.
        let questioner = askAboutDeepChapters.map { ExportDeepChapterQuestioner(ask: $0) }
        // How many text files are still to be walked after each file, which a
        // question uses to say whether more such chapters may follow.
        let textFilesAfter = Self.textFileCounts(after: files)
        for (number, planned) in files.enumerated() {
            // What the walk of a text conversion tells, as this file's progress.
            let chapterReached = chapters.map { Self.chapterReport(ofFile: number, of: files.count, to: $0) }
            if token.isCancelled {
                outcome.wasCancelled = true
                break
            }
            // Offers are planned one book at a time. A second book may
            // have exactly the same track names as the first.
            if kinds.contains(.audio), kinds.contains(.headings), currentBook != planned.book.id {
                currentBook = planned.book.id
                audio.files = [:]
            }
            write(
                planned,
                access: access,
                cancellation: token,
                speech: speech,
                delivery: delivery,
                memoryGuard: memoryGuard,
                deepChapters: questioner?.decider(for: planned.book, filesAfter: textFilesAfter[number]),
                chapterReached: chapterReached,
                audio: &audio,
                audioReached: { chapters?(BookExportProgress(done: number, total: files.count, audio: $0)) },
                into: &outcome
            )
            // A Stop pressed during this file ended it, and the export too.
            if outcome.wasCancelled { break }
            progress?(number + 1, files.count)
        }
        logOutcome(outcome, offers: offers)
        return outcome
    }

    /// A walk's chapter report that tells `report` how far the export of
    /// `total` files is while file number `done` is walked (DR23).
    private static func chapterReport(
        ofFile done: Int, of total: Int, to report: @escaping @Sendable (BookExportProgress) -> Void
    ) -> ExportChapterReport {
        { chaptersDone, chapters in
            let chapter = BookExportChapter(done: chaptersDone, total: chapters)
            report(BookExportProgress(done: done, total: total, chapter: chapter))
        }
    }

    /// For each of `files`, how many files after it are text conversions,
    /// which walk content.md (and so may meet a chapter nested too deeply).
    static func textFileCounts(after files: [PlannedFile]) -> [Int] {
        var counts = [Int](repeating: 0, count: files.count)
        var following = 0
        for index in files.indices.reversed() {
            counts[index] = following
            if case .converted(_, _, .text) = files[index].file.source {
                following += 1
            }
        }
        return counts
    }

    /// Writes one planned file, recording in `outcome` that it was written,
    /// that its book is in the cloud, or why it failed. A Stop pressed while a
    /// file is written (`CancellationError`) sets `outcome.wasCancelled`: the
    /// file is then neither exported nor a failure. Whatever fails, nothing is
    /// removed from the folder chosen: the file is made in a scratch folder
    /// and only moved in whole. `speech` is what a speech conversion runs
    /// with (`export`); `delivery` is how the file is made and put in place
    /// (`BookExportDelivery`); `memoryGuard` is asked before a text
    /// conversion (`BookExportMemoryGuard`); `deepChapters` decides what a
    /// text conversion does with a chapter nested too deeply (nil refuses it).
    /// A file written without some of its book's pictures is written all the
    /// same, and `outcome.pictureLosses` names them. `audio` is how the books'
    /// audio is converted in the same export, nil when it isn't, which a list
    /// of headings names its files by; `audioReached` hears how much of an
    /// audio file is converted, from 0 to 1 (FMT30).
    private static func write(
        _ planned: PlannedFile,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation,
        speech: SpeechExportContext,
        delivery: BookExportDelivery,
        memoryGuard: BookExportMemoryGuard?,
        deepChapters: ExportDeepChapterDecider?,
        chapterReached: ExportChapterReport?,
        audio: inout ChapterListAudio,
        audioReached: @escaping @Sendable (Double) -> Void,
        into outcome: inout BookExportOutcome
    ) {
        let source = planned.file.source.url
        guard access.itemInCloud(source) == nil else {
            outcome.noteInCloud(planned.book)
            return
        }
        // Every file is made at a scratch URL and moved to the target, which
        // is refused if a file is there by then (`writeThroughScratchFile`),
        // so a failure or Stop leaves nothing in the folder chosen and the
        // export never removes anything from it.
        var missingPictures: BookExportPictureLoss?
        var missingChapters: BookExportChapterLoss?
        var wrotePlainChapter = false
        do {
            switch planned.file.source {
            case .copy(let url):
                // A file, or a folder such as an RTFD package.
                try writeThroughScratchFile(to: planned.target, cancellation: cancellation, delivery: delivery) { scratch in
                    try access.read(url) {
                        if let track = planned.file.audioTrack {
                            try track.copy(at: url, to: scratch)
                        } else {
                            try FileManager.default.copyItem(at: url, to: scratch)
                        }
                    }
                }
            case .readingText(let markdown, let tables):
                // The plain text is made of the whole of content.md in memory, as a conversion's walk is.
                try memoryGuard?(plainTextGuardID, planned.file.byteCount)
                try writeThroughScratchFile(to: planned.target, cancellation: cancellation, delivery: delivery) { scratch in
                    let bytes = try access.read(markdown) { try Data(contentsOf: markdown) }
                    // Plain Text keeps overly deep chapters without asking.
                    let content = try readingContent(fromMarkdown: bytes, at: markdown, title: planned.book.title, tables: tables) {
                        wrotePlainChapter = true
                    }
                    let text = plainText(of: content.chapters)
                    try Data(text.utf8).write(to: scratch, options: .withoutOverwriting)
                }
            case .spoken:
                // A placeholder only a speech conversion plans (`spokenFiles`),
                // which has no bytes of its own: should one ever be planned as
                // it is, it fails alone, named with the reason, and the
                // export goes on.
                throw CocoaError(.featureUnsupported)
            case .converted(let url, let book, .audio(let conversion)):
                missingChapters = try writeConvertedAudio(
                    url,
                    book: book,
                    by: conversion,
                    single: planned.file.audioTrack,
                    to: planned.target,
                    access: access,
                    cancellation: cancellation,
                    environment: speech.environment,
                    delivery: delivery,
                    progress: audioReached
                )
            case .converted(let url, let book, let conversion):
                let pictures = conversion.keepsPictures
                    ? planned.pictureSource.map { BookExportPictures(of: $0, access: access, cancellation: cancellation) }
                    : nil
                // Notice the walk's decision, including an earlier answer
                // for every such chapter. A later cancellation or a failed
                // delivery must not put this file in the finish sentence.
                let asWritten = OSAllocatedUnfairLock(initialState: false)
                let deciding = deepChapters.map { decide -> ExportDeepChapterDecider in
                    { chapter in
                        let answer = decide(chapter)
                        if answer == .writeAsWritten { asWritten.withLock { $0 = true } }
                        return answer
                    }
                }
                missingChapters = try writeConverted(
                    url,
                    book: book,
                    pictures: pictures,
                    by: conversion,
                    to: planned.target,
                    access: access,
                    cancellation: cancellation,
                    speech: speech,
                    delivery: delivery,
                    memoryGuard: memoryGuard,
                    textBytes: planned.file.byteCount,
                    deepChapters: deciding,
                    chapterReached: chapterReached,
                    accompanyingTracks: planned.accompanyingTracks,
                    audio: audio
                )
                missingPictures = pictures?.loss(in: planned.target)
                wrotePlainChapter = asWritten.withLock { $0 }
            }
            outcome.exported.append(planned.target)
            if wrotePlainChapter, !outcome.booksWithPlainChapters.contains(where: { $0.id == planned.book.id }) {
                outcome.booksWithPlainChapters.append(planned.book)
            }
            if let reference = planned.audioReference { audio.record(reference, at: planned.target) }
            if let missingPictures { outcome.pictureLosses.append(missingPictures) }
            if let missingChapters { outcome.chapterLosses.append(missingChapters) }
        } catch is CancellationError {
            // Stop: nothing of this file is left, and it is not a failure.
            outcome.wasCancelled = true
        } catch where DatalessFiles.isDownloadRefusal(error) || error as? AudioEditError == .audioInCloud {
            outcome.noteInCloud(planned.book)
        } catch {
            outcome.failures.append(BookExportFailure(name: planned.target.lastPathComponent, error: error))
        }
    }

    /// Makes the folder that holds `target`, and any above it that are
    /// missing: the Mac's delivery does so (`BookExportDelivery.moving`), and the iPhone's makes it under its
    /// file coordinator.
    static func makeFolder(of target: URL) throws {
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    /// Writes the file at `source`, converted by `conversion` for `book`, to
    /// `target`: its bytes are read as the reading text's are (a file in the
    /// cloud is not downloaded), then made into a scratch file that
    /// `writeThroughScratchFile` moves to `target` once whole. A text
    /// conversion walks them into a document and writes it with its writer;
    /// a speech conversion (FMT43) has `SpeechExportJob` speak them, as its
    /// request asks, through `speech`, and encode them into the scratch file;
    /// a transcript's captions (FMT23) are made of the transcript its bytes
    /// hold instead of a walk (`Transcript.exportable(from:)`).
    /// Stop is checked after the read, all through the walk and the writing
    /// or the speaking and the encoding, and once more before the move.
    /// A text conversion's walk takes `deepChapters` (FR24): what to do with a
    /// chapter nested too deeply, which is to refuse it when nil; and
    /// `pictures` (DR22), which finds the book's pictures for a conversion that
    /// keeps them. `delivery` is how the scratch file is put in place
    /// (`BookExportDelivery`).
    /// An audiobook's audio is `writeConvertedAudio`'s; `audio` says how the
    /// same export converts it, for a list of its headings (FMT30).
    /// `memoryGuard` is asked, with the conversion's writer and `textBytes`, the size of the text the
    /// source holds, before a text conversion reads the source at all.
    /// - Throws: `CancellationError` when stopped, or when `deepChapters` says
    ///   to cancel the export; the walk's or the
    ///   writer's error, or the speech export's (a refusal, such as a
    ///   Personal Voice, or a chapter that could not be spoken or encoded);
    ///   `TranscriptExportError.unusable` for a transcript that can't be
    ///   read; and the move's, which fails rather than replace a file that
    ///   appeared since the plan.
    private static func writeConverted(
        _ source: URL,
        book: ExportBookDetails,
        pictures: BookExportPictures?,
        by conversion: BookExportConversion,
        to target: URL,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation,
        speech: SpeechExportContext,
        delivery: BookExportDelivery,
        memoryGuard: BookExportMemoryGuard?,
        textBytes: Int64,
        deepChapters: ExportDeepChapterDecider?,
        chapterReached: ExportChapterReport?,
        accompanyingTracks: AudioExportSource?,
        audio: ChapterListAudio
    ) throws -> BookExportChapterLoss? {
        // A chapter list is made from the book's audio and its record, never
        // from the audio's bytes, which are not read whole.
        if case .chapterList(let format, let listSource) = conversion {
            let stem = fileNameStem(for: book.title)
            var entries = try chapterListEntries(
                of: listSource, ofAudioAt: source, stem: stem, access: access, matching: accompanyingTracks
            )
            if let conversion = audio.conversion {
                entries = try Self.entries(
                    entries, in: conversion, tracks: accompanyingTracks, stem: stem, access: access, cancellation: cancellation
                )
            }
            if format == .cueSheet { entries = try audio.named(entries, beside: target) }
            try cancellation.checkCancelled()
            let bytes = try format.fileBytes(of: entries, book: book)
            try writeThroughScratchFile(to: target, cancellation: cancellation, delivery: delivery) { scratch in
                try bytes.write(to: scratch, options: .withoutOverwriting)
            }
            return nil
        }
        // A text conversion holds the whole text, its document, and the file
        // it makes in memory at once, and captions the whole transcript and
        // its cues: asked before any of it is read.
        switch conversion {
        case .text(let text):
            try memoryGuard?(text.writerID, textBytes)
        case .timedText:
            try memoryGuard?(captionsGuardID, textBytes)
        case .speech, .chapterList, .audio:
            break
        }
        let bytes = try access.read(source) { try Data(contentsOf: source) }
        try cancellation.checkCancelled()
        var missingChapters: BookExportChapterLoss?
        switch conversion {
        case .text(let text):
            let document = try document(
                from: bytes, at: source, book: book, text: text, pictures: pictures, access: access,
                cancellation: cancellation, deepChapters: deepChapters, chapterReached: chapterReached
            )
            try writeThroughScratchFile(to: target, cancellation: cancellation, delivery: delivery) { scratch in
                try text.write(document, to: scratch, cancellation: cancellation)
            }
        case .speech(var request):
            // Keep the title and artist chosen in the dialog and carry
            // the rest of the publication with them. The job checks for
            // room where it writes: the scratch folder, which
            // `makeScratchFolder` keeps on the target's volume whenever the
            // system makes one there. The file is moved in as the job's last
            // step, so a move that fails, say to a name taken during the hours
            // the book was spoken, leaves every spoken chapter kept.
            request.publication = book
            try withScratchFile(for: target, cancellation: cancellation, delivery: delivery, writerCleansUp: true) { scratch, deliver in
                missingChapters = try SpeechExportJob.run(
                    request,
                    markdown: bytes,
                    source: source,
                    to: scratch,
                    context: speech,
                    cancellation: cancellation,
                    delivery: (target.deletingLastPathComponent(), delivery.copies),
                    deliver: deliver
                )
            }
        case .timedText(let format):
            let transcript = try Transcript.exportable(from: bytes)
            try cancellation.checkCancelled()
            try writeThroughScratchFile(to: target, cancellation: cancellation, delivery: delivery) { scratch in
                try format.fileBytes(of: transcript.bookTimelineCues).write(to: scratch, options: .withoutOverwriting)
            }
        case .chapterList, .audio:
            // Written above, from the audio and the index, and by `writeConvertedAudio`.
            break
        }
        return missingChapters
    }

    /// Walk exactly the same pictures for the notice and the writer.
    /// Only the writer asks the listener about a deeply nested chapter.
    private static func document(
        from bytes: Data, at source: URL, book: ExportBookDetails, text: TextExportConversion,
        pictures: BookExportPictures?, access: MaintenanceFileAccess, cancellation: BookExportCancellation,
        deepChapters: ExportDeepChapterDecider?, chapterReached: ExportChapterReport? = nil
    ) throws -> ExportDocument {
        try cancellation.checkCancelled()
        let input = text.walkOptions.showsTranscriptTimes ? timedTranscriptBytes(bytes, at: source, access: access) : bytes
        return try ExportDocumentWalker.document(
            fromContentBytes: pictures?.namingPictures(in: input) ?? input, at: source, book: book, options: text.walkOptions,
            pictures: pictures?.picture(at:), deepChapters: deepChapters, cancellation: cancellation, chapterReached: chapterReached
        )
    }

    /// Makes `target` whole or not at all: `write` makes the file (or folder,
    /// such as an RTFD package) at a scratch URL of the target's name in a new
    /// scratch folder, and once Stop has not been pressed it is moved to
    /// `target` by `moveExclusively`, which fails rather than replace a file
    /// that appeared since the plan, atomically on one volume and by
    /// exclusive creation across volumes. The folder of `target` is made only
    /// then, so a stopped export leaves none. Copies and text conversions
    /// use this wrapper. A speech job calls `withScratchFile` directly so
    /// its chapters stay kept until delivery succeeds.
    static func writeThroughScratchFile(
        to target: URL,
        cancellation: BookExportCancellation,
        delivery: BookExportDelivery,
        write: (_ scratch: URL) throws -> Void
    ) throws {
        try withScratchFile(for: target, cancellation: cancellation, delivery: delivery) { scratch, deliver in
            try write(scratch)
            try deliver()
        }
    }

    /// Gives the writer a new folder for its file and a way to deliver it
    /// once it is whole. A long job can outlive the folder. If another
    /// takes its name, neither deliver its contents nor remove it.
    /// With `writerCleansUp`, the writer removes its own file and this
    /// wrapper removes the folder only if it is empty.
    private static func withScratchFile(
        for target: URL,
        cancellation: BookExportCancellation,
        delivery: BookExportDelivery,
        writerCleansUp: Bool = false,
        _ body: (_ scratch: URL, _ deliver: () throws -> Void) throws -> Void
    ) throws {
        let scratchFolder = try delivery.makeScratchFolder(target)
        guard let made = ItemIdentity(ofItemAt: scratchFolder) else { throw POSIXError(errno: errno) }
        defer {
            if writerCleansUp {
                // A speech writer removes only its own file. Anything
                // left in the folder may have arrived while it spoke.
                if ItemIdentity(ofItemAt: scratchFolder) == made {
                    FolderContents.removeIfEmpty(scratchFolder)
                }
            } else {
                removeItem(at: scratchFolder, ifStill: made)
            }
        }
        let scratch = scratchFolder.appendingPathComponent(target.lastPathComponent)
        try body(scratch) {
            try cancellation.checkCancelled()
            try verifyIdentity(at: scratchFolder, made: made)
            try delivery.deliver(scratch, target, cancellation)
        }
    }

    /// Moves `source` (a file, or a folder such as an RTFD package) to
    /// `target`, which must not exist: if anything is there, even something
    /// that appeared an instant ago, it throws `CocoaError.fileWriteFileExists`
    /// and leaves both as they are. `FileManager.moveItem` checks and then
    /// renames, so a file made between the two is replaced (a reviewer's race
    /// replaced 2,995 of 3,000); this renames with `RENAME_EXCL`, which the
    /// file system makes atomic.
    ///
    /// Where that cannot be done (`EXDEV`: the scratch folder is on another
    /// volume than `target`; `ENOTSUP` and `EINVAL`: a volume without
    /// exclusive rename) the source is copied with exclusive creation and
    /// then removed; a copy that fails removes only the item it created
    /// itself, and only while that item is still the one at `target`
    /// (`copyExclusively`).
    ///
    /// `rename` stands for `renamex_np(RENAME_EXCL)` and returns 0, or -1
    /// with `errno` set; it exists only so a test can make it report
    /// `EXDEV` and so check the copy on one volume.
    static func moveExclusively(
        _ source: URL,
        to target: URL,
        rename: (_ source: URL, _ target: URL) -> Int32 = { SavedFile.renameWithoutReplacing($0.path, $1.path) }
    ) throws {
        let original = ItemIdentity(ofItemAt: source)
        guard rename(source, target) != 0 else { return }
        // Read at once: anything that follows may change errno.
        let code = errno
        switch code {
        case EEXIST:
            throw targetExistsError(target)
        case EXDEV, ENOTSUP, EINVAL:
            // A file that takes the source name during the rename or
            // the copy belongs to someone else. Check inside the copy
            // so its own cleanup also runs if that happens.
            try copyExclusively(source, to: target) { from, _, copy in
                try verifyIdentity(at: from, made: original)
                try copy()
                try verifyIdentity(at: from, made: original)
            }
            if let original, ItemIdentity(ofItemAt: source) == original {
                try FileManager.default.removeItem(at: source)
            }
        default:
            throw POSIXError(errno: code)
        }
    }

    /// Run the copy between any checks needed for the source and target.
    typealias CopyContents = (_ source: URL, _ target: URL, _ copy: () throws -> Void) throws -> Void

    /// Copies `source`, a file or a folder with all it holds, to `target`.
    ///
    /// The copy first creates `target` itself, exclusively: an empty file
    /// (`O_CREAT | O_EXCL`) or an empty folder (`mkdir`), so that if anything
    /// is there, even something that appeared an instant ago, nothing is
    /// written and it throws `CocoaError.fileWriteFileExists`. It notes the
    /// identity of the item it created (`ItemIdentity`: its volume and file
    /// number) the moment it exists, then copies into it (`copyContents`).
    /// Before reporting success or letting a move remove its source, it
    /// checks that this copy still holds the name.
    ///
    /// When the copy then fails, the item at `target` is removed only while
    /// it is still the one this copy created: another app's file that took
    /// its place meanwhile is never removed. (The copy used to let `copyfile`
    /// create `target` and, on any failure but "already exists", remove
    /// whatever was at `target`, which could be another app's file that had
    /// landed there before the copy got as far as making its own: the export
    /// team's follow-up of October 19, a data-loss item in the October 30
    /// triage.)
    ///
    /// `copyContents` surrounds the actual copy so a move can check its
    /// source on both sides of it, and a test can take a name or fail the
    /// copy after `target` is made. `closeFile` stands for `close(2)`, which
    /// can report a write the file system deferred and then failed.
    static func copyExclusively(
        _ source: URL,
        to target: URL,
        copyContents: CopyContents = { _, _, copy in try copy() },
        closeFile: @escaping (_ descriptor: Int32) -> Int32 = { close($0) }
    ) throws {
        guard source.isFolder else {
            _ = try makeFileCopy(from: source, at: target, closeFile: closeFile, copyContents: copyContents)
            return
        }
        // Owning a folder does not mean we own everything that arrives
        // inside it. Record each creation and undo it children first.
        var made = [try makeFolderCopy(source, at: target)]
        do {
            try copyContents(source, target) {
                try copyFolderContents(&made, closeFile: closeFile)
            }
            for item in made {
                try verifyIdentity(at: item.target, made: item.identity)
            }
            // Apply permissions and dates only after filling and checking
            // the whole package, deepest folders first.
            let flags = copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW)
            for folder in made.reversed() where folder.identity.kind == S_IFDIR {
                try verifyIdentity(at: folder.target, made: folder.identity)
                guard copyfile(folder.source.path, folder.target.path, nil, flags) == 0 else { throw POSIXError(errno: errno) }
            }
        } catch {
            for item in made.reversed() where ItemIdentity(ofItemAt: item.target) == item.identity {
                if item.identity.kind == S_IFDIR {
                    FolderContents.removeIfEmpty(item.target)
                } else {
                    unlink(item.target.path)
                }
            }
            throw error
        }
    }

    /// Create and open in one step. Neither a copy nor a writer may
    /// replace a file that took the name after the export was planned.
    private static func newFileDescriptor(at target: URL) throws -> Int32 {
        let descriptor = open(target.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw creationError(errno, target: target) }
        return descriptor
    }

    /// An MP3 or FLAC writer keeps the file open until it can fill in the
    /// tags. A name may change hands while a long book is being spoken.
    /// Always get the file's stamp from the handle that received the bytes.
    final class TaggedFile {
        let handle: FileHandle
        private let url: URL
        private var closed = false

        /// Leave the handle immediately after the tags for the first packet.
        init(at url: URL, header: Data) throws {
            self.url = url
            handle = FileHandle(fileDescriptor: try newFileDescriptor(at: url), closeOnDealloc: true)
            try handle.write(contentsOf: header)
        }

        /// A writer stopped partway owns only its own unfinished file.
        deinit {
            guard !closed else { return }
            let made = ItemIdentity(ofDescriptor: handle.fileDescriptor)
            try? handle.close()
            removeItem(at: url, ifStill: made)
        }

        /// The handle can have received every packet even after its file
        /// was moved away. Refuse a different file in its place.
        func finish() throws {
            guard !closed else { throw POSIXError(.EBADF) }
            let made = ItemIdentity(ofDescriptor: handle.fileDescriptor)
            closed = true
            do {
                try handle.close()
                try verifyIdentity(at: url, made: made)
            } catch {
                removeItem(at: url, ifStill: made)
                throw error
            }
        }
    }

    /// Make an exclusive file, returning the open file's identity for
    /// cleanup if a later part of the same package fails.
    private static func makeFileCopy(
        from source: URL,
        at target: URL,
        closeFile: (_ descriptor: Int32) -> Int32,
        copyContents: CopyContents
    ) throws -> ItemIdentity {
        let descriptor = try newFileDescriptor(at: target)
        // The descriptor names the file this copy created, whatever later
        // happens to the name `target`.
        var made = ItemIdentity(ofDescriptor: descriptor)
        do {
            try copyContents(source, target) {
                // Take the file's stamp even after a short write.
                // A later save through this same file must survive cleanup.
                defer { made = ItemIdentity(ofDescriptor: descriptor) }
                try copyFileContents(source, into: descriptor)
            }
        } catch {
            _ = closeFile(descriptor)
            removeItem(at: target, ifStill: made)
            throw error
        }
        // A close that fails can mean the copy never fully reached the disk:
        // the copy failed, and what it made goes.
        guard closeFile(descriptor) == 0 else {
            let code = errno
            removeItem(at: target, ifStill: made)
            throw POSIXError(errno: code)
        }
        return try verifyIdentity(at: target, made: made)
    }

    /// Writing to a descriptor can succeed even after another program moves
    /// the file away or takes its name. The same can happen to a folder.
    @discardableResult
    static func verifyIdentity(at target: URL, made: ItemIdentity?) throws -> ItemIdentity {
        guard let found = ItemIdentity(ofItemAt: target) else { throw POSIXError(errno: errno) }
        guard let made else { throw POSIXError(.EIO) }
        guard found == made else { throw targetExistsError(target) }
        return made
    }

    /// Copies the file at `source`, its bytes and its attributes (extended
    /// attributes, access control list, permissions, and dates:
    /// `COPYFILE_ALL`), into the open file `targetDescriptor`.
    /// - Throws: the system's error, as a `POSIXError`.
    private static func copyFileContents(_ source: URL, into targetDescriptor: Int32) throws {
        let sourceDescriptor = open(source.path, O_RDONLY | O_CLOEXEC)
        guard sourceDescriptor >= 0 else { throw POSIXError(errno: errno) }
        defer { close(sourceDescriptor) }
        guard fcopyfile(sourceDescriptor, targetDescriptor, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 else {
            throw POSIXError(errno: errno)
        }
    }

    /// One item created in a package, including the package folder itself.
    private typealias CopiedItem = (source: URL, target: URL, identity: ItemIdentity)

    /// A new folder only this copy may fill. Keep it writable until every
    /// file inside has reached disk.
    private static func makeFolderCopy(_ source: URL, at target: URL) throws -> CopiedItem {
        guard mkdir(target.path, S_IRWXU) == 0 else { throw creationError(errno, target: target) }
        guard let made = ItemIdentity(ofItemAt: target) else { throw POSIXError(errno: errno) }
        guard made.kind == S_IFDIR else { throw targetExistsError(target) }
        return (source, target, made)
    }

    /// Walk the folders we create, including hidden items. A recursive
    /// copyfile cannot tell us which children it made before it failed.
    /// Copy links as links, without following one outside the package.
    private static func copyFolderContents(_ made: inout [CopiedItem], closeFile: (Int32) -> Int32) throws {
        let manager = FileManager.default
        var next = 0
        while next < made.count {
            let folder = made[next]
            next += 1
            guard folder.identity.kind == S_IFDIR else { continue }
            try verifyIdentity(at: folder.target, made: folder.identity)
            for name in try manager.contentsOfDirectory(atPath: folder.source.path) {
                let from = folder.source.appendingPathComponent(name)
                let to = folder.target.appendingPathComponent(name)
                guard let original = ItemIdentity(ofItemAt: from) else { throw POSIXError(errno: errno) }
                switch original.kind {
                case S_IFDIR:
                    made.append(try makeFolderCopy(from, at: to))
                case S_IFREG:
                    let id = try makeFileCopy(from: from, at: to, closeFile: closeFile) { _, _, copy in try copy() }
                    made.append((from, to, id))
                case S_IFLNK:
                    let link = try manager.destinationOfSymbolicLink(atPath: from.path)
                    try manager.createSymbolicLink(atPath: to.path, withDestinationPath: link)
                    guard let id = ItemIdentity(ofItemAt: to) else { throw POSIXError(errno: errno) }
                    made.append((from, to, id))
                default:
                    throw POSIXError(.ENOTSUP)
                }
            }
        }
    }

    /// What identifies the item this copy made and distinguishes it
    /// from a later save, even an edit to the same file in place.
    struct ItemIdentity: Equatable {
        /// The volume and file number, even when the item is a link.
        let file: FileIdentity
        /// The item itself, so cleanup never follows a link or removes a
        /// nonempty folder.
        let kind: mode_t
        /// The length and status-change time catch an in-place save that
        /// keeps the file number and can even restore the modification date.
        /// A folder changes as we fill it, so check only its identity.
        let stamp: FileStamp?
        private let statusChange: Int64?

        /// Use the same fields for an open file and the item at its name.
        private init(_ info: stat) {
            file = FileIdentity(info)
            kind = info.st_mode & S_IFMT
            if kind == S_IFREG {
                stamp = FileStamp(
                    byteCount: Int64(info.st_size),
                    modificationTimeNanoseconds: FileStamp.nanoseconds(since1970: info.st_mtimespec)
                )
                statusChange = FileStamp.nanoseconds(since1970: info.st_ctimespec)
            } else {
                stamp = nil
                statusChange = nil
            }
        }

        /// The identity of what is at `url` now, itself, not what a symbolic
        /// link there points to (`lstat`); nil when nothing is there.
        init?(ofItemAt url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            self.init(info)
        }

        /// The identity of the open file `descriptor`; nil when the system
        /// cannot say.
        init?(ofDescriptor descriptor: Int32) {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { return nil }
            self.init(info)
        }
    }

    /// Removes the item at `target`, a file or a folder with all it holds,
    /// only while it is still the item `made` names. Nothing is removed when
    /// `made` is unknown, or when another item has taken its place.
    static func removeItem(at target: URL, ifStill made: ItemIdentity?) {
        guard let made, ItemIdentity(ofItemAt: target) == made else { return }
        try? FileManager.default.removeItem(at: target)
    }

    /// Even a dangling link occupies a name. Check before discarding
    /// earlier work, then still create the file exclusively at write time.
    static func requireUnusedName(at target: URL) throws {
        guard ItemIdentity(ofItemAt: target) == nil else { throw targetExistsError(target) }
    }

    /// The error of a failed exclusive creation at `target`, whose `errno`
    /// was `code`: the name is taken (`EEXIST`), or the system's error.
    private static func creationError(_ code: Int32, target: URL) -> Error {
        code == EEXIST ? targetExistsError(target) : POSIXError(errno: code)
    }

    /// The error for a move or copy onto a name that is taken.
    private static func targetExistsError(_ target: URL) -> CocoaError {
        CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path, NSURLErrorKey: target])
    }

    /// A new, empty scratch folder: one the system keeps on the volume of the
    /// nearest folder above `target` that exists, so that the move is a
    /// rename, or, when the system makes none, a new folder in the temporary
    /// directory (`makeTemporaryScratchFolder()`). The Mac's way
    /// (`BookExportDelivery.moving`).
    static func makeScratchFolder(near target: URL) throws -> URL {
        // The target's folder may not exist yet: its first folder that does.
        var existing = target.deletingLastPathComponent()
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            existing = existing.deletingLastPathComponent()
        }
        if let replacement = try? FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: existing,
            create: true
        ) {
            return replacement
        }
        return try makeTemporaryScratchFolder()
    }

    /// A new, empty folder "TextMouth Export <UUID>" in the temporary
    /// directory, which is inside the app's own container on the iPhone: the
    /// iPhone's scratch folder (`BookExportDelivery.coordinatedCopy`), which
    /// asks the system for no item-replacement folder near the target, since
    /// one might be made in a file provider's folder and sync a half-made
    /// file.
    static func makeTemporaryScratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(BookExportDelivery.scratchFolderPrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// Records in the debug log how an export ended: one line saying how
    /// many items were written, one for each failure, naming the book, and one
    /// for each file written without some of its book's pictures.
    private static func logOutcome(_ outcome: BookExportOutcome, offers: [BookExportOffer]) {
        DiagnosticLog.event(
            .storage,
            "BOOK_EXPORT: exported \(outcome.exported.count) of the items chosen from \(offers.count) book(s) "
                + "to \(DiagnosticLog.loggablePath(outcome.destination)); \(outcome.failures.count) failed, "
                + "\(outcome.booksInCloud.count) book(s) in the cloud\(outcome.wasCancelled ? ", cancelled" : "")"
        )
        for failure in outcome.failures {
            DiagnosticLog.event(.storage, "BOOK_EXPORT_FAILED: \(failure.name): \(failure.logReason)")
        }
        for loss in outcome.pictureLosses {
            DiagnosticLog.event(.storage, "BOOK_EXPORT_PICTURES: \(loss.fileName): \(loss.logDescription)")
        }
        for loss in outcome.chapterLosses {
            DiagnosticLog.event(.storage, "BOOK_EXPORT_CHAPTERS: \(loss.fileName): \(loss.kept) of \(loss.total) written")
        }
    }

    // MARK: Reading Text

    /// The reading text of the book `title` whose text cache holds `bytes`,
    /// read from `url`, and which records `tables` as the reading of its
    /// tables: its chapters and headings as the reader parses them,
    /// a book without chapter markers being one chapter named after the
    /// book. The plain text export reads the book through it, and so does a
    /// speech export (FMT43), so that it speaks the reader's text and finds
    /// the headings the reader shows. `keptRaw` reports a chapter kept
    /// as written, once per text.
    /// - Throws: the error reading content.md as text throws, for bytes
    ///   that are not UTF-8.
    static func readingContent(
        fromMarkdown bytes: Data, at url: URL, title: String, tables: TableReading?, keptRaw: () -> Void = {}
    ) throws -> DocumentContent {
        let markdown = try MarkdownCacheService.cacheText(from: bytes, at: url, tables: tables)
        return ContentMarkdown.parseMultiChapterMarkdown(markdown, bookTitle: title, bookAuthor: "", keptRaw: keptRaw)
    }

    /// `chapters` as plain text, as TextMouth reads them: each chapter's
    /// text under its title, the chapters apart by two blank lines, ending
    /// with a line break. A chapter that opens with its title on a line
    /// of its own is not given it again. A chapter with no words is left out.
    static func plainText(of chapters: [Chapter]) -> String {
        let blocks = chapters.compactMap { chapter -> String? in
            let text = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            guard !title.isEmpty else { return text }
            if text.hasPrefix(title) {
                // Stop at the first extra word, even on a very long line.
                // A title of "1" still belongs above "10 tickets remain."
                let restOfLine = text.dropFirst(title.count).lazy.prefix(while: { !$0.isNewline })
                if restOfLine.allSatisfy(\.isWhitespace) { return text }
            }
            return "\(title)\n\n\(text)"
        }
        return blocks.isEmpty ? "" : blocks.joined(separator: "\n\n\n") + "\n"
    }

    /// FR27: old books can export times before the next transcription.
    /// Use only a local index fingerprinted against these exact bytes, and
    /// add the comments in memory. Never trigger extraction or a download.
    private static func timedTranscriptBytes(_ bytes: Data, at source: URL, access: MaintenanceFileAccess) -> Data {
        let package = source.deletingLastPathComponent()
        let url = TextMouthPaths.contentIndexPath(in: package)
        guard bytes.range(of: Data(MarkdownTranscriptTime.prefix.utf8)) == nil,
              !access.isInCloud(url),
              let index = try? access.read(url, { try BookInfo.load(from: package).contentIndex }),
              let layer = index.transcript, layer.validationFailure(against: index) == nil,
              layer.textCacheFingerprint.cache.digest == access.hasher.digestOfData(bytes),
              let markdown = ContentMarkdown.exactText(of: bytes) else { return bytes }
        let chapters = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: "", bookAuthor: "").chapters
        guard layer.readingIndex.alignmentFailure(with: chapters) == nil else { return bytes }
        let marked = TranscriptTextBuilder.refreshingTimes(
            in: markdown, chapters: chapters, sentences: layer.chapters.map(\.sentences), audio: index
        )
        return Data(marked.utf8)
    }

    // MARK: Names

    /// The longest name, in UTF-8 bytes, this export gives a book: room
    /// beside it, within the 255 bytes a file name may have, for the words
    /// and extension added after it and a number making it unique.
    static let maximumStemByteCount = 180

    /// The longest name, in UTF-8 bytes and decomposed UTF-16 code units
    /// (`FileNameLength`), this export gives a book's stem (B83): 180 of each,
    /// leaving 75 bytes and 75 units within `FileNameLength.limit` for the
    /// suffix and extension callers add beside it (up to 67 bytes in Thai for
    /// Original Recording plus its extension, or 28 units in French), a track
    /// number ("01 - "), and a unique-name number (" 2").
    static let maximumStemLength = FileNameLength(bytes: maximumStemByteCount, units: maximumStemByteCount)

    /// `title` as the start of an exported file's or folder's name
    /// (`safeFileName(_:fallback:)`), "Untitled" for a title with nothing
    /// left.
    static func fileNameStem(for title: String) -> String {
        safeFileName(title, fallback: BookExportWording.untitled)
    }

    /// `name` made safe as one file or folder name: a slash or colon
    /// becomes a hyphen (Finder shows a colon as a slash), a control
    /// character becomes a space, combining marks past the most a file name
    /// holds in a row (`FileNameLength.mostMarksInARow`, B83) are dropped,
    /// runs of spaces become one, leading dots, which would hide the file,
    /// and white space (any Unicode White_Space, mixed with the dots in any
    /// order) go from the start, white space from the end, and the result is
    /// cut, between whole characters, to `maximumStemLength` (180 UTF-8 bytes
    /// and 180 decomposed UTF-16 code units). `fallback` stands for a name
    /// with nothing left.
    static func safeFileName(_ name: String, fallback: String) -> String {
        var safe = ""
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar == ":" {
                safe.unicodeScalars.append("-")
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                safe.unicodeScalars.append(" ")
            } else {
                safe.unicodeScalars.append(scalar)
            }
        }
        safe = safe.droppingMarksAFileNameRefuses()
        safe = safe.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        // Leading dots and white space go together, in whatever order they
        // come. Finder hides a dot even under an accent, so test the first
        // scalar and drop the whole character. Scan the prefix only once.
        let visible = safe.drop { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first == "." || first.properties.isWhitespace
        }
        let cut = visible.fileNamePrefix(within: maximumStemLength).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? fallback : cut
    }
}

// MARK: - Unique Names

/// The names an export has taken in each folder, so no two files, and
/// no file and anything already there, share a name.
struct UniqueNames {
    /// Whether something is already at a URL.
    let fileExists: (URL) -> Bool
    /// The names taken in each folder, by the folder's path, lowercased:
    /// the Mac's file systems ignore case in names by default.
    private var taken: [String: Set<String>] = [:]

    init(fileExists: @escaping (URL) -> Bool) {
        self.fileExists = fileExists
    }

    /// The first of `name`, "name 2", "name 3", and so on, before any
    /// extension, that is free in `folder`, taken from now on; its URL.
    mutating func claim(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var number = 1
        while true {
            let candidate = number == 1 ? name : Self.numbered(base, pathExtension: ext, number: number)
            let url = folder.appendingPathComponent(candidate)
            let key = candidate.lowercased()
            if !taken[folder.path, default: []].contains(key) && !fileExists(url) {
                taken[folder.path, default: []].insert(key)
                return url
            }
            number += 1
        }
    }

    /// An original file may already take the whole name limit. Fit each
    /// number afresh, keeping the extension and every letter's marks.
    private static func numbered(_ base: String, pathExtension ext: String, number: Int) -> String {
        let ending = ext.isEmpty ? "" : ".\(ext)"
        let suffix = " \(number)" + ending
        let stem = base.fileNamePrefix(within: .limit - FileNameLength(of: suffix))
        if !stem.isEmpty { return stem + suffix }
        // Even an extension that leaves no room for a whole first letter
        // must leave the number, so the next attempt has a different name.
        let digits = String(number)
        return digits + ending.fileNamePrefix(within: .limit - FileNameLength(of: digits))
    }
}
