import Darwin
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// How much memory the iPhone's editor holds at its peak while a large text
/// is opened, edited, and saved (FR84): the evidence the editor's limit and
/// its choice of text system stand on (`PhoneFileEditorLimits`).
///
/// A book's text can be megabytes long, and iOS ends an app past a memory
/// limit it does not publish, so the editor refuses a text past a limit
/// before it shows it. That limit protects the whole of an edit, not only
/// the showing of the text, so the whole of an edit is what is measured
/// here, on a real book imported into the test host's library, for texts up
/// to the limit and past it, so the figures show where the limit could
/// stand:
///
/// 1. **Open**, as `PhoneBookTextEditing.open` does: content.md is read,
///    decoded (`PhoneFileEditorLimits.text`), and copied aside for the
///    session (`BookTextEditSessions.keepOldText`), and the very text view
///    the editor shows (`PhoneEditorTextView.make`) is made in a window and
///    laid out.
/// 2. **Edit:** a sentence is typed in the middle of the text and another
///    at its end, which the view scrolls to, so every line before it is
///    placed or estimated; then the unsaved text is kept as the editor keeps
///    it (`PhoneFileEditorDrafts.keepNow`). The scroll is animated, as a
///    person's is, and the run waits for it to end, where the view lays out
///    the lines it passed (`scroll(_:toShow:)`).
/// 3. **Save**, as the editor's Save and `PhoneBookTextEditing.save` do,
///    while the view still holds the text: the text is read back from the
///    view, compared with the one it opened with, written to content.md, and
///    taken by the Mac's own check (`BookTextEditSessions.check`), which
///    parses it, indexes it, moves the book's place through a diff of the
///    old text and the new, and commits it to the book's record.
///
/// A thread samples the process's physical footprint throughout, and each
/// run writes one line to the test's log, as
/// `PHONE_EDITOR_PEAK textkit=2 text=… open=… edit=… save=… peak=… factor=… seconds=…/…/…`:
/// the most the footprint rose above where the run began by the end of each
/// step, the whole run's peak and what that is for each byte of text, and
/// the seconds each step took. Both text systems open and edit each text;
/// only the editor's own saves it, since the save does not depend on the
/// view and takes the longest.
///
/// **Not measured:** the reader under the editor loading the saved text
/// again (`LibraryViewModel.commitTextEdit`), which needs the app's library
/// and a reader; the reader held the same text before the edit.
///
/// **The log is what the test is for.** The test fails only when the
/// editor's own text system holds more than the editor's budget
/// (`PhoneFileEditorLimits.memoryBudgetBytes`) for the largest text it
/// opens, over the whole of an edit; the seconds are logged and never failed
/// on, since a runner's speed varies, and a text past the limit that cannot
/// be measured is logged and never failed on. Whoever reads the lines sets
/// the limit and the text system from them. It also fails when a run's
/// text view outlives the run, since whatever still holds it does its work
/// in a later test (Q68).
///
/// Nothing here plays or speaks; the keyboard is never shown; the books go
/// to a folder of the test's own in the test host's library.
@MainActor
final class PhoneFileEditorMemoryTests: XCTestCase {
    /// One run: the most the footprint rose by the end of each step, and how
    /// long each step took. `save` is nil for a run that did not save.
    private struct Measurement {
        var open: UInt64 = 0
        var edit: UInt64 = 0
        var save: UInt64?
        var seconds: [Double] = []

        /// The whole run's peak.
        var peak: UInt64 { save ?? edit }
    }

    /// The folder of the test host's library the books are imported into.
    private let folderPath = "Phone Editor Memory \(UUID().uuidString.prefix(8))"

    /// Removes the books the test imported.
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        try await super.tearDown()
    }

    /// The sizes measured, in bytes of UTF-8, smallest first, so a run cut
    /// short has logged the smaller ones: a filled interface text (about
    /// 2 MB, `InterfaceTextOverridesFile.largestSize`'s note), the largest
    /// text the editor opens, and twice that, past the limit.
    private var sizes: [Int] {
        [2 << 20, PhoneFileEditorLimits.largestTextBytes, 2 * PhoneFileEditorLimits.largestTextBytes]
    }

    /// Every run's peaks are written to the log; the test fails only when
    /// the editor's own text system is over its budget at the largest text
    /// the editor opens, over opening, editing, and saving it, or when a run
    /// leaves work behind for a later test (`measure`).
    func testOpeningEditingAndSavingTheLargestTextStaysWithinTheBudget() throws {
        try TestMachine.skipUnlessGitHubRunner("it fills hundreds of megabytes of memory")
        var lines: [String] = []
        var peakOfTheEditorsOwn: UInt64?
        for size in sizes {
            let isPastTheLimit = size > PhoneFileEditorLimits.largestTextBytes
            do {
                let book = try importBook(ofAbout: size)
                // The editor's own text system first, with the save; then the other, opened and edited only.
                for usesTextKit2 in [PhoneFileEditorLimits.usesTextKit2, !PhoneFileEditorLimits.usesTextKit2] {
                    let isTheEditorsOwn = usesTextKit2 == PhoneFileEditorLimits.usesTextKit2
                    let measured = try measure(book, usingTextKit2: usesTextKit2, saving: isTheEditorsOwn)
                    let line = Self.line(for: measured, usingTextKit2: usesTextKit2, textBytes: try Self.textBytes(of: book))
                    lines.append(line)
                    // Into the test's log, where a train's run keeps it.
                    NSLog("%@", line)
                    if size == PhoneFileEditorLimits.largestTextBytes, isTheEditorsOwn {
                        peakOfTheEditorsOwn = measured.peak
                    }
                }
            } catch where isPastTheLimit {
                // A text the editor refuses anyway: what stopped its measurement is a figure too.
                let line = "PHONE_EDITOR_PEAK text=\(size) failed=\(error.localizedDescription)"
                lines.append(line)
                NSLog("%@", line)
            }
        }
        let peak = try XCTUnwrap(peakOfTheEditorsOwn, "the editor's own text system was never measured at the limit")
        XCTAssertLessThanOrEqual(
            peak, PhoneFileEditorLimits.memoryBudgetBytes,
            "Opening, editing and saving the largest text the editor opens held \(peak) bytes, past its budget: lower "
                + "PhoneFileEditorLimits.largestTextBytes, or use the other text system if it holds less. All: \(lines.joined(separator: "; "))"
        )
    }

    /// The log's line for one run.
    private static func line(for measured: Measurement, usingTextKit2: Bool, textBytes: Int) -> String {
        let factor = Double(measured.peak) / Double(max(1, textBytes))
        let seconds = measured.seconds.map { String(format: "%.2f", $0) }.joined(separator: "/")
        return "PHONE_EDITOR_PEAK textkit=\(usingTextKit2 ? 2 : 1) text=\(textBytes) open=\(measured.open) edit=\(measured.edit) "
            + "save=\(measured.save.map(String.init) ?? "skipped") peak=\(measured.peak) "
            + "factor=\(String(format: "%.2f", factor)) seconds=\(seconds)"
    }

    // MARK: - One Run

    /// The sentence typed into the text, twice.
    private static let typed = "A pilot boat waits at the outer mark. "

    /// Opens `book`'s text in the editor's text view, edits it, and, when
    /// `saving`, saves it through the Mac's own check, as the class's
    /// comment sets out, and returns the peaks and the seconds. The book's
    /// content.md is put back afterwards, so the next run opens the same
    /// text.
    private func measure(_ book: Book, usingTextKit2: Bool, saving: Bool) throws -> Measurement {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let original = try Data(contentsOf: cacheURL)
        defer { try? original.write(to: cacheURL, options: .atomic) }
        let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
        let scratch = try makeSandboxDirectory("PhoneEditorPeak")
        let drafts = PhoneFileEditorDrafts(folder: { scratch.appendingPathComponent("Drafts", isDirectory: true) })
        let readingTexts = ReadingTextCache(folder: scratch.appendingPathComponent("Reading Texts", isDirectory: true))
        var measured = Measurement()

        // What the fixture and earlier runs left free goes back to the system, so each peak is measured from where
        // this run began. Three samplers begin together and end one after each step, so each step's figure is the
        // most the footprint rose from the run's beginning to that step's end.
        malloc_zone_pressure_relief(nil, 0)
        let untilOpened = FootprintSampler()
        let untilEdited = FootprintSampler()
        let untilSaved = FootprintSampler()
        [untilOpened, untilEdited, untilSaved].forEach { $0.start() }
        var stepBegan = ProcessInfo.processInfo.systemUptime
        /// Ends a step: notes its seconds, and begins the next.
        func endStep() {
            let now = ProcessInfo.processInfo.systemUptime
            measured.seconds.append(now - stepBegan)
            stepBegan = now
        }

        // The run's text view, looked at once the run is over (see the end).
        weak var shownView: UITextView?
        try autoreleasepool {
            // Open.
            let bytes = try Data(contentsOf: cacheURL)
            let text = try PhoneFileEditorLimits.text(from: bytes, limit: .max).get()
            let oldText = BookTextEditSessions.keepOldText(bytes, of: book)
            defer { oldText?.discard() }
            // In a window of the test host's scene, as the editor's is; in a plain view when the host has no scene.
            let window = Self.makeWindow()
            defer { window?.isHidden = true }
            let host: UIView = window ?? UIView(frame: Self.screen)
            let view = PhoneEditorTextView.make(text: text, usingTextKit2: usingTextKit2)
            shownView = view
            view.frame = host.bounds
            host.addSubview(view)
            window?.isHidden = false
            view.layoutIfNeeded()
            measured.open = untilOpened.stop()
            endStep()

            // Edit: a sentence at the start of a paragraph in the middle, and one at the end.
            let whole = text as NSString
            let middle = whole.range(of: "\n\nThe pilot", options: [], range: NSRange(location: whole.length / 2, length: whole.length - whole.length / 2))
            Self.type(Self.typed, at: middle.location == NSNotFound ? whole.length : middle.location + 2, into: view)
            view.layoutIfNeeded()
            let end = (view.text as NSString).length
            // The end of the text, as a person reaches it: every line before it is placed or estimated on the way.
            scroll(view, toShow: NSRange(location: max(0, end - 1), length: min(1, end)))
            Self.type(Self.typed, at: end, into: view)
            view.layoutIfNeeded()
            // The unsaved text is kept as the editor keeps it when TextMouth goes to the background.
            drafts.keepNow(view.text, openedDigest: PhoneFileEditorDrafts.digest(of: text), for: .bookText(book.id))
            measured.edit = untilEdited.stop()
            endStep()

            // Save, with the view still holding the text.
            guard saving else {
                _ = untilSaved.stop()
                return
            }
            let edited: String = view.text
            XCTAssertNotEqual(edited, text, "nothing was typed into the text view")
            XCTAssertEqual(edited.utf8.count, text.utf8.count + 2 * Self.typed.utf8.count, "the text view gave back another text")
            try Data(edited.utf8).write(to: cacheURL, options: .atomic)
            // As the session checks a save: the bytes taken are kept aside for the next edit to move the places from.
            let checked = BookTextEditSessions.check(
                book, against: baseline, access: .live, readingTexts: readingTexts, keepingTextAside: true, placesFrom: oldText
            )
            guard case .adopted(let taken) = checked.found else {
                _ = untilSaved.stop()
                throw NotTaken(found: "\(checked.found)")
            }
            defer { taken.textAside?.discard() }
            measured.save = untilSaved.stop()
            endStep()
        }
        // Nothing of the run outlives it: a text view still held holds its whole text, and whatever holds it does its
        // work at a later test's first turn of the run loop, where it timed that test out (Q68). The check lets the
        // run loop turn, in case UIKit lets go of the hidden window and its view only at a turn.
        XCTAssertTrue(
            eventually(within: 10) { shownView == nil },
            "The run's text view outlived the run: something still holds it, and its text, and will work on it later"
        )
        return measured
    }

    /// Scrolls `view` to show `range` as a person's scroll goes there:
    /// animated, and over only when the animation has ended, where the text
    /// view lays out the lines it passed (TextKit 1 every line before the
    /// range; TextKit 2 those it showed on the way). The run loop turns until
    /// then, so that work is the edit's and is measured with it. Left
    /// pending, the animation held the view and its text past the test, and
    /// the layout ran at a later test's first turn of the run loop, which it
    /// held for half a minute (Q68).
    private func scroll(_ view: UITextView, toShow range: NSRange) {
        view.scrollRangeToVisible(range)
        // Watched only from here: an animation the call stopped in its place is not the one waited for, and the
        // call's own ends at a frame, on a later turn of the run loop. The text view holds its delegate weakly, so
        // `watcher` keeps it until the wait is over.
        let watcher = ScrollEndWatcher()
        view.delegate = watcher
        defer { view.delegate = nil }
        XCTAssertTrue(
            eventually(within: 60) { watcher.hasEnded },
            "The text view's animated scroll to \(range) never ended"
        )
    }

    /// Learns when a text view's animated scroll has ended. UIKit tells the
    /// delegate (`scrollViewDidEndScrollingAnimation(_:)`) from the
    /// animation's end, after the text view's own layout there: in UIKitCore
    /// `-[UITextView _scrollViewAnimationEnded:finished:]` lays out, then
    /// calls the scroll view's, which tells the delegate.
    @MainActor
    private final class ScrollEndWatcher: NSObject, UITextViewDelegate {
        /// Whether an animated scroll has ended since the watcher was set.
        private(set) var hasEnded = false

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            hasEnded = true
        }
    }

    /// The save of a run was not taken, with what the check found instead.
    private struct NotTaken: LocalizedError {
        let found: String
        var errorDescription: String? { "the save was not taken: \(found.prefix(200))" }
    }

    /// Types `words` into `view` at `location`, a UTF-16 offset, as the
    /// keyboard and a braille display do, through the text view's own
    /// insertion; where that changes nothing (a view that takes no key
    /// input outside a key window), the words go into its text storage.
    private static func type(_ words: String, at location: Int, into view: UITextView) {
        let before = (view.text as NSString).length
        view.selectedRange = NSRange(location: location, length: 0)
        view.insertText(words)
        if (view.text as NSString).length == before {
            view.textStorage.replaceCharacters(in: NSRange(location: location, length: 0), with: words)
        }
    }

    /// The size of a phone's screen, in points, which the text view is given.
    private static let screen = CGRect(x: 0, y: 0, width: 390, height: 844)

    /// A window the size of a phone's screen in the test host's scene, never
    /// made key; nil when the host has no window scene.
    private static func makeWindow() -> UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.frame = screen
        return window
    }

    // MARK: - The Books

    /// A text book of about `bytes` bytes, imported into the test's folder
    /// of the test host's library as a chosen file is, with a place saved
    /// in its second chapter, so that a save moves it
    /// (`Book.holdsPlacesToMove`).
    private func importBook(ofAbout bytes: Int) throws -> Book {
        let source = try makeSandboxDirectory("PhoneEditorPeakSource").appendingPathComponent("Harbour Pilots \(bytes).md")
        try Data(Self.prose(about: bytes).utf8).write(to: source)
        var book = try FileImportService.importFileWithReport(from: source, toFolder: folderPath).book
        book.readingPosition = ReadingPosition(chapterIndex: 1, characterOffset: 120)
        return book
    }

    /// How many bytes `book`'s content.md holds.
    private static func textBytes(of book: Book) throws -> Int {
        let values = try MarkdownCacheService.cacheURL(for: book).resourceValues(forKeys: [.fileSizeKey])
        return values.fileSize ?? 0
    }

    /// A Markdown book of about `bytes` bytes: chapters of forty paragraphs
    /// of prose under their headings, as a long book's text is.
    private static func prose(about bytes: Int) -> String {
        var text = ""
        text.reserveCapacity(bytes + 8_192)
        var chapter = 0
        while text.utf8.count < bytes {
            chapter += 1
            text += "# Chapter \(chapter)\n\n"
            for paragraph in 0..<40 {
                text += "The pilot boat ties up at the slip while the harbour master reads the day's \(paragraph) notices aloud; berths 4 and 5 stay shut till noon, and the gulls argue over the net shed. Nobody at the quay remembers a quieter morning, though the older hands say the tide was late.\n\n"
            }
        }
        return text
    }
}
