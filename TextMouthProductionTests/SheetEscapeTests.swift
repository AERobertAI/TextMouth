import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// Escape and Return in the text fields of the app's own sheets and windows, pressed as a keyboard presses them (B256). From a
/// bookmark's note Escape had closed the whole Bookmarks window. Only SwiftUI's own sheet closes itself that way, so most of these
/// show real sheets, on GitHub's Mac alone. In a window never shown, a stand-in counts what would have closed the sheet.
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
        let rename = AudioEditorWording.rowButton(CommonWording.rename, AudioEditorWording.markerSubject(1))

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

    /// A simple editor normally saves on Return. In a description it
    /// must make a paragraph, and Escape still discards the entire draft.
    func testReturnInTheBookDescriptionAndEscape() throws {
        let book = Book(title: "Accounts", format: .txt, filePath: "/nowhere/book.txt", md5Hash: "escape-fixture")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        try withSheetOnScreen(SimpleDetailsEditor(book: book, library: library)) { sheet, content, stage in
            settleHostedView(content)
            let description = try XCTUnwrap(descendants(of: content, as: NSTextView.self).first { $0.isEditable && !$0.isFieldEditor })
            XCTAssertTrue(sheet.makeFirstResponder(description))
            description.insertText("Part one", replacementRange: description.selectedRange())
            settleHostedView(content)
            try press(.return, in: sheet)
            XCTAssertTrue(waitUntil { description.string == "Part one\n" }, description.string)
            guard stage.stands else { return XCTFail("Return saved a partial description") }
            try press(.escape, in: sheet)
            XCTAssertTrue(waitUntil { !stage.stands }, "Escape left the editor open")
            XCTAssertNil(library.bookByID(book.id)?.details[.bookDescription])
        }
    }

    /// Tab goes on from the description to the field below it, and with
    /// Shift back to the one above, as it does from every other field.
    func testTabLeavesTheBookDescription() throws {
        var book = Book(title: "Accounts", format: .txt, filePath: "/nowhere/book.txt", md5Hash: "escape-fixture")
        (book.epubPublicationDate, book.epubLanguage) = ("1998", "fr")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        try withSheetOnScreen(SimpleDetailsEditor(book: book, library: library)) { sheet, content, _ in
            settleHostedView(content)
            let description = try XCTUnwrap(descendants(of: content, as: NSTextView.self).first { $0.isEditable && !$0.isFieldEditor })
            for (isShifted, next) in [(false, "fr"), (true, "1998")] {
                XCTAssertTrue(sheet.makeFirstResponder(description))
                settleHostedView(content)
                handOn(try XCTUnwrap(keyDown(.tab, in: sheet, isShifted: isShifted)), to: sheet)
                XCTAssertTrue(waitUntil { (sheet.firstResponder as? NSTextView).map { $0.isFieldEditor && $0.string == next } == true },
                              "The keyboard is at \(String(describing: sheet.firstResponder))")
                XCTAssertEqual(description.string, "")
            }
        }
    }

    // MARK: - A Sheet Whose Every Choice Counts at Once

    /// In Book Settings (FR112) Escape does what Done does: it closes the sheet, and what was changed stays. In the text fields of Edit
    /// Details… over it Escape closes those alone, with nothing saved, and Book Settings stands.
    func testEscapeClosesBookSettingsAndKeepsWhatWasChanged() throws {
        let book = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/book.txt", md5Hash: "escape-fixture")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let model = try bookSettings(of: book, in: library)

        try withSheetOnScreen(BookSettingsSheet(model)) { sheet, content, stage in
            XCTAssertTrue(waitUntil(timeout: 10) { !self.clientSliders(in: content).isEmpty }, "The sliders never came")
            let speed = try XCTUnwrap(clientSliders(in: content).first { $0.label == "Speed" }, clientDump(in: content))
            speed.doubleValue = 350
            XCTAssertTrue(waitUntil(timeout: 10) { library.bookByID(book.id)?.localWPM == 350 }, "The speed wasn't kept")

            try pressButton(named: BookSettingsWording.editDetailsButton, in: content)
            let (editor, fields) = try sheetThatCame(over: sheet)
            XCTAssertTrue(waitUntil(timeout: 10) { !self.editableTextFields(in: fields).isEmpty }, "Edit Details has no field")
            let title = try XCTUnwrap(editableTextFields(in: fields).first)
            XCTAssertTrue(editor.makeFirstResponder(title), "The title took no keyboard")
            try typeReplacingText("Harbour Soundings, Revised", in: title, of: fields)
            try press(.escape, in: editor)
            XCTAssertTrue(waitUntil(timeout: 10) { sheet.attachedSheet == nil }, "Escape left Edit Details open")
            XCTAssertTrue(stage.stands, "Escape closed Book Settings too")
            XCTAssertEqual(library.bookByID(book.id)?.title, "Harbour Soundings", "Escape saved the title")

            try press(.escape, in: sheet)
            XCTAssertTrue(waitUntil(timeout: 10) { !stage.stands }, "Escape left Book Settings open")
            XCTAssertEqual(library.bookByID(book.id)?.localWPM, 350, "Escape took the speed back")
        }
    }

    // MARK: - A Sheet Whose Cancel Does More Than Close

    /// In New from Text, Escape in the text or in the title asks before it gives the text up, as Cancel does (Q30), and closes a
    /// sheet without text through Cancel. Each next Escape comes the moment the last question has closed, as from a key held down: it
    /// asked nothing then, and neither did any Cancel after it. The last, with the keyboard in no field, is a press of Cancel itself.
    func testEscapeInNewFromTextAsksBeforeTheTextGoes() throws {
        let screen = NewFromTextModel(folderPath: "")
        screen.text = "A line to keep."
        let cancels = CallLog<String>()

        try withSheetOnScreen(TextInputView(model: screen, onAdd: {}, onCancel: { cancels.record("Cancel") })) { sheet, content, stage in
            let title = try XCTUnwrap(editableTextFields(in: content).first, "New from Text has no title field")
            let text = try XCTUnwrap(descendants(of: content, as: NSTextView.self).first { $0.isEditable && !$0.isFieldEditor })
            for (name, field) in [("the text", text), ("the title", title), ("no field", nil)] as [(String, NSView?)] {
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
        let file = ImportPasswordRequest.File(url: URL(fileURLWithPath: "/nowhere/Sealed Letters.pdf"), format: .pdf, title: "Sealed Letters")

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

    /// What `droppingRepeats` is for: as an alert closes, SwiftUI writes false into its binding though it is false already, in the
    /// middle of updating the views. The model gets only the opening and the closing, and Escape still closes the next question.
    func testAnAlertsModelGetsOnlyTheWritesThatChangeIt() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let question = CountedQuestion()
        try withWindowOnScreen(WindowUnderAnAlert(question: question)) { window in
            question.isAsked = true
            XCTAssertTrue(waitUntil(timeout: 20) { window.attachedSheet != nil }, "No alert came")
            question.isAsked = false
            XCTAssertTrue(waitUntil(timeout: 20) { window.attachedSheet == nil }, "The alert stayed")
            // SwiftUI's own write came within this time in each run on GitHub's Mac.
            XCTAssertFalse(waitUntil(timeout: 2) { question.writes > 2 }, "\(question.writes) writes")

            question.isAsked = true
            let (alert, _) = try sheetThatCame(over: window)
            try press(.escape, in: alert)
            XCTAssertTrue(waitUntil(timeout: 20) { !question.isAsked && window.attachedSheet == nil }, "Escape left the next alert up")
            XCTAssertFalse(waitUntil(timeout: 2) { question.writes != 4 }, "\(question.writes) writes")
        }
    }

    // MARK: - Windows Never Shown

    /// Escape in each field of a sheet or panel presses its own Cancel, or Done, once, and never comes to the window, where SwiftUI
    /// would close the sheet with no button pressed. Book Settings closes itself, so there only the second half can be seen.
    func testEscapeInAnyFieldPressesTheViewsOwnCancelOnce() throws {
        let presses = CallLog<String>()
        let cancel = { presses.record("Cancel") }
        let library = LibraryViewModel(initializeServices: false)
        let address = AddFromURLModel(library: library, folderPath: "", announce: { _ in })
        try checkEscape(inTheFieldsOf: AddFromURLSheet(model: address, onAdded: {}, onCancel: cancel), "Add from URL", presses)

        let world = try FeedTestWorld(self, label: "SheetEscape")
        let folders = LibraryFeedFolders(center: world.center)
        try checkEscape(inTheFieldsOf: AddFeedSheet(
            model: AddFeedModel(center: world.center, parentPath: "", announce: { _ in }), library: world.library.library,
            feedFolders: folders, onCreateFolder: { _, _ in .success(nil) }, onSubscribed: { _ in }, onCancel: cancel
        ), "Add Feed", presses)

        let source = try XCTUnwrap(URL(string: "https://atlas.example/feed.xml"))
        let feed = Feed(feedURL: source, folderID: world.bookFolder.id, subscribedDate: world.day(-2))
        world.center.store.add(FeedRecord(feed: feed))
        let info = FeedInfoModel(feedID: feed.id, center: world.center, library: world.library)
        // The feed's own number, whose field is dimmed while the feed follows the global one.
        info.usesGlobalItemPolicy = false
        try checkEscape(inTheFieldsOf: FeedInfoSheet(
            model: info, feedFolders: folders, requestUnsubscribe: { nil }, onUnsubscribe: { _ in }, onDone: cancel
        ), "Feed Settings", presses)

        try checkEscape(
            inTheFieldsOf: UnlockBookPanel(title: "Sealed Letters", state: UnlockPromptState(), onUnlock: { _ in }, onCancel: cancel),
            "the password panel", presses
        )

        let book = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/book.txt", md5Hash: "escape-fixture")
        try checkEscape(inTheFieldsOf: SimpleDetailsEditor(book: book, library: library), "Edit Details", nil)
    }

    /// Hosts `view`, puts the keyboard in each of its fields in turn and presses Escape there. Each time the key must be kept from the
    /// window, and `presses`, unless nil, must count one press.
    private func checkEscape(inTheFieldsOf view: some View, _ name: String, _ presses: CallLog<String>?) throws {
        /// The fields that can be typed in now.
        func fields(in hosting: NSView) -> [NSTextField] { editableTextFields(in: hosting).filter(\.isEnabled) }
        try withHostedView(view, size: NSSize(width: 620, height: 820), until: { !fields(in: $0).isEmpty }) { hosting in
            // What a view does with the keyboard as it opens is over.
            settleHostedView(hosting)
            let window = try XCTUnwrap(hosting.window)
            XCTAssertFalse(fields(in: hosting).isEmpty, "\(name) has no field")
            for (index, field) in fields(in: hosting).enumerated() {
                let place = "field \(index + 1) of \(name)"
                let before = presses?.calls.count ?? 0
                XCTAssertTrue(window.makeFirstResponder(field) && isEditing(field, in: window), "The keyboard isn't in \(place)")
                XCTAssertTrue(try pressKeyAsInASheet(.escape, in: hosting, passing: shortcuts), "Escape in \(place) came to the window")
                // Long enough for a second press.
                settleHostedView(hosting)
                if let presses { XCTAssertEqual(presses.calls.count - before, 1, "presses of Cancel, from \(place)") }
            }
        }
    }

    // MARK: - As the Field Takes the Keyboard

    /// SwiftUI hears which field has the keyboard only as its views are laid out. Escape can come before that: a sheet's field that waits
    /// for VoiceOver takes the keyboard with the first key (B104), and a key can wait while the app is busy. It presses the sheet's own
    /// Cancel, once, and the sheet stands. The sheet had closed itself.
    func testEscapeAsTheFieldTakesTheKeyboardPressesTheSheetsOwnCancel() throws {
        let presses = CallLog<String>()
        try withSheetOnScreen(TwoFields(cancel: { presses.record("Cancel") })) { sheet, content, stage in
            XCTAssertTrue(waitUntil { self.editableTextFields(in: content).count == 2 }, "The fields never came")
            let field = try XCTUnwrap(editableTextFields(in: content).first)
            let ways: [(String, () throws -> Void)] = [
                ("the first key while the field waits for VoiceOver", {
                    VoiceOverLanding.shared.markedElementAppeared(in: sheet, takesKeyboard: { sheet.makeFirstResponder(field) })
                    try self.press(.escape, in: sheet)
                }),
                ("a key right behind the keyboard", {
                    XCTAssertTrue(sheet.makeFirstResponder(field))
                    try self.press(.escape, in: sheet)
                }),
                ("a key waiting behind Tab, from the other field", {
                    XCTAssertTrue(sheet.makeFirstResponder(field))
                    self.settleHostedView(content)
                    try self.pressTogether([.tab, .escape], in: sheet)
                }),
            ]
            for round in 1...5 {
                for (way, pressEscape) in ways {
                    XCTAssertTrue(sheet.makeFirstResponder(nil))
                    settleHostedView(content)
                    let before = presses.calls.count
                    try pressEscape()
                    settleHostedView(content)
                    XCTAssertTrue(sheet.firstResponder is NSTextView, "No field has the keyboard, round \(round): \(way)")
                    XCTAssertEqual(presses.calls.count - before, 1, "presses of Cancel, round \(round): \(way)")
                    guard stage.stands else { return XCTFail("Escape closed the sheet, round \(round): \(way)") }
                }
            }
        }
    }

    /// The same with no window shown. What else than the app's shortcuts gives SwiftUI its turn before the key is printed
    /// (`ESCAPE_AT_ONCE`), not asserted: it is macOS's own, and tells what to change should another macOS fail here.
    func testEscapeAtOnceIsTheViewsOwnBehindTheAppsShortcuts() throws {
        let ways: [(name: String, before: (NSView) -> Void, shortcuts: KeyboardShortcutManager?)] = [
            ("the app's shortcuts", { _ in }, shortcuts),
            ("nothing", { _ in }, nil),
            ("a layout", { $0.layoutSubtreeIfNeeded() }, nil),
            ("a flush", { _ in CATransaction.flush() }, nil),
            ("10 milliseconds", { _ in RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }, nil),
        ]
        for way in ways {
            let presses = CallLog<String>()
            let fields = TwoFields(cancel: { presses.record("Cancel") })
            try withHostedView(fields, until: { self.editableTextFields(in: $0).count == 2 }) { hosting in
                settleHostedView(hosting)
                XCTAssertEqual(hosting.window?.makeFirstResponder(editableTextFields(in: hosting).first), true)
                way.before(hosting)
                let stands = try pressKeyAsInASheet(.escape, in: hosting, passing: way.shortcuts)
                settleHostedView(hosting)
                print("ESCAPE_AT_ONCE before_the_key=\(way.name) sheet_stands=\(stands) cancel_presses=\(presses.calls.count)")
                guard way.shortcuts != nil else { return }
                XCTAssertTrue(stands, "Escape came to the window")
                XCTAssertEqual(presses.calls.count, 1, "presses of Cancel")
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

    /// The sheet that comes over `window`, and its content. Whether the run gives it the keyboard is printed (`SHEET_ESCAPE_KEY`):
    /// `press(_:in:)` finds the sheet either way, so no test depends on it.
    private func sheetThatCame(over window: NSWindow) throws -> (sheet: NSWindow, content: NSView) {
        XCTAssertTrue(waitUntil(timeout: 20) { window.attachedSheet?.contentView != nil }, "No sheet came")
        let sheet = try XCTUnwrap(window.attachedSheet)
        print("SHEET_ESCAPE_KEY \(name) sheet_is_key=\(waitUntil(timeout: 10) { sheet.isKeyWindow })")
        return (sheet, try XCTUnwrap(sheet.contentView))
    }

    /// Makes `text` the text of the one field that `content` shows, once it is there and has the keyboard, as the sheet gives it. In a
    /// window that isn't key a field may never take the keyboard by itself, and is given it.
    private func type(_ text: String, inTheFieldOf content: NSView) throws {
        let window = try XCTUnwrap(content.window)
        let takesIt = waitUntil(timeout: 10) {
            guard let field = self.editableTextFields(in: content).first else { return false }
            return self.isEditing(field, in: window)
        }
        XCTAssertTrue(takesIt || !window.isKeyWindow, "The field never had the keyboard: \(String(describing: window.firstResponder))")
        try typeReplacingText(text, in: try XCTUnwrap(editableTextFields(in: content).first), of: content)
    }

    /// Presses `key` in `window` as TextMouth gets it from the keyboard: its shortcuts are asked first, as their monitor does, and
    /// what they leave the application hands on. To a window that isn't key, which the application might pass over, it goes directly.
    private func press(_ key: KeyEquivalent, in window: NSWindow) throws {
        handOn(try queuedKeyDown(key, in: window), to: window)
    }

    /// Presses `keys` so fast that they wait in the application's queue together, and takes them out as its own loop does.
    private func pressTogether(_ keys: [KeyEquivalent], in window: NSWindow) throws {
        for key in keys { NSApp.postEvent(try XCTUnwrap(keyDown(key, in: window)), atStart: false) }
        var left = keys.count
        while left > 0 {
            let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)
            let event = try XCTUnwrap(next, "\(left) keys never came out of the queue")
            guard event.type == .keyDown else { NSApp.sendEvent(event); continue }
            left -= 1
            handOn(event, to: window)
        }
    }

    /// Hands a key-down to the shortcuts, and what they leave to `window`.
    private func handOn(_ event: NSEvent, to window: NSWindow) {
        guard !shortcuts.handleKeyEvent(event, before: nil, in: window) else { return }
        if window.isKeyWindow { NSApp.sendEvent(event) } else { window.sendEvent(event) }
    }

    /// The shortcuts, with the keys they have by default, which nobody hears.
    private lazy var shortcuts = quietShortcuts("sheet-escape")
}

/// Whether a test's alert is asked, and how often that was written.
@MainActor
private final class CountedQuestion: ObservableObject {
    /// Whether the alert is up.
    @Published var isAsked = false { didSet { writes += 1 } }
    /// How often `isAsked` was written, whether or not that changed it.
    private(set) var writes = 0
}

/// A window's content, over which `question` is asked.
private struct WindowUnderAnAlert: View {
    @ObservedObject var question: CountedQuestion

    var body: some View {
        Text("A page")
            .frame(width: 300, height: 100)
            .alert("Delete the page?", isPresented: .droppingRepeats(question, \.isAsked)) {
                Button("Cancel", role: .cancel) {}
            }
    }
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

/// A sheet with two fields and a Cancel that does no more than tell of it.
private struct TwoFields: View {
    /// What Cancel does.
    let cancel: () -> Void

    var body: some View {
        VStack {
            TextField("First", text: .constant("Words"))
            TextField("Second", text: .constant(""))
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        }
        .frame(width: 300, height: 140)
        .escapeInFieldsPressesCancel()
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
