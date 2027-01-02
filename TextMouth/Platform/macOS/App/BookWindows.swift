import AppKit

/// The Mac's windows that show a book, its readers and its audio editor,
/// which close as the listener removes the book (B273). One left open would
/// play on a book that is gone, or keep edits of audio that is gone.
///
/// A removal reaches them through its library (`attach(to:)`), as the
/// iPhone's reaches the one session there.
@MainActor
final class BookWindows {
    /// The app's windows.
    static let shared = BookWindows()

    /// The readers in windows, for as long as their windows keep them.
    private let readers = NSHashTable<ReaderViewModel>.weakObjects()
    /// The audio editor's windows.
    private let editors: AudioEditorWindowController
    /// The library whose books the windows show, once a Library window has
    /// come up with it.
    private(set) weak var library: LibraryViewModel?
    /// Opens the window of a book that has none.
    private let router: LibraryWindowRouter
    /// Where a book that is to play as soon as it has loaded is asked for.
    private let autoplayRequests: ReaderAutoplayRequests

    /// Closes the readers noted and the windows of `editors`, and opens books
    /// through `router` and `autoplayRequests`: the app's own, unless a test
    /// gives others.
    init(
        editors: AudioEditorWindowController = .shared, router: LibraryWindowRouter = .shared,
        autoplayRequests: ReaderAutoplayRequests = ReaderAutoplayRequest.sharedStore
    ) {
        self.editors = editors
        self.router = router
        self.autoplayRequests = autoplayRequests
    }

    /// Lets the removals of `library` close these windows, and its questions
    /// ask of them.
    func attach(to library: LibraryViewModel) {
        self.library = library
        library.readerCloser = { [weak self] in self?.close($0) }
        library.playingBookID = { [weak self] in self?.playingBookID }
        library.unsavedEditsReview = { [weak self] in self?.editors.reviewBeforeRemoval(of: $0) }
        library.audioEditorIsAtWork = { [weak self] in self?.editors.isAtWork(on: $0) == true }
    }

    /// Notes `reader`, which its window has just found.
    func note(_ reader: ReaderViewModel) {
        readers.add(reader)
    }

    /// The readers whose windows are open.
    private var openReaders: [ReaderViewModel] { readers.allObjects.filter { !$0.hasClosed } }

    /// The reader that a window plays now, or nil.
    private var heardReader: ReaderViewModel? { openReaders.first(where: \.isHeard) }

    /// The book that a window plays now, or nil.
    private var playingBookID: UUID? { heardReader?.book.id }

    /// The reader that a command from outside TextMouth's windows reaches,
    /// such as an action in Shortcuts: the one heard, or else the one whose
    /// window is in front of the others.
    func readerInReach(frontToBack windows: [NSWindow] = NSApp.orderedWindows) -> ReaderViewModel? {
        let open = openReaders
        return heardReader ?? windows.firstResult { window in open.first { $0.hostWindow === window } }
    }

    /// Plays the book in reach for a command from outside TextMouth's windows;
    /// one that plays, plays on. With no book open, the one last read opens in
    /// a window of its own, and plays once it has loaded, as a press of Play
    /// there would.
    /// - Returns: False when there is no book to play.
    func playFromAnywhere() -> Bool {
        let reader = readerInReach()
        if let reader, !reader.isYetToLoad {
            reader.playUnlessUnderWay()
            return true
        }
        guard let book = reader?.book ?? library?.lastOpenedBook else { return false }
        // Asked for by the book itself, as a play that waits for its loading
        // is (`ReaderViewModel.claimAutoplayRequest()`).
        autoplayRequests.request(for: book.id, from: book.id)
        router.route(.openBookWindow(book.id))
        return true
    }

    /// Whether a play still waits for its book's window to open, or for the
    /// book to load.
    var aPlayWaits: Bool { autoplayRequests.hasRequests }

    /// Pauses the book heard, for a command from outside TextMouth's windows,
    /// and takes back every play that waits for its book to load, which would
    /// break the silence.
    func pauseFromAnywhere() {
        autoplayRequests.discard { _ in true }
        heardReader?.pause()
    }

    /// Closes the windows of the book `bookID`. Each reader stops and saves
    /// its place first, at once: SwiftUI tells it of its closed window only
    /// later, when the book's files may have gone. An editor that would lose
    /// something stays (`AudioEditorWindowController.closeEditor(of:)`).
    func close(_ bookID: UUID) {
        for reader in readers.allObjects where reader.book.id == bookID && !reader.hasClosed {
            reader.close()
            // A window that went on to another book is that book's reader's.
            if !reader.hasSwitchedWindow { reader.hostWindow?.closeWithSheets() }
        }
        editors.closeEditor(of: bookID)
    }
}

extension NSWindow {
    /// Closes the window, and first every sheet on it, which would stay on
    /// the screen without it.
    func closeWithSheets() {
        endSheets()
        close()
    }

    /// Ends the window's sheets, and theirs before them.
    private func endSheets() {
        for sheet in sheets {
            sheet.endSheets()
            endSheet(sheet)
        }
    }
}
