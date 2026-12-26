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
/// here, on a real book imported into the test host's library:
///
/// 1. **Open**, as `PhoneBookTextEditing.open` does: content.md is read,
///    decoded (`PhoneFileEditorLimits.text`), and copied aside for the
///    session (`BookTextEditSessions.keepOldText`), and the very text view
///    the editor shows (`PhoneEditorTextView.make`) is made in a window and
///    laid out.
/// 2. **Edit:** a sentence is typed in the middle of the text and another
///    at its end, which the view scrolls to, so every line before it is
///    placed or estimated; then the unsaved text is kept as the editor keeps
///    it (`PhoneFileEditorDrafts.keepNow`). On the editor's supported
///    sizes the scroll must finish, including deferred layout, before
///    typing or saving. Q68 found the highest peak after the scroll.
/// 3. **Save**, as the editor's Save and `PhoneBookTextEditing.save` do,
///    while the view still holds the text: the text is read back from the
///    view, compared with the one it opened with, written to content.md, and
///    taken by the Mac's own check (`BookTextEditSessions.check`), which
///    parses it, indexes it, moves the book's place through a diff of the
///    old text and the new, and commits it to the book's record.
///
/// A thread samples the process's physical footprint throughout. Each
/// reported measurement has one line in the test's log, as
/// `PHONE_EDITOR_PEAK textkit=2 text=… open=… edit=… save=… peak=… factor=… seconds=…/…/…`:
/// the most the footprint rose above where the run began by the end of each
/// step, the whole run's peak and what that is for each byte of text, and
/// the seconds each step took.
///
/// The budget applies to the largest supported text in the editor's own
/// text system. The other sizes and the other text system still exercise
/// editing and view release. The editor's own system also saves the text.
/// Only the extra figures for comparing sizes and systems are optional.
///
/// **Not measured:** the reader under the editor loading the saved text
/// again (`LibraryViewModel.commitTextEdit`), which needs the app's library
/// and a reader; the reader held the same text before the edit.
///
/// The budget is `PhoneFileEditorLimits.memoryBudgetBytes`. The seconds are
/// logged and never failed on, since a runner's speed varies, and a text past
/// the limit that cannot be measured is logged and never failed on. Whoever
/// reads the lines sets the limit and the text system from them. Any run also
/// fails when its text view outlives it, since whatever still holds the view
/// does its work in a later test (Q68).
///
/// Nothing here plays or speaks; the keyboard is never shown; the books go
/// to a folder of the test's own in the test host's library.
@MainActor
final class PhoneFileEditorMemoryTests: XCTestCase {
    /// UIKit destinations, measured separately on fresh views. Command-Down
    /// and VoiceOver themselves run in FileEditorUITests. The editor
    /// currently restores only text and gets no position from the reader,
    /// so the two opening positions exercise prospective handoffs.
    private enum Jump: String {
        case lastCharacter, commandDown, voiceOver, find, restoredCaret, readingPlace

        /// A destination supplied when opening has no earlier edit.
        var onOpening: Bool { self == .restoredCaret || self == .readingPlace }
    }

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

    /// A request with `"large_benchmarks": true` logs comparison figures too.
    private static let figuresVariable = "TEXTMOUTH_LARGE_BENCHMARKS"

    /// The folder of the test host's library the books are imported into.
    private let folderPath = "Phone Editor Memory \(UUID().uuidString.prefix(8))"

    /// The field can still receive input while a save checks the text. It
    /// must be read-only by the time the document starts to close, before
    /// the UI goes away. Exercise all clients of the same field.
    func testEditingEndsOnlyWhenTheDocumentStartsClosing() async throws {
        try TestMachine.skipUnlessGitHubRunner("UIKit editor input")
        let kinds: [PhoneFileEditorDocument.Kind] = [.bookText(UUID()), .manifest(UUID()), .interfaceText, .cleanupRules]
        for kind in kinds {
            let view = UITextView(usingTextLayoutManager: true)
            let box = PhoneEditableTextBox()
            box.view = view
            let submitted = "At ten."
            let later = "At ten. Today."
            view.text = submitted
            var saves: [String] = []
            var closed = false
            var said: [String] = []
            let document = PhoneFileEditorDocument(
                kind: kind, title: "Meeting", text: "At nine.",
                save: { text in
                    XCTAssertTrue(view.isEditable)
                    saves.append(text)
                    if text == submitted { view.text = later }
                    return .saved(announcement: nil)
                },
                close: {
                    XCTAssertFalse(view.isEditable, "The field still takes keys while closing \(kind)")
                    closed = true
                }
            )
            let model = PhoneFileEditorModel(document: document, announce: { said.append($0) }, finished: { _, _ in })
            box.connect(to: model)
            await model.save(submitted)
            XCTAssertFalse(closed)
            XCTAssertTrue(view.isEditable)
            XCTAssertEqual(said, [OperationOutcomeWording.unsavedChanges])
            XCTAssertEqual(model.notice, said.first)
            await model.save(try XCTUnwrap(model.currentText()))
            XCTAssertTrue(closed)
            XCTAssertEqual(saves, [submitted, later])
            XCTAssertEqual(said.count, 1)
        }
    }

    /// If the parent sheet disappears during Save, its last draft must
    /// outlive both the field and the completion of the older save.
    func testClosingTheCleanupSheetDuringSaveKeepsTheNewerRules() async throws {
        try TestMachine.skipUnlessGitHubRunner("UIKit editor input")
        let folder = try makeSandboxDirectory("ClosingRules")
        let hub = PhoneFileEditorHub()
        hub.announce = { _ in XCTFail("Spoke for a dismissed editor") }
        hub.announceAfterClosing = hub.announce
        let drafts = PhoneFileEditorDrafts(folder: { folder })
        hub.drafts = drafts
        hub.isCleanUpSheetOpen = true
        let field = UITextView(usingTextLayoutManager: true)
        let box = PhoneEditableTextBox()
        box.view = field
        let submitted = "Two rules."
        let latest = "Three rules."
        var closes = 0
        let document = PhoneFileEditorDocument(
            kind: .cleanupRules, title: "Rules", text: "One rule.",
            save: { [weak hub] text in
                XCTAssertEqual(text, submitted)
                field.text = latest
                hub?.isCleanUpSheetOpen = false
                // The dismissed field is no longer available when Save
                // reports its success. Only the on-disk draft remains.
                box.view = nil
                return .saved(announcement: nil)
            },
            close: { closes += 1 }
        )
        _ = await hub.editCleanupRules { .success(document) }
        let editor = try XCTUnwrap(hub.screen)
        box.connect(to: editor)
        field.text = submitted
        await editor.save(submitted)
        XCTAssertNil(hub.screen)
        XCTAssertFalse(field.isEditable)
        XCTAssertEqual(closes, 1)
        let kept = await drafts.draft(for: .cleanupRules)
        XCTAssertEqual(kept?.text, latest)
    }

    /// One key can grow a book past the opening limit. Put Back itself
    /// needs an editable current book, so verify the independent way out
    /// after a save cut off between the atomic replacement and validation.
    func testInterruptedGrowthAtTheLimitKeepsTheOriginalExportable() async throws {
        try TestMachine.skipUnlessGitHubRunner("a book at the editor's size limit")
        let limit = PhoneFileEditorLimits.largestTextBytes
        let book = try importBook(ofAbout: limit)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: cache)
        XCTAssertEqual(before.count, limit)
        let submitted = before + Data("q".utf8)
        let folder = try makeSandboxDirectory("ExportAfterInterruptedSave")
        let readingTexts = ReadingTextCache(folder: folder.appendingPathComponent("Reading Texts", isDirectory: true))
        let sessions = BookTextEditSessions(readingTexts: readingTexts)
        let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
        sessions.begin(book.id, .init(baseline: baseline, report: { _, _ in }))
        let written = await OffMainWork.run(on: sessions.queue) {
            Result { try PhoneBookTextEditing.write(submitted, asTextOf: book, sessions: sessions, restoring: nil, over: before) }
        }
        sessions.end(book.id)
        _ = try written.get()

        // The editor and its session are gone. Use only the package.
        let copies = try PhoneKeptCopy.list(in: book.tmbDirectory)
        let copy = try XCTUnwrap(copies.first { $0.kind == .text })
        let result = copy.export(to: folder, from: book.tmbDirectory, named: "Previous text")
        XCTAssertTrue(result.failures.isEmpty)
        let exported = try XCTUnwrap(result.exported.first)
        XCTAssertEqual(try Data(contentsOf: exported), before)
        XCTAssertEqual(try Data(contentsOf: cache), submitted)
    }

    /// Removes the books the test imported.
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        try await super.tearDown()
    }

    /// Opening, editing, and saving the largest text the editor opens, in the
    /// editor's own text system, stays within the editor's budget, and leaves
    /// no work behind for a later test (`measure`).
    func testOpeningEditingAndSavingTheLargestTextStaysWithinTheBudget() throws {
        try TestMachine.skipUnlessGitHubRunner("it fills hundreds of megabytes of memory")
        let book = try importBook(ofAbout: PhoneFileEditorLimits.largestTextBytes)
        let peak = try measureAndLog(book, usingTextKit2: PhoneFileEditorLimits.usesTextKit2, jump: .lastCharacter).peak
        XCTAssertLessThanOrEqual(
            peak, PhoneFileEditorLimits.memoryBudgetBytes,
            "Opening, editing and saving the largest text the editor opens held \(peak) bytes, past its budget: lower "
                + "PhoneFileEditorLimits.largestTextBytes, or use the other text system if it holds less. A request with "
                + "\"large_benchmarks\": true logs the other sizes and the other text system"
        )
    }

    /// Exercise every other size and text system even when only the budget
    /// figure is requested. A retained view can disrupt the next test (Q68).
    func testTheFiguresOfOtherSizesAndTheOtherTextSystem() throws {
        try TestMachine.skipUnlessGitHubRunner("it fills hundreds of megabytes of memory")
        let logFigures = ProcessInfo.processInfo.environment[Self.figuresVariable] == "1"
        // In bytes of UTF-8, smallest first, so a run cut short has logged the smaller ones: a filled interface text
        // (about 2 MB, `InterfaceTextOverridesFile.largestSize`'s note), the largest text the editor opens, and twice
        // that, past the limit.
        let largest = PhoneFileEditorLimits.largestTextBytes
        for size in [2 << 20, largest, 2 * largest] {
            do {
                let book = try importBook(ofAbout: size)
                for usesTextKit2 in [PhoneFileEditorLimits.usesTextKit2, !PhoneFileEditorLimits.usesTextKit2] {
                    let own = usesTextKit2 == PhoneFileEditorLimits.usesTextKit2
                    // The budget test already covers this combination.
                    if size == largest && own { continue }
                    try XCTContext.runActivity(named: "\(size) bytes, TextKit \(usesTextKit2 ? 2 : 1)") { _ in
                        _ = try measureAndLog(
                            book, usingTextKit2: usesTextKit2, jump: own && size <= largest ? .lastCharacter : nil,
                            logFigures: logFigures
                        )
                    }
                }
            } catch where size > largest {
                // A text the editor refuses anyway: what stopped its measurement is a figure too.
                NSLog("%@", "PHONE_EDITOR_PEAK text=\(size) failed=\(error.localizedDescription)")
            }
        }
    }

    /// Measure one edit, saving with the editor's own system. Report the
    /// budget case every time and the comparisons on request.
    private func measureAndLog(
        _ book: Book, usingTextKit2: Bool, jump: Jump?, logFigures: Bool = true
    ) throws -> Measurement {
        let isTheEditorsOwn = usingTextKit2 == PhoneFileEditorLimits.usesTextKit2
        let measured = try measure(book, usingTextKit2: usingTextKit2, saving: isTheEditorsOwn, jump: jump)
        let bytes = try Self.textBytes(of: book)
        if logFigures {
            NSLog("%@", Self.line(for: measured, usingTextKit2: usingTextKit2, textBytes: bytes))
        }
        return measured
    }

    /// Command-Down's selection, after typing in the middle.
    func testCommandDownAtTheLimit() throws { try checkBudget(for: .commandDown) }

    /// VoiceOver's insertion point in the text input system.
    func testVoiceOverAtTheLimit() throws { try checkBudget(for: .voiceOver) }

    /// UIKit revealing the final match, with no explicit selection change.
    func testFindAtTheLimit() throws { try checkBudget(for: .find) }

    /// Opening with an insertion point at the end.
    func testRestoredCaretAtTheLimit() throws { try checkBudget(for: .restoredCaret) }

    /// Opening on the reader's final paragraph.
    func testReadingPlaceAtTheLimit() throws { try checkBudget(for: .readingPlace) }

    /// Give each route its own runner timeout and fresh book. A thrown
    /// error or a search for smaller sizes must not cut off another route.
    private func checkBudget(for jump: Jump) throws {
        try TestMachine.skipUnlessGitHubRunner("large text layout and checked saves")
        let book = try importBook(ofAbout: PhoneFileEditorLimits.largestTextBytes)
        let size = try Self.textBytes(of: book)
        XCTAssertEqual(size, PhoneFileEditorLimits.largestTextBytes)
        let own = PhoneFileEditorLimits.usesTextKit2
        let measured = try measure(book, usingTextKit2: own, saving: true, jump: jump)
        let line = Self.line(for: measured, usingTextKit2: own, textBytes: size)
        NSLog("%@ jump=%@", line, jump.rawValue)
        if measured.peak > PhoneFileEditorLimits.memoryBudgetBytes {
            try measureSmallerTexts(for: jump)
        }
        XCTAssertLessThanOrEqual(measured.peak, PhoneFileEditorLimits.memoryBudgetBytes, "\(jump): \(line)")
    }

    /// If a route exceeds the budget, record the first smaller whole MiB
    /// that fits on this run. This is evidence for the listener's decision,
    /// never a change to the limit or a substitute for the failed check.
    private func measureSmallerTexts(for jump: Jump) throws {
        let step = 1 << 20
        for bytes in stride(from: PhoneFileEditorLimits.largestTextBytes - step, through: step, by: -step) {
            let book = try importBook(ofAbout: bytes)
            let own = PhoneFileEditorLimits.usesTextKit2
            let measured = try measure(book, usingTextKit2: own, saving: true, jump: jump)
            let line = Self.line(for: measured, usingTextKit2: own, textBytes: try Self.textBytes(of: book))
            NSLog("%@ jump=%@ smaller", line, jump.rawValue)
            if measured.peak <= PhoneFileEditorLimits.memoryBudgetBytes { return }
        }
    }

    /// Q68 exposed the peak by revealing one character with the selection
    /// still in the middle. Moving the caret first can hide that work.
    private func revealLastCharacter(in view: UITextView) {
        let end = view.textStorage.length
        view.scrollRangeToVisible(NSRange(location: max(0, end - 1), length: min(1, end)))
    }

    /// Call the Swift Find protocol. UITextView also exposes the Objective-C
    /// overload, and both accept nil for the single document.
    private func revealMatch(_ match: UITextRange, in search: some UITextSearching) {
        search.scrollRangeToVisible(match, inDocument: nil)
    }

    /// Reach the requested UTF-16 offset, including UIKit's next layout
    /// pass. A fast return that left the caret off screen is a failure.
    private func reach(_ jump: Jump, in view: UITextView) throws -> Int {
        let began = ProcessInfo.processInfo.systemUptime
        let end = view.textStorage.length
        let target: Int
        switch jump {
        case .lastCharacter:
            target = max(0, end - 1)
            revealLastCharacter(in: view)
        case .find:
            // Use UIKit's search-result reveal, the same callback Find
            // uses. No Find panel is presented by the current editor.
            let text = view.textStorage.string as NSString
            let match = text.range(of: "the tide was late", options: .backwards)
            guard match.location != NSNotFound else { throw NotTaken(found: "no search hit") }
            target = match.location
            let first = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: target))
            let last = try XCTUnwrap(view.position(from: first, offset: match.length))
            revealMatch(try XCTUnwrap(view.textRange(from: first, to: last)), in: view)
        case .readingPlace:
            let text = view.textStorage.string as NSString
            let paragraph = text.range(of: "The pilot boat ties", options: .backwards)
            guard paragraph.location != NSNotFound else { throw NotTaken(found: "no final paragraph") }
            target = paragraph.location
            view.selectedRange = NSRange(location: target, length: 0)
            view.scrollRangeToVisible(view.selectedRange)
        case .voiceOver:
            target = end
            let last = view.endOfDocument
            view.selectedTextRange = try XCTUnwrap(view.textRange(from: last, to: last))
            view.scrollRangeToVisible(view.selectedRange)
        case .commandDown, .restoredCaret:
            target = end
            view.selectedRange = NSRange(location: end, length: 0)
            view.scrollRangeToVisible(view.selectedRange)
        }
        view.layoutIfNeeded()
        let animated = view.isScrollAnimating
        // A dispatch turn can precede UIKit's frame. Wait for a display
        // update and any scrolling it started, with the samplers running.
        let frame = DisplayUpdate()
        let link = CADisplayLink(target: frame, selector: #selector(DisplayUpdate.tick))
        link.add(to: .main, forMode: .common)
        defer { link.invalidate() }
        XCTAssertTrue(eventually(within: 120) { frame.arrived && !view.isScrollAnimating }, "\(jump) did not finish")
        view.layoutIfNeeded()
        let position = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: target))
        let caret = view.caretRect(for: position)
        XCTAssertTrue(view.bounds.contains(CGPoint(x: caret.midX, y: caret.midY)), "\(jump): \(caret) outside \(view.bounds)")
        // Check before type(_:at:into:) sets the caret itself, which
        // could otherwise mask a jump that only moved the viewport.
        if jump != .lastCharacter && jump != .find {
            XCTAssertEqual(view.selectedRange, NSRange(location: target, length: 0))
        }
        XCTAssertFalse(animated, "\(jump) animated across the entire document")
        let seconds = ProcessInfo.processInfo.systemUptime - began
        NSLog("PHONE_EDITOR_JUMP route=%@ offset=%ld seconds=%.3f", jump.rawValue, target, seconds)
        return jump == .lastCharacter ? end : target
    }

    /// A display update following the reveal, without a guessed sleep.
    @MainActor
    private final class DisplayUpdate: NSObject {
        private(set) var arrived = false

        /// Let the run loop finish this frame before checking the caret.
        @objc func tick(_ link: CADisplayLink) {
            arrived = true
            link.invalidate()
        }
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

    /// A search may scroll to a match without changing the selection.
    /// Keep the text and caret intact in both directions, including
    /// composed characters and the extra line after a trailing newline.
    func testLongRevealLeavesSelectionAndTextAlone() throws {
        try TestMachine.skipUnlessGitHubRunner("UIKit editor layout")
        let text = String(repeating: "Café ⠃ 🚢\n", count: 2_000)
        let view = PhoneEditorTextView.make(text: text, usingTextKit2: true)
        view.frame = Self.screen
        view.layoutIfNeeded()
        let original = NSRange(location: 2, length: 0)
        view.selectedRange = original
        for position in [view.endOfDocument, view.beginningOfDocument] {
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            view.scrollRangeToVisible(NSRange(location: offset, length: 0))
            view.layoutIfNeeded()
            XCTAssertFalse(view.isScrollAnimating)
            let caret = view.caretRect(for: position)
            XCTAssertTrue(view.bounds.contains(CGPoint(x: caret.midX, y: caret.midY)))
            XCTAssertEqual(view.selectedRange, original)
            XCTAssertEqual(view.text, text)
            XCTAssertNotNil(view.textLayoutManager)
        }
    }

    /// The sentence typed into the text, twice.
    private static let typed = "A pilot boat waits at the outer mark. "

    /// Opens `book`'s text in the editor's text view, edits it, and, when
    /// `saving`, saves it through the Mac's own check, as the class's
    /// comment sets out, and returns the peaks and the seconds. The book's
    /// content.md is put back afterwards, so the next run opens the same
    /// text.
    private func measure(_ book: Book, usingTextKit2: Bool, saving: Bool, jump: Jump?) throws -> Measurement {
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
        // A thrown error must not leave any sampler spinning.
        defer { [untilOpened, untilEdited, untilSaved].forEach { _ = $0.stop() } }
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
            let limit = jump == nil ? Int.max : PhoneFileEditorLimits.largestTextBytes
            let text = try PhoneFileEditorLimits.text(from: bytes, limit: limit).get()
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
            let editsMiddle = jump?.onOpening != true
            if editsMiddle {
                Self.type(Self.typed, at: middle.location == NSNotFound ? whole.length : middle.location + 2, into: view)
                view.layoutIfNeeded()
            }
            let destination: Int
            if let jump {
                destination = try reach(jump, in: view)
            } else {
                // Keep the historical comparison for the unused text system
                // and the oversized book. Neither can occur in the editor.
                destination = view.textStorage.length
                revealLastCharacter(in: view)
            }
            Self.type(Self.typed, at: destination, into: view)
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
            XCTAssertEqual(edited.utf8.count, text.utf8.count + (editsMiddle ? 2 : 1) * Self.typed.utf8.count)
            // Include the actual preservation and replacement step. The
            // fixture's whole package, including its copy, goes in tearDown.
            let sessions = BookTextEditSessions(readingTexts: readingTexts)
            sessions.begin(book.id, .init(baseline: baseline, report: { _, _ in }))
            defer { sessions.end(book.id) }
            _ = try PhoneBookTextEditing.write(Data(edited.utf8), asTextOf: book, sessions: sessions,
                                               restoring: nil, over: bytes)
            // As the session checks a save: the bytes taken are kept aside for the next edit to move the places from.
            let checked = BookTextEditSessions.check(
                book, against: baseline, access: .live, readingTexts: readingTexts, keepingTextAside: true, placesFrom: oldText
            )
            guard case .adopted(let taken) = checked.found else {
                _ = untilSaved.stop()
                throw NotTaken(found: "\(checked.found)")
            }
            defer { taken.textAside?.discard() }
            // For supported jumps keep sampling through release too. Q68
            // caught delayed layout only once the view was going away.
            if jump == nil { measured.save = untilSaved.stop() }
            endStep()
        }
        // Nothing of the run outlives it. The scroll's animation holds the view and its whole text until the run loop
        // turns; then UIKit ends it and lays out the text the scroll passed (all of it with TextKit 1), and lets the
        // view go a turn later. Left to a later test, that work held its first turn of the run loop for up to 42
        // seconds and timed it out (Q68). The run loop turns here until the view is gone; the limit leaves room for
        // the layout of the largest text on a busy runner.
        XCTAssertTrue(
            eventually(within: 120) { shownView == nil },
            "The run's text view outlived the run: something still holds it, and its text, and will work on it later"
        )
        if jump != nil, saving { measured.save = untilSaved.stop() }
        return measured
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
        // The importer takes this ASCII Markdown verbatim. Trim the last
        // chapter so the largest fixture is one the editor really opens.
        return String(decoding: text.utf8.prefix(bytes), as: UTF8.self)
    }
}
