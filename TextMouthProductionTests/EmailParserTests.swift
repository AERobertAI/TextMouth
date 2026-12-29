import UniformTypeIdentifiers
import XCTest
@testable import TextMouthArchives
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// All messages are written here. No mail account or external file is used.
final class EmailParserTests: XCTestCase {
    /// Model 0.6.13 by giving the email format an unknown name in both
    /// files. The index and sync readers otherwise use their normal code.
    func testOlderDeviceKeepsMailWithoutSendingARemoval() throws {
        let mail = Book(
            title: "Desk", format: .email, filePath: "/Users/reader/Desk.tmb/Desk.eml",
            md5Hash: "desk", readingPosition: ReadingPosition(characterOffset: 47),
            bookmarks: [Bookmark(number: 1, chapterIndex: 0, characterOffset: 16, label: "Call on Friday")],
            tmbDirectoryName: "Desk.tmb"
        )
        let library = Library(books: [mail])
        let baseline = SyncProjection.of(library, contents: [mail.id: SyncTestFixtures.content(of: mail)])
        let known = #""format":"email""#
        let unknown = #""format":"future-email""#

        // A device seeing the book only through sync leaves its content
        // pending until it knows the format. The same entries then work.
        let entries = SyncTestFixtures.presence(of: mail, wall: 10)
        let wire = String(decoding: try SyncValueCoding.makeEncoder().encode(entries), as: UTF8.self)
        let olderWire = Data(wire.replacingOccurrences(of: known, with: unknown).utf8)
        let incoming = try SyncValueCoding.makeDecoder().decode([SyncEntry].self, from: olderWire)
        let pending = SyncMerge.apply(SyncTestFixtures.registers(incoming), to: Library(), voices: nil)
        XCTAssertTrue(pending.booksToAdd.isEmpty)
        XCTAssertTrue(pending.entriesToRecord.isEmpty)
        XCTAssertFalse(pending.appliedKeys.contains(.book(mail.id, .content)))
        let accepted = SyncMerge.apply(SyncTestFixtures.registers(entries), to: Library(), voices: nil)
        XCTAssertEqual(accepted.booksToAdd.map(\.book.id), [mail.id])

        // A downgrade already owns the package. Even after launch, when
        // a genuinely removed row would send a deletion, this one must not.
        let index = try LibraryPersistenceService.encodedIndex(library)
        let olderIndex = Data(String(decoding: index, as: UTF8.self).replacingOccurrences(of: known, with: unknown).utf8)
        let hidden = try LibraryPersistenceService.decodeIndex(from: olderIndex)
        XCTAssertTrue(hidden.books.isEmpty)
        XCTAssertEqual(hidden.unreadableBookIDs, [mail.id])
        let now = SyncProjection.of(hidden, contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: false).isEmpty)

        // Save through the old view, then let the reader recognize email again.
        let saved = String(decoding: try LibraryPersistenceService.encodedIndex(hidden), as: UTF8.self)
        let restored = Data(saved.replacingOccurrences(of: unknown, with: known).utf8)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(JSONValue.self, from: restored), try decoder.decode(JSONValue.self, from: index))
        let reopened = try LibraryPersistenceService.decodeIndex(from: restored)
        let book = try XCTUnwrap(reopened.books.first)
        XCTAssertEqual(book.id, mail.id)
        XCTAssertEqual(book.format, .email)
        XCTAssertEqual(book.readingPosition?.characterOffset, 47)
        XCTAssertEqual(book.bookmarks.map(\.id), mail.bookmarks.map(\.id))
        XCTAssertEqual(book.bookmarks.first?.label, "Call on Friday")
    }

    /// A comment is neither a boundary suffix nor a transfer encoding.
    /// Parentheses in the quoted boundary itself remain literal.
    func testCommentsInMIMEHeaders() throws {
        let source = """
        Subject: Arrival
        Content-Type: multipart/mixed; boundary="x(y)" (outer (mail); boundary=z)

        --x(y)
        Content-Type: text (words) / plain
        Content-Transfer-Encoding: base64 (wrapped)

        SGVsbG8=
        --x(y)--
        """
        let text = allText(of: try EmailParser.parse(url: file(source)))
        XCTAssertTrue(text.contains("Hello"), text)
        XCTAssertFalse(text.contains("SGVsbG8="), text)
    }

    /// Routing headers are ignored, including folded lines. A sender may
    /// use a seven-bit Japanese character set that also looks like UTF-8.
    func testRoutingHeadersAndSevenBitText() throws {
        let bytes = try XCTUnwrap("日本".data(using: .iso2022JP))
        let subject = "=?ISO-2022-JP?B?\(bytes.base64EncodedString())?="
        let part = try EmailPart(Data("Received: private\n trace\nSubject: \(subject)\nSubject: second\n\n".utf8))
        XCTAssertEqual(part.header("subject"), "日本")
        XCTAssertEqual(part.header("received"), "")
    }

    /// The plain alternative can be empty. Read the HTML then, keeping its
    /// own heading as ordinary text and never requesting the tracking image.
    func testEmptyPlainAlternative() throws {
        let source = """
        Subject: Receipt
        Content-Type: multipart/alternative; boundary=s

        --s
        Content-Type: text/plain


        --s
        Content-Type: text/html

        <h2>Ordered</h2><img src="https://example.invalid/receipt">
        --s--
        """
        let book = try EmailParser.parse(url: file(source))
        XCTAssertEqual(headingLines(of: book), ["1: Receipt"])
        XCTAssertTrue(allText(of: book).contains("Ordered"))
        XCTAssertFalse(allText(of: book).contains("example.invalid"))
    }

    /// A digest defaults to embedded messages. A large attachment's
    /// payload is not decoded even when it is invalid base64.
    func testDigestAndNamedAttachment() throws {
        let digest = """
        Subject: Digest
        Content-Type: multipart/digest; boundary=x

        --x

        Subject: One

        Greetings
        --x
        Content-Type: message/rfc822
        Content-Disposition: attachment; filename="two.eml"

        Subject: Two
        Content-Type: application/octet-stream
        Content-Disposition: attachment; filename="data.bin"
        Content-Transfer-Encoding: base64

        broken!
        --x--
        """
        let book = try EmailParser.parse(url: file(digest))
        XCTAssertEqual(headingLines(of: book), ["1: Digest", "1: One", "1: Two"])
        XCTAssertTrue(allText(of: book).contains("Attachment two.eml"))
        XCTAssertTrue(allText(of: book).contains("Attachment data.bin"))
        XCTAssertFalse(allText(of: book).contains("broken!"))
    }

    /// A small but wide multipart hits the part count before the byte limit.
    func testManySiblings() throws {
        let header = "Content-Type: multipart/mixed; boundary=x\n\n"
        let source = header + String(repeating: "--x\n\nOne\n", count: 4097) + "--x--"
        let url = try file(source)
        XCTAssertThrowsError(try EmailParser.markdown(url: url)) { XCTAssertTrue($0 is EmailDamage) }
    }

    /// Both pickers offer our declarations as well as the system's choices.
    /// A Mac with another mail reader can give the same extension two types.
    func testOpenBook() throws {
        let offered = FileImportService.supportedTypes
        XCTAssertTrue(offered.contains(.emailMessage))
        XCTAssertEqual(Set(BookFormat.email.fileExtensions), ["eml", "mbox"])
        for ext in BookFormat.email.fileExtensions {
            XCTAssertEqual(BookFormat.format(forExtension: ext), .email)
            let preferred = try XCTUnwrap(UTType(filenameExtension: ext), ext)
            XCTAssertTrue(offered.contains(preferred), preferred.identifier)
            let identifier = "com.textmouth.\(ext)"
            let type = try XCTUnwrap(UTType(identifier), identifier)
            XCTAssertTrue(type.conforms(to: .data), identifier)
            XCTAssertTrue(type.tags[.filenameExtension]?.contains(ext) == true, identifier)
            XCTAssertTrue(offered.contains(type), "Missing \(identifier) when the system prefers \(preferred.identifier)")
            let active = UTType(importedAs: identifier, conformingTo: ext == "eml" ? .emailMessage : .data)
            XCTAssertTrue(offered.contains(active), active.identifier)
        }
        XCTAssertEqual(BookFormat.email.displayName, "Email")
        XCTAssertTrue(BookFormat.email.isBookBesideTracks)
    }

    /// Import keeps the original message, including the attachment, and
    /// reading from the cache gives the same text as reading directly.
    func testSingleImport() throws {
        let source = "Subject: Desk\nFrom: Help\nContent-Type: text/plain; name=copy.txt\n\nPrivate attachment"
        let url = try file(source)
        let book = try importedForTest(url).book
        XCTAssertEqual(book.title, "Desk")
        XCTAssertEqual(book.author, "Help")
        XCTAssertEqual(book.format, .email)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data(source.utf8))
        let cached = try openedContent(of: book)
        XCTAssertEqual(allText(of: cached), allText(of: try BookParser.parse(url: url, format: .email)))
        XCTAssertFalse(allText(of: cached).contains("Private attachment"))
        XCTAssertTrue(allText(of: cached).contains("Attachment copy.txt"))
    }

    /// The same names are books in a folder and in an archive of books.
    func testFolderAndZip() throws {
        let first = Data("Subject: Desk\n\nOpen".utf8)
        let second = Data("From reader Tue Jun 16 09:10:11 2026\nSubject: News\n\nClosed".utf8)
        let folder = try makeSandboxDirectory("MailFolder")
        try first.write(to: folder.appendingPathComponent("one.EML"))
        try second.write(to: folder.appendingPathComponent("two.mbox"))
        let unpacking = NestedArchiveUnpacking(
            directory: try makeSandboxDirectory("MailNested"), budget: ArchiveBudget(), depth: 1, isCancelled: { false }, progress: nil)
        let found = try FileImportService.importCandidates(in: folder, unpacking: unpacking)
        XCTAssertEqual(found.books.map(\.lastPathComponent).sorted(), ["one.EML", "two.mbox"])
        let archive = try makeTemporaryZip(prefix: "MailZip", orderedEntries: [
            TestZIPEntry("Books/one.EML", first), TestZIPEntry("Books/two.mbox", second),
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.format), [.email, .email])
        XCTAssertEqual(result.books.map(\.title).sorted(), ["Desk", "two"])
    }

    // MARK: - A Mailbox That Mail Exported

    /// A mailbox of one message for each of `subjects`.
    private static func mailbox(_ subjects: [String]) -> Data {
        Data(subjects.map { "From desk@example.org Mon Jan  5 08:00:00 2026\nSubject: \($0)\n\nAbout \($0).\n" }.joined(separator: "\n").utf8)
    }

    /// Writes a mailbox as Mail exports one: a folder `name` around a file
    /// named "mbox" and Mail's own list, in `parent` or a new sandbox folder.
    private func exportedMailbox(named name: String, subjects: [String], in parent: URL? = nil) throws -> URL {
        let folder = try (parent ?? makeSandboxDirectory("MailExport")).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.mailbox(subjects).write(to: folder.appendingPathComponent("mbox"))
        try Data([0, 1, 2]).write(to: folder.appendingPathComponent("table_of_contents"))
        return folder
    }

    /// The folder that Mail exports is one book, titled by the folder's
    /// name, with a heading for each message: the book that the same
    /// mailbox kept as one file is, by the same checksum. The folder stays
    /// as it was, and is never offered for deletion: it is a folder.
    func testAMailboxThatMailExportedIsOneBook() throws {
        let subjects = ["Ferry", "Train"]
        let folder = try exportedMailbox(named: "Trips.mbox", subjects: subjects)
        let plain = try file(String(decoding: Self.mailbox(subjects), as: UTF8.self), name: "Trips.mbox")

        let imported = try importedForTest(folder)

        let book = imported.book
        XCTAssertEqual(book.title, "Trips")
        XCTAssertEqual(book.format, .email)
        XCTAssertEqual(book.bookFileURL.lastPathComponent, "Trips.mbox")
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Self.mailbox(subjects))
        XCTAssertEqual(try book.bookFileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, false)
        XCTAssertEqual(book.sourceFilePath, folder.path)
        XCTAssertEqual(headingLines(of: try openedContent(of: book)), ["1: Ferry", "1: Train"])
        XCTAssertEqual(book.md5Hash, try FileImportService.importHash(of: plain))
        XCTAssertEqual(try FileImportService.importHash(of: folder), book.md5Hash)
        XCTAssertTrue(imported.isFromFolder)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertNil(imported.originalKeptNotice)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["mbox", "table_of_contents"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("mbox")), Self.mailbox(subjects))
    }

    /// A folder only named like a mailbox, and one whose file holds no
    /// message, are refused by the folder's name, and leave no book.
    func testAMailboxFolderWithNothingToReadIsRefused() throws {
        let parent = try makeSandboxDirectory("MailRefused")
        let empty = parent.appendingPathComponent("Empty.mbox", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data("Notes".utf8).write(to: empty.appendingPathComponent("notes.txt"))
        let damaged = try exportedMailbox(named: "Damaged.mbox", subjects: [], in: parent)
        try Data("No message begins here.\n".utf8).write(to: damaged.appendingPathComponent("mbox"))

        XCTAssertNil(EmailMailbox.exportedFile(in: empty))
        for folder in [empty, damaged] {
            XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder), folder.lastPathComponent) { error in
                XCTAssertEqual((error as? ImportFailure)?.fileName, folder.lastPathComponent)
            }
        }
    }

    /// Several mailboxes exported into one folder are a book each, also
    /// those of a mailbox's own mailboxes, which Mail puts into a folder
    /// beside it. A mailbox chosen by itself is that one book. In an
    /// archive, a mailbox kept inside another is a book as well, and neither
    /// file of a mailbox counts as a file that is no book.
    func testMailboxesExportedTogetherAreABookEach() throws {
        let parent = try makeSandboxDirectory("MailSeveral")
        let archive = try exportedMailbox(named: "Archive.mbox", subjects: ["Old"], in: parent)
        let notes = try exportedMailbox(named: "Notes.mbox", subjects: ["New"], in: parent)
        let sub = try exportedMailbox(named: "Sub.mbox", subjects: ["Older"], in: parent.appendingPathComponent("Archive"))
        let paths = { (urls: [URL]) in Set(urls.map(\.standardizedFileURL.path)) }

        XCTAssertEqual(paths(LibraryViewModel.importSources(for: parent)), paths([archive, notes, sub]))
        XCTAssertEqual(LibraryViewModel.importSources(for: notes), [notes])
        XCTAssertEqual(EmailMailbox.exportedMailboxes(in: notes), [])

        let zip = try makeTemporaryZip(prefix: "MailExported", orderedEntries: [
            TestZIPEntry("Mail/Trips.mbox/mbox", Self.mailbox(["Ferry"])),
            TestZIPEntry("Mail/Trips.mbox/table_of_contents", Data([0, 1, 2])),
            TestZIPEntry("Mail/Trips.mbox/Earlier.mbox/mbox", Self.mailbox(["Coach"])),
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let result = try FileImportService.importZip(from: zip)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["Earlier", "Trips"])
        XCTAssertEqual(result.books.map(\.format), [.email, .email])
        XCTAssertFalse(result.keepsOriginal)
    }

    /// An import cancelled before its first read opens neither source.
    func testCancel() throws {
        let cancellation = ImportCancellation()
        cancellation.cancel()
        for name in ["desk.eml", "desk.mbox"] {
            let url = try file("Subject: Update\n\nHello", name: name)
            try ImportCancellation.$current.withValue(cancellation) {
                XCTAssertThrowsError(try EmailParser.markdown(url: url)) { XCTAssertTrue($0 is ImportCancelled) }
            }
        }
    }

    /// Write only a new fixture in the test sandbox.
    private func file(_ text: String, name: String = "Desk.eml") throws -> URL {
        let url = try makeSandboxDirectory("Mail").appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Prefer plain mail, keep the quote and skip the attached text.
    func testMixedMail() throws {
        let message = """
        Subject: =?utf-8?Q?Desk_=231?=
        From: desk@example.org
        Date: Fri, 12 Jul 2024 10:00:00 +0200
        Content-Type: multipart/mixed; boundary="outer"

        Ignore the preamble.
        --outer
        Content-Type: multipart/alternative; boundary=a

        --a
        Content-Type: text/html

        <p>duplicate</p>
        --a
        Content-Type: text/plain; charset=ISO-8859-1; format=flowed
        Content-Transfer-Encoding: quoted-printable

        Caf=E9=20
        closes today.
        > Quoted=20
        > reply
        # A body line
        --almost
        --a--
        --outer
        Content-Type: text/plain
        Content-Disposition: attachment;
         filename*=utf-8''caf%C3%A9.txt

        Hidden words
        --outer--
        Ignore the epilogue.
        """
        let book = try EmailParser.parse(url: file(message.replacingOccurrences(of: "\n", with: "\r\n")))
        XCTAssertEqual(book.title, "Desk #1")
        XCTAssertEqual(book.author, "desk@example.org")
        XCTAssertEqual(headingLines(of: book), ["1: Desk #1, From desk@example.org, Date Fri, 12 Jul 2024 10:00:00 +0200"])
        let text = allText(of: book)
        XCTAssertTrue(text.contains("Café closes today."), text)
        XCTAssertEqual(text.components(separatedBy: "> Quoted reply").count, 2)
        XCTAssertTrue(text.contains("# A body line"), text)
        XCTAssertTrue(text.contains("--almost"), text)
        XCTAssertTrue(text.contains("Attachment café.txt"), text)
        for absent in ["duplicate", "Hidden words", "preamble", "epilogue"] {
            XCTAssertFalse(text.contains(absent), text)
        }
    }

    /// HTML fallback reads words, never remote image URLs or extra headings.
    func testHTMLAndEmbeddedMessage() throws {
        let html = "<h1>Hours</h1><img src='https://example.invalid/p.gif'><p>Ten</p>"
        let original = "Subject: Earlier\nContent-Type: text/html\n\n\(html)"
        let outer = """
        From: help@example.org
        Content-Type: message/rfc822
        Content-Transfer-Encoding: base64

        \(Data(original.utf8).base64EncodedString())
        """
        let book = try EmailParser.parse(url: file(outer))
        XCTAssertEqual(headingLines(of: book), ["1: No subject, From help@example.org", "1: Earlier"])
        XCTAssertTrue(allText(of: book).contains("Hours"))
        XCTAssertTrue(allText(of: book).contains("Ten"))
        XCTAssertFalse(allText(of: book).contains("example.invalid"))
    }

    /// Only the From line with an envelope date starts a message, even
    /// when a read ends halfway through it. The final line has no newline.
    func testMailbox() throws {
        let separator = "From desk@example.org Mon Jan  5 08:00:00 2026\n"
        let first = separator + "Subject: First\n\nFrom there\n>From here\n>>From above\n"
        let padding = String(repeating: "a", count: 65_520 - first.utf8.count)
        let source = first + padding + "\n\n" + separator + "Subject: Second\n\nEnd"
        let book = try EmailParser.parse(url: file(source, name: "Mail.MBOX"))
        XCTAssertEqual(book.title, "Mail")
        XCTAssertEqual(headingLines(of: book), ["1: First", "1: Second"])
        let text = allText(of: book)
        XCTAssertTrue(text.contains("From there"))
        XCTAssertTrue(text.contains("From here"))
        XCTAssertFalse(text.contains(">From here"))
        XCTAssertTrue(text.contains(">From above"))
        XCTAssertFalse(text.contains(">>From above"))
        XCTAssertTrue(text.contains("End"))
    }

    /// A quoted local part can include spaces. A line of prose with
    /// an impossible date or time must stay in the first message.
    func testMailboxSenderAndDate() throws {
        let source = """
        From desk Mon Jan  5 08:00:00 2026
        Subject: First

        From desk Mon Jan 35 98:00:00 2026
        Still the first message.

        From "night desk"@example.org Tue Jan  6 22:00:00 +0100 2026
        Subject: Second

        Closed
        """
        let book = try EmailParser.parse(url: file(source, name: "Desk.mbox"))
        XCTAssertEqual(headingLines(of: book), ["1: First", "1: Second"])
        XCTAssertTrue(allText(of: book).contains("From desk Mon Jan 35"))
    }

    /// The limit is per message and for the resulting text, never for the
    /// mailbox as a whole. Use a small limit to exercise both sides.
    func testMailboxBudget() throws {
        let separator = "From sender Tue Jun 16 09:10:11 2026\n"
        let part = separator + "Subject: Note\nContent-Type: image/png; name=one.png\n\n" + String(repeating: "x", count: 200) + "\n"
        let archive = try file(String(repeating: part, count: 3), name: "Short.mbox")
        let long = try file(String(repeating: part, count: 15), name: "Long.mbox")
        try DocumentByteLimit.$current.withValue(300) {
            XCTAssertEqual(headingLines(of: try EmailParser.parse(url: archive)).count, 3)
            XCTAssertThrowsError(try EmailParser.markdown(url: long)) { XCTAssertTrue($0 is DocumentTooLargeError) }
        }
    }

    /// A signature breaks a flow. Stuffing protects a literal greater-than
    /// sign, and a change in quote depth never joins two speakers.
    func testDelSpAndQuoteDepth() throws {
        let message = "Subject: Time\nContent-Type: text/plain; format=flowed; delsp=yes\n\n" +
            "To \nday\n >literal\n> A \n>> B \n>> -- \n>> desk"
        let text = allText(of: try EmailParser.parse(url: file(message)))
        for words in ["Today", ">literal", "> A", ">> B", ">> --", ">> desk"] {
            XCTAssertTrue(text.contains(words), text)
        }
    }

    /// Broken boundaries, runaway nesting and absent envelopes fail closed.
    func testMalformedMail() throws {
        let nested = String(repeating: "Content-Type: message/rfc822\n\n", count: 40) + "Subject: Deep\n\nText"
        let partial = "Content-Type: multipart/mixed; boundary=b\n\n--b\n\nText"
        for (sample, name) in [(nested, "deep.eml"), (partial, "part.eml"), ("Subject: No envelope\n\nFirst", "bad.mbox")] {
            let url = try file(sample, name: name)
            XCTAssertThrowsError(try EmailParser.markdown(url: url)) { XCTAssertTrue($0 is EmailDamage) }
        }
    }

    /// The localized labels leave names and dates from the file untouched.
    func testSpanishMail() {
        InterfaceLanguage.withScope(language: "es", region: "ES") {
            XCTAssertEqual(EmailWording.format, "Correo electrónico")
            XCTAssertEqual(EmailWording.noSubject, "Sin asunto")
            XCTAssertEqual(EmailWording.from("A"), "De A")
            XCTAssertEqual(EmailWording.date("12 Jul"), "Fecha 12 Jul")
            XCTAssertEqual(EmailWording.attachment("x.txt"), "Archivo adjunto x.txt")
        }
    }

    /// A folded header can change encoding and charset between words.
    func testEncodedWordsAndFoldedFields() throws {
        let header = "sUbJeCt: =?ISO-8859-1?Q?Caf=E9_?=\r\n\t=?UTF-8?B?4piV?=\r\nFrom: Desk\r\n <desk@example.org>\r\n\r\n"
        let message = try EmailPart(Data(header.utf8))
        XCTAssertEqual(message.header("subject"), "Café ☕")
        XCTAssertEqual(message.header("from"), "Desk <desk@example.org>")
        XCTAssertEqual(EmailPart.words("=?UTF-8?Q?A=0A=23_B?="), "A # B")
        XCTAssertEqual(EmailPart.words("=?UTF-8?B?bad?= now"), "=?UTF-8?B?bad?= now")
    }

    /// A UTF-16 Japanese vowel is also a pair of printable ASCII bytes.
    /// The optional language on an encoded word does not change its charset.
    func testWideUnicodeMail() throws {
        let bytes = try XCTUnwrap("あ".data(using: .utf16LittleEndian))
        XCTAssertEqual(EmailPart.text(bytes, charset: "UTF-16LE"), "あ")
        XCTAssertEqual(EmailPart.words("=?UTF-16LE*ja?B?\(bytes.base64EncodedString())?="), "あ")
        XCTAssertEqual(EmailPart.text(Data([0xFF, 0xFE]) + bytes, charset: nil), "あ")
    }

    /// The header stays on one line without splitting a Persian word
    /// or an emoji into separate words for the listener.
    func testHeaderJoiners() throws {
        let subject = "می\u{200C}روم 👩\u{200D}🔬"
        let encoded = Data("\(subject)\nToday".utf8).base64EncodedString()
        let book = try EmailParser.parse(url: file("Subject: =?UTF-8?B?\(encoded)?=\n\nBody"))
        XCTAssertEqual(book.title, "\(subject) Today")
        XCTAssertEqual(headingLines(of: book), ["1: \(subject) Today"])
    }

    /// Quoted pairs, extended parameters and a split multibyte filename.
    func testFilenames() {
        let field = EmailPart.Field(#"attachment; filename="two; \"parts\".txt""#)
        XCTAssertEqual(field.parameter("filename"), #"two; "parts".txt"#)
        let split = EmailPart.Field("attachment; filename=one; filename*0*=utf-8''caf%C3; filename*1*=%A9.txt")
        XCTAssertEqual(split.parameter("filename"), "café.txt")
        let mixed = EmailPart.Field(#"attachment; filename*0*=utf-8''caf%C3%A9; filename*1=" %20 "; filename*2*=%41.txt"#)
        XCTAssertEqual(mixed.parameter("filename"), "café %20 A.txt")
        let suffix = EmailPart.Field("attachment; filename*0=desk; filename*1*=%20copy.txt")
        XCTAssertEqual(suffix.parameter("filename"), "desk copy.txt")
    }

    /// A wrong charset must not corrupt good UTF-8 or discard old mail.
    func testTransferEncodings() throws {
        let message = try EmailPart(Data("Content-Transfer-Encoding: Quoted-Printable\r\n\r\nCaf=\r\n=E9".utf8))
        XCTAssertEqual(EmailPart.text(try message.decodedBody(), charset: "iso-8859-1"), "Café")
        XCTAssertEqual(EmailPart.text(Data("Café".utf8), charset: "windows-1252"), "Café")
        XCTAssertEqual(EmailPart.text(Data([0x80]), charset: "unknown"), "€")
        let cut = try EmailPart(Data("Content-Transfer-Encoding: base64\n\nSGVsbG8".utf8))
        XCTAssertThrowsError(try cut.decodedBody()) { XCTAssertTrue(ReaderRefusal.isLasting($0)) }
    }

    /// Reject both one huge field and a whole block of small fields. The
    /// listener hears that the headers are too long, not the document.
    func testHeaderLimits() {
        for lines in [String(repeating: "x", count: 1_048_576), String(repeating: "\n xxxxxxxx", count: 30_000)] {
            XCTAssertThrowsError(try EmailPart(Data("Subject: \(lines)\n\nBody".utf8))) {
                XCTAssertEqual($0 as? EmailDamage, .headersTooLong)
                XCTAssertEqual(
                    $0.localizedDescription,
                    "This email file has a message whose headers, such as its subject and sender, are longer than 262 KB, the most TextMouth reads."
                )
                XCTAssertTrue(ReaderRefusal.isLasting($0))
            }
        }
    }

    /// A mailbox may be far longer than one line may. The listener hears that
    /// a line is too long, whether it ends or goes on and on.
    func testMailboxLineLimit() throws {
        let start = "From sender Tue Jun 16 09:10:11 2026\nSubject: Note\n\n"
        let longest = String(repeating: "x", count: EmailMailbox.lineLimit)
        XCTAssertNoThrow(try EmailParser.markdown(url: file(start + longest + "\nEnd", name: "Longest.mbox")))
        for end in ["x\nEnd", String(repeating: "x", count: 100_000)] {
            XCTAssertThrowsError(try EmailParser.markdown(url: file(start + longest + end, name: "Long.mbox"))) {
                XCTAssertEqual($0 as? EmailDamage, .lineTooLong)
                XCTAssertEqual($0.localizedDescription, "This mailbox file has a line longer than 1 MB, the most TextMouth reads in one line.")
            }
        }
    }
}
