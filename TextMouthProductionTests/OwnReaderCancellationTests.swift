import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - Cancelling an Import While an Own Reader Parses

/// TextMouth's own readers run on the import's own thread, with no child
/// process to kill, so a very large file used to be parsed to the end before
/// Cancel was heard. `ImportCancellation.throwIfCancelled()` is the one
/// check: the rich text reader asks it every few thousand tokens, and the
/// MOBI reader between its sections. A cancelled read throws
/// `ImportCancelled`, and leaves nothing behind.
final class OwnReaderCancellationTests: XCTestCase {

    /// A rich text document of about half a million tokens: many short
    /// paragraphs.
    private static let largeRichText: [UInt8] = {
        Array(("{\\rtf1\\ansi " + String(repeating: "word \\par ", count: 250_000) + "}").utf8)
    }()

    // MARK: - The check

    /// Outside an import there is no cancellation to hear: the check passes.
    func testTheCheckPassesOutsideAnImport() {
        XCTAssertNil(ImportCancellation.current)
        XCTAssertNoThrow(try ImportCancellation.throwIfCancelled())
    }

    /// Inside an import the check passes until the import is cancelled, and
    /// throws `ImportCancelled` from then on.
    func testTheCheckThrowsOnceTheImportIsCancelled() throws {
        let cancellation = ImportCancellation()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertNoThrow(try ImportCancellation.throwIfCancelled())
            cancellation.cancel()
            XCTAssertThrowsError(try ImportCancellation.throwIfCancelled()) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
    }

    /// Another import's cancelled flag is not this one's: only the
    /// cancellation bound to the thread's import counts.
    func testACancelledImportOutsideTheBindingDoesNotStopThisOne() {
        let other = ImportCancellation()
        other.cancel()
        XCTAssertNoThrow(try ImportCancellation.throwIfCancelled())
    }

    // MARK: - Rich text

    /// The reader asks the check now and then, not once: half a million tokens
    /// are asked over a hundred times, and a read that is told to stop on its
    /// third look stops there, long before the document ends.
    func testTheRichTextReaderAsksAsItGoesAndStopsAtOnce() throws {
        let calls = CallCounter()
        var counting = RTFInterpreter(
            bytes: Self.largeRichText, includesPages: true, limit: DocumentByteLimit.standard,
            checkCancellation: { calls.count += 1 }
        )
        _ = try counting.read()
        XCTAssertGreaterThan(calls.count, 100, "A large document must be checked many times")

        let stopping = CallCounter()
        var interpreter = RTFInterpreter(
            bytes: Self.largeRichText, includesPages: true, limit: DocumentByteLimit.standard,
            checkCancellation: {
                stopping.count += 1
                if stopping.count == 3 { throw ImportCancelled() }
            }
        )
        XCTAssertThrowsError(try interpreter.read()) { error in
            XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
        }
        // One look before the first token, then one every interval: the read
        // stopped after two intervals, not at the end.
        XCTAssertEqual(stopping.count, 3)
    }

    /// A read of a large rich text file under an import that was cancelled
    /// throws `ImportCancelled` at once, whether it is read from bytes or
    /// from the file, and writes nothing into the folder of the file.
    func testACancelledRichTextReadThrowsAtOnceAndLeavesNothingBehind() throws {
        let folder = try makeSandboxDirectory("OwnReaderCancelRTF")
        let file = folder.appendingPathComponent("Large.rtf")
        try Data(Self.largeRichText).write(to: file)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)

        let cancellation = ImportCancellation()
        cancellation.cancel()
        let started = Date()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try RTFDocumentReader.html(from: Data(Self.largeRichText), includesPages: true)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
            XCTAssertThrowsError(try RTFDocumentReader.html(of: file, as: .rtf, includesPages: true)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "A cancelled read must not parse the file")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), before)
    }

    /// An import that is bound but not cancelled reads as it always did.
    func testAnImportThatIsNotCancelledReadsNormally() throws {
        let cancellation = ImportCancellation()
        let html = try ImportCancellation.$current.withValue(cancellation) {
            try RTFDocumentReader.html(from: Data("{\\rtf1 Plain words.\\par}".utf8), includesPages: false)
        }
        XCTAssertTrue(html.contains("Plain words."), html)
    }

    /// Runs `work` on another thread as an import's read, cancels the import
    /// `delay` seconds after it began, and says what the read threw and how long
    /// it took to end once cancelled.
    private func cancelPartway(
        after delay: TimeInterval,
        _ work: @escaping @Sendable () throws -> Void
    ) -> (thrown: (any Error)?, secondsAfterCancel: TimeInterval) {
        let cancellation = ImportCancellation()
        let thrown = LockedValue<(any Error)?>(nil)
        let endedAt = LockedValue<Date?>(nil)
        let ended = expectation(description: "the read ended")
        DispatchQueue.global().async {
            ImportCancellation.$current.withValue(cancellation) {
                do {
                    try work()
                } catch {
                    thrown.value = error
                }
            }
            endedAt.value = Date()
            ended.fulfill()
        }
        Thread.sleep(forTimeInterval: delay)
        let cancelledAt = Date()
        cancellation.cancel()
        wait(for: [ended], timeout: 60)
        return (thrown.value, (endedAt.value ?? Date()).timeIntervalSince(cancelledAt))
    }

    /// Cancel, pressed while a very large rich text file is being parsed, stops
    /// the parse within a moment, not at its end.
    func testCancelPartwayThroughALargeRichTextFileIsHeardAtOnce() {
        let bytes = Data(Self.largeRichText)
        let result = cancelPartway(after: 0.02) { _ = try RTFDocumentReader.html(from: bytes, includesPages: true) }
        XCTAssertEqual(result.thrown as? ImportCancelled, ImportCancelled(), "The read finished before Cancel, or failed")
        XCTAssertLessThan(result.secondsAfterCancel, 1.5)
    }

    // MARK: - Word documents

    /// A paragraph of one word: three elements, `w:p`, `w:r`, and `w:t`.
    private static let wordParagraph = "<w:p><w:r><w:t>word</w:t></w:r></w:p>"

    /// The text part of a Word document of many paragraphs: about 450,000
    /// elements.
    private func largeWordPart() -> String {
        docxDocumentXML(String(repeating: Self.wordParagraph, count: 150_000))
    }

    /// A Word document whose text part is `largeWordPart()`.
    private func largeWordDocument() throws -> URL {
        try makeDOCXPackage(document: largeWordPart())
    }

    /// A text part only a Word parse can hear Cancel in: 1,000 paragraphs and
    /// a section that numbers its pages, 3,004 elements with the document's,
    /// the body's, and the section's. That is past the 1,024 elements between
    /// a parse's asks whether the import was cancelled
    /// (`DOCXSAXParser.stopIfCancelled`), and short of the 4,096 start tags
    /// between the asks of the guard's scan before it (`XMLInputGuard`).
    private func partOnlyAParseHearsCancelIn() -> Data {
        Data(docxDocumentXML(
            String(repeating: Self.wordParagraph, count: 1_000) + "<w:sectPr><w:pgNumType w:fmt=\"upperRoman\"/></w:sectPr>"
        ).utf8)
    }

    /// Checks that the guard's scan of `part`, which runs before each parse
    /// of it, passes it under the cancelled import running this without
    /// hearing Cancel (a scan that hears it throws), so a test that then sees
    /// the parse throw `ImportCancelled` shows the parse heard it.
    private func assertTheGuardsScanDoesNotHearCancel(
        in part: Data, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertNil(
            try XMLInputGuard.problem(throwingWhenCancelled: part),
            "the guard's scan heard Cancel or refused the part, so the test cannot show that the parse hears Cancel",
            file: file, line: line
        )
    }

    /// A Word document read under an import that was cancelled throws
    /// `ImportCancelled` before it reads a part, and leaves nothing beside the
    /// file; under one that is not, it reads.
    func testACancelledWordReadThrowsAtOnce() throws {
        let docx = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(docxRun("Some words"))))
        let folder = docx.deletingLastPathComponent()
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let running = ImportCancellation()
        let markdown = try ImportCancellation.$current.withValue(running) {
            try DOCXParser.extractMarkdown(from: docx, includesPages: false)
        }
        XCTAssertEqual(markdown, "Some words")
        let cancelled = ImportCancellation()
        cancelled.cancel()
        try ImportCancellation.$current.withValue(cancelled) {
            XCTAssertThrowsError(try DOCXParser.extractMarkdown(from: docx)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), before)
    }

    /// Cancel, pressed while a very large Word document is being parsed, stops
    /// the parse within a moment, not at its end.
    func testCancelPartwayThroughALargeWordDocumentIsHeardAtOnce() throws {
        let docx = try largeWordDocument()
        let result = cancelPartway(after: 0.02) { _ = try DOCXParser.extractMarkdown(from: docx, includesPages: false) }
        XCTAssertEqual(result.thrown as? ImportCancelled, ImportCancelled(), "The read finished before Cancel, or failed")
        XCTAssertLessThan(result.secondsAfterCancel, 1.5)
    }

    /// FU48: the first pass over a Word document's text part, which finds its
    /// sections before the converter reads the words, hears Cancel in its own
    /// parse (`partOnlyAParseHearsCancelIn()`, whose one section the pass
    /// finds). It reads the section outside an import and in one that is not
    /// cancelled, and throws `ImportCancelled`, not the sections it had so
    /// far, in one that is, as the converter that begins with it does.
    func testTheSectionsPassOverAWordDocumentHearsCancel() throws {
        let part = partOnlyAParseHearsCancelIn()
        XCTAssertEqual(try DOCXSections.read(from: part).sections.count, 1, "outside an import")
        try ImportCancellation.$current.withValue(ImportCancellation()) {
            XCTAssertEqual(try DOCXSections.read(from: part).sections.count, 1, "an import that is not cancelled")
        }

        let cancelled = ImportCancellation()
        cancelled.cancel()
        try ImportCancellation.$current.withValue(cancelled) {
            assertTheGuardsScanDoesNotHearCancel(in: part)
            XCTAssertThrowsError(try DOCXSections.read(from: part)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
            XCTAssertThrowsError(try DOCXToMarkdownConverter(
                data: part, styles: DOCXStyles(), numbering: DOCXNumbering(), relationships: [:], includesPages: true
            )) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
    }

    /// FU48: the converter's own parse of a Word document's text part hears
    /// Cancel too, with no sections pass before it (`includesPages: false`):
    /// the part (`partOnlyAParseHearsCancelIn()`) converts outside a cancelled
    /// import, and its conversion throws `ImportCancelled` in one.
    func testTheConvertersParseOfAWordDocumentHearsCancel() throws {
        let part = partOnlyAParseHearsCancelIn()
        /// The part's conversion, without its pages.
        func conversion() throws -> DOCXConversion {
            try DOCXToMarkdownConverter(data: part, styles: DOCXStyles(), numbering: DOCXNumbering(), relationships: [:]).convert()
        }
        XCTAssertTrue(try conversion().markdown.hasPrefix("word"), "outside an import")

        let cancelled = ImportCancellation()
        cancelled.cancel()
        try ImportCancellation.$current.withValue(cancelled) {
            assertTheGuardsScanDoesNotHearCancel(in: part)
            XCTAssertThrowsError(try conversion()) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
    }

    /// FU48: Cancel pressed while the sections pass runs over a very large
    /// text part stops it within a moment, whether it was in the guard's scan or
    /// the parse. The part is the large Word document's, about 450,000 elements.
    func testCancelPartwayThroughTheSectionsPassIsHeardAtOnce() throws {
        let part = Data(largeWordPart().utf8)
        let result = cancelPartway(after: 0.02) { _ = try DOCXSections.read(from: part) }
        XCTAssertEqual(result.thrown as? ImportCancelled, ImportCancelled(), "The pass finished before Cancel, or failed")
        XCTAssertLessThan(result.secondsAfterCancel, 1.5)
    }

    // MARK: - The whole reading of a document

    /// The reading of a rich text file as the import runs it
    /// (`DocumentHTMLReader.extract`: the file's HTML, the parse of it, the
    /// conversion) ends with `ImportCancelled` under a cancelled import.
    func testTheWholeReadingOfARichTextDocumentIsCancelled() throws {
        let file = try copyOfFormatSample("rtf/word-styles.rtf")
        let cancelled = ImportCancellation()
        cancelled.cancel()
        try ImportCancellation.$current.withValue(cancelled) {
            XCTAssertThrowsError(try DocumentHTMLReader.extract(from: file, bookFormat: .rtf)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
        let running = ImportCancellation()
        let markdown = try ImportCancellation.$current.withValue(running) {
            try DocumentHTMLReader.extract(from: file, bookFormat: .rtf).markdown
        }
        XCTAssertTrue(markdown.contains("Chapter One"), markdown)
    }

    // MARK: - MOBI

    /// A Kindle book read under an import that was cancelled throws
    /// `ImportCancelled` and leaves nothing beside the file; the same book
    /// reads when the import is not cancelled.
    func testACancelledMOBIReadThrowsAndLeavesNothingBehind() throws {
        let book = try copyOfFormatSample("mobi/ferry-notes-ncx.mobi")
        let folder = book.deletingLastPathComponent()
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)

        let running = ImportCancellation()
        let prepared = try ImportCancellation.$current.withValue(running) {
            try MOBIParser.prepareBook(url: book)
        }
        XCTAssertFalse(prepared.chapters.isEmpty)

        let cancelled = ImportCancellation()
        cancelled.cancel()
        try ImportCancellation.$current.withValue(cancelled) {
            XCTAssertThrowsError(try MOBIParser.prepareBook(url: book)) { error in
                XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), before)
    }

    // MARK: - The Cancellation Itself

    /// `ImportCancellation.whileRunning(_:then:)` tells its handler when the
    /// cancellation is cancelled while the body runs, at once when it is
    /// cancelled already, and never after the body has ended.
    func testACancellationTellsOnlyTheWorkStillRunning() {
        let heard = LockedValue(0)
        let cancellation = ImportCancellation()
        cancellation.whileRunning({ heard.value += 1 }, then: {
            XCTAssertEqual(heard.value, 0)
            cancellation.cancel()
            XCTAssertEqual(heard.value, 1)
        })

        // Work that ended before the cancel is not told.
        let early = ImportCancellation()
        early.whileRunning({ heard.value += 1 }, then: {})
        early.cancel()
        XCTAssertEqual(heard.value, 1)

        // Work that begins after the cancel is told at once.
        early.whileRunning({ heard.value += 1 }, then: { XCTAssertEqual(heard.value, 2) })
        XCTAssertEqual(heard.value, 2)
    }

    /// `AsyncBridge.waitForResult(cancelledBy:of:)` cancels its task with the
    /// cancellation, and leaves `waitForResult(of:)` as it was.
    func testTheBridgeCancelsItsTaskWithTheCancellation() throws {
        let cancellation = ImportCancellation()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { cancellation.cancel() }
        let startedAt = Date()
        XCTAssertThrowsError(
            try AsyncBridge.waitForResult(cancelledBy: cancellation) {
                // Ends with CancellationError once its task is cancelled.
                try await Task.sleep(nanoseconds: 30_000_000_000)
            }
        ) {
            XCTAssertTrue($0 is CancellationError, "\($0)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 5)
        XCTAssertEqual(try AsyncBridge.waitForResult(of: { 7 }), 7)
    }

}

/// A count a closure bumps, held in a class so the closure can be
/// `@escaping` and the test can read it afterwards.
private final class CallCounter {
    var count = 0
}
