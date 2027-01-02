import XCTest
@testable import TextMouth

/// `PhoneScreenHolds`: the one keeper of the screen's sleep, which keeps the
/// screen awake while anyone holds it, so two owners never switch each other
/// off.
@MainActor
final class PhoneScreenHoldsTests: XCTestCase {
    /// What the keeper told its owner, oldest first.
    private var told: [Bool] = []

    private func makeHolds() -> PhoneScreenHolds {
        told = []
        return PhoneScreenHolds { [weak self] in self?.told.append($0) }
    }

    /// The first hold turns the screen's sleep off; the last let go turns it
    /// back on; and the owner is told only of those two changes.
    func testTheScreenStaysAwakeWhileAnyoneHolds() {
        let holds = makeHolds()
        XCTAssertFalse(holds.keepsScreenAwake)

        let importHold = holds.begin()
        let textHold = holds.begin()
        XCTAssertEqual(holds.holdCount, 2)
        XCTAssertEqual(told, [true], "The second hold changes nothing")

        // The import ends first: Book content still holds, so the screen
        // must not be let lock under a braille reader.
        importHold()
        XCTAssertTrue(holds.keepsScreenAwake)
        XCTAssertEqual(told, [true])

        textHold()
        XCTAssertFalse(holds.keepsScreenAwake)
        XCTAssertEqual(told, [true, false])
    }

    /// Letting go twice lets go once: a second call can't take another
    /// owner's hold away.
    func testLettingGoTwiceDoesNothing() {
        let holds = makeHolds()
        let first = holds.begin()
        let second = holds.begin()
        first()
        first()
        XCTAssertEqual(holds.holdCount, 1)
        XCTAssertTrue(holds.keepsScreenAwake, "The other owner's hold is still in force")
        second()
        XCTAssertEqual(told, [true, false])
    }

    /// A hold taken again after all were let go turns the sleep off again.
    func testAHoldAfterAllWereLetGoTurnsSleepOffAgain() {
        let holds = makeHolds()
        holds.begin()()
        let again = holds.begin()
        XCTAssertEqual(told, [true, false, true])
        again()
        XCTAssertEqual(told, [true, false, true, false])
    }

    // MARK: - The Library's Long Work

    /// The device stays awake while its library imports, moves, or has a
    /// book's pictures described, and during each hold its other long work
    /// takes, which goes on giving that work its time in the background. It
    /// may sleep while an import waits for an answer, which nobody may be
    /// there to give. A Mac also stays awake for a transcription, and for a
    /// conversion of audio somebody asked for, as Play does, which an iPhone
    /// goes on with behind its lock.
    func testTheDeviceStaysAwakeForTheLibrarysLongWork() async {
        let library = LibraryViewModel(initializeServices: false), pictures = PictureDescriptionJobs()
        let transcriptions = TranscribedBooks()
        library.textRereads = TextRereads()
        var background: [String] = [], awake: [String] = []
        let hold: LibraryWorkPower.Hold = { name in
            background.append(name)
            return { background.removeAll { $0 == name } }
        }
        library.beginHold = hold
        let keeper = LibraryWorkPower { name in
            awake.append(name)
            return { awake.removeAll { $0 == name } }
        }
        // Its subscriptions end with it.
        defer { withExtendedLifetime(keeper) {} }
        let temporaryBooks = TemporaryBookSessions()
        temporaryBooks.equip = { $0.beginHold = hold }
        // Each of the Mac's Library windows attaches the one library.
        for _ in 0..<2 {
            keeper.attach(to: library, pictures: pictures, transcriptions: transcriptions, temporaryBooks: temporaryBooks)
        }
        XCTAssertEqual(awake, [], "An idle library kept the device awake")

        library.isImporting = true
        XCTAssertEqual(awake, ["Importing books"])
        library.collectionQuestion = CollectionQuestion(
            id: UUID(), name: "Harbor Dramas", kind: .folder(books: 2, files: 3, CollectionAnswer())
        )
        XCTAssertEqual(awake, [], "A question nobody answered kept the device awake")
        library.collectionQuestion = nil
        XCTAssertEqual(awake, ["Importing books"])
        library.isImporting = false
        XCTAssertEqual(awake, [])

        library.dataDirectoryMove = DataDirectoryMoveProgress(destination: URL(fileURLWithPath: "/Volumes/Ferry"))
        XCTAssertEqual(awake, ["Moving the library"])
        library.dataDirectoryMove = nil

        _ = await pictures.run(UUID()) {
            XCTAssertEqual(awake, ["Describing pictures"])
            return "Described"
        }
        XCTAssertEqual(awake, [])

        transcriptions.setTranscribing(UUID())
        #if os(macOS)
        XCTAssertEqual(awake, ["Transcribing audio"])
        #else
        XCTAssertEqual(awake, [])
        #endif
        transcriptions.setTranscribing(nil)
        XCTAssertEqual(awake, [])

        // The pass at launch asks for a conversion by itself.
        for isAsked in [true, false] {
            let conversion = library.oggConversion, book = UUID()
            await conversion.enqueue(bookID: book, asked: isAsked) {
                conversion.begin(bookID: book, title: "Canal Survey", tracks: 1)
                #if os(macOS)
                XCTAssertEqual(awake, isAsked ? ["Converting audio"] : [])
                #else
                XCTAssertEqual(awake, [])
                #endif
                conversion.end(bookID: book)
                return .noOggAudio
            }.value
            XCTAssertEqual(awake, [])
        }

        for begin in [library.beginHold, library.textExtraction.beginHold, library.textRereads.beginHold] {
            let end = begin("Reading again")
            XCTAssertEqual(awake, ["Reading again"])
            end()
            XCTAssertEqual(awake, [])
        }
        // The own library of a temporary book (FR131) has what the app gave it as well.
        let own = LibraryViewModel(initializeServices: false)
        temporaryBooks.equip(own)
        for begin in [library.beginHold, own.beginHold] {
            let end = begin("Naming chapters")
            XCTAssertEqual(background, ["Naming chapters"])
            XCTAssertEqual(awake, ["Naming chapters"])
            end()
            XCTAssertEqual(background + awake, [])
        }
        let book = UUID()
        own.oggConversion.begin(bookID: book, title: "Canal Survey", tracks: 1)
        #if os(macOS)
        XCTAssertEqual(awake, ["Converting a book's audio"])
        #else
        XCTAssertEqual(awake, [])
        #endif
        own.oggConversion.end(bookID: book)
        XCTAssertEqual(awake, [])
    }
}
