import SwiftUI
import XCTest
@testable import TextMouth
import TextMouthBase
@testable import TextMouthParsers

/// The Mac's alerts about a scan's pages, over the reader and in Storage
/// settings (FU98, B225): each opens by itself with its words and buttons, and
/// leaves with what was pressed done. They open on screen, so on a GitHub runner only.
@MainActor
final class ScanQuestionAlertTests: ScanReadingTestCase {
    /// Shows `view` in a window on screen and waits for the alert it asks,
    /// titled `title`, whose buttons are `buttons`, first to last; then
    /// presses `button`, or Escape when it is nil, and waits until the alert is gone.
    /// - Parameter shown: Called once the window is on screen.
    private func answer(
        _ title: String, offering buttons: [String], with button: String?, over view: some View, shown: (NSWindow) -> Void = { _ in }
    ) throws {
        try withHostedView(view, until: { _ in true }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            settleHostedView(hosting)
            shown(window)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "\(title) never came up")
            let alert = try XCTUnwrap(window.attachedSheet?.contentView)
            let words = descendants(of: alert, as: NSTextField.self).map(\.stringValue)
            XCTAssertTrue(words.contains(title), "The alert says \(words)")
            let offered = descendants(of: alert, as: NSButton.self).filter { buttons.contains($0.title) }
            XCTAssertEqual(Set(offered.map(\.title)), Set(buttons))
            XCTAssertEqual(offered.first { $0.keyEquivalent == "\r" }?.title, buttons.first, "Return's button")
            if let button {
                try XCTUnwrap(offered.first { $0.title == button }).performClick(nil)
            } else {
                _ = pressKey(.escape, in: alert)
            }
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "\(button ?? "Escape") left \(title) up")
        }
    }

    /// What an answer in Storage settings came to, and what the redo did, which waited for it, is said only once the
    /// question has closed. Said at once, VoiceOver's landing back in Settings cuts it off. Nothing opens on screen.
    func testStorageSettingsSaysAnAnswerOnlyOnceTheQuestionHasClosed() async throws {
        let saved = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = saved }
        var heard: [String] = []
        let spoke = expectation(description: "The answer is said")
        spoke.assertForOverFulfill = false
        VoiceOverAnnouncer.poster = { line, _ in
            heard.append(line.message)
            spoke.fulfill()
        }

        StorageExtractionRows.sayAnswer("Nothing was changed.")
        XCTAssertEqual(heard, [], "Said while the question was still closing")
        await fulfillment(of: [spoke], timeout: 10)
        XCTAssertEqual(heard, ["Nothing was changed."])

        // The question's buttons hand their answer to nothing else.
        let file = AppSourceFile.folder.appendingPathComponent("Views/Settings/StorageSettingsView.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("extraction.answer(question, with: text, in: library) { Self.sayAnswer($0) }"))
    }

    private static let lessTextButtons = ["Use Better Pages", "Use All New Text", "Change Nothing"]

    /// A scan some of whose pages came back with less text, which waits for an answer.
    private func makePoorerScan() throws -> (book: Book, question: PoorerPagesQuestion) {
        let book = try makeScan(stamped: "1.0.0")
        recognize(Self.poorer)
        let reading = try MarkdownCacheService.newReading(of: book).reading
        try HeldTextReadings.keep(reading)
        return (book, try XCTUnwrap(HeldTextReadings.question(about: [book], access: .live)))
    }

    /// Escape leaves a scan as it is, for good.
    func testEscapeLeavesTheScanAsItIs() throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        let book = try makeScan(stamped: "1.0.0")
        let model = makeModel(with: [book])
        let reader = openReader(on: book, in: model)
        XCTAssertTrue(waitUntil(timeout: 10) { reader.scanQuestion == .readAgain }, "The reader asked nothing")

        try answer(
            "Read This Book's Pages Again?", offering: ["Read Again", "Leave As It Is"], with: nil,
            over: Text("Reader").modifier(ReaderScanQuestionAlert(viewModel: reader))
        )

        XCTAssertNil(reader.scanQuestion)
        XCTAssertTrue(waitUntil(timeout: 10) { model.bookByID(book.id)?.pageReaderVersion == PageReaderVersions.current(for: .pdf) })
        XCTAssertEqual(try text(of: book), markdown(Self.words))
    }

    /// The text of the button pressed over the reader is the one the book gets.
    func testAButtonOverTheReaderGivesTheBookItsText() throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        for (button, pages) in zip(Self.lessTextButtons, [Self.better, Self.poorer, Self.words]) {
            let (book, question) = try makePoorerScan()
            let reader = openReader(on: book, in: makeModel(with: [book]))
            XCTAssertTrue(waitUntil(timeout: 10) { reader.scanQuestion == .lessText(question) }, "The reader asked nothing")

            try answer(
                "Some Pages Came Back With Less Text", offering: Self.lessTextButtons, with: button,
                over: Text("Reader").modifier(ReaderScanQuestionAlert(viewModel: reader))
            )

            XCTAssertTrue(waitUntil(timeout: 10) { HeldTextReadings.reading(of: book.id) == nil }, button)
            XCTAssertEqual(try text(of: book), markdown(pages), button)
        }
    }

    /// Storage settings asks about a redo whose end the listener didn't see
    /// there once its window is theirs. Escape changes nothing.
    func testStorageSettingsAsksOnceTheListenerIsThere() throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        let (book, _) = try makePoorerScan()
        let model = makeModel(with: [book])

        try answer(
            "Some Pages Came Back With Less Text", offering: Self.lessTextButtons, with: nil,
            over: Form { StorageExtractionRows(library: model, isMovingLibrary: false) }
        ) { window in
            // The runner gives no test's window the keyboard for certain.
            model.textExtraction.rowsAreShown = { true }
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        }

        XCTAssertTrue(waitUntil(timeout: 10) { HeldTextReadings.reading(of: book.id) == nil })
        XCTAssertEqual(try text(of: book), markdown(Self.words))
    }
}
