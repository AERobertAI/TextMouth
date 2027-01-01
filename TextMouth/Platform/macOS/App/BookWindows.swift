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

    /// Closes the readers noted and the windows of `editors`, the app's own
    /// unless a test gives others.
    init(editors: AudioEditorWindowController = .shared) {
        self.editors = editors
    }

    /// Lets the removals of `library` close these windows, and its questions
    /// ask of them.
    func attach(to library: LibraryViewModel) {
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
