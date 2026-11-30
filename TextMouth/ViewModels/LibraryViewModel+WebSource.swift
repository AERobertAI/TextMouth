import Foundation

// MARK: - Books From Web Addresses: the Duplicate Check and Reload (FR67)

/// What a reload of a book from its web address came to
/// (`LibraryViewModel.reloadFromWeb(bookID:network:now:)`). Each message is
/// a whole sentence, which Book Information shows and VoiceOver hears.
enum WebReloadOutcome: Equatable, Sendable {
    /// The web copy is the one the book holds.
    case unchanged(String)
    /// The book now holds the changed copy.
    case updated(String)
    /// The book stays as it was, for the reason the message gives.
    case kept(String)
    /// The copy fetched may not be the real page; the listener is asked
    /// before it replaces the book (`finishReload(_:replacing:)`).
    case asks(WebReloadQuestion)
}

/// The question a manual reload asks before a doubtful copy replaces a book
/// (the user's answer to question 12): the copy holds a quarter of the
/// book's words or less, or its title reads as an error page's. It keeps
/// the copy fetched, so the answer needs no second fetch.
struct WebReloadQuestion: Equatable, Sendable, Identifiable {
    /// Tells two questions apart.
    let id = UUID()
    /// The book the copy would replace.
    let bookID: UUID
    /// The copy fetched, waiting in its folder.
    let download: WebDownload
    /// The alert's title, naming the book.
    let title: String
    /// The alert's message: why TextMouth asks.
    let message: String
}

extension LibraryViewModel {

    // MARK: The Duplicate Check

    /// The book of the library's own that was added from the web address
    /// `url`, compared as `WebSource.comparisonKey(of:)` compares addresses;
    /// nil when none was. Add from URL… asks before it fetches.
    func bookAdded(fromWebAddress url: URL) -> Book? {
        let key = WebSource.comparisonKey(of: url)
        return library.libraryBooks.first { book in
            guard let source = book.webSource else { return false }
            return source.comparisonKey == key || source.finalAddress.map(WebSource.comparisonKey(of:)) == key
        }
    }

    // MARK: Reload

    /// Why `book` can't be reloaded from the web now, in full, or nil when
    /// it can: what would refuse Replace Existing of it
    /// (`replacementRefusal(of:)`), since a reload replaces the book's copy
    /// the same way, in words that name no Replace Existing. A book open in
    /// a reader, being transcribed, or being exported waits; so does one
    /// while the library's storage work is held or its text is read again.
    func webReloadRefusal(of book: Book) -> String? {
        if let held = StorageBoundary.shared.heldFor {
            return StorageBusyError(reason: held).errorDescription
        }
        if isExtracting {
            return TextEncodingWording.extractionRefusal
        }
        if let use = feedBookUse(of: book.id) {
            return use.refusal(of: RemovalText.quoted(book.title))
        }
        if let readingAgain = readingAgainRefusal(of: book.id) {
            return readingAgain
        }
        // Whatever else refuses a replacement (the audio being edited), in its own words.
        return replacementRefusal(of: book)?.sentence
    }

    /// Reloads the book `bookID` from the web address it was added from
    /// (FR67): one conditional GET with the validators of the copy it holds
    /// (`WebFetcher.fetch`), and, when the server sends a copy, a comparison
    /// by digest (a file's bytes, or the text a page reads as).
    ///
    /// The book's copy is replaced only by a changed copy of the same kind
    /// from a successful answer. It is never replaced by an error (any
    /// status but a success, or a failed connection), nor by a file of
    /// another kind (a captive portal, a sign-in page, a moved file); and a
    /// page that holds a quarter of the book's words or less, or whose
    /// title reads as an error page's while the book's does not, replaces
    /// it only once the listener says so (`.asks`). The reason the copy was
    /// kept is recorded for Book Information (`WebSource.lastProblem`).
    ///
    /// A replacement is Replace Existing's (`replaceBook(_:with:prepare:)`):
    /// the places move to the new text, an Edit Text change is kept beside
    /// it as a copy, and no earlier version is kept.
    /// - Returns: what the reload came to, with its sentence.
    func reloadFromWeb(bookID: UUID, network: FeedNetwork = .app, now: Date = Date()) async -> WebReloadOutcome {
        guard let book = bookByID(bookID), let source = book.webSource else {
            return .kept(TextEncodingWording.bookGoneRefusal)
        }
        if let refusal = webReloadRefusal(of: book) {
            return .kept(refusal)
        }
        let host = FeedHost.logName(source.address)
        let result: WebFetchResult
        do {
            result = try await WebFetcher.fetch(source, conditional: true, network: network, now: now)
        } catch {
            let failure = error as? WebFetchError ?? .fetch(.from(error, host: FeedHost.of(source.address)))
            return keepCopy(of: book, because: failure.message(about: book.title), logging: failure.logName, host: host)
        }
        switch result {
        case .notModified(let permanentURL):
            noteChecked(bookID, at: now) { checked in
                // The address every permanent redirect led to is the book's from now on.
                if let permanentURL {
                    checked.address = permanentURL
                }
            }
            return .unchanged(WebSourceWording.unchanged(bookTitle: book.title))
        case .download(let download):
            return await weigh(download, against: book, now: now, host: host)
        }
    }

    /// Answers `question`: with `replacing`, the copy it holds replaces the
    /// book; otherwise the copy is removed and the book stays, silently,
    /// as the listener asked.
    /// - Returns: what the reload came to; `.kept` with an empty message
    ///   when the listener kept their copy.
    func finishReload(_ question: WebReloadQuestion, replacing: Bool, now: Date = Date()) async -> WebReloadOutcome {
        guard replacing else {
            WebFetcher.discard(question.download)
            return .kept("")
        }
        guard let book = bookByID(question.bookID) else {
            WebFetcher.discard(question.download)
            return .kept(TextEncodingWording.bookGoneRefusal)
        }
        return await replace(book, with: question.download, now: now, host: FeedHost.logName(question.download.source.address))
    }

    /// Decides what `download`, a copy the server sent, does to `book`: it
    /// is refused when it is another kind of file, counts as unchanged when
    /// its digest is the book's, is asked about when it is a doubtful page,
    /// and otherwise replaces the book.
    private func weigh(_ download: WebDownload, against book: Book, now: Date, host: String) async -> WebReloadOutcome {
        // A file of another kind never replaces the book.
        guard !download.isArchive, BookFormat.detect(from: download.file) == book.format else {
            WebFetcher.discard(download)
            return keepCopy(
                of: book,
                because: WebSourceWording.kindChanged(formatName: book.format.displayName),
                logging: "the address gives another kind of file", // l10n: no (debug log text)
                host: host
            )
        }
        // The copy as it will be read, for its digest and, for a page, its size and title; and, for a page, the
        // book's own copy read the same way now, which it is compared with. The digest a page was added with is of
        // its text in the reading and by the reader of that day, so after another choice of reading, or a later
        // reader, the same page would read as changed; the record's digest serves only when the book's own copy
        // can't be read here.
        let reading = book.standingHTMLReading
        var page: WebPageText.Reading?
        var ownDigest: String?
        var fetched = download
        if download.isPage {
            let own = book.bookFileURL
            let address = download.source.address
            (page, ownDigest) = await OffMainWork.run {
                (try? WebPageText.read(pageAt: download.file, reading: reading, sourceURL: address),
                 try? WebPageText.read(pageAt: own, reading: reading, sourceURL: address).digest)
            }
            fetched.source.digest = page?.digest
        }
        if let digest = fetched.source.digest, digest == (ownDigest ?? book.webSource?.digest) {
            WebFetcher.discard(download)
            // The same copy under new validators: they are kept for the next reload.
            let source = fetched.source
            noteChecked(book.id, at: now) { checked in
                checked.address = source.address
                checked.finalAddress = source.finalAddress
                checked.etag = source.etag
                checked.lastModified = source.lastModified
            }
            return .unchanged(WebSourceWording.unchanged(bookTitle: book.title))
        }
        // A page that may be a sign-in form or an error page is asked about first.
        if let page, Self.isDoubtful(page, replacing: book) {
            return .asks(WebReloadQuestion(
                bookID: book.id,
                download: fetched,
                title: WebSourceWording.confirmTitle(bookTitle: book.title),
                message: WebSourceWording.confirmMessage
            ))
        }
        return await replace(book, with: fetched, now: now, host: host)
    }

    /// Whether `page`, a reloaded copy, is one to ask about before it
    /// replaces `book`: it holds a quarter of the book's words or less
    /// (`WebPageText.isFarLess`), or its title reads as an error page's
    /// while the book's does not.
    nonisolated static func isDoubtful(_ page: WebPageText.Reading, replacing book: Book) -> Bool {
        WebPageText.isFarLess(page.wordCount, than: book.totalWordCount ?? 0)
            || (WebPageText.readsAsError(page.title) && !WebPageText.readsAsError(book.title))
    }

    /// Puts `download` in `book`'s place: imported as a copy read as the
    /// book is read, then given the book's place as Replace Existing gives
    /// it. A failure of either keeps the book as it was, with its reason.
    private func replace(_ book: Book, with download: WebDownload, now: Date, host: String) async -> WebReloadOutcome {
        var source = download.source
        source.lastChanged = now
        let origin = WebImportOrigin(source: source, reading: book.standingHTMLReading)
        let copy: Book
        switch await importWebCopy(download, as: origin, toFolder: book.folderPath) {
        case .success(let imported):
            copy = imported
        case .failure(let error):
            return keepCopy(of: book, because: error.localizedDescription, logging: "the new copy could not be imported", host: host) // l10n: no (debug log text)
        }
        let outcome = await replaceBook(book.id, with: copy)
        if let reason = outcome.failureMessage {
            return keepCopy(of: book, because: reason, logging: "the new copy could not take its place", host: host) // l10n: no (debug log text)
        }
        DiagnosticLog.event(.storage, "\(Self.webReloadedLogTag): \(book.title) (\(host)): the changed copy took its place")
        return .updated(WebSourceWording.updated(bookTitle: book.title))
    }

    /// Records that `book`'s copy was kept for `reason`, a sentence, in its
    /// web record, for Book Information, and in the debug log, as
    /// `logReason` in English; returns the outcome that says so.
    private func keepCopy(of book: Book, because reason: String, logging logReason: String, host: String) -> WebReloadOutcome {
        updateBook(id: book.id) { $0.webSource?.lastProblem = reason }
        DiagnosticLog.event(.storage, "\(Self.webReloadKeptLogTag): \(book.title) (\(host)): \(logReason)")
        return .kept(WebSourceWording.notReloaded(bookTitle: book.title, reason: reason))
    }

    /// Records that the address of the book `bookID` was asked at `now` and
    /// answered with the copy the book holds: the check's time, no problem,
    /// and whatever `change` sets besides.
    private func noteChecked(_ bookID: UUID, at now: Date, _ change: (inout WebSource) -> Void) {
        updateBook(id: bookID) { book in
            guard var source = book.webSource else { return }
            source.lastChecked = now
            source.lastProblem = nil
            change(&source)
            book.webSource = source
        }
    }

    /// The tag that begins the log line of a book reloaded from the web
    /// with a changed copy.
    nonisolated static let webReloadedLogTag = "WEB_RELOADED"

    /// The tag that begins the log line of a reload that kept the book's
    /// copy, with why.
    nonisolated static let webReloadKeptLogTag = "WEB_RELOAD_KEPT"
}
