import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// Escape and Return in the text fields of the app's own sheets and windows, pressed as a keyboard presses them (B256): on the
/// screen, and key events that the application hands on. From a bookmark's note Escape had closed the whole Bookmarks window.
/// A window that is never shown can't tell: only SwiftUI's own sheet closes itself that way. So these run on GitHub's Mac alone.
@MainActor
final class SheetEscapeTests: XCTestCase {
    // MARK: - A Field Inside a Window That Goes On

    /// Escape in a bookmark's note, new or old, brings the list back with nothing changed, and VoiceOver is asked to where Cancel
    /// asks it. Once the list is back, Escape closes the window.
    func testEscapeInABookmarksNoteBringsTheListBack() throws {
        let reader = makeLongBookReader(parts: 2, bookmarks: 5)
        defer { reader.close() }
        let bookmarks = reader.bookmarks
        let third = BookmarkPanelView(viewModel: reader).bookmarkRow(for: try XCTUnwrap(bookmarks.dropFirst(2).first)).bookmarkAccessibilityLabel

        try withSheetOnScreen(BookmarkPanelView(viewModel: reader)) { sheet, content, stage in
            for (opener, place) in [
                (BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 3), third),
                (BookmarkPanelView.addBookmarkTitle, BookmarkPanelView.addBookmarkTitle),
            ] {
                try pressButton(named: opener, in: content)
                try type("A thought", inTheFieldOf: content)
                try press(.escape, in: sheet)

                XCTAssertTrue(waitUntil { self.editableTextFields(in: content).isEmpty }, "After \(opener) Escape left the note open")
                XCTAssertTrue(stage.stands, "After \(opener) Escape closed the whole window")
                XCTAssertEqual(reader.bookmarks, bookmarks, "After \(opener) Escape kept what was typed")
                XCTAssertEqual(voiceOverFocusTargetLabels(in: content), [place], "after \(opener)")
            }
            try press(.escape, in: sheet)
            XCTAssertTrue(waitUntil { !stage.stands }, "Escape left the list open")
        }
    }

    /// Return in a bookmark's note saves it, and in a new bookmark's adds it, once, and the list is back.
    func testReturnInABookmarksNoteSavesOrAddsOnce() throws {
        let reader = makeLongBookReader(parts: 2, bookmarks: 5)
        defer { reader.close() }

        try withSheetOnScreen(BookmarkPanelView(viewModel: reader)) { sheet, content, stage in
            for (opener, count) in [(BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 3), 5), (BookmarkPanelView.addBookmarkTitle, 6)] {
                try pressButton(named: opener, in: content)
                try type("After \(opener)", inTheFieldOf: content)
                try press(.return, in: sheet)

                XCTAssertTrue(waitUntil { self.editableTextFields(in: content).isEmpty }, "After \(opener) Return left the note open")
                XCTAssertTrue(stage.stands, "After \(opener) Return closed the whole window")
                XCTAssertEqual(reader.bookmarks.count, count)
                XCTAssertEqual(reader.bookmarks.filter { $0.label == "After \(opener)" }.count, 1)
            }
        }
    }

    /// In the audio editor's Markers, one Escape in a marker's name ends the renaming, with the name as it was and the list open, and
    /// Return saves the name once. The list of a field takes the first Escape itself unless the row does, and it took two.
    func testOneEscapeInAMarkersNameEndsTheRenaming() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let model = try await openRamp(seconds: 4, loadsPreview: false).model
        model.markers = [AudioEditMarker(id: UUID(), time: 1, name: "Intro")]
        model.sheet = .markers
        let rename = AudioEditorWording.rowButton(AudioEditorWording.renameButton, AudioEditorWording.markerSubject(1))

        try withSheetOnScreen(AudioEditorMarkersSheet(model: model)) { sheet, content, stage in
            for (key, name) in [(KeyEquivalent.escape, "Intro"), (.return, "Coda")] {
                try pressButton(named: rename, in: content)
                try type("Coda", inTheFieldOf: content)
                try press(key, in: sheet)

                XCTAssertTrue(waitUntil { self.editableTextFields(in: content).isEmpty }, "The name's field stayed, for \(name)")
                XCTAssertTrue(stage.stands, "The whole list closed, for \(name)")
                XCTAssertEqual(model.markers.map(\.name), [name])
                XCTAssertEqual(model.sheet, .markers)
            }
        }
    }

    /// In a sheet that chooses a folder, Escape in a new folder's name closes the new folder's fields alone.
    func testEscapeInANewFoldersNameLeavesTheSheetOpen() throws {
        let cancels = CallLog<String>()
        var library = Library()
        library.folders = [BookFolder(name: "Reports")]
        let book = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/book.txt", md5Hash: "escape-fixture")
        let mover = MoveFolderSheet(
            books: [book], library: library, lastMovedFolderPath: "Reports",
            onMove: { _ in .success(nil) }, onCreateFolder: { _, _ in .success(nil) }, onCancel: { cancels.record("Cancel") },
            makingFolder: true
        )

        try withSheetOnScreen(mover) { sheet, content, stage in
            try type("Charts", inTheFieldOf: content)
            try press(.escape, in: sheet)

            XCTAssertTrue(waitUntil { self.newFolderNameFields(in: content).isEmpty }, "Escape left the new folder's fields open")
            XCTAssertTrue(stage.stands, "Escape closed the whole sheet")
            XCTAssertEqual(cancels.calls, [], "Escape pressed the sheet's Cancel too")
            try press(.escape, in: sheet)
            XCTAssertTrue(waitUntil { cancels.calls == ["Cancel"] }, "The second Escape pressed \(cancels.calls)")
        }
    }

    // MARK: - A Sheet Whose Cancel Does More Than Close

    /// In New from Text, Escape in the text or in the title asks before it gives the text up, as Cancel does (Q30), and closes a
    /// sheet without text through Cancel.
    func testEscapeInNewFromTextAsksBeforeTheTextGoes() throws {
        let screen = NewFromTextModel(folderPath: "")
        screen.text = "A line to keep."
        let cancels = CallLog<String>()

        try withSheetOnScreen(TextInputView(model: screen, onAdd: {}, onCancel: { cancels.record("Cancel") })) { sheet, content, stage in
            let title = try XCTUnwrap(editableTextFields(in: content).first, "New from Text has no title field")
            let text = try XCTUnwrap(descendants(of: content, as: NSTextView.self).first { $0.isEditable && !$0.isFieldEditor })
            for (name, field) in [("the text", text), ("the title", title)] as [(String, NSView)] {
                XCTAssertTrue(sheet.makeFirstResponder(field), "\(name) took no keyboard")
                try press(.escape, in: sheet)

                XCTAssertTrue(waitUntil(timeout: 10) { sheet.attachedSheet != nil }, "Escape in \(name) asked nothing")
                XCTAssertTrue(stage.stands, "Escape in \(name) closed the sheet")
                guard let question = sheet.attachedSheet else { return }
                try press(.escape, in: question)
                XCTAssertTrue(waitUntil(timeout: 10) { sheet.attachedSheet == nil }, "Escape left the question up")
                XCTAssertEqual(screen.text, "A line to keep.")
                XCTAssertEqual(cancels.calls, [])
            }
            screen.text = ""
            settleHostedView(content)
            XCTAssertTrue(sheet.makeFirstResponder(text))
            try press(.escape, in: sheet)
            XCTAssertTrue(waitUntil { cancels.calls == ["Cancel"] }, "With no text, Escape pressed \(cancels.calls)")
        }
    }

    /// Escape in the folder's name that a ZIP archive's question holds answers the question, as its Cancel does. The question waits
    /// for an answer, so a sheet closed without one would leave it, and every question after it, unasked.
    func testEscapeInAnImportQuestionsFieldAnswersIt() throws {
        let answers = CallLog<ImportDecisionAnswer>()
        let batch = ImportDecision.ZipBatch(archiveURL: URL(fileURLWithPath: "/Downloads/Charts.zip"), books: [], folderPath: "")
        let decision = ImportDecision(kind: .zipFolder(batch), request: ImportRequest())
        let question = ImportDecisionSheet(
            decision: decision,
            wording: ImportDecisionWording(for: decision, position: 1, total: 1, movesToTrash: true),
            voiceOverDelay: 0,
            onAnswer: { answer in
                answers.record(answer)
                return .success(nil)
            },
            announce: { _ in }
        )

        try withSheetOnScreen(question, goesWhenClosed: false) { sheet, content, stage in
            try type("Charts of the harbour", inTheFieldOf: content)
            try press(.escape, in: sheet)

            XCTAssertTrue(waitUntil { !answers.calls.isEmpty }, "Escape answered nothing")
            XCTAssertEqual(answers.calls, [.cancel])
            XCTAssertEqual(stage.closings, 0, "SwiftUI closed the question itself")
        }
    }

    /// Escape in the password that a protected book being added needs is Cancel: the question goes, and nothing is added.
    func testEscapeInAProtectedImportsPasswordCancelsIt() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let library = LibraryViewModel(initializeServices: false)
        let imports = CallLog<String>()
        let file = ImportPasswordRequest.File(url: URL(fileURLWithPath: "/nowhere/Sealed Letters.pdf"), format: .pdf, key: "sealed")

        try withWindowOnScreen(Text("Beneath").frame(width: 500, height: 400).importPasswordSheet(for: library)) { window in
            library.importPasswordRequest = ImportPasswordRequest(remaining: [file], proceed: { imports.record("import") })
            let (sheet, content) = try sheetThatCame(over: window)
            try type("not it", inTheFieldOf: content)
            try press(.escape, in: sheet)

            XCTAssertTrue(waitUntil { library.importPasswordRequest == nil }, "Escape left the question waiting")
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "The sheet stayed")
            XCTAssertEqual(imports.calls, [])
        }
    }

    /// What makes `escapeInFieldsPressesCancel()` needed: from a field, SwiftUI closes a sheet by itself, though its Cancel is dimmed.
    /// A sheet that refuses to be closed stands, as the Library's folder sheets do while they work.
    func testSwiftUIClosesASheetFromAFieldUnlessItRefuses() throws {
        for refuses in [false, true] {
            let sheet = TextField("Title", text: .constant("Words"))
                .frame(width: 300, height: 100)
                .background(Button("Cancel") {}.keyboardShortcut(.cancelAction).disabled(true))
                .interactiveDismissDisabled(refuses)
            try withSheetOnScreen(sheet) { sheet, content, stage in
                let field = try XCTUnwrap(editableTextFields(in: content).first)
                XCTAssertTrue(sheet.makeFirstResponder(field))
                try press(.escape, in: sheet)
                XCTAssertEqual(waitUntil { !stage.stands }, !refuses, "the sheet that \(refuses ? "refuses" : "allows it")")
            }
        }
    }

    // MARK: - A Field in an Ordinary Window

    /// Escape closes Search Library from its field, where the keyboard is as the window opens. What an ordinary window does with the key
    /// where nothing sees to it is printed, not asserted (`ESCAPE_ORDINARY_WINDOW`): it is macOS's own.
    func testEscapeInTheLibrarySearchFieldClosesTheWindow() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let closings = CallLog<String>()
        let search = LibrarySearchModel(
            books: { [] },
            runner: { _, _, _, _, _, _ in .finished(LibrarySearchTally()) },
            sweep: { _ in },
            opener: { _, _, _ in },
            announce: { _ in }
        )
        try withWindowOnScreen(LibrarySearchWindowView(model: search, close: { closings.record("Close") })) { window in
            try type("harbour", inTheFieldOf: try XCTUnwrap(window.contentView))
            try press(.escape, in: window)
            XCTAssertTrue(waitUntil { !closings.calls.isEmpty }, "Escape closed nothing")
            XCTAssertEqual(closings.calls, ["Close"])
        }

        let plain = HStack {
            TextField("Title", text: .constant("Words"))
            Button("Cancel") { closings.record("Cancel") }.keyboardShortcut(.cancelAction)
        }
        try withWindowOnScreen(plain.frame(width: 300, height: 100)) { window in
            let content = try XCTUnwrap(window.contentView)
            XCTAssertTrue(waitUntil { !self.editableTextFields(in: content).isEmpty })
            XCTAssertTrue(window.makeFirstResponder(editableTextFields(in: content).first))
            try press(.escape, in: window)
            print("ESCAPE_ORDINARY_WINDOW cancel_pressed=\(waitUntil { closings.calls.contains("Cancel") })")
        }
    }

    // MARK: - Real Sheets and Real Keys

    /// Why these tests skip themselves elsewhere.
    private static let reason = "It shows sheets on the screen"

    /// Shows `sheet` over a window on the screen and passes its window, its content, and the stage it stands on to `body`.
    /// Unless `goesWhenClosed`, the sheet's binding ignores a closing, as that of a question that waits for its answer does.
    private func withSheetOnScreen<Sheet: View>(
        _ sheet: Sheet, goesWhenClosed: Bool = true, _ body: (NSWindow, NSView, SheetStage) throws -> Void
    ) throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let stage = SheetStage(goesWhenClosed: goesWhenClosed)
        try withWindowOnScreen(WindowUnderASheet(stage: stage, sheet: sheet)) { window in
            stage.stands = true
            let (sheet, content) = try sheetThatCame(over: window)
            try body(sheet, content, stage)
            stage.stands = false
            XCTAssertTrue(waitUntil(timeout: 20) { window.attachedSheet == nil }, "The sheet stayed")
        }
    }

    /// Shows `view` in a window on the screen, in front, while `body` runs.
    private func withWindowOnScreen(_ view: some View, _ body: (NSWindow) throws -> Void) throws {
        let window = SilentTestWindow(contentViewController: NSHostingController(rootView: view))
        // The test owns this window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        window.title = "Hosted sheets"
        defer { window.close() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try body(window)
    }

    /// The sheet that comes over `window`, once it has the keyboard, and its content. Skips where a run gives its windows none.
    private func sheetThatCame(over window: NSWindow) throws -> (sheet: NSWindow, content: NSView) {
        XCTAssertTrue(waitUntil(timeout: 20) { window.attachedSheet?.contentView != nil }, "No sheet came")
        let sheet = try XCTUnwrap(window.attachedSheet)
        guard waitUntil(timeout: 10, { sheet.isKeyWindow }) else { throw XCTSkip("This run gave the sheet no keyboard") }
        return (sheet, try XCTUnwrap(sheet.contentView))
    }

    /// Makes `text` the text of the one field that `content` shows, once it is there and has the keyboard, as the sheet gives it.
    private func type(_ text: String, inTheFieldOf content: NSView) throws {
        let window = try XCTUnwrap(content.window)
        XCTAssertTrue(waitUntil(timeout: 10) {
            guard let field = self.editableTextFields(in: content).first else { return false }
            return self.isEditing(field, in: window)
        }, "The field never had the keyboard: \(String(describing: window.firstResponder))")
        try typeReplacingText(text, in: try XCTUnwrap(editableTextFields(in: content).first), of: content)
    }

    /// Presses `key` in `window` as TextMouth gets it from the keyboard: its shortcuts are asked first, as their monitor does, and
    /// what they leave the application hands on.
    private func press(_ key: KeyEquivalent, in window: NSWindow) throws {
        let event = try queuedKeyDown(key, in: window)
        if !shortcuts.handleKeyEvent(event, before: nil, in: window) { NSApp.sendEvent(event) }
    }

    /// The shortcuts, with the keys they have by default, which nobody hears.
    private lazy var shortcuts = KeyboardShortcutManager(
        userDefaults: makeSandboxedPreferences("sheet-escape"), installsEventMonitor: false, notificationCenter: NotificationCenter()
    )
}

/// Whether a test's sheet stands, and how often something closed it other than the test.
@MainActor
private final class SheetStage: ObservableObject {
    /// Whether the sheet stands.
    @Published var stands = false
    /// How often SwiftUI, or the sheet's own content, closed the sheet.
    private(set) var closings = 0
    /// Whether such a closing counts for the binding.
    private let goesWhenClosed: Bool

    /// A stage with no sheet yet.
    init(goesWhenClosed: Bool) {
        self.goesWhenClosed = goesWhenClosed
    }

    /// The sheet's binding.
    var binding: Binding<Bool> {
        Binding(get: { self.stands }, set: { stands in
            guard !stands else { return }
            self.closings += 1
            if self.goesWhenClosed { self.stands = false }
        })
    }
}

/// The content of a test's window, with `sheet` over it while the stage says so.
private struct WindowUnderASheet<Sheet: View>: View {
    @ObservedObject var stage: SheetStage
    /// What the sheet shows.
    let sheet: Sheet

    var body: some View {
        Text("Beneath")
            .frame(width: 700, height: 500)
            .sheet(isPresented: stage.binding) { sheet }
    }
}
