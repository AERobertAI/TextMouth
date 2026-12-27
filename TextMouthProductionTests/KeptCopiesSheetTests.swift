import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Kept Copies on the Mac (FU104): each Book Information offers them only when the book has some, and the list opened
/// from there reads each copy whole, asks before one goes, and closes back to Book Information.
@MainActor
final class KeptCopiesSheetTests: XCTestCase {
    /// The row as Book Information shows it for one kept file of five bytes.
    private static var row: String { "Kept Copies, 1, " + ImportProgressWording.size(5) }

    /// The names of what VoiceOver was asked to go to, in order.
    private var asked: [String] = []

    /// A text book with a kept file of five bytes, once called Harbour Pilots.txt, in a library of the test's own.
    private func makeBook(_ label: String) throws -> (world: IntegrationWorld, book: Book, copy: URL) {
        let world = try makeIntegrationWorld(label)
        let source = try makeSandboxDirectory(label + " Source").appendingPathComponent("Harbour Pilots.txt")
        try Data("The pilots board at dawn.\n".utf8).write(to: source)
        let book = try world.importBook(from: source)
        let note = KeptCopyNote(path: "Harbour Pilots.txt", version: "manifest-1")
        return (world, book, try keepFile("early", digit: "a", note: note, in: book.tmbDirectory))
    }

    /// Whether `view` has a button called `name`.
    private func hasButton(_ name: String, in view: NSView) -> Bool {
        accessibilityElements(labelled: name, in: view).contains { $0.accessibilityRole() == .button }
    }

    /// Book Information says how many copies there are and how large. A book without any has no such row.
    func testBookInformationOffersTheCopiesOnlyWhereThereAreSome() throws {
        let (world, book, copy) = try makeBook("Kept Copies Row")
        let sheet = LibraryBookInfoSheet(book: book, libraryViewModel: world.library).offeringKeptCopies(of: book, in: world.library)
        withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            XCTAssertTrue(hasButton(Self.row, in: hosting), "\(clientElements(in: hosting).compactMap { $0.accessibilityLabel() })")
        }

        try FileManager.default.removeItem(at: copy)
        let without = LibraryBookInfoSheet(book: book, libraryViewModel: world.library).offeringKeptCopies(of: book, in: world.library)
        withHostedView(without, until: { self.hasButton("Save", in: $0) }) { hosting in
            // Time for the count that would draw the row.
            settleHostedView(hosting)
            settleHostedView(hosting)
            let labels = clientElements(in: hosting).compactMap { $0.accessibilityLabel() }
            XCTAssertFalse(labels.contains { $0.hasPrefix("Kept Copies") }, "\(labels)")
        }
    }

    /// The editor of an EPUB's metadata has the same row, and an audiobook's.
    func testTheMetadataEditorsHaveTheRow() {
        let offer = KeptCopiesOffer(summary: "2, 1 MB")
        let epub = EPUBMetadata(title: "Harbour Pilots", author: "Port Authority", publisher: "", publicationDate: "",
                                isbn: "", language: "", identifier: "", epubVersion: "3.0")
        // Look for the same row in each editor's own form.
        func checkRow(in editor: some View) {
            withHostedView(editor.environment(\.keptCopies, offer), size: NSSize(width: 450, height: 700),
                           until: { self.hasButton("Kept Copies, 2, 1 MB", in: $0) }) { hosting in
                let labels = clientElements(in: hosting).compactMap { $0.accessibilityLabel() }
                XCTAssertTrue(hasButton("Kept Copies, 2, 1 MB", in: hosting), "\(labels)")
            }
        }
        checkRow(in: EPUBMetadataEditor(metadata: epub, canWriteToFile: true, onSave: { _, _, _ in .success(nil) }))
        checkRow(in: AudioMetadataEditor(audioMetadata: AudioMetadata(), onSave: { _, _ in }))
    }

    /// During a slow export the name stays readable, but the menu and the VoiceOver rotor must both stop offering
    /// Delete. The question could otherwise open while the first command is still using the copy.
    func testABusyListHasNoSecondCommandInTheMenuOrTheRotor() throws {
        let label = "Earlier file “Pilot.txt”"
        let delete = VoiceOverAction("Delete…") {}
        for busy in [false, true] {
            let menu = KeptCopiesSheet.row(label, commands: [delete], isWorking: busy)
            try withHostedView(menu, until: { !self.accessibilityElements(labelled: label, in: $0).isEmpty }) { hosting in
                let matches = accessibilityElements(labelled: label, in: hosting)
                XCTAssertEqual(matches.count, 1)
                let row = try XCTUnwrap(matches.first)
                XCTAssertEqual(row.isAccessibilityEnabled(), !busy)
                XCTAssertEqual(row.accessibilityCustomActions().map(\.name), busy ? [] : [delete.name])
            }
        }
    }

    /// What a command came to, or why it failed, is said only once the question or the folder panel before it has
    /// closed. Said at once, as a deletion's was, VoiceOver's landing back in the list cuts it off.
    func testAResultIsSaidOnlyOnceTheQuestionHasClosed() async throws {
        let (world, book, _) = try makeBook("Kept Copies Said Later")
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let row = try XCTUnwrap(model.copies.first)
        let saved = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = saved }

        // Close the list before an export can be confirmed. A deletion
        // and a refusal must still be heard.
        let screen = SheetConfirmations()
        let commands: [(said: String, owner: SheetConfirmations?, run: @MainActor () async -> String?)] = [
            ("Deleted the copy.", nil, { "Deleted the copy." }),
            (BookExportWording.destinationInLibrary, screen, { await model.export(row, to: TextMouthPaths.root) }),
        ]
        for command in commands {
            var heard: [String] = []
            let spoke = expectation(description: command.said)
            spoke.assertForOverFulfill = false
            VoiceOverAnnouncer.poster = { line, _ in
                heard.append(line.message)
                if heard.count == 1 { spoke.fulfill() }
            }
            let confirm = screen.say
            await KeptCopiesSheet.say(in: model, confirming: confirm) { "Exported" }.value
            let report = command.owner?.say
            screen.close()
            // A folder panel can return after its sheet has closed.
            await KeptCopiesSheet.say(in: model, confirming: confirm) { "Panel returned late" }.value
            let result = KeptCopiesSheet.say(in: model, confirming: report, command.run)
            await result.value
            XCTAssertEqual(heard, [], "Said while the question was still closing")
            await fulfillment(of: [spoke], timeout: 10)
            XCTAssertEqual(heard, [command.said])
        }
    }

    /// The list opens from Book Information, with its heading and each copy whole in one control, whose actions are the
    /// menu's. Delete asks, and only its answer deletes. The list stays open without a copy, and Done closes it back to
    /// Book Information, which then offers none.
    func testTheListOpensDeletesOnlyWhenAnsweredAndClosesToBookInformation() throws {
        try TestMachine.skipUnlessGitHubRunner("The list opens on screen")
        let (world, book, copy) = try makeBook("Kept Copies List")
        let label = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first?.label)
        XCTAssertTrue(label.hasPrefix("Earlier file “Harbour Pilots.txt”, "), label)
        let sheet = LibraryBookInfoSheet(book: book, libraryViewModel: world.library).offeringKeptCopies(of: book, in: world.library)
        try withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            try pressButton(named: Self.row, in: hosting)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Kept Copies never opened")
            let list = try XCTUnwrap(window.attachedSheet?.contentView)
            XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: label, in: list).isEmpty },
                          "\(clientElements(in: list).compactMap { $0.accessibilityLabel() })")
            let row = try XCTUnwrap(accessibilityElements(labelled: label, in: list).first)
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), ["Export…", "Delete…"])

            let question = RemovalText.question(RemovalMode.deletePermanently.spokenLabel(label))
            try assertOnlyTheAnswerActs("Delete", to: question, over: list, isDone: { !FileManager.default.fileExists(atPath: copy.path) }) {
                let actions = accessibilityElements(labelled: label, in: list).first?.accessibilityCustomActions()
                let delete = try XCTUnwrap(actions?.first { $0.name == "Delete…" }, "The copy has no Delete…")
                delete.perform()
            }
            XCTAssertTrue(waitUntil(timeout: 10) { self.accessibilityElements(labelled: label, in: list).isEmpty }, "The row stayed")
            XCTAssertNotNil(window.attachedSheet, "The list closed with its last copy")

            try pressButton(named: "Done", in: list)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left the list open")
            XCTAssertTrue(waitUntil(timeout: 10) { !self.hasButton(Self.row, in: hosting) }, "The row stayed without a copy")
            XCTAssertTrue(hasButton("Save", in: hosting), "Book Information closed with the list")
        }
    }

    /// As the list closes, VoiceOver is asked back to the button it was opened from, if it comes back elsewhere, and nothing is
    /// asked as the list opens. Where the last copy went meanwhile, and the button with it, nothing is asked either: Book
    /// Information marks no control, so macOS places VoiceOver. A recorder stands in for what moves VoiceOver.
    func testVoiceOverGoesBackToTheButtonAsTheListCloses() throws {
        try TestMachine.skipUnlessGitHubRunner("The list opens on screen")
        let saved = (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront)
        defer { (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront) = saved }
        let record: VoiceOverLanding.Mover = { [weak self] target, _ in
            self?.asked.append((target as AnyObject).accessibilityLabel?() ?? "no label")
        }
        (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover) = (record, record)
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.shared.start()

        let (world, book, copy) = try makeBook("Kept Copies Return")
        let label = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first?.label)
        /// VoiceOver lands on what `view` calls `name`.
        func land(on name: String, in view: NSView) throws {
            XCTAssertFalse(accessibilityElements(labelled: name, in: view).isEmpty, name)
            let element = appElement(under: view) { $0.accessibilityLabel?() == name }
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(element, name))
        }
        let sheet = LibraryBookInfoSheet(book: book, libraryViewModel: world.library).offeringKeptCopies(of: book, in: world.library)
        try withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            for lastCopyGoes in [false, true] {
                asked = []
                try land(on: Self.row, in: hosting)
                try pressButton(named: Self.row, in: hosting)
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Kept Copies never opened")
                let list = try XCTUnwrap(window.attachedSheet?.contentView)
                XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: label, in: list).isEmpty }, "The copy isn't listed")
                try land(on: "Done", in: list)
                XCTAssertEqual(asked, [], "VoiceOver was sent somewhere as the list opened")

                if lastCopyGoes { try FileManager.default.removeItem(at: copy) }
                try pressButton(named: "Done", in: list)
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left the list open")
                XCTAssertTrue(waitUntil(timeout: 10) { self.hasButton(Self.row, in: hosting) != lastCopyGoes }, "The button is wrong")
                try land(on: "Save", in: hosting)
                XCTAssertEqual(asked, lastCopyGoes ? [] : [Self.row])
            }
        }
    }

    /// Put Back on the Mac makes the copy the book's text again and keeps the text it replaced.
    func testPutBackKeepsTheTextItReplaces() async throws {
        let (world, book, _) = try makeBook("Kept Copies Put Back")
        let content = MarkdownCacheService.cacheURL(for: book)
        let current = try String(contentsOf: content, encoding: .utf8)
        let earlier = current + "\nThe tide turned.\n"
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: content, bytes: Data(earlier.utf8)))
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let copy = try XCTUnwrap(model.copies.first { $0.kind == .text })
        XCTAssertTrue(model.canPutBack(copy))
        let said = await model.carryOut(.init(copy: copy, isDeleting: false))
        XCTAssertEqual(said, BookTextEditWording.updated, model.problem ?? "")
        XCTAssertEqual(try String(contentsOf: content, encoding: .utf8), earlier)
        let texts = try PhoneKeptCopy.list(in: book.tmbDirectory).filter { $0.kind == .text }
        XCTAssertTrue(try texts.contains { try $0.text(in: book.tmbDirectory) == current }, "The replaced text wasn't kept")
    }

    /// An export goes to the folder chosen under the file's old name, never into TextMouth's own folder. What can't be
    /// done is told, and leaves the copy as it was.
    func testAnExportIsNamedAsTheFileWasAndRefusesTextMouthsOwnFolder() async throws {
        let (world, book, copy) = try makeBook("Kept Copies Export")
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let row = try XCTUnwrap(model.copies.first)

        let refused = await model.export(row, to: TextMouthPaths.root)
        XCTAssertNil(refused)
        XCTAssertEqual(model.problem, BookExportWording.destinationInLibrary)

        let folder = try makeSandboxDirectory("Kept Copies Export Target")
        let said = await model.export(row, to: folder)
        XCTAssertNotNil(said, model.problem ?? "")
        XCTAssertNil(model.problem)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Harbour Pilots.txt")), Data("early".utf8))

        // The file is another one by now, so the row's offer no longer holds.
        try Data("other".utf8).write(to: copy, options: .atomic)
        let failed = await model.carryOut(.init(copy: row, isDeleting: true))
        XCTAssertNil(failed)
        XCTAssertEqual(model.problem, KeptCopyWording.unavailable)
        XCTAssertEqual(try Data(contentsOf: copy), Data("other".utf8))
    }
}
