import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import TextMouth

// Shared by the tests of what the library list, the reader's sheets, and
// closed windows cost (PERF27, PERF28, PERF30): hosting views offscreen,
// letting SwiftUI catch up, reading malloc, and making books and libraries.

// MARK: - Hosting

/// A window a hosted test sends keys to, or whose view closes itself, which
/// makes no sound (FU41).
///
/// AppKit plays the system alert sound, through the speakers of whoever runs
/// the suite, and does nothing else, for:
/// - a key no view takes, which falls off the end of the responder chain
///   (`noResponder(for:)`): on December 7, 2026 the probe of every sound
///   the hosted suite starts heard it from `LibraryTypeSelectBehaviorTests`;
/// - a command or text a view read a key as and no responder took, such
///   as an arrow's move at the end of a list or Escape's cancel with nothing
///   to cancel, which `NSResponder` sounds at that end itself, without
///   `noResponder(for:)`;
/// - a request to close a window with no close button (`performClose(_:)`),
///   which SwiftUI's `dismiss()` makes for the root view of a window with a
///   title bar: that evening make check heard it from
///   `BookmarkKeyboardAccessTests`, where Return goes to a bookmark and
///   closes the panel.
///
/// Here each is counted instead (`keysNoViewTook`, `closesRefused`). A window
/// a test makes and sends keys to is one, as `hostOffscreen` and
/// `withHostedView` make; `trap-lint.py`'s `real-alert-sound` rule fails a
/// plain window in a file that sends keys. A window the app makes still
/// sounds, as does one given a window controller, which takes the place
/// after the window in its chain.
class SilentTestWindow: NSWindow { // lint-ok: SilentTestWindow itself silences NSWindow's alert sound
    /// The responder after the window, the last in its chain, where what no
    /// responder took ends up (`SilentChainEnd`).
    private let chainEnd = SilentChainEnd()

    /// The keys that fell off the end of the responder chain, as a key, a
    /// command, or text, where AppKit would have played the alert sound for
    /// each.
    var keysNoViewTook: Int { chainEnd.keysTaken }

    /// The requests to close this window that AppKit would have answered
    /// with the alert sound alone, since the window has no close button.
    private(set) var closesRefused = 0

    /// Makes the window, with `chainEnd` after it in its responder chain. The
    /// other initializers, inherited from `NSWindow`, come through this one.
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        nextResponder = chainEnd
    }

    /// Counts a request to close the window in place of the alert sound when
    /// AppKit would close nothing: when the window is not full screen and
    /// has no close button that works, as a test's window has none. Any
    /// other request is left to AppKit, which closes the window.
    override func performClose(_ sender: Any?) {
        guard !styleMask.contains(.fullScreen), standardWindowButton(.closeButton)?.isEnabled != true else {
            super.performClose(sender)
            return
        }
        closesRefused += 1
    }

    /// Whether the window answers a command to cancel as a SwiftUI sheet's
    /// own window does, which closes the sheet and asks no button: what
    /// Escape comes to in a text field that keeps it from nobody (B256).
    var closesOnCancel = false

    /// The commands to cancel that would have closed the sheet.
    private(set) var cancelsTaken = 0

    /// Counts a command to cancel in a window that `closesOnCancel`. An
    /// ordinary window's is left to AppKit, which asks the buttons.
    override func cancelOperation(_ sender: Any?) {
        guard closesOnCancel else { return super.cancelOperation(sender) }
        cancelsTaken += 1
    }
}

/// The last responder in a `SilentTestWindow`'s chain, after the window: a
/// key, command, or text that neither a view nor the window took ends up
/// here, where `NSResponder` would play the system alert sound, and is
/// counted instead. The window's own handling comes first: Escape still
/// closes a popover the window holds, for one.
private final class SilentChainEnd: NSResponder {
    /// The keys, commands, and text that reached the end of the chain.
    private(set) var keysTaken = 0

    /// Counts a key no responder took; any other message is left to AppKit,
    /// which does nothing with it.
    override func noResponder(for eventSelector: Selector) {
        guard eventSelector == #selector(NSResponder.keyDown(with:)) else {
            super.noResponder(for: eventSelector)
            return
        }
        keysTaken += 1
    }

    /// Counts a command no responder took, which `NSResponder` passes along
    /// the chain and sounds at its end, past every responder's
    /// `noResponder(for:)`.
    override func doCommand(by selector: Selector) {
        keysTaken += 1
    }

    /// Counts text no responder took, which `NSResponder` passes along the
    /// chain and sounds at its end, as it does a command.
    override func insertText(_ insertString: Any) {
        keysTaken += 1
    }
}

/// A window for hosted views that never comes on screen, even when the
/// app's VoiceOver focus code asks it forward, as the standard focus request
/// does when no other window is key: a test's window must never appear in
/// front of the user or move VoiceOver. A key no view takes in it makes no
/// sound (`SilentTestWindow`).
final class OffscreenTestWindow: SilentTestWindow {
    /// Whether the window says that it is the key window, which off screen it never is: for a view that does something only in the window the
    /// person works in, as the formatted text takes the keyboard for a page that has just loaded.
    var saysItIsKey = false
    override var isKeyWindow: Bool { saysItIsKey || super.isKeyWindow }

    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func makeKey() {}
}

extension XCTestCase {
    /// Hosts `view` in a titled `OffscreenTestWindow`, laid out once.
    /// Callers take it down with `takeDown(_:)`.
    ///
    /// A root view whose width outgrows the width it is offered, as a macOS
    /// form in the columns style does, crashes the test host, with a crash
    /// dialog the user sees: give such a view a fixed frame of the window's
    /// size before hosting it, `view.frame(width: size.width, height:
    /// size.height)`, or measure it without a window (`withHostedView`
    /// says why, and how).
    @MainActor
    func hostOffscreen<Content: View>(
        _ view: Content,
        size: NSSize = NSSize(width: 900, height: 700)
    ) -> (window: NSWindow, hostingView: NSView) {
        let hostingView = NSHostingView(rootView: view)
        let window = OffscreenTestWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        // The test owns the window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        // An untitled window is taken for a sheet, which focus requests
        // always bring forward.
        window.title = "Hosted views and windows test"
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        return (window, hostingView)
    }

    /// Takes a hosted view out of its window, then closes the window.
    @MainActor
    func takeDown(_ window: NSWindow) {
        window.contentView = NSView()
        window.close()
    }

    /// Spins the main run loop for `seconds`, laying `view` out each turn,
    /// so SwiftUI applies every update published meanwhile.
    @MainActor
    func settle(_ view: NSView?, seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            view?.layoutSubtreeIfNeeded()
        }
    }

    /// One short turn of the main run loop and a layout of `view`, so
    /// SwiftUI applies what was just published.
    @MainActor
    func flush(_ view: NSView?) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        view?.layoutSubtreeIfNeeded()
    }

    /// Wait for this view's own draws, excluding those of earlier tests in the process.
    @MainActor
    func waitForDraw(
        of name: String, in view: NSView, after before: Int, atLeast count: Int = 1,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let drawn = waitUntil {
            view.layoutSubtreeIfNeeded()
            return ViewBodyCounter.count(of: name) - before >= count
        }
        XCTAssertTrue(drawn, "\(name) drew \(ViewBodyCounter.count(of: name) - before) times, expected at least \(count)", file: file, line: line)
    }

    /// How many times the body of each view in `names` ran while `publish`
    /// was called `count` times, each followed by a flush of `view`, after
    /// `warmUps` publishes that are not counted; by view name. A change made
    /// once, such as a move into another heading, counts with no warm-up.
    @MainActor
    func bodyRuns(
        of names: [String],
        in view: NSView?,
        publishing count: Int = 10,
        warmUps: Int = 3,
        _ publish: (Int) -> Void
    ) -> [String: Int] {
        for warmUp in 0..<warmUps {
            publish(-1 - warmUp)
            flush(view)
        }
        let before = names.map { ViewBodyCounter.count(of: $0) }
        for index in 0..<count {
            publish(index)
            flush(view)
        }
        var runs: [String: Int] = [:]
        for (name, countBefore) in zip(names, before) {
            runs[name] = ViewBodyCounter.count(of: name) - countBefore
        }
        return runs
    }

    /// Spins the main run loop, laying `view` out each turn, until none of
    /// the views in `names` has drawn for longer than `delay` plus `margin`,
    /// or `timeout` passes; returns whether they went quiet.
    ///
    /// For letting views finish their own opening work, which draws them
    /// again whatever else happens (a keyboard focus request, a VoiceOver
    /// move, a timer), before counting what something else draws: pass the
    /// longest delay that work waits. The margin allows for a timer that
    /// fires late on a loaded Mac.
    @MainActor
    @discardableResult
    func settleUntilQuiet(
        _ view: NSView?,
        watching names: [String],
        longerThan delay: TimeInterval,
        margin: TimeInterval = 0.3,
        timeout: TimeInterval = 15
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var counts = names.map { ViewBodyCounter.count(of: $0) }
        var lastDraw = Date()
        while Date() < deadline {
            settle(view, seconds: 0.02)
            let latest = names.map { ViewBodyCounter.count(of: $0) }
            if latest != counts {
                // A draw: the quiet starts again from here.
                counts = latest
                lastDraw = Date()
            } else if Date().timeIntervalSince(lastDraw) > delay + margin {
                return true
            }
        }
        return false
    }

    /// Calls `publish`, each call followed by a flush of `view` and none of
    /// them counted, until `inARow` calls in a row draw none of the views in
    /// `names`, or `timeout` passes; returns whether they did. For
    /// publishes that change nothing those views show, before `bodyRuns`
    /// counts what such publishes draw.
    ///
    /// A parent that draws again makes its child views again, and SwiftUI
    /// compares each new child with the one it replaces by the child's own
    /// `==` only once AttributeGraph has worked out how to compare that
    /// view's type. It works that out off the main thread, from the type's
    /// first comparison in the process. Until then it compares the two bit
    /// by bit, finds them different, and draws the child again for every
    /// publish: for a few milliseconds, or for seconds on a loaded Mac,
    /// where the three warm-ups of `bodyRuns` were too few (a reader's
    /// sheets drew 11 and 20 times for 20 publishes on October 30). A view
    /// that such publishes really draw never has `inARow` quiet publishes
    /// in a row, so the wait runs out and the count after it fails.
    @MainActor
    @discardableResult
    func publishUntilNoneDraws(
        of names: [String],
        in view: NSView?,
        inARow: Int = 3,
        timeout: TimeInterval = 15,
        _ publish: () -> Void
    ) -> Bool {
        publishUntilSteady(of: names, in: view, inARow: inARow, timeout: timeout, isSteady: { runs in
            runs.values.allSatisfy { $0 == 0 }
        }, publish)
    }

    /// Calls `publish`, each call followed by a flush of `view` and none of
    /// them counted, until `inARow` calls in a row each draw the views in
    /// `names` as `isSteady` says (given each view's body runs for that one
    /// call), or `timeout` passes; returns whether they did. For publishes
    /// that change what the views show, before `bodyRuns` counts what such
    /// publishes draw: until AttributeGraph can compare a view's type (see
    /// `publishUntilNoneDraws`), every child of a parent that draws again is
    /// drawn again too, which on a loaded runner went on through the three
    /// warm-ups of `bodyRuns` (all 12 rows of the Library list for each of
    /// 10 changes, December 1). Publishes that really draw more than
    /// `isSteady` allows never have `inARow` steady ones in a row, so the
    /// wait runs out and the count after it fails.
    @MainActor
    @discardableResult
    func publishUntilSteady(
        of names: [String],
        in view: NSView?,
        inARow: Int = 3,
        timeout: TimeInterval = 15,
        isSteady: ([String: Int]) -> Bool,
        _ publish: () -> Void
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var steadyInARow = 0
        while steadyInARow < inARow, Date() < deadline {
            let runs = bodyRuns(of: names, in: view, publishing: 1, warmUps: 0) { _ in publish() }
            steadyInARow = isSteady(runs) ? steadyInARow + 1 : 0
        }
        return steadyInARow >= inARow
    }
}

/// Presents a reader's sheet as ReaderView presents it: a parent that
/// observes the reader and makes the sheet again each time it draws, eight
/// times a second while the reader plays.
struct ReaderSheetHost<Sheet: View>: View {
    @ObservedObject var reader: ReaderViewModel
    let sheet: (ReaderViewModel) -> Sheet

    init(reader: ReaderViewModel, @ViewBuilder sheet: @escaping (ReaderViewModel) -> Sheet) {
        self.reader = reader
        self.sheet = sheet
    }

    var body: some View {
        sheet(reader)
    }
}

extension ReaderViewModel {
    /// Whether the reader's speech holds rendered audio, asked without
    /// making a speech engine: a reader that never spoke has none.
    var holdsRenderedSpeech: Bool {
        speechService.hasAudioEngine && speechService.audioEngine.hasRenderedAudio
    }
}

// MARK: - Memory

/// Bytes malloc holds for live allocations, across every zone.
func mallocBytesInUse() -> Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return Int(statistics.size_in_use)
}

// MARK: - Books and Libraries

extension XCTestCase {
    /// A Markdown book in the test library with `chapters` chapters of about
    /// `charactersPerChapter` characters, each opening with a level-1
    /// heading and holding `sectionsPerChapter` level-2 headings, its text
    /// cache and index written as an import leaves them. Removed when the
    /// test ends.
    @MainActor
    func makeMarkdownBook(chapters: Int, charactersPerChapter: Int, sectionsPerChapter: Int) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "ViewsAndWindows-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent("book.md")
        try ViewsAndWindowsFixtures.markdown(
            chapters: chapters,
            charactersPerChapter: charactersPerChapter,
            sectionsPerChapter: sectionsPerChapter
        )
        .write(to: file, atomically: true, encoding: .utf8)
        var book = Book(
            title: "Views and Windows \(UUID().uuidString)",
            format: .markdown,
            filePath: file.path,
            md5Hash: UUID().uuidString,
            tmbDirectoryName: name
        )
        let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        try LibraryPersistenceService.saveContentAnalysis(
            for: book, index: index, cacheFormatVersion: book.cacheFormatVersion
        )
        return book
    }
}

/// Libraries and texts for the views and windows tests.
enum ViewsAndWindowsFixtures {
    /// Allow for the Library list's own opening work. This was the delay
    /// before its first focus request, which now starts a turn after appearance.
    static let listOwnDelay: TimeInterval = 1.2

    /// Markdown source of `chapters` chapters: a level-1 heading each, then
    /// `sectionsPerChapter` level-2 headings, and plain paragraphs of one
    /// repeated sentence, about `charactersPerChapter` characters a chapter.
    static func markdown(chapters: Int, charactersPerChapter: Int, sectionsPerChapter: Int) -> String {
        let sentence = "The reader moves through the long passage at an even pace, word after word. "
        let paragraph = String(repeating: sentence, count: 6) + "\n\n"
        let paragraphsPerSection = max(1, charactersPerChapter / (sectionsPerChapter + 1) / paragraph.count)
        var source = ""
        for chapter in 1...chapters {
            source += "<!-- chapter: Chapter \(chapter) -->\n# Chapter \(chapter)\n\n"
            for section in 0...sectionsPerChapter {
                if section > 0 {
                    source += "## Section \(chapter).\(section)\n\n"
                }
                source += String(repeating: paragraph, count: paragraphsPerSection)
            }
        }
        return source
    }

    /// The folder of `shapedLibrary`'s books in manual order.
    static let manualFolder = "Science Fiction"

    /// A library shaped like the user's: `bookCount` books under 12 folders
    /// at the root. The first `manualCount` books are directly in
    /// `manualFolder`, numbered in a manual order; each of the other eleven
    /// folders holds two subfolders sharing the rest. Every other book has
    /// been opened and has a reading position.
    static func shapedLibrary(bookCount: Int = 643, manualCount: Int = 134) -> Library {
        var folders = [BookFolder(name: manualFolder)]
        var books: [Book] = []
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        func addBook(in folder: String, manualOrder: Int?) {
            let number = books.count
            let opened = number % 2 == 0
            books.append(Book(
                title: "Shelved Book \(number)",
                author: "Author \(number % 97)",
                format: .epub,
                filePath: "/nonexistent/views-and-windows/\(number).epub",
                md5Hash: "views-and-windows-\(number)",
                folderPath: folder,
                dateAdded: epoch.addingTimeInterval(Double(number) * 3_600),
                lastOpened: opened ? epoch.addingTimeInterval(Double(number) * 7_200) : nil,
                readingPosition: opened ? ReadingPosition(chapterIndex: 0, characterOffset: number * 10) : nil,
                totalWordCount: 80_000 + number,
                totalCharacterCount: 450_000 + number,
                manualSortOrder: manualOrder
            ))
        }
        for position in 0..<min(manualCount, bookCount) {
            addBook(in: manualFolder, manualOrder: position)
        }
        let others = [
            "Classics", "History", "Mystery", "Poetry", "Science", "Biography",
            "Fantasy", "Essays", "Travel", "Drama", "Philosophy",
        ]
        for name in others {
            folders.append(BookFolder(name: name))
            folders.append(BookFolder(name: "Shelf A", parentPath: name))
            folders.append(BookFolder(name: "Shelf B", parentPath: name))
        }
        let shelves = others.flatMap { ["\($0)/Shelf A", "\($0)/Shelf B"] }
        var shelf = 0
        while books.count < bookCount {
            addBook(in: shelves[shelf % shelves.count], manualOrder: nil)
            shelf += 1
        }
        return Library(books: books, folders: folders)
    }

    /// Moves the reading position of the book `bookID` in `model`'s library:
    /// a change to one book, which publishes the library.
    @MainActor
    static func move(_ bookID: UUID, to offset: Int, in model: LibraryViewModel) {
        guard let index = model.library.books.firstIndex(where: { $0.id == bookID }) else { return }
        model.library.books[index].readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: offset)
    }
}
