import Combine
import SwiftUI
import TextMouthFeeds
import TextMouthParsers

// MARK: - The Reading Pop-up's Model (FR67)

/// What Book Settings' Reading pop-up shows and does for one HTML book
/// or web archive (FR67): how its page is read now, reader mode's article
/// alone or the whole page; the confirmation another reading asks for; and
/// the re-read. It shares the Text Encoding pop-up's view, alert, and checks
/// (`BookRereadChoosing`, `RereadChoiceFlow`).
///
/// A book set to Article only in whose page no article is found is read
/// whole, and the pop-up says so under itself (`showsNoArticleNote`).
@MainActor
final class HTMLReadingChoiceModel: ObservableObject, BookRereadChoosing {
    /// The reading the book's page has now.
    @Published private(set) var reading: HTMLReading
    /// Whether the book is set to Article only but its page holds no
    /// article reader mode can find, so the whole page is read.
    @Published private(set) var showsNoArticleNote = false

    /// The choice, its confirmation, and the re-read, as every re-read
    /// pop-up runs them.
    let flow: RereadChoiceFlow<HTMLReading>
    /// Forwards the flow's changes to this model's observers.
    private var flowChanges: AnyCancellable?

    /// The pop-up of `book`, in `library`.
    init(book: Book, library: LibraryViewModel, access: MaintenanceFileAccess = .live) {
        flow = RereadChoiceFlow(bookID: book.id, library: library, access: access)
        reading = book.standingHTMLReading
        flowChanges = flow.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    // MARK: The Flow's State

    /// The choice the listener made and has not confirmed yet, while the
    /// confirmation asks.
    var pending: RereadConfirmation<HTMLReading>? { flow.pending }
    /// Whether a re-read is under way.
    var isWorking: Bool { flow.isWorking }
    /// Why the last choice changed nothing; nil when there is nothing to say.
    var failureMessage: String? { flow.failureMessage }
    /// When the pop-up last said or cleared its failure message
    /// (`RereadFailureOrder`).
    var failureStamp: Int { flow.failureStamp }

    // MARK: The Pop-up

    /// Article only, then Whole page.
    var items: [HTMLReading] { HTMLReading.allCases }
    /// The item shown as selected: how the book is read now.
    /// A sync can change the reading while the phone list is open, even
    /// between tapping an option and asking for confirmation.
    var selection: HTMLReading {
        #if os(iOS)
        flow.library.bookByID(flow.bookID)?.standingHTMLReading ?? reading
        #else
        reading
        #endif
    }
    /// The name `item` is listed by: "Article only" or "Whole page".
    func name(of item: HTMLReading) -> String { HTMLReadingWording.name(of: item) }
    /// Not while a re-read is under way.
    var isEnabled: Bool { !isWorking }

    /// Reads how the book is read now from the library's row, and, for a
    /// book set to Article only, whether its page holds an article, which
    /// is looked for off the main actor in the book's file, never
    /// downloaded for it. A book gone from the library leaves the pop-up as
    /// it is.
    func load() async {
        guard let book = flow.library.bookByID(flow.bookID) else { return }
        reading = book.standingHTMLReading
        guard reading == .article else {
            showsNoArticleNote = false
            return
        }
        let access = flow.access
        let missing = await OffMainWork.run { Self.findsNoArticle(in: book, access: access) }
        #if os(iOS)
        // A newer choice can finish before the old article search.
        guard !Task.isCancelled, selection == .article else { return }
        #endif
        showsNoArticleNote = missing
    }

    /// Whether reader mode finds no article in `book`'s page; false when the
    /// file can't be read here (it is only in the cloud, or unreadable), so
    /// nothing is claimed of a page that was not looked at.
    nonisolated static func findsNoArticle(in book: Book, access: MaintenanceFileAccess) -> Bool {
        guard access.fileInCloud(of: book, reading: .all) == nil else { return false }
        let file = book.bookFileURL
        let html: String?
        switch book.format {
        case .html:
            html = try? TextFileDecoder.readText(at: file, format: .html, policy: book.recordedTextEncodingRecord().policy)
        case .webarchive:
            html = (try? WebArchiveReader.mainPage(of: file)).flatMap { $0.isHTML ? $0.text : nil }
        default:
            html = nil
        }
        guard let html else { return false }
        // Searched as the book's readers search it, at its address and to the length its request allows.
        let request = book.htmlArticleRequest
        return HTMLReaderMode.article(
            inPage: html, pageURL: request?.sourceURL, searchingLongPages: request?.searchesLongPages ?? false
        ) == nil
    }

    // MARK: Choosing

    /// The listener chose `item`: another reading is asked about first, or
    /// refused with the reason shown and announced.
    func choose(_ item: HTMLReading) async {
        guard item != selection, isEnabled else { return }
        await flow.choose(item)
    }

    /// "Read “Ledger” again as Article only?"
    func confirmTitle(for option: HTMLReading) -> String {
        TextEncodingWording.confirmTitle(
            bookTitle: flow.library.bookByID(flow.bookID)?.title ?? "", readingName: HTMLReadingWording.name(of: option)
        )
    }

    /// The confirmation's message: what the re-read does to the book's
    /// text and places, an edit kept and Edit Text stopping included.
    func confirmMessage(for confirmation: RereadConfirmation<HTMLReading>) -> String {
        HTMLReadingWording.confirmMessage(keepsText: confirmation.keepsText, stopsEditing: confirmation.stopsEditing)
    }

    /// The listener confirmed `option`: the book is read again in it, and
    /// the pop-up shows what the book is read in afterwards.
    func confirm(_ option: HTMLReading) async {
        await flow.confirm(choosing: .htmlReading(option)) { await self.load() }
    }

    /// The confirmation closed without the listener confirming: nothing
    /// changes.
    func cancel() {
        flow.cancel()
    }
}

// MARK: - Reload's Model (FR67)

/// What Book Settings' Reload from Web button does for one book added
/// from a web address (FR67): the reload, what it came to, said and shown,
/// and the question a doubtful copy asks before it replaces the book.
@MainActor
final class WebReloadModel: ObservableObject {
    /// The book's web address and what was learnt of it, as the library
    /// holds it now; nil for a book added any other way.
    var source: WebSource? {
        #if os(iOS)
        // Book Settings observes the library on the phone. Use the
        // same current interval for the checkmark and the no-change test.
        library.bookByID(bookID)?.webSource
        #else
        lastSource
        #endif
    }
    /// The Mac pop-up refreshes after this model's own reloads and edits.
    @Published private var lastSource: WebSource?
    /// Whether a reload is under way.
    @Published private(set) var isWorking = false
    /// This book has an address request, even if a menu started it.
    @Published private(set) var canCancel = false
    /// What the last reload came to, in a sentence; nil before one.
    @Published private(set) var message: String?
    /// Whether `message` says the book's copy was kept for a problem.
    @Published private(set) var messageIsFailure = false
    /// The question a doubtful copy asks, while its alert shows.
    @Published var question: WebReloadQuestion?

    /// The book reloaded.
    let bookID: UUID
    /// The library the book is in, which reloads it.
    let library: LibraryViewModel
    /// The network asked: the app's, unless a test passes a stubbed one.
    private let network: FeedNetwork
    /// Says what a reload came to, when a test listens; VoiceOver when nil.
    private let announce: (@MainActor (String) -> Void)?
    /// Whether a reader had the book open as the last reload began.
    private var wasOpen = false

    /// The model of `book`, in `library`.
    init(
        book: Book,
        library: LibraryViewModel,
        network: FeedNetwork = .app,
        announce: (@MainActor (String) -> Void)? = nil
    ) {
        bookID = book.id
        self.library = library
        self.network = network
        self.announce = announce
        lastSource = book.webSource
        library.$webDownloads.map { [id = book.id] active in active[id] != nil }
            .removeDuplicates().assign(to: &$canCancel)
    }

    /// The same button can stop the download until the reply is taken.
    /// If the reply won the race, never start a new reload here.
    func cancelDownload() {
        if let words = library.cancelWebDownload(for: bookID) { show(words, isFailure: false) }
    }

    /// Reloads the book from its address, saying first that the address is
    /// being asked and then what came of it; does nothing while a reload is
    /// under way.
    func reload() async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        wasOpen = library.isBookOpenNow(bookID)
        say(WebSourceWording.working)
        take(await library.reloadFromWeb(bookID: bookID, network: network))
    }

    /// Sets how often TextMouth reloads the book by itself (FR69) to
    /// `choice`, the Reload pop-up's: its hours, or none for only when
    /// asked. The change is the listener's, so the sync takes it to their
    /// other devices (`SyncBookField.source`). A change of schedule clears
    /// the count of failed reloads and when the last failed, so the row's
    /// note starts over with it and the book is asked at the scheduler's
    /// next look.
    func setReloadChoice(_ choice: WebReloadChoice) {
        let stored = choice.hours
        guard stored != source?.reloadHours else { return }
        library.updateBook(id: bookID) { book in
            book.webSource?.reloadHours = stored
            book.webSource?.failedReloads = nil
            book.webSource?.lastFailed = nil
        }
        lastSource = library.bookByID(bookID)?.webSource
    }

    /// Answers the question asked: `replacing` puts the copy fetched in the
    /// book's place; otherwise the book stays, and nothing is said.
    func answer(_ asked: WebReloadQuestion, replacing: Bool) async {
        question = nil
        isWorking = true
        take(await library.finishReload(asked, replacing: replacing))
    }

    /// Shows and says what `outcome` came to, and reads the book's web
    /// record again.
    private func take(_ outcome: WebReloadOutcome) {
        isWorking = false
        lastSource = library.bookByID(bookID)?.webSource
        switch outcome {
        case .cancelled:
            // The control that stopped the request already said so.
            break
        case .unchanged(let said), .updated(let said):
            show(said, isFailure: false)
        case .kept(let said):
            // The listener's own "keep my copy" has nothing to say.
            show(said.isEmpty ? nil : said, isFailure: true)
        case .asks(let asked):
            question = asked
        }
    }

    /// Shows `said` in the sheet and says it once.
    private func show(_ said: String?, isFailure: Bool) {
        message = said
        messageIsFailure = isFailure
        if let said {
            say(said)
        }
    }

    /// Says `words` of the reload, as a menu's reload says them.
    private func say(_ words: String) {
        library.sayOfReload(words, of: bookID, wasOpen: wasOpen, by: announce)
    }
}

// MARK: - Book Settings' Web Rows (FR67)

/// The rows Book Settings shows for an HTML book or a book added from a
/// web address (FR67), on the Mac and the iPhone alike, each a control or a
/// line of text of its own for VoiceOver, in this order:
/// - the Reading pop-up, for an HTML book or a web archive ("Article only,
///   Reading, pop-up button"), with a note under it when no article is found;
/// - the web address the book came from;
/// - the Reload pop-up, how often TextMouth reloads the book by itself
///   ("Only when I ask, Reload, pop-up button", how a book starts, FR69);
/// - Reload from Web, with its hint;
/// - what the last reload came to, or why an earlier one kept the copy.
///
/// Phase 4's "run the page's scripts" switch belongs between the Reload
/// pop-up and Reload from Web.
///
/// A temporary book (FR131) has no Reload pop-up, since TextMouth reloads only
/// the library's books by itself, and has Reload from Web where its menus do.
///
/// The rows own their models, and tell their sheet through `isBusy` while a
/// re-read or a reload runs, so the sheet can stay open until it ends.
struct BookWebRows: View {
    /// The book, as the sheet opened with it.
    let book: Book
    #if os(iOS)
    /// Follow a sync even while another sheet covers these rows.
    @ObservedObject private var library: LibraryViewModel
    #endif
    /// The Reading pop-up's work.
    @StateObject private var reading: HTMLReadingChoiceModel
    /// Reload's work.
    @StateObject private var reload: WebReloadModel
    /// Whether a re-read or a reload is under way, for the sheet around the rows.
    @Binding var isBusy: Bool

    /// The rows of `book`, in `library`.
    init(book: Book, library: LibraryViewModel, isBusy: Binding<Bool> = .constant(false)) {
        self.book = book
        #if os(iOS)
        self.library = library
        #endif
        _reading = StateObject(wrappedValue: HTMLReadingChoiceModel(book: book, library: library))
        _reload = StateObject(wrappedValue: WebReloadModel(book: book, library: library))
        _isBusy = isBusy
    }

    /// Whether `book` has any web row to show.
    nonisolated static func hasRows(for book: Book) -> Bool {
        book.offersHTMLReadingChoice || book.webSource != nil
    }

    /// Only a changed reading needs another article search. The Mac
    /// loads once on appearance as before.
    private var readingToLoad: HTMLReading? {
        #if os(iOS)
        library.bookByID(book.id)?.standingHTMLReading
        #else
        nil
        #endif
    }

    var body: some View {
        Group {
            if book.offersHTMLReadingChoice {
                readingRows
            }
            if let source = reload.source {
                sourceRows(source)
            }
        }
        .onChange(of: reading.isWorking || reload.isWorking) { _, busy in
            isBusy = busy
        }
        .task(id: readingToLoad) {
            #if os(iOS)
            // A confirmed re-read already calls load after it commits.
            guard !reading.isWorking else { return }
            #endif
            if book.offersHTMLReadingChoice {
                await reading.load()
            }
        }
    }

    /// The Reading pop-up, its note when no article is found, its refusal,
    /// and its work.
    @ViewBuilder
    private var readingRows: some View {
        BookRereadPopUp(model: reading, label: HTMLReadingWording.bookInfoLabel, hint: HTMLReadingWording.popUpHint)
        if reading.showsNoArticleNote {
            Text(HTMLReadingWording.noArticleNote)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        OperationFailureNotice(message: reading.failureMessage)
        if reading.isWorking {
            SheetWorkIndicator(label: TextEncodingWording.workingLabel)
        }
    }

    /// The address, Reload from Web, and what a reload came to.
    @ViewBuilder
    private func sourceRows(_ source: WebSource) -> some View {
        LabeledContent(WebSourceWording.addressRow) {
            Text(source.address.absoluteString)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        if book.belongsToSharedLibrary {
            reloadSchedule(source)
        }
        if book.belongsToSharedLibrary || book.offersWebReload {
            reloadButton
        }
        if reload.isWorking {
            SheetWorkIndicator(label: WebSourceWording.working)
        }
        if let message = reload.message {
            if reload.messageIsFailure {
                OperationFailureNotice(message: message)
            } else {
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if let problem = source.lastProblem {
            // Why an earlier reload kept the copy, until one succeeds.
            OperationFailureNotice(message: problem)
        }
    }

    /// How often the book reloads by itself: one pop-up of the user's six choices (FR69, question 13 of
    /// November 29). An interval none of them is shows as the nearest, and stays stored until one is picked.
    private func reloadSchedule(_ source: WebSource) -> some View {
        ChoicePicker(
            WebSourceWording.reloadScheduleLabel,
            selection: Binding(
                get: { WebReloadChoice.shown(forStoredHours: source.reloadHours) },
                set: { reload.setReloadChoice($0) }
            ),
            values: WebReloadChoice.allCases, named: WebSourceWording.reloadChoiceName
        )
        .pickerStyle(.menu)
        // The label is spoken from the control itself: a pop-up button takes no label from the picker's title.
        .accessibilityLabel(WebSourceWording.reloadScheduleLabel)
        .accessibilityHint(WebSourceWording.reloadScheduleHint)
        .disabled(reload.isWorking)
    }

    /// Reload from Web, which stops the download while one runs: one button
    /// in the same position for keyboard and VoiceOver.
    private var reloadButton: some View {
        let stopsDownload = reload.canCancel
        return Button(stopsDownload ? WebSourceWording.cancelDownload : WebSourceWording.reloadButton) {
            if stopsDownload {
                reload.cancelDownload()
            } else {
                Task { await reload.reload() }
            }
        }
        .accessibilityHint(stopsDownload ? ReaderViewWording.cancelDownloadHint : WebSourceWording.reloadHint)
        .disabled(!stopsDownload && (reload.isWorking || reading.isWorking))
        .modifier(WebReloadQuestionAlert(reload: reload))
    }
}

// MARK: - The Question Before a Doubtful Copy Replaces the Book

/// Asks the question of `reload` in an alert, while it has one. Escape and
/// Return both give the answer that changes nothing (`alertWithSafeKeys`), and
/// Replace has no key.
struct WebReloadQuestionAlert: ViewModifier {
    /// The reload that asks.
    @ObservedObject var reload: WebReloadModel

    func body(content: Content) -> some View {
        #if os(macOS)
        // The alert ends the question before an answer's action runs, so each action holds the question itself.
        let asked = reload.question
        content.alertWithSafeKeys(
            asked?.title ?? "", message: asked?.message ?? "", isPresented: isAsking,
            cancel: asked?.safeAnswer ?? "", answer: WebSourceWording.replaceButton,
            onCancel: { answer(asked, replacing: false) },
            action: { answer(asked, replacing: true) }
        )
        #else
        content.alert(reload.question?.title ?? "", isPresented: isAsking, presenting: reload.question) { asked in
            Button(WebSourceWording.replaceButton, role: .destructive) { answer(asked, replacing: true) }
            Button(asked.safeAnswer, role: .cancel) { answer(asked, replacing: false) }
        } message: { asked in
            Text(asked.message)
        }
        #endif
    }

    /// Whether the alert is up; false once it closes, which ends the question.
    private var isAsking: Binding<Bool> {
        .droppingRepeats(get: { reload.question != nil }, set: { if !$0 { reload.question = nil } })
    }

    /// Has the reload do what the listener answered to `asked`.
    private func answer(_ asked: WebReloadQuestion?, replacing: Bool) {
        guard let asked else { return }
        Task { await reload.answer(asked, replacing: replacing) }
    }
}
