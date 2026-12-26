import Foundation
import TextMouthBase
import TextMouthSearch

/// The words of the iPhone's Search Library screen and of the button that
/// opens it (DR01). The field, the switches, the status line, the progress,
/// Stop, the books' headings, and every result's row read the Mac's own
/// words (`LibrarySearchWording`, `BookSearchWording`); only what the phone
/// adds sits here, each a full, plain sentence that says what a control does
/// and never a gesture.
enum PhoneLibrarySearchVocabulary {
    /// The button's label and the screen's title: the Mac's window's and
    /// command's name, "Search Library".
    static var title: String { LibrarySearchWording.windowTitle }

    /// The button's hint.
    static var buttonHint: String {
        // Translators: Hint of the Search Library button at the top of the iPhone's Library screen. Search Library is the screen's name.
        InterfaceText.line("phoneLibrarySearch.buttonHint", "Opens a search of the text of every book in the library.")
    }

    /// How long typing must pause before a search runs and its count is
    /// said: the second Search in Book waits on the iPhone
    /// (`PhoneBookSearchVocabulary.typingPause`), so that a listener typing
    /// with a display or Braille Screen Input is not told a count between
    /// letters. The Mac waits about a third of a second.
    static let typingPause: Duration = PhoneBookSearchVocabulary.typingPause
}

/// The names VoiceOver's focus goes by on the Search Library screen: each
/// control's own, and, for a result or a Show All row, the row's ID in the
/// list (`LibrarySearchMatchRow.id`, `LibrarySearchSection.showAllRowID`),
/// which the rotors' entries name too. A row's ID begins with its book's
/// UUID or with "show-all:", so none is a control's name.
enum PhoneLibrarySearchElement {
    /// The search field.
    static let field = "control:field" // l10n: no (an identifier)
    /// The status line.
    static let status = "control:status" // l10n: no (an identifier)
    /// The Match Case switch.
    static let matchCase = "control:match-case" // l10n: no (an identifier)
    /// The Regular Expression switch.
    static let regularExpression = "control:regular-expression" // l10n: no (an identifier)
    /// The Search in row, which opens the sheet of places to search.
    static let searchIn = "control:search-in" // l10n: no (an identifier)
    /// The progress bar, shown while a search runs.
    static let progress = "control:progress" // l10n: no (an identifier)
    /// Stop, shown while a search runs.
    static let stop = "control:stop" // l10n: no (an identifier)

    /// Whether `element` is one the screen shows only while a search runs,
    /// so that it goes from under VoiceOver as the search ends.
    static func goesWhenTheSearchEnds(_ element: String?) -> Bool {
        element == progress || element == stop
    }
}

/// The choices of the iPhone's Search in sheet (DR02), made here so the Mac's
/// test host tests them: the Mac's own choices under the Mac's own titles.
enum PhoneLibrarySearchChoices {
    /// The places to search while the Library shows `place`: the whole
    /// library, then the folder or view shown, by its kind and name.
    static func scopes(showing place: LibrarySearchPlace?) -> [PhoneChoice<LibrarySearchScope>] {
        LibrarySearchScope.allCases.map { PhoneChoice(id: $0, label: $0.title(showing: place)) }
    }
}

/// Which row VoiceOver's focus goes to on the Search Library screen, decided
/// from the list alone, so the Mac's test host tests it. Focus moves only as
/// the consequence of the person's own step (DR01): coming back from a book
/// they opened, asking for all of a book's matches, or a control they stood
/// on going away.
enum PhoneLibrarySearchRows {
    /// Every row focus can go to, in the list's order: each book's matches,
    /// then its Show All row when it has one.
    static func ids(in sections: [LibrarySearchSection]) -> [String] {
        sections.flatMap { section in
            section.rows.map(\.id) + (section.more == .showAll ? [section.showAllRowID] : [])
        }
    }

    /// The row focus goes to once Show All has listed a book's matches, in
    /// place of the Show All row, which is gone: the first match it added
    /// after the `shownBefore` the list showed, so the listener reads on
    /// from where they were; the book's last match when it added none; nil
    /// when the book lists no match.
    static func rowAfterShowAll(in section: LibrarySearchSection, shownBefore: Int) -> String? {
        let rows = section.rows
        guard !rows.isEmpty else { return nil }
        return rows[min(max(0, shownBefore), rows.count - 1)].id
    }

    /// Whether VoiceOver's focus leaving `element` means the listener moved
    /// off the Show All row of the book `bookID` while that row still shows
    /// in `sections`, wherever they went: a match, a control, or a heading
    /// or Back, which the screen does not name. A step of theirs: the
    /// matches Show All then lists draw no focus, which stays where they
    /// went (DR01's check). The row going from under focus once its matches
    /// are listed is no such step: by then the book no longer offers Show
    /// All.
    static func movedOffShowAll(of bookID: UUID, leaving element: String?, in sections: [LibrarySearchSection]) -> Bool {
        guard let section = sections.first(where: { $0.id == bookID }) else { return false }
        return section.more == .showAll && element == section.showAllRowID
    }
}

/// Opens a result of the iPhone's Search Library: the book, in the reader's
/// screen, at the match.
///
/// It asks the book's reader to move to the match, as the Mac's window does
/// (`LibrarySearchJumpRequests`: a reader already open for the book claims
/// the request at once, and a new one as its book has loaded), then opens
/// the book in the session and shows the reader's screen over Search
/// Library's, so Back returns to the results. A book the session refuses
/// (it left the library a moment ago) leaves no request waiting, so opening
/// it another way later never jumps to an old match.
///
/// Its two steps on the app are closures, so the iPhone's unit tests drive
/// it without a session.
@MainActor
struct PhoneLibrarySearchOpener {
    /// Where the request to move waits for the book's reader.
    let requests: LibrarySearchJumpRequests
    /// Opens the book in the session, counted as opened; false when the
    /// session refused it.
    let openBook: @MainActor (UUID) -> Bool
    /// Shows the reader's screen.
    let showReader: @MainActor () -> Void

    /// Opens `row`'s book at its match, found by `query` searched with
    /// `options`.
    func open(_ row: LibrarySearchMatchRow, query: String, options: TextSearchOptions) {
        requests.request(bookID: row.book.id, match: row.match, query: query, options: options)
        guard openBook(row.book.id) else {
            requests.discard(for: row.book.id)
            return
        }
        showReader()
    }
}

extension PhoneLibrarySearchOpener {
    /// The opener of `app`: the book opens in its session, and its
    /// navigation shows the reader. The book counts as opened at once, as
    /// one moved by a sheet of the reader does (`PhoneReaderModel.noteJumped`):
    /// the listener chose this place in it, so Back to the results leaves the
    /// book open at the match instead of closing it as one opened by mistake.
    /// `requests` is the app's store, which every reader of the session
    /// claims from, unless a test gives its own.
    init(app: PhoneAppModel, requests: LibrarySearchJumpRequests? = nil) {
        self.init(
            requests: requests ?? .shared,
            openBook: { [weak app] bookID in
                guard let app, let book = app.library.bookByID(bookID), app.session.open(book) != nil else { return false }
                app.session.noteBookEngaged()
                return true
            },
            showReader: { [weak app] in app?.showReader() }
        )
    }
}

/// Makes the iPhone's Search Library model (DR01): the Mac's own
/// (`LibrarySearchModel`), over the Mac's engine, text store, limits, and
/// words, with the three things the phone does its own way: typing pauses
/// for a second before a search (`PhoneLibrarySearchVocabulary.typingPause`),
/// each finished search's status is said after VoiceOver's own speech
/// rather than over it (`PhoneAnnouncer.say`), and a result opens in the
/// reader's screen (`PhoneLibrarySearchOpener`).
@MainActor
enum PhoneLibrarySearch {
    /// A model searching `books`, opening results with `opener`.
    /// - Parameters:
    ///   - books: The books to search, in the order they are listed, asked
    ///     as each search starts.
    ///   - opener: Opens a result's book at its match.
    ///   - runner: Runs a search; the engine, over the app's store, unless a
    ///     test gives its own.
    ///   - sweep: Sweeps the search texts after a search that finished; the
    ///     app's store's unless a test gives its own.
    ///   - typingPause: How long typing must pause before a search, when a
    ///     test gives a shorter one than the phone's second.
    ///   - announce: Says a finished search's status; after VoiceOver's
    ///     current speech unless a test listens instead.
    static func makeModel(
        source: LibrarySearchSource,
        opener: PhoneLibrarySearchOpener,
        runner: @escaping LibrarySearchModel.Runner = LibrarySearchModel.engineRunner(store: .shared),
        sweep: @escaping LibrarySearchModel.Sweep = LibrarySearchModel.storeSweep(store: .shared),
        typingPause: Duration? = nil,
        announce: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.say($0) }
    ) -> LibrarySearchModel {
        LibrarySearchModel(
            source: source,
            runner: runner,
            sweep: sweep,
            opener: { row, query, options in opener.open(row, query: query, options: options) },
            debounceInterval: typingPause ?? PhoneLibrarySearchVocabulary.typingPause,
            announce: announce
        )
    }

    /// The model of `app`: it searches the books of the app's library as
    /// the Mac's window does (`LibrarySearchModel.searchableBooks(in:)`: the
    /// library's own books in the order of their titles, transcribed
    /// audiobooks among them, and no feed's items), and opens results in the
    /// app's reader.
    static func makeModel(for app: PhoneAppModel) -> LibrarySearchModel {
        makeModel(
            source: app.library.librarySearchSource,
            opener: PhoneLibrarySearchOpener(app: app),
            runner: appRunner
        )
    }

    /// The engine, over the app's store. For a UI test that asks, each search
    /// goes on once it has searched its books, until it is stopped.
    private static var appRunner: LibrarySearchModel.Runner {
        let engine = LibrarySearchModel.engineRunner(store: .shared)
        #if os(iOS) && DEBUG
        if PhoneLaunchRequest.holdsSearches(ProcessInfo.processInfo.environment) {
            return { query, options, books, limits, isCancelled, report in
                let outcome = engine(query, options, books, limits, isCancelled, report)
                while !isCancelled() { Thread.sleep(forTimeInterval: 0.05) }
                return outcome
            }
        }
        #endif
        return engine
    }
}
