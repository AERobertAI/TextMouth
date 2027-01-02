import Foundation
import TextMouthBase
import TextMouthParsers

/// What Book Settings shows of a book (FR112): its headings and the rows under
/// each, one list for the Mac and the iPhone, so that both have the same things
/// in the same order.
///
/// A plain value: which rows a book has follows from the book, what was read of
/// its file, and where it lies, and never from a view.
struct BookSettingsLayout: Equatable, Sendable {
    /// The four parts, in the order they stand. One without rows isn't there.
    enum Part: CaseIterable, Hashable, Sendable {
        /// Voice and Speed, or an audiobook's Audio.
        case playback
        /// What the book is: its title, its author, and its file's own fields.
        case details
        /// What only this kind of file has, under the kind's name.
        case kind
        /// The file itself: its format, its dates, and where it is kept.
        case file
    }

    /// One row, by what it shows or sets.
    enum Row: Hashable, Sendable {
        /// Whose settings the rows below change, and the switch that lets the
        /// book keep its own (FR23).
        case ownSettings
        case language, voice, preview
        case slider(PlaybackScopeSlider)
        case headingPause
        case endOfBook
        case saveToGlobal, reset
        /// Why a feed's episode or article can't be edited, and the way out.
        case whyReadOnly
        /// Some details wait for the book's download (FR02).
        case inCloud
        /// A name and its value, to read.
        case fact(BookInfoDetail)
        /// Opens the text fields.
        case editDetails
        /// What the file is read with, and reading it again with another
        /// choice.
        case reread(BookInfoRereadModel.Row)
        /// A web page's Reading, its address, and Reload.
        case web
        /// Narrator or Text, for a recording with its own timed words.
        case narration
        /// A talking book's chapter names: from the speech, or the book's own.
        case chapterNames
        /// How many pictures the book has, once they are counted.
        case pictures
        /// Kept on all devices, and Remove Download.
        case keptOnAllDevices
        /// Whether to keep the reading encrypted alongside the original.
        case sealedText
        /// Opens the book's kept copies, while there are any.
        case keptCopies
    }

    /// One part, with its heading and its rows.
    struct Section: Equatable, Identifiable, Sendable {
        let part: Part
        let heading: String
        let rows: [Row]
        var id: Part { part }
    }

    /// The parts that have rows, in order.
    let sections: [Section]

    /// What Book Settings shows of `book`.
    /// - Parameters:
    ///   - info: What was read of its file, or what the library keeps while the
    ///     file is only in the cloud.
    ///   - feedTitle: The feed it belongs to, for an episode or article there.
    ///   - transcriptLine: Where its transcript came from, once that is read.
    ///   - offersNarration: Whether it can be read by its narrator or as text.
    ///   - liesInAPlace: Whether its feed, a folder around it, or the Reading
    ///     List has a voice, speed, or pitch of its own.
    ///   - syncIsOn: Whether iCloud sync is on.
    ///   - offersChapterNames: Whether its chapters can be named from the
    ///     speech, or its own names put back.
    init(
        of book: Book, info: LibraryBookInfo, feedTitle: String? = nil, transcriptLine: String? = nil,
        offersNarration: Bool = false, liesInAPlace: Bool = false, syncIsOn: Bool = false,
        offersChapterNames: Bool = false
    ) {
        sections = Part.allCases.compactMap { part in
            let rows: [Row] = switch part {
            case .playback: Self.playback(of: PlaybackKind(of: book), liesInAPlace: liesInAPlace)
            case .details: Self.details(of: book, info: info, feedTitle: feedTitle, transcriptLine: transcriptLine)
            case .kind: Self.kind(of: book, offersNarration: offersNarration, offersChapterNames: offersChapterNames)
            case .file: Self.file(of: book, info: info, syncIsOn: syncIsOn)
            }
            return rows.isEmpty ? nil : Section(part: part, heading: BookSettingsWording.heading(of: part, for: book), rows: rows)
        }
    }

    // MARK: - Voice and Speed

    /// How a book of `kind` is read aloud or played. While a place around it
    /// has settings of its own, the switch at the top stands for the reset.
    private static func playback(of kind: PlaybackKind, liesInAPlace: Bool) -> [Row] {
        (liesInAPlace ? [.ownSettings] : [])
            + (kind == .speech ? [.language, .voice, .preview] : [])
            + PlaybackScopeSlider.of(kind).map(Row.slider)
            + [.headingPause, .endOfBook, .saveToGlobal]
            + (liesInAPlace ? [] : [.reset])
    }

    // MARK: - Details

    /// What the book is, and the button that opens its text fields. A feed's
    /// episode or article has none: its details come from the feed (FR11).
    private static func details(of book: Book, info: LibraryBookInfo, feedTitle: String?, transcriptLine: String?) -> [Row] {
        let isReadOnly = book.hasReadOnlyBookInfo
        return (isReadOnly ? [.whyReadOnly] : [])
            + (info.isCloudOnly ? [.inCloud] : [])
            + facts(of: book, info: info, feedTitle: feedTitle, transcriptLine: transcriptLine).map(Row.fact)
            + (isReadOnly ? [] : [.editDetails])
    }

    /// The book's details in the order they are read, each left out while it
    /// has no value.
    private static func facts(
        of book: Book, info: LibraryBookInfo, feedTitle: String?, transcriptLine: String?
    ) -> [BookInfoDetail] {
        typealias Words = MetadataEditorWording
        /// What every book has: who wrote it, the feed it is in, its series,
        /// and its narrator.
        func common(author: BookInfoDetail, _ details: NamedDetails, _ publication: BookPublication) -> [BookInfoDetail] {
            let contributors = details.creditedContributors.map {
                let work = BookDetailsWording.work(of: $0.role)
                return work.isEmpty ? $0.name : SentenceWording.labelled($0.name, work)
            }
            return [
                BookInfoDetail(label: Words.titleField, value: book.title),
                BookInfoDetail(label: author.label, value: Book.displayAuthor(
                    Book.authorCredit(first: author.value, listed: details.authors, full: true)
                )),
                BookInfoDetail(label: BookSettingsWording.feedLabel, value: feedTitle ?? ""),
                BookInfoDetail(label: BookDetailsWording.seriesField, value: details.series),
                BookInfoDetail(label: BookDetailsWording.seriesNumberField, value: details.seriesNumber),
                BookInfoDetail(label: BookDetailsWording.narratorField, value: details.narrator),
                BookInfoDetail(label: BookDetailsWording.translator, value: CountWording.list(details.translators ?? [])),
                BookInfoDetail(label: Words.publisherField, value: publication.publisher),
                BookInfoDetail(label: Words.publicationDateField, value: publication.publicationDate.interfaceDate),
                BookInfoDetail(label: BookDetailsWording.description, value: details.bookDescription ?? ""),
                BookInfoDetail(label: Words.languageRow, value: publication.language),
                BookInfoDetail(label: Words.isbnRow, value: publication.isbn),
                BookInfoDetail(label: BookDetailsWording.subject, value: CountWording.list(details.subjects ?? [])),
                BookInfoDetail(label: BookDetailsWording.editor, value: CountWording.list(details.editors ?? [])),
                BookInfoDetail(label: BookDetailsWording.contributor, value: CountWording.list(contributors)),
            ]
        }
        // A sheet may still hold the plain file's metadata just as its
        // protected replacement arrives. Use only the two public names.
        if book.isProtectedForDisplay {
            return [
                BookInfoDetail(label: Words.titleField, value: book.title),
                BookInfoDetail(label: Words.authorField, value: Book.displayAuthor(book.author)),
            ].filter { !$0.value.isEmpty }
        }
        let facts: [BookInfoDetail] = switch info {
        case .epub(let metadata, _):
            common(author: .init(label: Words.authorField, value: metadata.author), metadata.details, metadata.publication) + [
                BookInfoDetail(label: Words.identifierRow, value: metadata.identifier),
                BookInfoDetail(label: Words.epubVersionRow, value: metadata.epubVersion),
            ]
        case .audio(let metadata, _):
            common(author: .init(label: Words.artistField, value: metadata.artist), metadata.details, metadata.publication) + [
                BookInfoDetail(label: Words.albumField, value: metadata.album),
                BookInfoDetail(label: Words.genreField, value: metadata.genre),
                // Many audio files hold a whole date there.
                BookInfoDetail(label: Words.yearField, value: metadata.year.interfaceDate),
                duration(of: book, read: metadata.duration),
                BookInfoDetail(label: TranscriptionWording.bookInfoLabel, value: transcriptLine ?? ""),
            ]
        case .simple:
            common(author: .init(label: Words.authorField, value: book.author), book.namedDetails, book.publication)
        }
        return facts.filter { !$0.value.isEmpty }
    }

    /// A recording's length: the one the library measured, shown as the clock
    /// shows it and spoken in words, or else `read`, the one its tags gave.
    private static func duration(of book: Book, read: String) -> BookInfoDetail {
        let label = MetadataEditorWording.durationRow
        guard let measured = book.audioDuration, measured.isFinite, measured > 0 else {
            return BookInfoDetail(label: label, value: read)
        }
        return BookInfoDetail(label: label, value: TimeFormatting.format(measured), spokenValue: TimeFormatting.spoken(measured))
    }

    // MARK: - The Kind of File

    /// What only some kinds of file have. A feed's item keeps the name of its
    /// braille code, and nothing that would read it again: the feed downloads
    /// it afresh.
    private static func kind(of book: Book, offersNarration: Bool, offersChapterNames: Bool) -> [Row] {
        let rereads = BookInfoRereadModel.rows(for: book).map(Row.reread)
        guard !book.hasReadOnlyBookInfo else { return rereads }
        return rereads + (BookWebRows.hasRows(for: book) ? [.web] : []) + (offersNarration ? [.narration] : [])
            + (offersChapterNames ? [.chapterNames] : [])
    }

    // MARK: - The File

    /// The file's format, its dates, its length, and where it is kept.
    private static func file(of book: Book, info: LibraryBookInfo, syncIsOn: Bool) -> [Row] {
        var format = book.originalReadingFormat.displayName
        let protected = book.isProtectedForDisplay
        // A recording's own kind of file says more than "Audio".
        if case .audio(let metadata, _) = info, !metadata.fileFormat.isEmpty { format = metadata.fileFormat }
        var facts = [
            BookInfoDetail(label: MetadataEditorWording.formatRow, value: format),
            BookInfoDetail(label: LibrarySheetWording.addedRow, value: FeedWording.itemDate(book.dateAdded)),
        ]
        if let lastOpened = book.lastOpened {
            facts.append(BookInfoDetail(label: LibrarySheetWording.lastOpenedRow, value: FeedWording.itemDate(lastOpened)))
        }
        if let words = book.totalWordCount {
            facts.append(BookInfoDetail(label: LibrarySheetWording.wordCountRow, value: words.interfaceFormatted()))
        }
        return facts.map(Row.fact)
            + (!protected && BookPictureCount.formats.contains(book.format) ? [.pictures] : [])
            + (protected && !info.isCloudOnly ? [.sealedText] : [])
            + (syncIsOn && book.belongsToSharedLibrary && !book.hasReadOnlyBookInfo ? [.keptOnAllDevices] : [])
            + (protected ? [] : [.keptCopies])
    }
}

extension Book {
    /// Whether Book Settings shows this book's details without Edit Details…
    /// (FR11, branch C; the user's answer to late question 4): while it is an
    /// episode or article in its feed, whose details come from the feed.
    var hasReadOnlyBookInfo: Bool {
        isFeedItem
    }
}

extension LibraryViewModel {
    /// The title of the feed `book` belongs to while it is an episode or
    /// article in its feed (FR11), as Speak Info and Book Settings name it, its
    /// feed subscribed or not (FR11, branch D); nil for a book of the
    /// library's own, or once its feed's record is gone.
    func feedTitle(of book: Book) -> String? {
        book.feedLink.flatMap { feeds.store.record(of: $0.feedID)?.feed.title }
    }
}

/// One labelled detail of a book: what it is, its value as shown, and, where
/// VoiceOver should say it otherwise, as spoken. VoiceOver reads each as one
/// element: "Title, Ep. 368".
struct BookInfoDetail: Hashable, Sendable {
    /// What the detail is: "Title".
    let label: String
    /// The value as shown: "1:04:00".
    let value: String
    /// The value as VoiceOver says it, where it differs from what is shown:
    /// "1 hour, 4 minutes"; nil to say it as shown.
    var spokenValue: String? = nil
}
