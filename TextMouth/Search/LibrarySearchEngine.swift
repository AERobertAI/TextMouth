import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - What a Search Reads

/// One book Search Library reads, as the library's row describes it: what
/// the search needs to find its text without asking the main actor again.
package struct LibrarySearchBook: Sendable, Identifiable, Equatable {
    /// The book's ID.
    package let id: UUID
    /// Its title, which its results speak, and which a book of one chapter
    /// without headings gives its chapter.
    package let title: String
    /// Its author, as the library shows it.
    package let author: String
    /// Its content.md: its reading text as Markdown, or a transcribed
    /// audiobook's transcript.
    package let contentURL: URL
    /// Its package folder, which a cloud library can hold only in the
    /// cloud; nil for an old book without a package of its own.
    package let packageURL: URL?
    /// Whether it is an audiobook, whose text is its transcript.
    package let isAudiobook: Bool
    /// How it records that its tables are read, so that the text searched is
    /// the reader's to the character (`ContentMarkdown.cacheText(from:at:tables:)`).
    package var tableReading: TableReading?
    /// The name of the feed it was downloaded from, which its results say
    /// (DR03); nil for a book of the library's own.
    package var feedTitle: String?
    /// An audiobook's own file, or the folder of its audio files, where the
    /// audio a transcript describes is looked at (DR04); nil for a text
    /// book, and for a book made in a test that names none.
    package var audioURL: URL?
    /// Its own file, whose password, if it has one, is why it has no text
    /// (FU10); nil for an audiobook and a book made in a test that names none.
    package var ownFileURL: URL?
    /// A folder or a ZIP can have a reader its extension does not name.
    package var ownFormat: BookFormat?

    /// Even with the source offline, the wrapper's exact name gives
    /// the listener the reason the saved text cannot be searched.
    fileprivate var knownToBeProtected: Bool {
        guard let source = ownFileURL, !isAudiobook else { return false }
        if ownFormat == .comic, SealedFile.libraryFormat(of: source, for: id) != nil { return true }
        return ProtectionDetector.keptScheme(ofFileAt: source) != nil || UnlockedSources.isUnlocked(source)
    }

    /// A stale content.md or a downloaded search copy cannot speak for a
    /// protected file, even when another window has its key. Ask only on
    /// a search worker, never while building the Library's rows.
    fileprivate var excludesText: Bool { knownToBeProtected || sourceIsProtected }

    /// Check the file only when there is some text we might use.
    fileprivate var sourceIsProtected: Bool {
        guard let source = ownFileURL, !isAudiobook else { return false }
        guard let format = ownFormat ?? BookFormat.format(forExtension: source.pathExtension) else {
            return DatalessFiles.withoutDownloading { SealedFile.recognizes(source) }
        }
        return ProtectionDetector.isProtected(fileAt: source, format: format, bookID: id)
    }

    /// The book with these fields; tests make their own, and the app makes
    /// one from a library row (`init(_:)`, in the app, which knows `Book`).
    package init(id: UUID, title: String, author: String, contentURL: URL, packageURL: URL?, isAudiobook: Bool) {
        self.id = id
        self.title = title
        self.author = author
        self.contentURL = contentURL
        self.packageURL = packageURL
        self.isAudiobook = isAudiobook
    }
}

// MARK: - How Much a Search Keeps

/// How much a search keeps of each book's matches: the first matches with
/// their context, and a count that stops past a limit, so a common word
/// costs no more than a rare one once each book has shown enough.
package struct LibrarySearchLimits: Sendable, Equatable {
    /// How many of a book's matches are kept with their context, in reading
    /// order.
    package var keptPerBook: Int
    /// How many of a book's matches are counted: a book with more says so
    /// (`LibrarySearchBookResult.countReachedLimit`) and is read no further.
    package var countedPerBook: Int

    /// The limits of a search of the whole library: the twenty matches kept
    /// that the list shows of each book, since Show All searches the book
    /// again for the rest (FU155), and a thousand counted.
    package static let library = LibrarySearchLimits(keptPerBook: 20, countedPerBook: 1_000)

    /// The limits of Show All Matches in a book: as many kept as Search in
    /// Book lists (`BookSearchEngine.resultLimit`), and counted as far as a
    /// search of the library counts, so its count is the book's own even when
    /// the text changed since that search (B412).
    package static let wholeBook = LibrarySearchLimits(
        keptPerBook: BookSearchEngine.resultLimit,
        countedPerBook: library.countedPerBook
    )
}

// MARK: - What a Search Found

/// What a search found in one book: its count and its first matches, each
/// with where it is, exactly as Search in Book finds them in that book.
package struct LibrarySearchBookResult: Sendable, Identifiable, Equatable {
    /// The book's ID.
    package var id: UUID { book.id }
    /// The book.
    package let book: LibrarySearchBook
    /// The book's place in the list the search was given, which orders the
    /// results however the books finish.
    package let order: Int
    /// How many matches the book holds, up to the limit counted
    /// (`LibrarySearchLimits.countedPerBook`).
    package let matchCount: Int
    /// Whether the book holds more matches than `matchCount`, the limit.
    package let countReachedLimit: Bool
    /// The first matches, in reading order, at most the limit kept, each
    /// with its context and the heading or chapter it is in.
    package let matches: [BookSearchResult]

    /// This result with `matches` in place of its own: the same matches,
    /// in the same order, said otherwise, as when the app gives a
    /// transcript's matches their audio chapters and times (DR04, DR05).
    /// The counts stay the search's.
    package func with(matches: [BookSearchResult]) -> LibrarySearchBookResult {
        LibrarySearchBookResult(
            book: book, order: order, matchCount: matchCount, countReachedLimit: countReachedLimit, matches: matches
        )
    }
}

/// What a search has done so far, book by book: how many books it searched,
/// how many it found matches in, and why it searched those it did not.
package struct LibrarySearchTally: Sendable, Equatable {
    /// The books the search was given.
    package var booksGiven = 0
    /// The books searched, those prepared on the way included.
    package var booksSearched = 0
    /// The books searched whose text the search first had to prepare, by
    /// parsing their content.md (`LibrarySearchTextStore`).
    package var booksPrepared = 0
    /// The books that hold at least one match.
    package var booksWithMatches = 0
    /// The matches counted, each book's up to its limit.
    package var matches = 0
    /// The books whose count reached its limit, so that `matches` is a
    /// lower bound.
    package var booksPastTheLimit = 0
    /// The books not searched because their text is only in the cloud:
    /// reading it would download it.
    package var booksInCloud = 0
    /// Positions skipped by the engine, only in its final tally. The
    /// offer must never include a local book evicted after it matched.
    package var cloudOrders: [Int] = []
    /// The books without a text to search: an audiobook not transcribed, or
    /// a book whose text was never extracted.
    package var booksWithoutText = 0
    /// The books without a text because their file has a password (FU10),
    /// which no text is ever kept of.
    package var booksLocked = 0
    /// The books whose text could not be read.
    package var booksUnreadable = 0

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        booksGiven: Int = 0,
        booksSearched: Int = 0,
        booksPrepared: Int = 0,
        booksWithMatches: Int = 0,
        matches: Int = 0,
        booksPastTheLimit: Int = 0,
        booksInCloud: Int = 0,
        booksWithoutText: Int = 0,
        booksLocked: Int = 0,
        booksUnreadable: Int = 0
    ) {
        self.booksGiven = booksGiven
        self.booksSearched = booksSearched
        self.booksPrepared = booksPrepared
        self.booksWithMatches = booksWithMatches
        self.matches = matches
        self.booksPastTheLimit = booksPastTheLimit
        self.booksInCloud = booksInCloud
        self.booksWithoutText = booksWithoutText
        self.booksLocked = booksLocked
        self.booksUnreadable = booksUnreadable
    }

    /// The books the search has finished with, searched or not.
    package var booksDone: Int {
        booksSearched + booksInCloud + booksWithoutText + booksLocked + booksUnreadable
    }
}

/// How a search ended.
package enum LibrarySearchOutcome: Equatable, Sendable {
    /// Every book was searched or passed over, as the tally says.
    case finished(LibrarySearchTally)
    /// The search was cancelled before it finished; nothing it found counts.
    case cancelled
    /// The query is not a valid regular expression; the text says why.
    case invalidPattern(String)
}

// MARK: - The Engine

/// Searches the text of many books at once (LIBRARY-SEARCH-RESEARCH-2026-11-13.md):
/// each book's reading text, read from this Mac's search texts
/// (`LibrarySearchTextStore`), or parsed from its content.md and kept there
/// when the search texts do not hold it as it is now.
///
/// - **Exactly what Search in Book finds.** The chapters searched are the
///   reader's, from the same parse, and every match is found by the matcher
///   Search in Book uses (`BookTextSearch.Matcher`), over the whole chapter
///   with the same calls, its context by the same function
///   (`BookTextSearch.contextSnippet`), and where it is by the same rule
///   (`BookSearchEngine.locationTitles`). For a literal query, a chapter's
///   bytes are first looked over (`LibrarySearchPrefilter`), which passes
///   over a chapter that can hold no match and changes nothing found.
/// - **Spread over the Mac's cores.** Books are searched in parallel on
///   Dispatch's threads, never in Swift's concurrency pool, which has one
///   thread a core and must stay free for the rest of the app: a plain
///   search on every core, a regular expression, or a literal one that must
///   search whole chapters, on at most four, since each holds a chapter.
/// - **Bounded memory.** A worker holds one chapter of one book at a time,
///   and parsing a book to prepare it, which takes 5 to 22 times its
///   content.md while it runs, is let in only while the content.md being
///   parsed adds up to at most `preparingBudget` (one larger book at a time).
/// - **Never downloads.** Every read runs with dataless files left in the
///   cloud (`LibrarySearchFileAccess.read`), and a book whose package or
///   content.md is in the cloud is counted, not read.
/// - **Stops at once.** `isCancelled` is asked before each book and each
///   chapter, inside each lookup, while a book waits its turn to be
///   prepared, and before its content.md is parsed.
package enum LibrarySearchEngine {
    /// The most content.md bytes being parsed at once while books are
    /// prepared: 32 MB on the Mac, one larger book alone. Parsing takes 5 to
    /// 22 times its text while it runs (`ReadingTextCache`), so this bounds
    /// the preparing's peak to some hundreds of megabytes (527 MB measured
    /// on the Mac's library of 737 books).
    ///
    /// The iPhone has less memory, and iOS ends an app past a limit it does
    /// not publish, so a search there lets in half as much, the background
    /// preparation's own 16 MB (`LibrarySearchPreparer.preparingBudget`,
    /// measured at a 200 MB footprint on the Mac): a first search prepares
    /// more slowly and never holds more than the Mac's (DR01).
    #if os(iOS)
    package static let preparingBudget = LibrarySearchPreparer.preparingBudget
    #else
    package static let preparingBudget = 32 * 1_048_576
    #endif

    /// The most workers a search that reads whole chapters runs: each holds
    /// a chapter, which can be tens of megabytes.
    package static let wholeChapterWorkers = 4

    /// Search `books` for `query` with `options`, calling `report` from the
    /// search's threads after each book with what it found there, if
    /// anything, and the tally so far, which only grows.
    ///
    /// - Parameters:
    ///   - store: The search texts to read and keep.
    ///   - fileAccess: How books' files are reached: the app's
    ///     (`LibrarySearchFiles.live`), or a fake in tests, which cannot make
    ///     dataless files.
    ///   - limits: How much of each book's matches is kept and counted.
    ///   - workerCount: How many books are searched at once; by default
    ///     every core for a plain search, and fewer for one of whole chapters.
    ///   - placeAudio: Names audio matches from the exact text searched,
    ///     before the tally includes them, so Stop cannot count pending work.
    ///   - isCancelled: Whether the search should stop; asked often.
    /// - Returns: How the search ended. Blocks until then: run it off the
    ///   main thread.
    package static func search(
        query: String,
        options: TextSearchOptions,
        in books: [LibrarySearchBook],
        store: LibrarySearchTextStore,
        fileAccess: any LibrarySearchFileAccess = LibrarySearchFiles.live,
        limits: LibrarySearchLimits = .library,
        workerCount: Int? = nil,
        placeAudio: (@Sendable (LibrarySearchBookResult, ContentFileIdentity) -> LibrarySearchBookResult)? = nil,
        isCancelled: @escaping @Sendable () -> Bool,
        report: @escaping @Sendable (LibrarySearchBookResult?, LibrarySearchTally) -> Void
    ) -> LibrarySearchOutcome {
        let matcher: BookTextSearch.Matcher
        do {
            guard let compiled = try BookTextSearch.Matcher(query: query, options: options) else {
                return .finished(LibrarySearchTally(booksGiven: books.count))
            }
            matcher = compiled
        } catch {
            return .invalidPattern(error.localizedDescription)
        }
        let prefilter = LibrarySearchPrefilter(query: query, options: options)
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let workers = max(1, min(workerCount ?? (prefilter == nil ? min(cores, wholeChapterWorkers) : cores), max(1, books.count)))

        let next = OSAllocatedUnfairLock(initialState: 0)
        // Keep positions apart from progress snapshots, so appending a
        // skipped book never copies all the positions found up to it.
        let tally = OSAllocatedUnfairLock(initialState: (counts: LibrarySearchTally(booksGiven: books.count), orders: [Int]()))
        let gate = LibrarySearchPreparingGate(budget: preparingBudget)
        let reader = BookReader(matcher: matcher, prefilter: prefilter, limits: limits, store: store, fileAccess: fileAccess, gate: gate)

        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            // Each worker reuses one buffer for the chapters it reads.
            var buffer: [UInt8] = []
            while !isCancelled() {
                let index = next.withLock { position -> Int in
                    defer { position += 1 }
                    return position
                }
                guard index < books.count else { return }
                let book = books[index]
                // A book cut off by a cancel reports nothing.
                guard let read = reader.search(book, order: index, buffer: &buffer, isCancelled: isCancelled),
                      !isCancelled() else { return }
                var result = read.result
                if book.isAudiobook, let placeAudio, let matches = result, let content = read.content {
                    result = placeAudio(matches, content)
                    guard !isCancelled() else { return }
                }
                let snapshot = tally.withLock { state -> LibrarySearchTally in
                    state.counts.add(read)
                    if case .inCloud = read.state { state.orders.append(index) }
                    return state.counts
                }
                report(result, snapshot)
            }
        }
        if isCancelled() { return .cancelled }
        return .finished(tally.withLock { state in
            state.counts.cloudOrders = state.orders.sorted()
            return state.counts
        })
    }
}

// MARK: - One Book

/// How the search of one book ended.
fileprivate struct BookRead {
    /// Why the book was or was not searched.
    enum State {
        /// Searched, its text first prepared when `prepared` is true.
        case searched(prepared: Bool)
        /// Its package or content.md is only in the cloud.
        case inCloud
        /// It has no content.md.
        case withoutText
        /// It has none because its file has a password.
        case locked
        /// Its content.md could not be read or is not UTF-8.
        case unreadable
    }

    var state: State
    /// What it found, when it found anything.
    var result: LibrarySearchBookResult?
    /// The file scanned, even if another transcript replaces it before reporting.
    var content: ContentFileIdentity?
}

extension LibrarySearchTally {
    /// Counts `read`, one more book done.
    fileprivate mutating func add(_ read: BookRead) {
        switch read.state {
        case .searched(let prepared):
            booksSearched += 1
            if prepared { booksPrepared += 1 }
        case .inCloud:
            booksInCloud += 1
        case .withoutText:
            booksWithoutText += 1
        case .locked:
            booksLocked += 1
        case .unreadable:
            booksUnreadable += 1
        }
        if let result = read.result {
            booksWithMatches += 1
            matches += result.matchCount
            if result.countReachedLimit { booksPastTheLimit += 1 }
        }
    }
}

/// Searches one book at a time for one search: finds its text, prepares it
/// when the store does not hold it, and searches each chapter.
fileprivate struct BookReader: Sendable {
    let matcher: BookTextSearch.Matcher
    let prefilter: LibrarySearchPrefilter?
    let limits: LibrarySearchLimits
    let store: LibrarySearchTextStore
    let fileAccess: any LibrarySearchFileAccess
    let gate: LibrarySearchPreparingGate

    /// Searches `book`, the `order`th the search was given, reading its
    /// chapters into `buffer`; nil when the search was cancelled before the
    /// book could be prepared, so nothing about it counts.
    func search(_ book: LibrarySearchBook, order: Int, buffer: inout [UInt8], isCancelled: () -> Bool) -> BookRead? {
        let key: LibrarySearchTextKey
        switch store.lookUp(book, fileAccess: fileAccess) {
        case .inCloud:
            return BookRead(state: .inCloud)
        case .withoutText:
            // A password is why a protected book has none; said apart (FU10).
            // The kept answer only: the file is never read here.
            return BookRead(state: book.knownToBeProtected ? .locked : .withoutText)
        case .stored(let file, let storedKey):
            if let read = searchStored(file, of: book, order: order, buffer: &buffer, isCancelled: isCancelled) {
                var stored = read
                stored.content = storedKey.content
                return stored
            }
            // The file was damaged and is gone: the book is prepared again.
            key = storedKey
        case .unprepared(let unpreparedKey):
            key = unpreparedKey
        }

        let text: LibrarySearchTextBook
        switch store.prepare(book, key: key, fileAccess: fileAccess, gate: gate, isCancelled: isCancelled) {
        case .prepared(let prepared):
            text = prepared
        case .inCloud:
            return BookRead(state: .inCloud)
        case .unreadable:
            return BookRead(state: .unreadable)
        case .cancelled:
            return nil
        }
        var scan = BookScan(matcher: matcher, prefilter: prefilter, limits: limits)
        for (index, chapterText) in text.texts.enumerated() {
            guard !isCancelled() else { break }
            var chapter = chapterText
            let goOn = chapter.withUTF8 { bytes in
                scan.searchChapter(index, bytes: bytes, text: chapterText, isCancelled: isCancelled)
            }
            guard goOn else { break }
            scan.endChapter(utf16Length: text.chapters[index].utf16Length)
        }
        return BookRead(
            state: .searched(prepared: true),
            result: scan.result(for: book, order: order, chapters: text.chapters),
            content: key.content
        )
    }

    /// Searches `book` in `file`, its search text as the store holds it,
    /// reading each chapter into `buffer`, and closes the file; nil when a
    /// chapter could not be read whole, as when the file was cut short after
    /// it opened, in which case the file is removed for the caller to
    /// prepare the book again.
    private func searchStored(
        _ file: LibrarySearchTextFile,
        of book: LibrarySearchBook,
        order: Int,
        buffer: inout [UInt8],
        isCancelled: () -> Bool
    ) -> BookRead? {
        defer { file.close() }
        var scan = BookScan(matcher: matcher, prefilter: prefilter, limits: limits)
        for index in file.chapters.indices {
            guard !isCancelled() else { break }
            guard file.readChapter(index, into: &buffer) else {
                store.remove(bookID: book.id)
                return nil
            }
            let count = file.chapters[index].byteCount
            let goOn = buffer.withUnsafeBufferPointer { all in
                scan.searchChapter(index, bytes: UnsafeBufferPointer(rebasing: all[0..<count]), text: nil, isCancelled: isCancelled)
            }
            guard goOn else { break }
            scan.endChapter(utf16Length: file.chapters[index].utf16Length)
        }
        return BookRead(state: .searched(prepared: false), result: scan.result(for: book, order: order, chapters: file.chapters))
    }
}

// MARK: - One Book's Search Text

/// Where a book's search text stands, found before any of the book's text
/// is read: what a search and the background preparation
/// (`LibrarySearchPreparer`) each ask first of every book.
package enum LibrarySearchTextLookup {
    /// The book's package or content.md is only in the cloud, so nothing of
    /// it is read: not even its search text, whose key could not be checked
    /// against a content.md that is not here.
    case inCloud
    /// The book has no content.md: an audiobook not transcribed, or a book
    /// whose text was never extracted.
    case withoutText
    /// The store holds the book's text as its content.md is now (`key`): the
    /// book's file, open for reading, which the caller closes.
    case stored(LibrarySearchTextFile, key: LibrarySearchTextKey)
    /// The store holds no text for the book as its content.md is now
    /// (`key`), so the book must be prepared.
    case unprepared(key: LibrarySearchTextKey)
}

/// What preparing a book's search text gave.
package enum LibrarySearchPreparing {
    /// The book's search text, parsed from its content.md.
    case prepared(LibrarySearchTextBook)
    /// Its content.md turned out to be in the cloud.
    case inCloud
    /// Its content.md cannot be read or is not UTF-8.
    case unreadable
    /// The work was cancelled before the book was parsed.
    case cancelled
}

extension LibrarySearchTextStore {
    /// Where `book`'s search text stands (`LibrarySearchTextLookup`), its
    /// files reached through `fileAccess`, so nothing in the cloud is read:
    /// what it costs is a look at the book's package and content.md, a stat
    /// of content.md for its identity, and the header of the book's file,
    /// when there is one.
    package func lookUp(_ book: LibrarySearchBook, fileAccess: any LibrarySearchFileAccess) -> LibrarySearchTextLookup {
        // A known lock and one found at the file retire the same cache.
        func locked() -> LibrarySearchTextLookup {
            remove(bookID: book.id)
            return .withoutText
        }
        if book.knownToBeProtected { return locked() }
        if let package = book.packageURL, fileAccess.isInCloud(package) {
            return .inCloud
        }
        if fileAccess.isInCloud(book.contentURL) {
            return .inCloud
        }
        // A missing reading needs no source probe. A pointer to a
        // downloaded search copy needs the same check as a local one.
        let local = ContentFileIdentity(of: book.contentURL)
        let identity: ContentFileIdentity
        if let local {
            identity = local
        } else {
            guard let placeholder = fileAccess.placeholder(of: book) else { return .withoutText }
            guard case .pointer(let version) = placeholder else { return .inCloud }
            identity = version
        }
        if book.sourceIsProtected { return locked() }
        let key = LibrarySearchTextKey(content: identity, bookTitle: book.title, tableReading: book.tableReading)
        if let file = open(bookID: book.id, key: key) {
            return .stored(file, key: key)
        }
        return local == nil ? .inCloud : .unprepared(key: key)
    }

    /// The search text of `book`, parsed from its content.md, whose identity
    /// was `key` when it was looked up, and kept here under that key, unless
    /// content.md changed while it was read or the disk has no room for it
    /// (`store(_:for:key:)`). Waits its turn at `gate`, so few books are
    /// parsed at once. Work cancelled while it waits, as it is let in, or
    /// while the book is read parses nothing (the review of November 13,
    /// finding 3): only a parse already under way, which cannot be stopped,
    /// runs to its end and is kept.
    package func prepare(
        _ book: LibrarySearchBook,
        key: LibrarySearchTextKey,
        fileAccess: any LibrarySearchFileAccess,
        gate: LibrarySearchPreparingGate,
        isCancelled: () -> Bool
    ) -> LibrarySearchPreparing {
        guard !book.excludesText else { return .unreadable }
        let size = Int(clamping: key.content.byteCount)
        guard gate.enter(size, isCancelled: isCancelled) else { return .cancelled }
        defer { gate.leave(size) }
        guard !isCancelled() else { return .cancelled }
        let bytes: Data
        do {
            bytes = try fileAccess.read(book.contentURL) { try Data(contentsOf: book.contentURL) }
        } catch {
            return DatalessFiles.isDownloadRefusal(error) ? .inCloud : .unreadable
        }
        guard !isCancelled() else { return .cancelled }
        guard let markdown = try? ContentMarkdown.cacheText(from: bytes, at: book.contentURL, tables: key.tableReading) else {
            return .unreadable
        }
        let text = parsed(markdown, for: book)
        // A content.md that changed while it was read is used as read, and
        // not kept: the next look finds it changed and reads it again.
        if ContentFileIdentity(of: book.contentURL) == key.content {
            try? store(text, for: book.id, key: key)
        }
        // Protection can race a parse that started on the former file.
        if book.excludesText {
            remove(bookID: book.id)
            return .unreadable
        }
        return .prepared(text)
    }

    /// A search download keeps just the ordinary, atomically written
    /// search text. Its key describes the local pointer, never a temporary
    /// file. The caller serializes parses and removes the checked original.
    package func cacheDownload(at url: URL, for book: LibrarySearchBook, version: ContentFileIdentity) throws {
        guard !book.excludesText else { throw CocoaError(.fileReadNoPermission) }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let markdown = try ContentMarkdown.cacheText(from: bytes, at: url, tables: book.tableReading)
        let text = parsed(markdown, for: book)
        try Task.checkCancellation()
        let key = LibrarySearchTextKey(content: version, bookTitle: book.title, tableReading: book.tableReading)
        try store(text, for: book.id, key: key)
        if book.excludesText { remove(bookID: book.id) }
    }

    /// A downloaded text and one in the package must agree on offsets.
    private func parsed(_ markdown: String, for book: LibrarySearchBook) -> LibrarySearchTextBook {
        LibrarySearchTextBook(parsed: ContentMarkdown.parseMultiChapterMarkdown(
            markdown, bookTitle: book.title, bookAuthor: book.author
        ).chapters)
    }
}

// MARK: - One Book's Chapters

/// The search of one book's chapters, one after another: its count, its
/// matches kept, and where each chapter begins in the book.
fileprivate struct BookScan {
    let matcher: BookTextSearch.Matcher
    let prefilter: LibrarySearchPrefilter?
    let limits: LibrarySearchLimits
    /// The matches counted so far.
    private(set) var count = 0
    /// Whether the count went past the limit, ending the book's search.
    private(set) var reachedLimit = false
    /// The matches kept, in reading order.
    private(set) var kept: [BookSearchResult] = []
    /// Where the chapter being searched begins in the book, in UTF-16 units.
    private var chapterStart = 0

    init(matcher: BookTextSearch.Matcher, prefilter: LibrarySearchPrefilter?, limits: LibrarySearchLimits) {
        self.matcher = matcher
        self.prefilter = prefilter
        self.limits = limits
    }

    /// Searches chapter `index`, whose UTF-8 is `bytes` and whose text is
    /// `knownText` when the caller has it (it is made from the bytes when the
    /// chapter may hold a match). Returns false once the book's search is
    /// done: its count past the limit, or the search cancelled.
    mutating func searchChapter(
        _ index: Int,
        bytes: UnsafeBufferPointer<UInt8>,
        text knownText: String?,
        isCancelled: () -> Bool
    ) -> Bool {
        // Copied, so the closure below, which counts each match into this
        // scan, never overlaps a read of the scan's own properties.
        let matcher = matcher
        // A chapter that cannot hold a match is passed over without being
        // decoded; any other is searched whole.
        if let prefilter, !prefilter.mayHoldAMatch(in: bytes) {
            return !isCancelled()
        }
        // The whole chapter, exactly as Search in Book searches it: the same
        // text, the same calls from its start, so the same matches.
        // Foundation's case-insensitive search does not answer a range alone
        // as it answers the same text inside a longer one (it takes a digit's
        // compatibility forms for the digit in a short range only; found on
        // November 13, LIBRARY-SEARCH-RESEARCH-2026-11-13.md, section 3), so
        // no part of a chapter is searched on its own.
        let text = knownText ?? String(decoding: bytes, as: UTF8.self)
        matcher.enumerateRanges(in: text, shouldStop: isCancelled) { match in
            record(match, in: text, chapter: index)
        }
        return !reachedLimit && !isCancelled()
    }

    /// Moves past a chapter whose text is `utf16Length` units long.
    mutating func endChapter(utf16Length: Int) {
        chapterStart += utf16Length
    }

    /// Counts `match`, a match in chapter `chapter` whose text is `text`,
    /// and keeps it while fewer than the limit are kept, exactly as Search in
    /// Book makes its result (`BookSearchEngine.collectResults`): a range
    /// with no String equivalent is passed over and never counted. Returns
    /// whether the search goes on.
    private mutating func record(_ match: NSRange, in text: String, chapter: Int) -> Bool {
        guard let matchRange = Range(match, in: text) else { return true }
        guard count < limits.countedPerBook else {
            // One more than the limit proves the count went past it.
            reachedLimit = true
            return false
        }
        count += 1
        if kept.count < limits.keptPerBook {
            kept.append(BookSearchResult(
                chapterIndex: chapter,
                characterOffset: match.location,
                matchedText: BookTextSearch.keptText(of: text[matchRange]),
                contextSnippet: BookTextSearch.contextSnippet(in: text, around: matchRange),
                globalOffset: chapterStart + match.location
            ))
        }
        return true
    }

    /// What the search found in `book`, whose chapters are `chapters`, or
    /// nil when it found nothing: the kept matches named by their headings,
    /// as Search in Book names them, or for a transcript by its chapters'
    /// titles alone, as Search in Book names a transcript's.
    func result(for book: LibrarySearchBook, order: Int, chapters: [LibrarySearchTextChapter]) -> LibrarySearchBookResult? {
        guard count > 0 else { return nil }
        let titles = BookSearchEngine.locationTitles(
            of: kept.map { (chapterIndex: $0.chapterIndex, characterOffset: $0.characterOffset) },
            headings: book.isAudiobook ? [] : chapters.flatMap(\.headings),
            chapterTitles: chapters.map(\.title),
            bookTitle: book.title
        )
        var named = kept
        for index in named.indices {
            named[index].locationTitle = titles[index]
        }
        return LibrarySearchBookResult(book: book, order: order, matchCount: count, countReachedLimit: reachedLimit, matches: named)
    }
}

// MARK: - Preparing a Few Books at a Time

/// Lets books be prepared only while the content.md being parsed adds up to
/// at most a budget, so preparing many books at once never takes more
/// memory than a few. A book larger than the budget is let in alone.
package final class LibrarySearchPreparingGate: Sendable {
    /// The bytes being parsed now, under the lock with its condition.
    private let state = OSAllocatedUnfairLock(initialState: 0)
    /// Signalled whenever a book leaves.
    private let condition = NSCondition()
    /// The most bytes let in at once.
    private let budget: Int

    /// How often a wait at the gate asks whether its search was cancelled,
    /// in seconds: often enough that a cancel is heard at once, and rarely
    /// enough to cost nothing.
    package static let cancelPollInterval: TimeInterval = 0.02

    /// A gate letting in `budget` bytes at once.
    package init(budget: Int) {
        self.budget = budget
    }

    /// Waits until `size` bytes fit, or nothing is being parsed, and counts
    /// them in, returning true; or, as soon as `isCancelled` says the search
    /// was cancelled, gives up, counting nothing, and returns false. It asks
    /// before each look and every `cancelPollInterval` while it waits, so a
    /// cancelled search never waits for another's parse to end (the review
    /// of November 13, finding 3).
    package func enter(_ size: Int, isCancelled: () -> Bool) -> Bool {
        condition.withLock {
            while true {
                if isCancelled() { return false }
                let admitted = state.withLock { used -> Bool in
                    guard used == 0 || used + size <= budget else { return false }
                    used += size
                    return true
                }
                if admitted { return true }
                _ = condition.wait(until: Date(timeIntervalSinceNow: Self.cancelPollInterval))
            }
        }
    }

    /// Counts `size` bytes out, and wakes those waiting.
    package func leave(_ size: Int) {
        condition.withLock {
            state.withLock { $0 -= size }
            condition.broadcast()
        }
    }
}
