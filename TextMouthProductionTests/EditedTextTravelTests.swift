import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Text edited with Edit Text travels with its book (FU26, `EditedTextTravel`): the edit is written
/// into the package as `.editedText.json`, which the changed-content path carries, and a device
/// that receives one takes it as the book's text. When both devices edited, the later edit wins and
/// the other is kept as a copy beside the text; nothing a person wrote is replaced without one.
final class EditedTextTravelTests: XCTestCase {
    private static let original = """
    <!-- chapter: Harbour -->
    # Harbour

    The pilots meet the ships at dawn. They board from small launches.

    <!-- chapter: Channel -->
    # Channel

    Buoys mark the channel. The tide sets across it twice a day.
    """

    /// The edit one device makes: a sentence added to the first chapter.
    private static let edited = original.replacingOccurrences(of: "small launches.", with: "small launches. The harbour master watches from the mole.")

    /// The edit another device makes of the same book.
    private static let otherEdit = original.replacingOccurrences(of: "twice a day.", with: "twice a day, and hardest at the springs.")

    // MARK: - Deciding

    /// Each line of the rule: the later edit wins, the same edit is nothing, and a drop stands
    /// only over an edit taken before it.
    func testTheDecisionOfEachCase() {
        let early = Date(timeIntervalSince1970: 1_000), late = Date(timeIntervalSince1970: 2_000)
        func local(_ digest: String, _ date: Date) -> EditedText { EditedText(cacheDigest: digest, takenAt: date) }
        func traveling(_ digest: String?, _ date: Date) -> EditedTextEnvelope {
            EditedTextEnvelope(takenAt: date, digest: digest, text: digest == nil ? nil : "text")
        }
        typealias Travel = EditedTextTravel
        XCTAssertEqual(Travel.decide(local: nil, traveling: nil), .nothing)
        XCTAssertEqual(Travel.decide(local: local("a", early), traveling: nil), .publish)
        XCTAssertEqual(Travel.decide(local: nil, traveling: traveling("a", early)), .take)
        XCTAssertEqual(Travel.decide(local: local("a", late), traveling: traveling("a", early)), .nothing, "the same edit")
        XCTAssertEqual(Travel.decide(local: local("a", early), traveling: traveling("b", late)), .take, "the later edit wins")
        XCTAssertEqual(Travel.decide(local: local("a", late), traveling: traveling("b", early)), .publish, "the later edit wins")
        XCTAssertEqual(Travel.decide(local: nil, traveling: traveling(nil, late)), .nothing, "a drop with nothing to drop")
        XCTAssertEqual(Travel.decide(local: local("a", early), traveling: traveling(nil, late)), .dropped)
        XCTAssertEqual(Travel.decide(local: local("a", late), traveling: traveling(nil, early)), .publish, "an edit made after the drop")
        let sameSecond = early.addingTimeInterval(0.7)
        XCTAssertEqual(Travel.decide(local: local("a", sameSecond), traveling: traveling("b", early)), .take, "or each device sends its own for ever")
        XCTAssertEqual(Travel.decide(local: local("a", sameSecond), traveling: traveling(nil, early)), .dropped)
    }

    /// An edit or a drop is later than what traveled in its package before it, even where the clock here is behind.
    func testWhatIsWrittenOverATextIsLater() throws {
        let package = try makeSandboxDirectory("edited-text-clock"), now = Date(), ahead = now.addingTimeInterval(3_600)
        XCTAssertEqual(EditedTextTravel.time(in: package, now: now), now)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: ahead, digest: "a", text: "text"), in: package)
        XCTAssertEqual(EditedTextTravel.time(in: package, now: ahead.addingTimeInterval(60)), ahead.addingTimeInterval(60))
        let edit = EditedText(cacheDigest: "b", takenAt: EditedTextTravel.time(in: package, now: now))
        XCTAssertEqual(EditedTextTravel.decide(local: edit, traveling: EditedTextTravel.read(in: package)), .publish)

        EditedTextTravel.noteDropped(in: package)
        let drop = try XCTUnwrap(EditedTextTravel.read(in: package))
        XCTAssertTrue(drop.isDrop)
        XCTAssertEqual(EditedTextTravel.decide(local: EditedText(cacheDigest: "a", takenAt: ahead), traveling: drop), .dropped)
    }

    /// A text that a sync brought here needs no copy once the next edit was written over it. One written here needs a copy, and so does
    /// one that the writer of the next hadn't received.
    func testWhichTextNeedsNoCopy() {
        let date = Date(timeIntervalSince1970: 1_000)
        let written = EditedText(cacheDigest: "b", takenAt: date, writtenOver: ["a"])
        var brought = written
        brought.isFromAnotherDevice = true
        func next(over earlier: [String]?) -> EditedTextEnvelope {
            EditedTextEnvelope(takenAt: date, digest: "c", text: "text", writtenOver: earlier)
        }
        typealias Travel = EditedTextTravel
        XCTAssertTrue(Travel.isContinued(brought, by: next(over: brought.namedByTheNext)))
        XCTAssertFalse(Travel.isContinued(written, by: next(over: written.namedByTheNext)), "somebody wrote it here")
        XCTAssertFalse(Travel.isContinued(brought, by: next(over: ["a"])), "written without it")
        XCTAssertFalse(Travel.isContinued(brought, by: next(over: nil)), "TextMouth 0.6.17 doesn't say what it was written over")
        XCTAssertFalse(Travel.isContinued(nil, by: next(over: ["b", "a"])), "a save that no edit took")

        let last = (1...60).reduce(written) { edit, number in
            EditedText(cacheDigest: "\(number)", takenAt: date, writtenOver: edit.namedByTheNext)
        }
        XCTAssertEqual(last.writtenOver, (10...59).reversed().map { "\($0)" }, "the last 50 before it")
    }

    // MARK: - The file

    /// The file is read back as written, a drop is written only into a package that holds an edit,
    /// and a later TextMouth's file is left alone.
    func testTheFileIsReadBackAndADropNeedsAFile() throws {
        let package = try makeSandboxDirectory("edited-text-file")
        XCTAssertNil(EditedTextTravel.read(in: package))
        EditedTextTravel.noteDropped(in: package)
        XCTAssertFalse(FileManager.default.fileExists(atPath: EditedTextTravel.url(in: package).path), "a library that never synced gets no file")

        let envelope = EditedTextEnvelope(takenAt: Date(timeIntervalSince1970: 1_800_000_000), digest: "abc", text: "# One\n\nWords.")
        try EditedTextTravel.write(envelope, in: package)
        XCTAssertEqual(EditedTextTravel.read(in: package), envelope)

        let droppedAt = Date(timeIntervalSince1970: 1_800_000_500)
        EditedTextTravel.noteDropped(in: package, at: droppedAt)
        XCTAssertEqual(EditedTextTravel.read(in: package), EditedTextEnvelope(takenAt: droppedAt, digest: nil, text: nil))

        try Data(#"{"formatVersion": 2, "takenAt": "2027-01-01T00:00:00Z", "text": "later"}"#.utf8).write(to: EditedTextTravel.url(in: package))
        XCTAssertNil(EditedTextTravel.read(in: package), "a later layout is not read")
    }

    /// The file is hidden, travels as any file of the package does, and is never the book's own file.
    func testTheFileTravelsAndIsNotTheBook() {
        XCTAssertEqual(EditedTextTravel.fileName, ".editedText.json")
        XCTAssertTrue(StoreBackup.travels(EditedTextTravel.fileName))
        XCTAssertFalse(StoreBackup.isLeftOut(EditedTextTravel.fileName))
        XCTAssertFalse(StoreBackup.isDerivedText(EditedTextTravel.fileName))
        XCTAssertFalse(FileImportService.isPackageContentName(EditedTextTravel.fileName))
    }

    // MARK: - Two devices

    /// One device edits; its edit is written to travel once; the other device, given the file,
    /// takes it as the book's text with the edit's own time, and then has nothing more to do.
    @MainActor
    func testAnEditMadeOnOneDeviceIsTakenOnTheOther() async throws {
        let world = try makeIntegrationWorld("Edited Text Travels")
        let first = try await takeEditSavedWhileClosed(of: try importMarkdown(Self.original, named: "Pilot Notes One.md", into: world), to: Self.edited)

        guard case .published = await reconcile(first) else { return XCTFail("the edit was not written to travel") }
        let envelope = try XCTUnwrap(EditedTextTravel.read(in: first.tmbDirectory))
        XCTAssertEqual(envelope.text, Self.edited)
        XCTAssertEqual(envelope.digest, first.editedText?.cacheDigest)
        guard case .nothing = await reconcile(first) else { return XCTFail("the same edit was written twice") }

        // The other device: the same book read from its own file, then the file arrives.
        let second = try importMarkdown(Self.original + "\n\nA line only this copy has.", named: "Pilot Notes Two.md", into: world)
        try EditedTextTravel.write(envelope, in: second.tmbDirectory)
        guard case .taken(let committed, _, let keptCopy) = await reconcile(second) else {
            return XCTFail("the traveling edit was not taken")
        }
        XCTAssertNil(keptCopy, "nothing a person wrote was replaced")
        XCTAssertEqual(try text(of: second), Self.edited)
        XCTAssertEqual(committed.editedText?.cacheDigest, envelope.digest, "the same bytes on both devices")
        XCTAssertEqual(committed.editedText?.takenAt.timeIntervalSince1970 ?? 0, envelope.takenAt.timeIntervalSince1970, accuracy: 1)
        guard case .nothing = await reconcile(committed) else { return XCTFail("the edit taken was not settled") }
    }

    /// A text saved with a byte order mark in front, as some editors write one, arrives with it: without it the other
    /// device would hold other bytes than the digest says, and take the same edit again at every look.
    @MainActor
    func testAnEditKeepsItsByteOrderMarkOnTheWay() async throws {
        let world = try makeIntegrationWorld("Edited Text Keeps Its Mark")
        // A copy on either side of the definition line keeps its number,
        // even when the listener types after what used to end the book.
        let payload = Data(Equation.token("x", "mi").mathML.utf8).base64EncodedString()
        let marked = "\u{FEFF}" + Self.edited + "\n\nSee x<!-- math: 17 -->.\n\n<!-- math 17: \(payload) -->\nAgain x<!-- math: 17 -->."
        let first = try await takeEditSavedWhileClosed(of: try importMarkdown(Self.original, named: "Pilot Notes One.md", into: world), to: marked)
        guard case .published = await reconcile(first) else { return XCTFail("the edit was not written to travel") }
        let envelope = try XCTUnwrap(EditedTextTravel.read(in: first.tmbDirectory))

        let second = try importMarkdown(Self.original + "\n\nA line only this copy has.", named: "Pilot Notes Two.md", into: world)
        try EditedTextTravel.write(envelope, in: second.tmbDirectory)
        guard case .taken(let committed, _, _) = await reconcile(second) else { return XCTFail("the traveling edit was not taken") }

        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: second)), Data(marked.utf8))
        XCTAssertEqual(committed.editedText?.cacheDigest, envelope.digest, "the same bytes on both devices")
        XCTAssertEqual(envelope.text.map { Data($0.utf8) }, Data(marked.utf8))
        let opened = try MarkdownCacheService.loadFromCache(for: committed)
        let chapter = try XCTUnwrap(opened.chapters.last)
        XCTAssertTrue(chapter.text.hasSuffix("See x.\n\nAgain x."))
        let source = try XCTUnwrap(FormattedChapterStructure.Source(committed))
        let structure = FormattedChapterStructure.read(from: source, chapterIndex: 1, readingText: chapter.text)
        XCTAssertEqual(structure?.equations.count, 2)
    }

    /// Both devices edited the book. The later edit wins: the device that holds the earlier one
    /// takes it, keeping its own text as a copy beside the new one; the device that holds the
    /// later one writes its own over the file.
    @MainActor
    func testWhenBothDevicesEditedTheLaterEditWinsAndTheOtherIsKept() async throws {
        let world = try makeIntegrationWorld("Edited Text Both")
        let mine = try await takeEditSavedWhileClosed(of: try importMarkdown(Self.original, named: "Pilot Notes Three.md", into: world), to: Self.otherEdit)
        let digest = MaintenanceFileAccess.live.hasher.digestOfData(Data(Self.edited.utf8))

        // Another device's edit, taken an hour after this device's.
        let later = EditedTextEnvelope(takenAt: Date().addingTimeInterval(3_600), digest: digest, text: Self.edited)
        try EditedTextTravel.write(later, in: mine.tmbDirectory)
        guard case .taken(let committed, _, let keptCopy) = await reconcile(mine) else {
            return XCTFail("the later edit was not taken")
        }
        XCTAssertEqual(try text(of: mine), Self.edited)
        let copy = try XCTUnwrap(keptCopy, "this device's own edit was replaced without a copy")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), Self.otherEdit)
        XCTAssertTrue(TextMouthPaths.isKeptTextCopy(copy.lastPathComponent))

        // Another device's edit taken an hour before the one this device now holds: this device's stands.
        // The record holds the time of the edit this device took, which is later than `earlier`.
        let earlier = EditedTextEnvelope(takenAt: Date().addingTimeInterval(-7_200), digest: "an older edit", text: Self.original)
        try EditedTextTravel.write(earlier, in: mine.tmbDirectory)
        guard case .published = await reconcile(committed) else { return XCTFail("the later edit was not written over the earlier") }
        XCTAssertEqual(EditedTextTravel.read(in: mine.tmbDirectory)?.text, Self.edited)
        XCTAssertEqual(try text(of: mine), Self.edited, "this device's text was touched")
    }

    /// One device edits a text again and again, and the other only takes each edit. It keeps no copy of the one before, since nobody
    /// wrote there. An edit from a third device that hadn't received the last one leaves a copy of it.
    @MainActor
    func testADeviceThatOnlyTakesEditsKeepsNoCopyOfEach() async throws {
        let world = try makeIntegrationWorld("Edited Text Only Taken")
        var writer = try importMarkdown(Self.original, named: "Pilot Notes Fifteen.md", into: world)
        var taker = try importMarkdown(Self.original + "\n\nA line only this copy has.", named: "Pilot Notes Sixteen.md", into: world)
        let texts = [Self.edited, Self.edited + " They wave.", Self.edited + " They wave back."]
        for (number, edit) in texts.enumerated() {
            writer = try await takeEditSavedWhileClosed(of: writer, to: edit)
            guard case .published = await reconcile(writer) else { return XCTFail("the edit was not written to travel: \(number)") }
            try EditedTextTravel.write(try XCTUnwrap(EditedTextTravel.read(in: writer.tmbDirectory)), in: taker.tmbDirectory)

            guard case .taken(let committed, _, let keptCopy) = await reconcile(taker) else { return XCTFail("the edit was not taken: \(number)") }
            XCTAssertNil(keptCopy, "a copy of a text that nobody wrote here: \(number)")
            taker = committed
        }
        XCTAssertEqual(try text(of: taker), texts.last)

        let apart = EditedTextEnvelope(takenAt: Date().addingTimeInterval(36_000), digest: "an edit apart", text: Self.otherEdit)
        try EditedTextTravel.write(apart, in: taker.tmbDirectory)
        guard case .taken(_, _, let keptCopy) = await reconcile(taker) else { return XCTFail("the edit made apart was not taken") }
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(keptCopy, "the replaced edit may be nowhere else"), encoding: .utf8), texts.last)
    }

    /// The clock of the device that made an edit is an hour ahead. The listener goes on with that text here, and the new edit
    /// travels. It used to give way to the older one at every save, until the clock here had caught up.
    @MainActor
    func testAnEditOfATextFromADeviceWhoseClockIsAheadTravels() async throws {
        let world = try makeIntegrationWorld("Edited Text Clock Ahead")
        let book = try importMarkdown(Self.original, named: "Pilot Notes Seventeen.md", into: world)
        let digest = MaintenanceFileAccess.live.hasher.digestOfData(Data(Self.edited.utf8))
        let ahead = EditedTextEnvelope(takenAt: Date().addingTimeInterval(3_600), digest: digest, text: Self.edited)
        try EditedTextTravel.write(ahead, in: book.tmbDirectory)
        guard case .taken(let taken, _, _) = await reconcile(book) else { return XCTFail("the edit was not taken") }

        let newer = Self.edited + " They wave."
        let mine = try await takeEditSavedWhileClosed(of: taken, to: newer)
        guard case .published = await reconcile(mine) else { return XCTFail("the newer edit gave way to the one before it") }
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory)?.text, newer)
        XCTAssertEqual(try text(of: mine), newer)
    }

    /// A traveling text that does not read as a book here is refused: the device's text is put
    /// back exactly as it was.
    @MainActor
    func testATextThatIsNoBookIsRefusedAndTheTextPutBack() async throws {
        let world = try makeIntegrationWorld("Edited Text Refused")
        let book = try importMarkdown(Self.original, named: "Pilot Notes Four.md", into: world)
        let before = try text(of: book)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "x", text: "   \n\n  "), in: book.tmbDirectory)

        guard case .refused = await reconcile(book) else { return XCTFail("a text with nothing in it was taken") }
        XCTAssertEqual(try text(of: book), before)
    }

    /// A save arrives after the traveling text lands, just as the read
    /// that would accept it is refused. Neither rollback nor removal of
    /// a first reading may take that save with it (B124).
    @MainActor
    func testAnInterveningSaveSurvivesARollbackAndAFirstReading() async throws {
        let world = try makeIntegrationWorld("Traveling text rollback")
        let read = try importMarkdown(Self.original, named: "Pilot schedule.md", into: world)
        let fetched = try world.bookFromAnotherDevice(named: "Pilot roster", fileText: Self.original)
        let earlier = try text(of: read)
        let incoming = Data(Self.edited.utf8)
        let later = Data(Self.otherEdit.utf8)
        for book in [read, fetched] {
            let cache = MarkdownCacheService.cacheURL(for: book)
            try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "x", text: Self.edited), in: book.tmbDirectory)
            let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
                guard url == cache, (try? Data(contentsOf: url)) == incoming else { return false }
                try? later.write(to: cache, options: .atomic)
                return true
            })
            let outcome = await OffMainWork.run { EditedTextTravel.reconcile(book, access: access) }
            guard case .waits = outcome else { return XCTFail("The read of the incoming edit was not refused") }
            XCTAssertEqual(try Data(contentsOf: cache), later)
            let copies = LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker)
            if book.id == read.id {
                XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), Data(earlier.utf8))
            } else {
                XCTAssertTrue(copies.isEmpty, "there was no earlier reading to keep")
            }
        }
    }

    /// A drop leaves this device's text as it is; an edit made after the drop is written to travel again.
    @MainActor
    func testADropLeavesTheTextAndALaterEditTravelsAgain() async throws {
        let world = try makeIntegrationWorld("Edited Text Drop")
        let book = try await takeEditSavedWhileClosed(of: try importMarkdown(Self.original, named: "Pilot Notes Five.md", into: world), to: Self.edited)

        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date().addingTimeInterval(3_600), digest: nil, text: nil), in: book.tmbDirectory)
        guard case .nothing = await reconcile(book) else { return XCTFail("a drop changed the device's text") }
        XCTAssertEqual(try text(of: book), Self.edited)
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory)?.isDrop, true)

        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date().addingTimeInterval(-3_600), digest: nil, text: nil), in: book.tmbDirectory)
        guard case .published = await reconcile(book) else { return XCTFail("an edit made after the drop did not travel") }
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory)?.text, Self.edited)
    }

    /// A book nobody edited, with no traveling file, is left alone and gets no file.
    @MainActor
    func testABookNobodyEditedGetsNoFile() async throws {
        let world = try makeIntegrationWorld("Edited Text None")
        let book = try importMarkdown(Self.original, named: "Pilot Notes Six.md", into: world)
        guard case .nothing = await reconcile(book) else { return XCTFail("a book nobody edited was changed") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: EditedTextTravel.url(in: book.tmbDirectory).path))
    }

    /// A book that came by sync and was never read here takes the traveling edit as its first reading,
    /// with the edit's own time, so it is never read here without it: with no content.md, and with the
    /// content.md a first fetch brings from the other device, its plain reading or its edit.
    @MainActor
    func testABookNeverReadHereTakesTheEditAsItsFirstReading() async throws {
        let world = try makeIntegrationWorld("Edited Text First Reading")
        let envelope = EditedTextEnvelope(takenAt: Date(timeIntervalSince1970: 1_800_000_000), digest: "d", text: Self.edited)
        let cases: [(name: String, fetchedText: String?)] = [
            ("Pilot Notes Eight", nil), ("Pilot Notes Twelve", Self.original), ("Pilot Notes Thirteen", Self.edited),
        ]
        for (name, fetchedText) in cases {
            let book = try world.bookFromAnotherDevice(named: name, fileText: Self.original, fetchedText: fetchedText)
            try EditedTextTravel.write(envelope, in: book.tmbDirectory)
            XCTAssertTrue(EditedTextTravel.hasNoReadingHere(book, access: .live), name)

            guard case .taken(let committed, _, let keptCopy) = await reconcile(book) else {
                XCTFail("\(name), never read here, waited for a reading of its own")
                continue
            }
            XCTAssertNil(keptCopy, "\(name): nothing of this device's own was replaced")
            XCTAssertEqual(try text(of: book), Self.edited, name)
            XCTAssertEqual(committed.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, name)
            XCTAssertEqual(committed.editedText?.takenAt.timeIntervalSince1970 ?? 0, envelope.takenAt.timeIntervalSince1970, accuracy: 1, name)
            guard case .nothing = await reconcile(committed) else { return XCTFail("\(name): the edit taken was not settled") }
        }
    }

    /// A traveling text that is no book is refused for a book never read here, which keeps no text of its
    /// own yet; and a book read here whose text is missing waits, never taken for one never read.
    @MainActor
    func testAFirstReadingIsRefusedForNoBookAndNeverForABookReadHere() async throws {
        let world = try makeIntegrationWorld("Edited Text First Reading Refused")
        let fetched = try world.bookFromAnotherDevice(named: "Pilot Notes Nine", fileText: Self.original, fetchedText: nil)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "x", text: "  \n\n "), in: fetched.tmbDirectory)
        guard case .refused = await reconcile(fetched) else { return XCTFail("a text with nothing in it was taken") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: MarkdownCacheService.cacheURL(for: fetched).path), "the refused text was left as the book's")

        let read = try importMarkdown(Self.original, named: "Pilot Notes Fourteen.md", into: world)
        try FileManager.default.removeItem(at: MarkdownCacheService.cacheURL(for: read))
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "y", text: Self.edited), in: read.tmbDirectory)
        XCTAssertFalse(EditedTextTravel.hasNoReadingHere(read, access: .live))
        guard case .waits = await reconcile(read) else { return XCTFail("a book read here was taken for one never read") }
    }

    // MARK: - The library

    /// The library takes an edit another device made later over the one made here: the row follows the
    /// record, the listener hears where the text edited here was kept, and the book was marked as being
    /// read again while the edit was taken, so nothing rewrote its text meanwhile.
    @MainActor
    func testTheLibraryTakesALaterEditAndSaysWhereItsOwnWasKept() async throws {
        let world = try makeIntegrationWorld("Edited Text Library")
        world.library.textRereads = TextRereads()
        let mine = try await takeEditSavedWhileClosed(of: try importMarkdown(Self.original, named: "Pilot Notes Seven.md", into: world), to: Self.otherEdit)
        XCTAssertTrue(world.replaceRow(with: mine))
        let later = EditedTextEnvelope(takenAt: Date().addingTimeInterval(3_600), digest: "a later edit", text: Self.edited)
        try EditedTextTravel.write(later, in: mine.tmbDirectory)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }

        let recorder = await recordingAnnouncementsWhileAwaiting { await world.library.syncReconcileEditedTexts() }

        XCTAssertEqual(try text(of: mine), Self.edited)
        let row = try XCTUnwrap(world.library.bookByID(mine.id))
        XCTAssertEqual(row.editedText?.takenAt.timeIntervalSince1970 ?? 0, later.takenAt.timeIntervalSince1970, accuracy: 1)
        try assertSaidOnceWhereTextWasKept(recorder.announcements.map(\.message), of: mine, holding: Self.otherEdit)
        XCTAssertEqual(world.library.textRereads.begun, 1, "the book was not marked while its text was taken")
        XCTAssertFalse(world.library.textRereads.isReadingAgain(mine.id), "the book was left marked")
    }

    /// A book being read again, or edited, is passed by: its text is not touched.
    @MainActor
    func testTheLibraryPassesByABookInUse() async throws {
        let world = try makeIntegrationWorld("Edited Text In Use")
        world.library.textRereads = TextRereads()
        let book = try importMarkdown(Self.original, named: "Pilot Notes Ten.md", into: world)
        let before = try text(of: book)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "e", text: Self.edited), in: book.tmbDirectory)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        world.library.textRereads.begin(book.id, for: .encoding)

        await world.library.syncReconcileEditedTexts()

        XCTAssertEqual(try text(of: book), before, "a book being read again took the traveling edit")
        world.library.textRereads.end(book.id)
    }

    /// A book that arrives with an edit made on another device is marked at once, so a reader that
    /// waited for the download waits for the edited text too, and then holds the edit as its first text.
    @MainActor
    func testABookThatArrivesWithAnEditTakesItBeforeItsFirstReading() async throws {
        try await takeEditBeforeFirstReading(named: "Pilot Notes Eleven", fetchedText: Self.original)
    }

    /// So it does where the text that came with the book holds the edit already, as a TextMouth before 0.6.10 sent it.
    @MainActor
    func testABookWhoseTextArrivesEditedKeepsTheEditAtItsFirstReading() async throws {
        try await takeEditBeforeFirstReading(named: "Pilot Notes Thirteen", fetchedText: Self.edited)
    }

    /// Has a book named `name` arrive with `fetchedText` as its text and with an edit that travels, and checks that the edit
    /// is its first text.
    @MainActor
    private func takeEditBeforeFirstReading(named name: String, fetchedText: String) async throws {
        let world = try makeIntegrationWorld("Edited Text Arrives")
        world.library.textRereads = TextRereads()
        let book = try world.bookFromAnotherDevice(named: name, fileText: Self.original, fetchedText: fetchedText)
        let envelope = EditedTextEnvelope(takenAt: Date(timeIntervalSince1970: 1_800_000_000), digest: "f", text: Self.edited)
        try EditedTextTravel.write(envelope, in: book.tmbDirectory)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }

        world.library.syncDidFetch(bookID: book.id, contentPath: nil)
        XCTAssertEqual(
            world.library.readingAgainRefusal(of: book.id), SyncWording.takingEditedTextRefusal(bookTitle: book.title),
            "a reader opening the book now would read it without the edit"
        )
        await world.library.textRereads.ended(book.id)

        XCTAssertEqual(try text(of: book), Self.edited)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        XCTAssertEqual(row.editedText?.takenAt.timeIntervalSince1970 ?? 0, envelope.takenAt.timeIntervalSince1970, accuracy: 1)
    }

    /// A book arrives without its text when that is damaged in the sync folder (B275). Read from its own file here, it opens
    /// at the words where the other device saved its places. They count in the text there, which an edit that didn't come
    /// had made longer.
    @MainActor
    func testABookThatArrivesWithoutItsTextOpensAtTheSameWords() throws {
        let world = try makeIntegrationWorld("Edited Text Stays Away")
        /// Where `phrase` stands in a book whose chapters are `texts`.
        func place(of phrase: String, in texts: [String]) throws -> TextPlace {
            try Phrase.place(of: phrase, inChapter: try XCTUnwrap(texts.firstIndex { $0.contains(phrase) }), of: texts)
        }
        let addition = "On most days the harbour master watches from the mole. "
        let edited = Self.original.replacingOccurrences(of: "The pilots meet", with: addition + "The pilots meet")
        let there = try importMarkdown(edited, named: "Pilot Notes There.md", into: world)
        let textsThere = try ReaderViewModel.readContent(of: there, readingTexts: nil).content.chapters.map(\.text)

        var book = try world.bookFromAnotherDevice(named: "Pilot Notes Twelve", fileText: Self.original, fetchedText: nil)
        let read = try place(of: "They board", in: textsThere)
        book.readingPosition = ReadingPosition(
            chapterIndex: read.chapter, characterOffset: read.offset, anchor: try SavedPlace.anchor(at: read, in: textsThere)
        )
        let marked = ["small launches", "The tide sets"]
        book.bookmarks = try marked.enumerated().map { number, phrase in
            let mark = try place(of: phrase, in: textsThere)
            return Bookmark(
                number: number + 1, chapterIndex: mark.chapter, characterOffset: mark.offset, anchor: try SavedPlace.anchor(at: mark, in: textsThere)
            )
        }

        let loaded = try ReaderViewModel.readContent(of: book, readingTexts: nil)
        let texts = loaded.content.chapters.map(\.text)
        XCTAssertFalse(texts.contains { $0.contains(addition) }, "the edit came after all, and the test shows nothing")
        for moved in loaded.movedPlaces { book.takeMovedPlaces(original: moved.original, moved: moved.moved) }
        let expected = try place(of: "They board", in: texts)
        XCTAssertNotEqual(expected, read, "the places count alike in both texts, and the test shows nothing")
        XCTAssertEqual(book.readingPosition?.chapterIndex, expected.chapter)
        XCTAssertEqual(book.readingPosition?.characterOffset, expected.offset)
        for (bookmark, phrase) in zip(book.bookmarks, marked) {
            let words = try place(of: phrase, in: texts)
            XCTAssertEqual(bookmark.chapterIndex, words.chapter, phrase)
            XCTAssertEqual(bookmark.characterOffset, words.offset, phrase)
        }
        XCTAssertEqual(book.bookmarks.count, marked.count)
    }

    // MARK: - Helpers

    /// Reconciles `book`'s edit with its traveling one off the main thread, as the library does. On the
    /// main actor, as the tests that call it are, so the test case is never sent to another one.
    @MainActor
    private func reconcile(_ book: Book) async -> EditedTextTravel.Outcome {
        await OffMainWork.run { EditedTextTravel.reconcile(book) }
    }

    /// The text `book`'s content.md holds now.
    private func text(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }
}
