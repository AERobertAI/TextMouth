import XCTest
import TextMouthBase
@testable import TextMouth

/// Which Book Information the iPhone opens (FU62): the Library's command and
/// the reader's button both ask `PhoneBookInfoKind`, and an episode or article
/// in its feed gets the Mac's read-only details, with nothing to edit and no
/// switch that writes into its file, while a book of the listener's own keeps
/// its editor. The kind is plain and compiles on both apps, so both bundles
/// run this file; nothing here draws, plays, or speaks.
final class PhoneBookInfoKindTests: XCTestCase {
    // MARK: - Fixtures

    /// A link to an item of some feed.
    private var link: FeedBookLink { FeedBookLink(feedID: UUID(), itemID: "guid:368") }

    /// An episode in its feed, an audiobook in a package of its own.
    private var episode: Book {
        Book(title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb", feedLink: link)
    }

    /// An article in its feed, which may be an EPUB: the book whose editor offers
    /// to write the library's copy of the file.
    private var epubArticle: Book {
        Book(title: "Night trams", format: .epub, filePath: "/Night trams.epub", md5Hash: "", tmbDirectoryName: "Night trams.tmb", feedLink: link)
    }

    // MARK: - The Choice

    /// An episode or article in its feed gets the read-only details, whatever
    /// its format. That they offer nothing to edit is the sheet's, which the
    /// iPhone's hosted test (`PhoneTextFieldScalingTests`) and interface test
    /// (`FeedInfoUITests`) read.
    func testAFeedItemGetsTheReadOnlyDetails() {
        for book in [episode, epubArticle] {
            XCTAssertEqual(PhoneBookInfoKind(of: book), .readOnly, book.title)
        }
    }

    /// A book of the listener's own, of every format, gets the editor.
    func testABookOfTheListenersOwnGetsTheEditor() {
        let own: [Book] = [
            Book(title: "Field notes", format: .txt, filePath: "/notes.txt", md5Hash: ""),
            Book(title: "Dune", format: .epub, filePath: "/Dune.epub", md5Hash: "", tmbDirectoryName: "Dune.tmb"),
            Book(title: "Breakwater Soundings", format: .audio, filePath: "/Breakwater.m4a", md5Hash: "", tmbDirectoryName: "Breakwater.tmb"),
        ]
        for book in own {
            XCTAssertEqual(PhoneBookInfoKind(of: book), .editable, book.title)
        }
    }

    /// The choice is the Mac's own rule (`Book.hasReadOnlyBookInfo`), so the two
    /// apps never disagree.
    func testTheChoiceIsTheMacsRule() {
        let books = [episode, epubArticle, Book(title: "Field notes", format: .txt, filePath: "/notes.txt", md5Hash: "")]
        for book in books {
            XCTAssertEqual(PhoneBookInfoKind(of: book) == .readOnly, book.hasReadOnlyBookInfo, book.title)
        }
    }

    /// Move to Library… makes an episode a book of the listener's own, which
    /// clears its link: from then on its Book Information is the editor.
    func testAFeedItemMovedToTheLibraryGetsTheEditor() {
        var moved = episode
        XCTAssertEqual(PhoneBookInfoKind(of: moved), .readOnly)
        moved.feedLink = nil
        XCTAssertEqual(PhoneBookInfoKind(of: moved), .editable)
    }
}

extension PhoneBookInfoKindTests {
    /// Only the phone points to a list. Mac users still get the filename.
    func testReplacedAndRefusedTextNameAPlaceTheListenerCanReach() {
        let file = URL(fileURLWithPath: "/books/Notes.tmb/content.md.edited-1")
        for line in [BookTextEditWording.kept(file), BookTextEditWording.earlierTextKept(file),
                     BookTextEditWording.replaced(bookTitle: "Notes", keptCopy: file)] {
            XCTAssertTrue(line.contains(ThisDevice.isPhone ? "Book Information under Kept Copies" : file.lastPathComponent), line)
            XCTAssertEqual(line.contains("package"), !ThisDevice.isPhone, line)
        }
        XCTAssertEqual(TextEncodingWording.keptTextNote.contains("Kept Copies"), ThisDevice.isPhone)
        XCTAssertFalse(BookTextEditWording.kept(nil).contains("Kept Copies"))
    }

    /// The same package walk serves an episode and an ordinary book. Only
    /// the Markdown can pass through Edit Text, even with a transcript.
    func testKeptCopiesIncludeAllFiveKindsAndOnlyEditableTextCanGoBack() throws {
        let folder = try makeSandboxDirectory("Kept Copies")
        XCTAssertTrue(try PhoneKeptCopy.list(in: folder).isEmpty)
        let download = "storeCopy.edited-" + String(repeating: "a", count: 64)
        let expected: [String: PhoneKeptCopy.Kind] = [
            "content.md.edited-20261024T123012Z-2": .text, "transcript.json.edited-1": .transcript,
            "bookInfo.json.edited-1": .details, "contentIndex.json.edited-1": .index, download: .download
        ]
        for name in Array(expected.keys) + ["content.md", "transcript.json.before-cleanup", download + "x"] {
            try Data("words".utf8).write(to: folder.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("content.md.edited-folder"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("content.md.edited-link"),
                                                  withDestinationURL: folder.appendingPathComponent("content.md"))
        let copies = try PhoneKeptCopy.list(in: folder)
        XCTAssertEqual(copies.count, expected.count)
        XCTAssertNil(KeptCopyWording.summary([]))
        XCTAssertEqual(KeptCopyWording.summary(copies), "5, " + ImportProgressWording.size(25))
        XCTAssertEqual(copies.map(\.date), copies.map(\.date).sorted(by: >))
        for copy in copies {
            XCTAssertEqual(copy.kind, expected[copy.id.lastPathComponent])
            XCTAssertEqual(copy.bytes, 5)
            let question = KeptCopyWording.deleteQuestion(copy)
            XCTAssertTrue(question.contains(copy.label), question)
            XCTAssertTrue(question.contains("permanently"), question)
            XCTAssertEqual(KeptCopyWording.noUndo, "You can't undo this.")
            XCTAssertFalse(question.contains(copy.id.lastPathComponent))
            XCTAssertTrue(question.contains(copy.date.interfaceFormatted(date: .abbreviated, time: .standard)))
            XCTAssertEqual(copy.canPutBack(in: episode, hasTranscript: true), copy.kind == .text)
            XCTAssertFalse(copy.canPutBack(in: episode, hasTranscript: false))
            XCTAssertFalse(copy.canPutBack(in: epubArticle, hasTranscript: true))
            if copy.kind == .text {
                XCTAssertEqual(copy.date, ISO8601DateFormatter().date(from: "2026-10-24T12:30:12Z"))
                XCTAssertEqual(try copy.text(in: folder), "words")
            } else {
                XCTAssertThrowsError(try copy.text(in: folder))
            }
        }
    }

    /// A book can arrive with this prefix in its original name. Even a
    /// stale row must be refused if it now names the book's actual file.
    func testKeptCopiesCannotDeleteOrRestoreTheBooksSource() throws {
        let folder = try makeSandboxDirectory("Kept Source")
        let source = folder.appendingPathComponent("content.md.edited-notes.txt")
        try Data("source".utf8).write(to: source)
        var book = episode
        book.filePath = source.path
        let stale = try XCTUnwrap(PhoneKeptCopy.list(in: folder).first)
        XCTAssertTrue(try PhoneKeptCopy.list(in: folder, excluding: source).isEmpty)
        XCTAssertFalse(stale.canPutBack(in: book, hasTranscript: true))
        XCTAssertThrowsError(try stale.delete(in: folder, preserving: source))
        XCTAssertEqual(try Data(contentsOf: source), Data("source".utf8))
    }

    /// Equal sizes within one second must not produce indistinguishable
    /// delete questions, and retry ten is newer than retry two.
    func testSameSecondCopiesHaveDistinctNamesAndQuestions() throws {
        let folder = try makeSandboxDirectory("Kept Names")
        let prefix = "content.md.edited-20261024T123012Z"
        let names = [prefix + "-10", prefix + "-2", prefix]
        for (number, name) in names.enumerated() {
            try Data(String(number).utf8).write(to: folder.appendingPathComponent(name))
        }
        let rows = try PhoneKeptCopy.list(in: folder)
        XCTAssertEqual(rows.map(\.id.lastPathComponent), names)
        XCTAssertEqual(Set(rows.map(\.label)).count, 3)
        XCTAssertEqual(Set(rows.map(KeptCopyWording.deleteQuestion)).count, 3)
        for row in rows {
            XCTAssertTrue(KeptCopyWording.deleteQuestion(row).contains(row.label))
        }
    }

    /// Returning from a question follows a retained text, then the next
    /// row, then the previous one, then the title when nothing remains.
    func testKeptCopyFocusFollowsTheFileAndItsNeighbors() throws {
        let folder = try makeSandboxDirectory("Kept Focus")
        for name in ["content.md.edited-1", "content.md.edited-2", "content.md.edited-3"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let rows = try PhoneKeptCopy.list(in: folder)
        let first = try XCTUnwrap(rows.first)
        let second = try XCTUnwrap(rows.dropFirst().first)
        let third = try XCTUnwrap(rows.dropFirst(2).first)
        XCTAssertEqual(PhoneKeptCopy.returnRow(for: second.id, before: rows, after: [second, first, third]), second.id)
        XCTAssertEqual(PhoneKeptCopy.returnRow(for: second.id, before: rows, after: [first, third]), third.id)
        XCTAssertEqual(PhoneKeptCopy.returnRow(for: third.id, before: rows, after: [first, second]), second.id)
        XCTAssertNil(PhoneKeptCopy.returnRow(for: first.id, before: [first], after: []))
    }

    /// A large file stays available for sharing or deletion. Never
    /// open a session with an oversized current text either.
    func testKeptTextHonorsTheEditorLimitOnBothSides() throws {
        let folder = try makeSandboxDirectory("Kept Limits")
        let active = folder.appendingPathComponent("content.md")
        XCTAssertFalse(PhoneKeptCopy.hasEditableCache(in: folder))
        try Data().write(to: active)
        let handle = try FileHandle(forWritingTo: active)
        defer { try? handle.close() }
        let limit = UInt64(PhoneFileEditorLimits.largestTextBytes)
        try handle.truncate(atOffset: limit)
        XCTAssertTrue(PhoneKeptCopy.hasEditableCache(in: folder))
        try handle.truncate(atOffset: limit + 1)
        XCTAssertFalse(PhoneKeptCopy.hasEditableCache(in: folder))
        try FileManager.default.moveItem(at: active, to: folder.appendingPathComponent("content.md.edited-1"))
        let file = try XCTUnwrap(PhoneKeptCopy.list(in: folder).first)
        XCTAssertFalse(file.canPutBack(in: episode, hasTranscript: true))
        XCTAssertThrowsError(try file.text(in: folder))
    }

    /// A restart cleans up even a recent share. A new share racing that
    /// cleanup, a different live sheet and the package must all survive it.
    func testKeptCopyShareCleanupAfterCancelAndRelaunch() throws {
        let folder = try makeSandboxDirectory("Kept Share Cleanup")
        let original = folder.appendingPathComponent("storeCopy.edited-" + String(repeating: "a", count: 64))
        try Data("notes".utf8).write(to: original)
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: folder).first)
        let old = KeptCopyShares(temporary: folder)
        let abandoned = try copy.share(in: folder, named: "Notes", shares: old)
        let now = KeptCopyShares(temporary: folder)
        let live = try copy.share(in: folder, named: "Notes", shares: now)
        let cancelled = try copy.share(in: folder, named: "Notes", shares: now)
        now.removeEarlierShares()
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cancelled.path))
        now.finish(cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path))
        XCTAssertEqual(try Data(contentsOf: live), Data("notes".utf8))
        now.finish(live)
        XCTAssertFalse(FileManager.default.fileExists(atPath: live.path))
        XCTAssertEqual(try Data(contentsOf: original), Data("notes".utf8))
    }

    /// The exported name comes from the label and signature. The original
    /// is untouched, even if it disappears before the sheet closes.
    func testShareAndDeleteKeptCopyRecheckTheOfferedFile() throws {
        let folder = try makeSandboxDirectory("Share Kept Copy")
        let name = "storeCopy.edited-" + String(repeating: "b", count: 64)
        let url = folder.appendingPathComponent(name)
        let data = Data("%PDF-1.7".utf8)
        try data.write(to: url)
        let row = try XCTUnwrap(PhoneKeptCopy.list(in: folder).first)
        let shared = try row.share(in: folder, named: "Notes/2026")
        defer { try? FileManager.default.removeItem(at: shared.deletingLastPathComponent()) }
        XCTAssertEqual(shared.lastPathComponent, "Notes-2026.pdf")
        XCTAssertEqual(try Data(contentsOf: url), data)
        try row.delete(in: folder, preserving: episode.bookFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: shared), data)
        XCTAssertThrowsError(try row.share(in: folder, named: "Missing"))
        try Data("replaced".utf8).write(to: url, options: .atomic)
        XCTAssertThrowsError(try row.delete(in: folder, preserving: episode.bookFileURL))
        XCTAssertEqual(try Data(contentsOf: url), Data("replaced".utf8))
    }
}
