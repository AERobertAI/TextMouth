import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - Books From Web Addresses: the Duplicate Check and Reload (FR67)

/// Who asked for a reload of a book from its web address (FR69).
enum WebReloadOrigin: Equatable, Sendable {
    /// The listener: Reload from Web, in Book Settings, a menu, or by
    /// its key, or the opening of a book this device has yet to fetch.
    case listener
    /// TextMouth, on the book's own interval (`WebSource.reloadHours`):
    /// work the listener did not ask for, which waits for a network without
    /// data limits, asks no question, says nothing aloud, and counts its
    /// failures (`WebSource.failedReloads`).
    case scheduled
}

/// What a reload of a book from its web address came to
/// (`LibraryViewModel.reloadFromWeb(bookID:network:now:)`). Each message is
/// a whole sentence, which Book Settings shows and VoiceOver hears.
enum WebReloadOutcome: Equatable, Sendable {
    /// The web copy is the one the book holds.
    case unchanged(String)
    /// The book now holds the changed copy.
    case updated(String)
    /// The book stays as it was, for the reason the message gives.
    case kept(String)
    /// A stopped request leaves no problem to record. The control that
    /// stopped it tells the listener once.
    case cancelled
    /// The copy fetched may not be the real page; the listener is asked
    /// before it replaces the book (`finishReload(_:replacing:)`).
    case asks(WebReloadQuestion)
}

/// The question a manual reload asks before a doubtful copy replaces a book
/// (the user's answer to question 12): the copy holds a quarter of the
/// book's words or less, or its title reads as an error page's. It keeps
/// the copy fetched, so the answer needs no second fetch.
final class WebReloadQuestion: Hashable, Sendable, Identifiable {
    /// Tells two questions apart.
    let id = UUID()
    /// The book the copy would replace.
    let bookID: UUID
    /// The copy and schedule the listener was asked about.
    let checksum: String
    let source: WebSource?
    let reading: HTMLReading
    /// The copy fetched, waiting in its folder.
    let download: WebDownload
    /// The alert's title, naming the book.
    let title: String
    /// The alert's message: why TextMouth asks.
    let message: String
    /// The answer that changes nothing, by its button's title.
    let safeAnswer: String

    /// Keep only the details the alert needs to check a later answer.
    init(book: Book, download: WebDownload, message: String) {
        bookID = book.id
        checksum = book.md5Hash
        source = book.webSource
        reading = book.standingHTMLReading
        self.download = download
        self.message = message
        title = WebSourceWording.confirmTitle(bookTitle: book.title)
        safeAnswer = book.awaitsFirstWebLoad ? CommonWording.cancel : WebSourceWording.keepButton
    }

    /// Even two identical downloads have different waiting folders.
    static func == (lhs: WebReloadQuestion, rhs: WebReloadQuestion) -> Bool { lhs === rhs }

    /// The same identity, for the weak table of the questions that wait
    /// (`webReloadQuestions`), which asks each for its hash.
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

extension LibraryViewModel {

    // MARK: The Duplicate Check

    /// The book of the library's own that was added from the web address
    /// `url`, compared as `WebSource.comparisonKey(of:)` compares addresses;
    /// nil when none was; `besides` leaves one book out, a new copy asking
    /// which book it is a copy of (`duplicateMatch(for:)`, FU24).
    func bookAdded(fromWebAddress url: URL, archiveMember: [String]? = nil, besides: UUID? = nil) -> Book? {
        let key = WebSource.comparisonKey(of: url)
        return library.libraryBooks.first { book in
            guard book.id != besides, let source = book.webSource, source.archiveMember == archiveMember else { return false }
            return source.comparisonKey == key || source.finalAddress.map(WebSource.comparisonKey(of:)) == key
        }
    }

    // MARK: Reload From a Menu (FR69)

    /// Runs Reload from Web for the book `bookID` as every menu runs it
    /// (the Book menu, a library row's menu, the iPhone's Book Actions, and
    /// the command's key): says that the address is being asked, reloads
    /// the book as Book Settings' button does, and says what it came
    /// to, once. A menu shows no question: a doubtful copy is given up, the
    /// book stays, and the listener hears why and that Book Settings'
    /// button asks. A book the command is not offered for
    /// (`Book.offersWebReload`), as when its key is pressed over one, says
    /// so and asks nothing of the network.
    /// - Parameter announce: Says each message; VoiceOver when nil
    ///   (`sayOfReload(_:of:wasOpen:by:)`).
    /// - Returns: what was said last.
    @discardableResult
    func reloadFromWebSayingOutcome(
        bookID: UUID,
        network: FeedNetwork = .app,
        announce: (@MainActor (String) -> Void)? = nil
    ) async -> String {
        let wasOpen = isBookOpenNow(bookID)
        /// Says `words` of this reload.
        func say(_ words: String) { sayOfReload(words, of: bookID, wasOpen: wasOpen, by: announce) }
        guard let book = bookByID(bookID), book.offersWebReload else {
            say(WebSourceWording.notFromWeb)
            return WebSourceWording.notFromWeb
        }
        if let stopped = cancelWebDownload(for: bookID) {
            say(stopped)
            return stopped
        }
        say(WebSourceWording.menuWorking)
        let said: String
        switch await reloadFromWeb(bookID: bookID, network: network) {
        case .cancelled:
            return ""
        case .unchanged(let sentence), .updated(let sentence), .kept(let sentence):
            said = sentence
        case .asks(let question):
            _ = await finishReload(question, replacing: false)
            said = SentenceWording.joined([
                WebSourceWording.notReloaded(bookTitle: book.title, reason: question.message),
                WebSourceWording.askInBookInformation,
            ])
        }
        if !said.isEmpty {
            say(said)
        }
        return said
    }

    /// Says `words` of a reload of the book `bookID` by `announce`, or by
    /// VoiceOver when it is nil. Once the reload has closed the reader that
    /// had the book open as it began (`wasOpen`), as the iPhone's does for a
    /// changed audiobook (B192), they wait for the reader's screen to leave.
    /// Nothing is said of a temporary book that was deleted meanwhile (FR131).
    func sayOfReload(_ words: String, of bookID: UUID, wasOpen: Bool, by announce: (@MainActor (String) -> Void)?) {
        guard !home.isGivenUp else { return }
        if let announce {
            announce(words)
        } else if wasOpen, !isBookOpenNow(bookID) {
            VoiceOverAnnouncer.announceAfterReaderCloses(words, from: nil)
        } else {
            VoiceOverAnnouncer.announce(words)
        }
    }

    // MARK: Reload

    /// Stop only this book's download, including one started in another
    /// window. Removing the handle first disowns a reply already in flight.
    func cancelWebDownload(for bookID: UUID) -> String? {
        guard let transfer = webDownloads[bookID] else { return nil }
        webDownloads[bookID] = nil
        transfer.cancel()
        return WebFetchError.fetch(.cancelled).message(about: bookByID(bookID)?.title ?? "")
    }

    /// Why `book` can't be reloaded from the web now, in full, or nil when
    /// it can: what would refuse Replace Existing of it
    /// (`replacementRefusal(of:)`), since a reload replaces the book's copy
    /// the same way, in words that name no Replace Existing. A book being
    /// transcribed or exported waits; so does one while the library's
    /// storage work is held or its text is read again. A book open in a
    /// reader does not wait when it reloads there (`reloadsWhileOpen(_:)`,
    /// FR69). An audiobook open in a reader does, and a book out of an
    /// archive, except on the iPhone, which closes the reader itself once a
    /// changed copy is here: a played book stays open behind the Library
    /// there (`replaceBook(_:with:whileOpenInReader:prepare:)`, B192).
    func webReloadRefusal(of book: Book) -> String? {
        let refusal = replacementRefusal(of: book)
        if case .storageBusy(let held)? = refusal {
            return StorageBusyError(reason: held).errorDescription
        }
        if isExtracting {
            return TextEncodingWording.extractionRefusal
        }
        switch refusal {
        case .inUse(.openInReader, _)? where closesReaders || reloadsWhileOpen(book):
            return nil
        case .inUse(let use, _)?:
            return use.refusal(of: RemovalText.quoted(book.title), doing: FeedBookUse.replacingIt, retry: FeedBookUse.tryAgain)
        default:
            // Whatever else refuses a replacement (the audio being edited), in its own words.
            return refusal?.sentence(toRepeat: WebSourceWording.reloadButton)
        }
    }

    /// Whether a reload of `book` goes ahead while a reader has it open
    /// (FR69): a text book's, whose file is replaced in place and read
    /// again as Redo Text Extraction reads an open book
    /// (`Book.reloadsInPlace`); and that of a book this device has yet to
    /// fetch, whose reader only waits for it and holds nothing of it.
    func reloadsWhileOpen(_ book: Book) -> Bool {
        book.reloadsInPlace || book.awaitsFirstWebLoad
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
    /// kept is recorded for Book Settings (`WebSource.lastProblem`).
    ///
    /// A replacement is Replace Existing's (`replaceBook(_:with:whileOpenInReader:prepare:)`):
    /// the places move to the new text, an Edit Text change is kept beside
    /// it as a copy, and no earlier version is kept. A text book open in a
    /// reader is reloaded in place instead (`reloadInPlace`, FR69).
    ///
    /// A `.scheduled` reload (FR69) is discretionary: on a network with
    /// data limits, or offline, it is only put off (`.kept("")`, nothing
    /// recorded). It also waits if Cancel Import stops it, the library
    /// refuses it or the listener takes up the book (`scheduledReloadWaits`).
    /// It never asks, a doubtful copy being kept with its reason recorded,
    /// and each failure is counted for the book's row
    /// (`WebSource.failedReloads`).
    ///
    /// A book this device has yet to fetch (`Book.awaitsFirstWebLoad`)
    /// takes whatever the address gives as its first copy. One whose package
    /// is gone from this device is fetched like it (B196), but only as the
    /// kind of file it was, and a doubtful page is asked about.
    /// - Parameter putOffSchedule: called for a wait that also applies to
    ///   the other books, such as a network with data limits. An unavailable
    ///   package or work on just this book leaves the rest free to reload.
    /// - Returns: what the reload came to, with its sentence.
    func reloadFromWeb(
        bookID: UUID, network: FeedNetwork = .app, now: Date = Date(), origin: WebReloadOrigin = .listener,
        putOffSchedule: () -> Void = {}
    ) async -> WebReloadOutcome {
        guard let listed = bookByID(bookID), listed.offersWebReload else {
            return .kept(TextEncodingWording.bookGoneRefusal)
        }
        /// The library's own work stands in the way, not the address: TextMouth's own reload waits for a later turn,
        /// rather than a whole interval as after a failure.
        func waiting(_ reason: String) -> WebReloadOutcome { .kept(origin == .scheduled ? "" : reason) }

        // An action can predate the first protection check after sync.
        // Never exchange a protected book for an unattended download.
        if await OffMainWork.run({ listed.isPasswordProtected }) { return waiting(ProtectionWording.explanation) }
        // Reserve the book before looking for its package. The network
        // task alone ends too soon, before weighing and importing the copy.
        guard !webReloadQuestions.allObjects.contains(where: { $0.bookID == bookID }),
              reloadingWebBooks.insert(bookID).inserted else { return waiting(WebSourceWording.working) }
        defer { reloadingWebBooks.remove(bookID) }
        if let refusal = webReloadRefusal(of: listed) {
            if origin == .scheduled, isExtracting || StorageBoundary.shared.heldFor != nil { putOffSchedule() }
            return waiting(refusal)
        }
        // Asked with the validators of a copy that is gone, the address would say that nothing changed.
        guard await lookForWebBook(bookID) != .unclear else {
            // Translators: Last sentence of temporary cloud-operation refusal.
            return waiting(InterfaceText.line("common.tryAgainInAMoment", "Try again in a moment."))
        }
        guard let book = bookByID(bookID), let source = book.webSource else {
            return .kept(TextEncodingWording.bookGoneRefusal)
        }
        let host = FeedHost.logName(source.address)
        let transfer = Task {
            // A book not fetched here yet holds no copy for a validator to stand for.
            try await WebFetcher.fetch(
                source, conditional: !book.awaitsFirstWebLoad, discretionary: origin == .scheduled, network: network, now: now
            )
        }
        webDownloads[bookID] = transfer
        let answer = await withTaskCancellationHandler {
            await transfer.result
        } onCancel: {
            transfer.cancel()
        }
        // Cancel can win after the server finishes but before this actor
        // takes the answer. Leave a newer request for the same book alone.
        let current = webDownloads[bookID] == transfer
        if current { webDownloads[bookID] = nil }
        let stop: WebReloadOutcome? = current && !Task.isCancelled ? outdatedReload(of: book, origin: origin) : .cancelled
        if let stop {
            if case .success(.download(let copy)) = answer { WebFetcher.discard(copy) }
            return stop
        }
        let result: WebFetchResult
        do {
            result = try answer.get()
        } catch {
            let failure = error as? WebFetchError ?? .fetch(.from(error, host: FeedHost.of(source.address)))
            if origin == .scheduled, failure.postponesScheduledWork {
                DiagnosticLog.trace(.feeds, "scheduled reload of a book from \(host) put off by the network")
                putOffSchedule()
                return .kept("")
            }
            return keepCopy(of: book, because: failure.message(about: book.title), logging: failure.logName, host: host, origin: origin)
        }
        switch result {
        case .notModified(let permanentURL):
            return unchanged(book, holding: source.digest, at: now) { checked in
                // The address every permanent redirect led to is the book's from now on.
                if let permanentURL {
                    checked.address = permanentURL
                }
            }
        case .download(let download):
            return await weigh(download, against: book, now: now, host: host, origin: origin, putOffSchedule: putOffSchedule)
        }
    }

    /// Fetches the book `id` for a download, which can't ask anything.
    /// - Throws: `BookCloudError.webAddress` with why the book could not be
    ///   fetched, in sentences.
    func loadWebBook(_ id: UUID, network: FeedNetwork = .app) async throws {
        switch await reloadFromWeb(bookID: id, network: network) {
        case .cancelled:
            throw CancellationError()
        case .unchanged, .updated:
            return
        case .kept(let said):
            throw BookCloudError.webAddress(said)
        case .asks(let question):
            // No one is asked from a download: the doubtful copy is given up, and the question's own words say why.
            _ = await finishReload(question, replacing: false)
            throw BookCloudError.webAddress(SentenceWording.joined([question.message, WebSourceWording.askInBookInformation]))
        }
    }

    /// Answers `question`: with `replacing`, the copy it holds replaces the
    /// book; otherwise the copy is removed and the book stays, silently,
    /// as the listener asked.
    /// - Returns: what the reload came to; `.kept` with an empty message
    ///   when the listener kept their copy.
    func finishReload(_ question: WebReloadQuestion, replacing: Bool, now: Date = Date()) async -> WebReloadOutcome {
        // Consume this answer once. A repeated action must not discard
        // a download already being read by the first action.
        guard webReloadQuestions.contains(question) else { return .cancelled }
        webReloadQuestions.remove(question)
        guard replacing else {
            WebFetcher.discard(question.download)
            return .kept("")
        }
        guard let book = bookByID(question.bookID) else {
            WebFetcher.discard(question.download)
            return .kept(TextEncodingWording.bookGoneRefusal)
        }
        guard book.webSource == question.source, book.md5Hash == question.checksum, book.standingHTMLReading == question.reading else {
            WebFetcher.discard(question.download)
            return .kept(WebSourceWording.changedWhileReloading(bookTitle: book.title))
        }
        reloadingWebBooks.insert(book.id)
        defer { reloadingWebBooks.remove(book.id) }
        return await replace(
            book, with: question.download, now: now, host: FeedHost.logName(question.download.source.address), origin: .listener
        )
    }

    /// A listener or sync may have changed the file, its reading, address
    /// or schedule during an await. Never install the older settings over
    /// those changes. Ordinary changes of place can still follow the text.
    private func outdatedReload(of book: Book, origin: WebReloadOrigin) -> WebReloadOutcome? {
        let current = bookByID(book.id)
        if let current, current.md5Hash == book.md5Hash, current.webSource == book.webSource,
           current.standingHTMLReading == book.standingHTMLReading { return nil }
        if origin == .scheduled { return .kept("") }
        return .kept(
            current == nil ? TextEncodingWording.bookGoneRefusal : WebSourceWording.changedWhileReloading(bookTitle: book.title)
        )
    }

    /// Whether the copy at `file` is of `book`'s kind, told as the import tells it: an EPUB whose
    /// `dc:format` names eBraille is a braille book (`BookFormat.promotingEBraille`), so a web book
    /// kept as `.ebrl` reloads from an eBraille `.epub`, and an EPUB book is refused one. An EPUB
    /// may hold an audiobook too, its publisher's narration (FMT46): only its import finds that out,
    /// so an audiobook's copy is judged once it is imported (`replace`).
    private func copyIsOfBooksKind(_ file: URL, _ book: Book) -> Bool {
        guard let detected = BookFormat.detect(from: file) else { return false }
        let format = BookFormat.promotingEBraille(detected, at: file)
        return format == book.format || (format == .epub && book.format.isAudio)
    }

    /// Decides what `download`, a copy the server sent, does to `book`: it
    /// is refused when it is another kind of file, counts as unchanged when
    /// its digest is the book's, is asked about when it is a doubtful page,
    /// and otherwise replaces the book. A scheduled reload keeps the book
    /// where a listener's would ask (the user's answer to question 12). A
    /// book this device has yet to fetch has no copy to weigh against, so
    /// nothing counts as unchanged, and its kind is whatever the address
    /// gives, unless it was here before (`Book.wasNeverFetchedHere`).
    private func weigh(
        _ download: WebDownload, against book: Book, now: Date, host: String, origin: WebReloadOrigin,
        putOffSchedule: () -> Void
    ) async -> WebReloadOutcome {
        let isFirstLoad = book.awaitsFirstWebLoad
        // A file of another kind never replaces the book. What a file compressed alone holds is known
        // only once its import unpacks it, so its kind is checked then (`replace`).
        let kindIsKnownLater = book.wasNeverFetchedHere || download.isArchive || FileImportService.isCompressedFile(download.file)
        guard download.isArchive == (book.webSource?.archiveMember != nil),
              kindIsKnownLater || copyIsOfBooksKind(download.file, book) else {
            WebFetcher.discard(download)
            return keepCopy(
                of: book,
                because: WebSourceWording.kindChanged(formatName: book.format.displayName),
                logging: "the address gives another kind of file", // l10n: no (debug log text)
                host: host,
                origin: origin
            )
        }
        // The copy as it will be read, for its digest and, for a page, its size and title; and, for a page, the
        // book's own copy read the same way now, which it is compared with. The digest a page was added with is of
        // its text in the reading and by the reader of that day, so after another choice of reading, or a later
        // reader, the same page would read as changed; the record's digest serves only when the book's own copy
        // can't be read here.
        let reading = webReading(of: book)
        var ownDigest: String?
        var fetched = download
        if download.isPage {
            let own = book.bookFileURL
            let address = download.source.address
            (fetched, ownDigest) = await OffMainWork.run {
                (download.readingPage(as: reading),
                 isFirstLoad ? nil : try? WebPageText.read(pageAt: own, reading: reading, sourceURL: address).digest)
            }
            if let stop = outdatedReload(of: book, origin: origin) {
                WebFetcher.discard(download)
                return stop
            }
        }
        if !isFirstLoad, let digest = fetched.source.digest, digest == (ownDigest ?? book.webSource?.digest) {
            WebFetcher.discard(download)
            return unchanged(book, as: fetched.source, at: now)
        }
        // A page that may not be the book's is asked about first.
        if download.isPage, let doubt = Self.doubt(about: fetched.page, replacing: book) {
            // TextMouth's own reload asks nothing: the copy stays, and Book Settings says why.
            guard origin == .listener else {
                WebFetcher.discard(download)
                return keepCopy(
                    of: book, because: doubt,
                    logging: "the page may not be the book's", // l10n: no (debug log text)
                    host: host, origin: origin
                )
            }
            let question = WebReloadQuestion(book: book, download: fetched, message: doubt)
            webReloadQuestions.add(question)
            return .asks(question)
        }
        return await replace(book, with: fetched, now: now, host: host, origin: origin, putOffSchedule: putOffSchedule)
    }

    /// How `book`'s page is read when a reload reads it: its own reading,
    /// or, for a book this device never held, reader mode's article, as a
    /// page added from a web address starts (the reading is each device's
    /// own, and the other device's is not known here).
    private func webReading(of book: Book) -> HTMLReading {
        // HTML in an archive starts as a local file on each device.
        book.wasNeverFetchedHere && book.webSource?.archiveMember == nil ? .article : book.standingHTMLReading
    }

    /// Why `page`, a reloaded copy, is asked about before it replaces `book`,
    /// in the question's words; nil when it isn't. `page` is nil when the copy
    /// can't be read as a page.
    ///
    /// For a book whose package is gone (B196), nothing is here to compare the
    /// page with but what its row recorded: the digest of its text, and its
    /// title. A page with neither may be another page, which would come under
    /// the listener's place and bookmarks without a word (FU111).
    nonisolated static func doubt(about page: WebPageText.Reading?, replacing book: Book) -> String? {
        if let page, isDoubtful(page, replacing: book) { return WebSourceWording.confirmMessage }
        guard book.awaitsFirstWebLoad, !book.wasNeverFetchedHere else { return nil }
        let isTheBooks = page.map { $0.title == book.title || $0.digest == book.webSource?.digest } ?? false
        return isTheBooks ? nil : WebSourceWording.mayBeAnotherPage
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
    /// A text book a reader has open now is reloaded in place instead
    /// (`reloadInPlace`), and a book this device has yet to fetch is
    /// replaced even while its reader waits for it. TextMouth's own reload
    /// of a book the listener took up meanwhile waits instead
    /// (`scheduledReloadWaits`).
    private func replace(
        _ book: Book, with download: WebDownload, now: Date, host: String, origin: WebReloadOrigin,
        putOffSchedule: () -> Void = {}
    ) async -> WebReloadOutcome {
        if scheduledReloadWaits(for: book, origin: origin) {
            WebFetcher.discard(download)
            return .kept("")
        }
        var source = download.source
        source.lastChanged = now
        source.failedReloads = nil
        source.lastFailed = nil
        source.awaitsFirstLoad = false
        let isFirstLoad = book.awaitsFirstWebLoad
        // In place only for a file that can stand where the book's does: a compressed one is unpacked by an import.
        if !isFirstLoad, book.reloadsInPlace, isBookOpenNow(book.id), !FileImportService.isCompressedFile(download.file) {
            return await reloadInPlace(book, with: download, recording: source, host: host, origin: origin)
        }
        // What is left needs an import into the library, which a temporary book isn't in.
        guard book.belongsToSharedLibrary else {
            WebFetcher.discard(download)
            return keepCopy(
                of: book, because: TemporaryBookWording.reloadNeedsLibrary,
                logging: "a temporary book's new copy can't take its file's place", host: host, origin: origin // l10n: no (debug log text)
            )
        }
        let web = WebImportOrigin(
            source: source, reading: webReading(of: book), takesNarration: book.format.isAudio, page: download.page,
            // A book this device has yet to fetch holds no copy to protect or compare: it
            // takes what can be read, as the first device did when the address was added.
            isReload: !isFirstLoad,
            heldBook: isFirstLoad || !download.isArchive ? nil : book
        )
        var copy: Book
        switch await importWebCopy(download, as: web, toFolder: book.folderPath) {
        case .success(let imported):
            copy = imported
            // A changing headline must not rename a closed page that
            // would keep its name in an open reader. A first fetch still
            // replaces the placeholder's name with the page's own.
            if download.isPage, !book.wasNeverFetchedHere { copy.title = book.title }
        case .failure(let error) where origin == .scheduled && error is ImportCancelled:
            // Cancel stops this turn. The address worked, so leave its failure count and retry time alone.
            putOffSchedule()
            return .kept("")
        case .failure(is UnchangedArchiveBook):
            return outdatedReload(of: book, origin: origin) ?? unchanged(book, as: source, at: now)
        case .failure(let error):
            return keepCopy(of: book, because: error.localizedDescription, logging: "the new copy could not be imported", host: host, origin: origin) // l10n: no (debug log text)
        }
        if let stop = outdatedReload(of: book, origin: origin) {
            try? FileImportService.deleteBookPackage(copy)
            return stop
        }
        // The copy's kind, now that it is imported: what a compressed file held may be another kind of book,
        // and an EPUB may hold no narration for an audiobook.
        guard book.wasNeverFetchedHere || copy.format == book.format else {
            try? FileImportService.deleteBookPackage(copy)
            return keepCopy(
                of: book,
                because: WebSourceWording.kindChanged(formatName: book.format.displayName),
                logging: "the address gives another kind of file", // l10n: no (debug log text)
                host: host,
                origin: origin
            )
        }
        // Asked again: the import took time, and the listener may have opened the book or begun editing it.
        if scheduledReloadWaits(for: book, origin: origin) {
            try? FileImportService.deleteBookPackage(copy)
            return .kept("")
        }
        // A reader opened during extraction keeps its text and focus on
        // the Mac, and the book has no problem to record for it.
        if download.isArchive, !isFirstLoad, let refusal = webReloadRefusal(of: book) {
            try? FileImportService.deleteBookPackage(copy)
            return .kept(refusal)
        }
        let outcome = await replaceBook(book.id, with: copy, whileOpenInReader: isFirstLoad)
        if let reason = outcome.failureMessage {
            return keepCopy(of: book, because: reason, logging: "the new copy could not take its place", host: host, origin: origin) // l10n: no (debug log text)
        }
        DiagnosticLog.event(.storage, "\(Self.webReloadedLogTag): \(Self.logName(of: book, from: host)): the changed copy took its place")
        return updated(book, adding: outcome.message)
    }

    /// What a reload that changed `book` came to: that it was updated and,
    /// in the same message, `clauses`, what the listener needs to know of
    /// it, such as where an edit was kept. Said apart, one would cut off the
    /// other (B85).
    private func updated(_ book: Book, adding clauses: String?) -> WebReloadOutcome {
        .updated(SentenceWording.joined([WebSourceWording.updated(bookTitle: book.title), clauses].compactMap { $0 }))
    }

    /// Whether TextMouth's own reload of `book` (`origin` `.scheduled`)
    /// must wait for a later turn because the listener took the book up
    /// after the reload began: opened it, or began editing, exporting, or
    /// transcribing it (`isBookBusyForSync(_:)`, what the scheduler asks
    /// before it starts). A fetch or an import takes time, and the design's
    /// rule is that a scheduled reload never touches a book that is open or
    /// being edited: it would change the text under the listener, or end
    /// their Edit Text session, unasked. Nothing is recorded against the
    /// book, as for a reload the network puts off.
    private func scheduledReloadWaits(for book: Book, origin: WebReloadOrigin) -> Bool {
        origin == .scheduled && isBookBusyForSync(book.id)
    }

    /// Reloads `book`, which a reader has open, in place (FR69, the user's
    /// answer to question 8): `download`'s file takes the place of the
    /// book's own inside its package, and the book's text is read again
    /// from it as Redo Text Extraction reads an open book
    /// (`readTextAgain(bookID:choosing:access:)` with `.reloadedFile`): its
    /// places move with the text, the reader shows the new text at its
    /// place moved, an Edit Text change is kept beside it, and a failure
    /// puts the old file back. The book keeps its package, its file's name,
    /// its title, and its details; its web record takes `source`, and its
    /// checksum is the new file's, also where another book has that one (B218).
    private func reloadInPlace(
        _ book: Book, with download: WebDownload, recording source: WebSource, host: String, origin: WebReloadOrigin
    ) async -> WebReloadOutcome {
        let reread = await readTextAgain(bookID: book.id, choosing: .reloadedFile(download.file))
        // Whatever the re-read left in the download's folder goes with it.
        WebFetcher.discard(download)
        guard case .success(let clauses) = reread else {
            let reason = reread.failureMessage ?? TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil)
            return keepCopy(of: book, because: reason, logging: "the new copy could not be read in its place", host: host, origin: origin) // l10n: no (debug log text)
        }
        let file = book.bookFileURL
        let checksum = await OffMainWork.run { try? FileImportService.md5Hash(of: file) }
        updateBook(id: book.id) { row in
            // The open reader has already taken the new file. Keep even
            // a switch back to manual reload made during the re-read.
            var source = source
            source.reloadHours = row.webSource?.reloadHours
            row.webSource = source
            if let checksum { row.md5Hash = checksum }
        }
        workKept(book.id)
        return updated(book, adding: clauses)
    }

    /// What the log calls `book`, loaded from `host`, which says as much of
    /// a book it may not name as its title would.
    private static func logName(of book: Book, from host: String) -> String {
        book.opaqueLogTag ?? "\(book.title) (\(host))"
    }

    /// Records that `book`'s copy was kept for `reason`, a sentence, in its
    /// web record, for Book Settings, and in the debug log, as
    /// `logReason` in English; returns the outcome that says so, or the
    /// reason alone for a book with no copy here. A scheduled reload's
    /// failure is counted too, for the book's row
    /// (`WebSource.couldNotBeReloaded`, FR69).
    private func keepCopy(
        of book: Book, because reason: String, logging logReason: String, host: String, origin: WebReloadOrigin
    ) -> WebReloadOutcome {
        updateBook(id: book.id) { row in
            row.webSource?.lastProblem = reason
            if origin == .scheduled {
                // Read before the write: an assignment through `row.webSource?` holds `row` for its whole length.
                let failures = (row.webSource?.failedReloads ?? 0) + 1
                row.webSource?.failedReloads = failures
            }
        }
        DiagnosticLog.event(.storage, "\(Self.webReloadKeptLogTag): \(Self.logName(of: book, from: host)): \(logReason)")
        return .kept(book.awaitsFirstWebLoad ? reason : WebSourceWording.notReloaded(bookTitle: book.title, reason: reason))
    }

    /// Records that the address of `book` was asked at `now` and answered
    /// with the copy the book holds: the check's time, no problem, and
    /// whatever `change` sets besides. `digest` is that of the file the
    /// answer is about: an archive can change while this book in it stays.
    /// The answer stands for the archive's other books that came from the
    /// same file, so their own schedules needn't fetch it once for each.
    private func unchanged(
        _ book: Book, holding digest: String?, at now: Date, _ change: (inout WebSource) -> Void
    ) -> WebReloadOutcome {
        for id in [book.id] + othersFromTheArchive(of: book, holding: digest) {
            updateBook(id: id) { row in
                guard var source = row.webSource else { return }
                source.lastChecked = now
                source.lastProblem = nil
                source.failedReloads = nil
                source.lastFailed = nil
                if source.archiveMember != nil { source.digest = digest }
                change(&source)
                row.webSource = source
            }
        }
        return .unchanged(WebSourceWording.unchanged(bookTitle: book.title))
    }

    /// The other books that came from the archive at `book`'s address when
    /// its file had `digest`; none for a book that came from no archive. One
    /// that is being reloaded now would take a new record for a change.
    private func othersFromTheArchive(of book: Book, holding digest: String?) -> [UUID] {
        guard let digest, let source = book.webSource, source.archiveMember != nil else { return [] }
        return library.libraryBooks.filter { other in
            guard other.id != book.id, !reloadingWebBooks.contains(other.id), let its = other.webSource else { return false }
            // Sharing a validator requires the same request URL. Add's
            // looser duplicate comparison can also match a different server.
            return its.archiveMember != nil && !its.awaitsFirstLoad && its.digest == digest && its.address == source.address
        }.map(\.id)
    }

    /// The same of a copy that was fetched as `source`, whose validators are
    /// kept for the next reload.
    private func unchanged(_ book: Book, as source: WebSource, at now: Date) -> WebReloadOutcome {
        unchanged(book, holding: source.digest, at: now) { checked in
            checked.address = source.address
            checked.finalAddress = source.finalAddress
            checked.etag = source.etag
            checked.lastModified = source.lastModified
        }
    }

    /// The tag that begins the log line of a book reloaded from the web
    /// with a changed copy.
    nonisolated static let webReloadedLogTag = "WEB_RELOADED"

    /// The tag that begins the log line of a reload that kept the book's
    /// copy, with why.
    nonisolated static let webReloadKeptLogTag = "WEB_RELOAD_KEPT"
}
