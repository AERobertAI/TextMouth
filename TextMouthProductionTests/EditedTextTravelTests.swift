import XCTest
@testable import TextMouth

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
        let first = try await edit(try importBook("Pilot Notes One.md", Self.original, in: world), to: Self.edited)

        guard case .published = await reconcile(first) else { return XCTFail("the edit was not written to travel") }
        let envelope = try XCTUnwrap(EditedTextTravel.read(in: first.tmbDirectory))
        XCTAssertEqual(envelope.text, Self.edited)
        XCTAssertEqual(envelope.digest, first.editedText?.cacheDigest)
        guard case .nothing = await reconcile(first) else { return XCTFail("the same edit was written twice") }

        // The other device: the same book read from its own file, then the file arrives.
        let second = try importBook("Pilot Notes Two.md", Self.original + "\n\nA line only this copy has.", in: world)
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

    /// Both devices edited the book. The later edit wins: the device that holds the earlier one
    /// takes it, keeping its own text as a copy beside the new one; the device that holds the
    /// later one writes its own over the file.
    @MainActor
    func testWhenBothDevicesEditedTheLaterEditWinsAndTheOtherIsKept() async throws {
        let world = try makeIntegrationWorld("Edited Text Both")
        let mine = try await edit(try importBook("Pilot Notes Three.md", Self.original, in: world), to: Self.otherEdit)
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

    /// A traveling text that does not read as a book here is refused: the device's text is put
    /// back exactly as it was.
    @MainActor
    func testATextThatIsNoBookIsRefusedAndTheTextPutBack() async throws {
        let world = try makeIntegrationWorld("Edited Text Refused")
        let book = try importBook("Pilot Notes Four.md", Self.original, in: world)
        let before = try text(of: book)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: Date(), digest: "x", text: "   \n\n  "), in: book.tmbDirectory)

        guard case .refused = await reconcile(book) else { return XCTFail("a text with nothing in it was taken") }
        XCTAssertEqual(try text(of: book), before)
    }

    /// A drop leaves this device's text as it is; an edit made after the drop is written to travel again.
    @MainActor
    func testADropLeavesTheTextAndALaterEditTravelsAgain() async throws {
        let world = try makeIntegrationWorld("Edited Text Drop")
        let book = try await edit(try importBook("Pilot Notes Five.md", Self.original, in: world), to: Self.edited)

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
        let book = try importBook("Pilot Notes Six.md", Self.original, in: world)
        guard case .nothing = await reconcile(book) else { return XCTFail("a book nobody edited was changed") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: EditedTextTravel.url(in: book.tmbDirectory).path))
    }

    // MARK: - Helpers

    /// Imports a Markdown file named `name` holding `text` into `world`.
    @MainActor
    private func importBook(_ name: String, _ text: String, in world: IntegrationWorld) throws -> Book {
        let file = try makeSandboxDirectory("Edited Text Source").appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return try world.importBook(from: file)
    }

    /// Saves `text` as `book`'s content.md and has TextMouth take it, as an edit saved while
    /// TextMouth was closed is taken; returns the book as its record now holds it.
    private func edit(_ book: Book, to text: String) async throws -> Book {
        try Data(text.utf8).write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
        let found = await OffMainWork.run { BookTextEditSessions.shared.settleEditSavedWhileClosed(of: book, access: .live) }
        guard case .adopted(let edit)? = found else {
            XCTFail("the fixture's edit was not taken, so there is no edit to send")
            throw CocoaError(.fileReadCorruptFile)
        }
        XCTAssertNotNil(edit.committed.editedText)
        return edit.committed
    }

    /// Reconciles `book`'s edit with its traveling one off the main thread, as the library does.
    private func reconcile(_ book: Book) async -> EditedTextTravel.Outcome {
        await OffMainWork.run { EditedTextTravel.reconcile(book) }
    }

    /// The text `book`'s content.md holds now.
    private func text(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }
}
