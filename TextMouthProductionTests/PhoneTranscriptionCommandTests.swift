import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What the iPhone offers of transcription, and what it says (DR27): the commands of an audiobook's Library row and of
/// the reader's Book Actions, by the Mac's own rules and under its names; the one alert that stands for the Mac's
/// three; the card of a transcription whose sheet is closed; and the iPhone's own words where the Mac's name the Mac.
///
/// Nothing here transcribes, reads a file, or reaches the recognizer: every value is made in memory. The hub's work
/// with a library, the system's task, and a scripted recognizer is `PhoneTranscriptionHubTests`'s.
@MainActor
final class PhoneTranscriptionCommandTests: XCTestCase {

    // MARK: - Fixtures

    /// An audiobook in a package of its own, which is what the Mac transcribes; nothing is on disk.
    private func audiobook(_ title: String = "Harbour Bells") -> Book {
        Book(title: title, format: .audio, filePath: "/nonexistent/\(title).m4b", md5Hash: "hash-\(title)", tmbDirectoryName: "\(title).tmb")
    }

    /// The commands of `book`'s row on the iPhone, transcribed or not.
    private func rowCommands(for book: Book, isTranscribed: Bool) -> [PhoneLibraryOffer.Command] {
        PhoneLibraryOffer.bookCommands(
            for: book,
            isInReadingList: false,
            moves: nil,
            removal: RemovalPreferences(confirmsFirst: true, movesToTrash: false),
            isTranscribed: isTranscribed
        )
    }

    /// A transcription of `book` under way, `percent` of the way through one file of a hundred seconds, or not begun.
    private func job(for book: Book, percent: Int?) -> TranscriptionJob {
        TranscriptionJob(
            id: UUID(),
            bookID: book.id,
            bookTitle: book.title,
            startedAt: Date(timeIntervalSince1970: 1_790_000_000),
            progress: percent.map {
                TranscriptionProgress(fileIndex: 0, fileCount: 1, secondsDone: TimeInterval($0), secondsTotal: 100, elapsed: 3)
            }
        )
    }

    // MARK: - A Row's Commands

    /// An audiobook's row offers Transcribe Audio… after Edit Audio…, in the Mac's place after Export… and before the
    /// removal; once the book has a transcript it offers Retranscribe Audio…, Clean Up Transcript (Experimental)… (FR96),
    /// and Delete Transcript… instead, each under the Mac's name.
    func testAnAudiobooksRowOffersTheMacsTranscriptCommands() {
        let book = audiobook()

        let plain = rowCommands(for: book, isTranscribed: false)
        XCTAssertEqual(plain.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .editAudio, .transcribe, .setPassword, .remove])
        XCTAssertEqual(plain.first { $0.action == .transcribe }?.title, "Transcribe Audio…")

        let transcribed = rowCommands(for: book, isTranscribed: true)
        XCTAssertEqual(
            transcribed.map(\.action),
            [.bookInfo, .addToReadingList, .moveToFolder, .export, .editAudio, .retranscribe, .cleanUpTranscript, .deleteTranscript, .setPassword, .remove]
        )
        XCTAssertEqual(transcribed.first { $0.action == .retranscribe }?.title, "Retranscribe Audio…")
        XCTAssertEqual(transcribed.first { $0.action == .cleanUpTranscript }?.title, "Clean Up Transcript (Experimental)…")
        XCTAssertEqual(transcribed.first { $0.action == .deleteTranscript }?.title, "Delete Transcript…")
        // It deletes the listener's own work, which the context menu marks.
        XCTAssertEqual(transcribed.first { $0.action == .deleteTranscript }?.isDestructive, true)
        XCTAssertEqual(transcribed.first { $0.action == .retranscribe }?.isDestructive, false)

        // The row's commands are the Mac's own: same order, same names.
        for isTranscribed in [false, true] {
            let mac = LibraryAudioCommand.commands(for: [book], isTranscribed: { _ in isTranscribed })
            let phone = rowCommands(for: book, isTranscribed: isTranscribed)
                .filter { PhoneLibraryOffer.audioCommand(for: $0.action, book: book) != nil }
            XCTAssertEqual(phone.map(\.title), mac.map(\.title))
            XCTAssertEqual(phone.compactMap { PhoneLibraryOffer.audioCommand(for: $0.action, book: book) }, mac)
        }
    }

    /// A text book's row offers none of them, an audiobook without a package of its own neither, and a feed's episode
    /// is transcribed but never edited, as on the Mac.
    func testOnlyAnAudiobookInAPackageOfItsOwnIsOfferedThem() {
        let textBook = Book(title: "Lock Keeper", format: .markdown, filePath: "/nonexistent/lock.md", md5Hash: "lock", tmbDirectoryName: "lock.tmb")
        let loose = Book(title: "Loose Track", format: .audio, filePath: "/nonexistent/loose.mp3", md5Hash: "loose")
        var episode = audiobook("Ridges and Valleys")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode-1")
        let audioActions: Set<PhoneLibraryOffer.Action> = [.editAudio, .transcribe, .retranscribe, .cleanUpTranscript, .deleteTranscript]

        for book in [textBook, loose] {
            for isTranscribed in [false, true] {
                let actions = rowCommands(for: book, isTranscribed: isTranscribed).map(\.action)
                XCTAssertTrue(audioActions.isDisjoint(with: actions), book.title)
            }
        }
        let episodeActions = PhoneLibraryOffer.bookCommands(
            for: episode, isInReadingList: false, moves: nil, removal: RemovalPreferences(confirmsFirst: true, movesToTrash: false)
        ).map(\.action)
        XCTAssertTrue(episodeActions.contains(.transcribe), "a feed's episode can be transcribed")
        XCTAssertFalse(episodeActions.contains(.editAudio), "a feed's episode is not edited")
    }

    /// Each of the row's audio actions runs the Mac's command for the book; no other action is one of them.
    func testARowsActionRunsTheMacsCommand() {
        let book = audiobook()
        XCTAssertEqual(PhoneLibraryOffer.audioCommand(for: .transcribe, book: book), .transcribe([book]))
        XCTAssertEqual(PhoneLibraryOffer.audioCommand(for: .retranscribe, book: book), .retranscribe(book))
        XCTAssertEqual(PhoneLibraryOffer.audioCommand(for: .cleanUpTranscript, book: book), .cleanUpTranscript(book))
        XCTAssertEqual(PhoneLibraryOffer.audioCommand(for: .deleteTranscript, book: book), .deleteTranscript(book))
        XCTAssertEqual(PhoneLibraryOffer.audioCommand(for: .editAudio, book: book), .editAudio(book))
        XCTAssertNil(PhoneLibraryOffer.audioCommand(for: .export, book: book))
        XCTAssertNil(PhoneLibraryOffer.audioCommand(for: .remove, book: book))
        XCTAssertEqual(PhoneLibraryOffer.action(for: .cleanUpTranscript(book)), .cleanUpTranscript)
    }

    // MARK: - The Reader's Book Actions

    /// The reader's Book Actions offer the transcript commands in the Mac's Book menu's order, after Edit Audio…:
    /// Transcribe Audio… and Attach Transcript… for an audiobook with no transcript; Retranscribe Audio…, Attach
    /// Transcript…, Clean Up Transcript (Experimental)…, and Delete Transcript… for one with a transcript; none for a
    /// text book.
    func testTheReadersBookActionsOfferTheTranscriptCommands() {
        let book = audiobook()
        XCTAssertEqual(PhoneBookActionCommand.commands(for: book), [.editAudio, .transcribe, .attachTranscript])
        XCTAssertEqual(
            PhoneBookActionCommand.commands(for: book, isTranscribed: true),
            [.editAudio, .retranscribe, .attachTranscript, .cleanUpTranscript, .deleteTranscript]
        )
        XCTAssertEqual(PhoneBookActionCommand.transcribe.title, "Transcribe Audio…")
        XCTAssertEqual(PhoneBookActionCommand.retranscribe.title, "Retranscribe Audio…")
        XCTAssertEqual(PhoneBookActionCommand.attachTranscript.title, "Attach Transcript…")
        XCTAssertEqual(PhoneBookActionCommand.cleanUpTranscript.title, "Clean Up Transcript (Experimental)…")
        XCTAssertEqual(PhoneBookActionCommand.deleteTranscript.title, "Delete Transcript…")

        let textBook = Book(title: "Lock Keeper", format: .markdown, filePath: "/nonexistent/lock.md", md5Hash: "lock", tmbDirectoryName: "lock.tmb")
        let transcriptCommands: Set<PhoneBookActionCommand> = [.transcribe, .retranscribe, .attachTranscript, .cleanUpTranscript, .deleteTranscript]
        for isTranscribed in [false, true] {
            XCTAssertTrue(transcriptCommands.isDisjoint(with: PhoneBookActionCommand.commands(for: textBook, isTranscribed: isTranscribed)))
        }

        // The menu and the row agree on which of the two names the book gets.
        for isTranscribed in [false, true] {
            let row = rowCommands(for: book, isTranscribed: isTranscribed).map(\.action)
            let menu = PhoneBookActionCommand.commands(for: book, isTranscribed: isTranscribed)
            XCTAssertEqual(menu.contains(.transcribe), row.contains(.transcribe))
            XCTAssertEqual(menu.contains(.retranscribe), row.contains(.retranscribe))
            XCTAssertEqual(menu.contains(.cleanUpTranscript), row.contains(.cleanUpTranscript))
            XCTAssertEqual(menu.contains(.deleteTranscript), row.contains(.deleteTranscript))
        }
        XCTAssertEqual(PhoneBookActionCommand.transcribe.audioCommand(for: book), .transcribe([book]))
        XCTAssertEqual(PhoneBookActionCommand.retranscribe.audioCommand(for: book), .retranscribe(book))
        XCTAssertEqual(PhoneBookActionCommand.cleanUpTranscript.audioCommand(for: book), .cleanUpTranscript(book))
        XCTAssertEqual(PhoneBookActionCommand.deleteTranscript.audioCommand(for: book), .deleteTranscript(book))
        XCTAssertNil(PhoneBookActionCommand.attachTranscript.audioCommand(for: book), "Attach opens the file picker instead")
    }

    /// Attach Transcript…'s picker asks for each kind of transcript the attach reads, by the type the system gives each
    /// of its extensions, so a file of any kind can be chosen. On the iPhone every type is a declared one, never one
    /// made up from the extension alone (a `dyn.` type), which the Files app's picker, in another process, is not to be
    /// trusted with: the app declares those no system does (`IOSInfoPlistTests.testBothAppsOfferCaptionDocuments`).
    func testAttachTranscriptsPickerOffersEveryKindOfTranscript() throws {
        let offered = TranscriptAttachments.fileTypes
        for fileExtension in TimedTextFormat.cueFileFormats.flatMap(\.fileExtensions) {
            let type = try XCTUnwrap(UTType(filenameExtension: fileExtension), fileExtension)
            XCTAssertTrue(offered.contains { type.conforms(to: $0) }, "a .\(fileExtension) file can't be chosen")
            #if os(iOS)
            XCTAssertFalse(type.isDynamic, "the iPhone makes up .\(fileExtension)'s type: \(type.identifier)")
            #endif
        }
        #if os(iOS)
        for (fileExtension, identifier) in ["srt": "com.textmouth.subrip", "dfxp": "org.w3.ttml", "lrc": "com.textmouth.lrc"] {
            XCTAssertEqual(UTType(filenameExtension: fileExtension)?.identifier, identifier, "the app's own type is not the one in use")
        }
        #endif
    }

    // MARK: - Offers After an Import

    /// Two offers can be answered in the import sheet before it ever
    /// closes. A second dismissal callback must not consume the next one.
    func testEachAcceptedOfferOpensOnceInOrderAfterTheQuestions() async throws {
        let first = audiobook("Deposits")
        let second = audiobook("Withdrawals")
        let library = PhoneLibraryFixture.model(books: [first, second])
        let hub = PhoneTranscriptionHub(center: TranscriptionJobCenter(), editor: PhoneFileEditorHub())
        hub.refreshTranscribed = { _ in }
        hub.listen(to: library)
        // A book that left between acceptance and dismissal cannot hold up
        // the books still in the Library.
        library.acceptedTranscriptionOffers.send(TranscriptionOfferAcceptance(bookID: UUID(), origin: nil))
        for book in [first, second] {
            library.importDecisions.enqueue(TranscriptionOffers.question(for: book, request: ImportRequest()))
        }
        for _ in [first, second] {
            let decision = try XCTUnwrap(library.importDecisions.current)
            XCTAssertTrue(library.answerImportDecision(decision.id, with: .transcribe).succeeded)
            hub.showAcceptedOffer(in: library, questionWaiting: true)
            await waitForMainQueueTurnAsync()
            XCTAssertNil(hub.presenter.sheet)
        }
        for book in [first, second] {
            hub.showAcceptedOffer(in: library, questionWaiting: false)
            hub.showAcceptedOffer(in: library, questionWaiting: false)
            await waitForMainQueueTurnAsync()
            let sheet = try XCTUnwrap(hub.presenter.sheet)
            XCTAssertEqual(sheet.book?.id, book.id)
            XCTAssertTrue(sheet.startsAtOnce)
            // A callback while the sheet already shows must wait too.
            hub.showAcceptedOffer(in: library, questionWaiting: false)
            await waitForMainQueueTurnAsync()
            XCTAssertTrue(hub.presenter.sheet === sheet)
            sheet.close()
            hub.presentationClosed()
        }
        hub.showAcceptedOffer(in: library, questionWaiting: false)
        await waitForMainQueueTurnAsync()
        XCTAssertNil(hub.presenter.sheet)
    }

    // MARK: - The One Alert

    /// The question and the permission it gives describe one read, even
    /// when a newer TextMouth's layout leaves the words unreadable here.
    func testAnApprovalCoversOnlyTheBytesShown() throws {
        let book = audiobook()
        let later = Data(#"{"version":998}"#.utf8)
        let edited = Data(#"{"version":999}"#.utf8)
        var reads = 0
        let review = TranscriptStore.review(from: book.tmbDirectory) { _ in
            reads += 1
            return reads == 1 ? later : edited
        }
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(review.lookup, .unsupportedVersion(998))
        XCTAssertNoThrow(try review.revision.requireUnchanged(later))
        XCTAssertThrowsError(try review.revision.requireUnchanged(edited)) {
            XCTAssertEqual($0 as? OutsideTranscriptError, .changedMeanwhile)
        }
        XCTAssertThrowsError(try TranscriptStore.Revision.missing.requireUnchanged(later)) {
            XCTAssertEqual($0 as? OutsideTranscriptError, .alreadyTranscribed)
        }
        // Nobody's words go when the place is empty, now or again.
        XCTAssertNoThrow(try review.revision.requireUnchanged(nil))
        XCTAssertNoThrow(try TranscriptStore.Revision.missing.requireUnchanged(nil))
    }

    /// The iPhone's one alert shows the Mac's three, one at a time, in the Mac's words: a notice first, then the
    /// question before a deletion, then the one before a replacement; and none when there is none.
    func testTheAlertShowsTheMacsThreeOneAtATime() {
        let book = audiobook("Moby-Dick")
        let notice = TranscriptionNotice(title: "Delete Transcript", message: "Moby-Dick is being transcribed.")
        let deletion = TranscriptDeletionRequest(book: book, isEdited: true)
        let replacement = TranscriptAttachRequest(
            book: book,
            fileURL: URL(fileURLWithPath: "/Users/reader/lecture.vtt"),
            document: TimedTextDocument(format: .webVTT, cues: []),
            isEdited: true,
            isCleanedUp: false
        )

        XCTAssertNil(PhoneTranscriptionAlert(notice: nil, deletion: nil, replacement: nil))
        XCTAssertEqual(PhoneTranscriptionAlert(notice: notice, deletion: deletion, replacement: replacement), .notice(notice))
        XCTAssertEqual(PhoneTranscriptionAlert(notice: nil, deletion: deletion, replacement: replacement), .deletion(deletion))
        XCTAssertEqual(PhoneTranscriptionAlert(notice: nil, deletion: nil, replacement: replacement), .replacement(replacement))

        XCTAssertEqual(PhoneTranscriptionAlert.notice(notice).title, "Delete Transcript")
        XCTAssertEqual(PhoneTranscriptionAlert.notice(notice).message, "Moby-Dick is being transcribed.")
        XCTAssertEqual(PhoneTranscriptionAlert.deletion(deletion).title, TranscriptionWording.deleteConfirmationTitle(bookTitle: "Moby-Dick"))
        XCTAssertEqual(PhoneTranscriptionAlert.deletion(deletion).message, TranscriptionWording.deleteConfirmationMessage(isEdited: true))
        XCTAssertEqual(PhoneTranscriptionAlert.replacement(replacement).title, "Replace the Transcript of Moby-Dick?")
        XCTAssertEqual(
            PhoneTranscriptionAlert.replacement(replacement).message,
            TranscriptionWording.replaceConfirmationMessage(fileName: "lecture.vtt", isEdited: true, isCleanedUp: false)
        )
    }

    // MARK: - The Card

    /// The card of a transcription under way is headed as the sheet is, and its progress is the sheet's progress
    /// bar's value, one line VoiceOver reads on request; once ended, it says what VoiceOver heard and measures nothing.
    func testTheCardSaysWhatTheSheetSays() {
        let book = audiobook("Moby-Dick")

        let starting = PhoneTranscriptionCard.running(job(for: book, percent: nil))
        XCTAssertEqual(starting.title, "Transcribing Moby-Dick")
        XCTAssertEqual(starting.status, "Starting")
        XCTAssertNil(starting.fraction)
        XCTAssertTrue(starting.isRunning)

        let under = job(for: book, percent: 40)
        let running = PhoneTranscriptionCard.running(under)
        XCTAssertEqual(running.status, TranscriptionWording.progressValue(under.progress))
        XCTAssertTrue(running.status.hasPrefix("40 percent"), running.status)
        XCTAssertEqual(running.fraction ?? -1, 0.4, accuracy: 0.0001)
        XCTAssertEqual(running.bookID, book.id)

        let words = TranscriptionJobEnding.finished(wordCount: 7_077, seconds: 51).announcement(bookTitle: "Moby-Dick")
        let ended = PhoneTranscriptionCard.ended(under, saying: words)
        XCTAssertEqual(ended.title, "Transcribing Moby-Dick")
        XCTAssertEqual(ended.status, words)
        XCTAssertNil(ended.fraction)
        XCTAssertFalse(ended.isRunning)
    }

    // MARK: - The iPhone's Own Words

    /// Where the Mac's words name the Mac, macOS, or the Mac's Settings, the iPhone has its own, which name neither;
    /// and the end of a transcription iOS stopped names the book and says that nothing was saved.
    func testTheIPhonesOwnWordsNameTheIPhone() {
        XCTAssertEqual(PhoneTranscriptionWording.languageHint, "Choose the language in Settings, Transcription.")
        XCTAssertEqual(
            PhoneTranscriptionWording.transcribeHint,
            "Transcribes the book's audio on this iPhone, so VoiceOver and braille can read the narration as text."
        )
        XCTAssertEqual(
            PhoneTranscriptionWording.offerTranscribeHint,
            "Opens Transcribe Audio, which starts at once if the language's model is on this iPhone; otherwise, download it there, then choose Transcribe."
        )
        XCTAssertEqual(
            PhoneTranscriptionWording.modelNotInstalled(language: "English"),
            "The speech model for English isn't on this iPhone yet. Download it first."
        )
        XCTAssertEqual(
            PhoneTranscriptionWording.closeWhileTranscribing,
            "Closes this. The transcription goes on, and the Library shows how far it has come."
        )
        XCTAssertEqual(
            PhoneTranscriptionWording.stoppedBySystem(bookTitle: "Moby-Dick"),
            "iOS stopped transcribing Moby-Dick. Nothing was saved, and the book is as it was. Transcribing it again starts from the beginning."
        )
        XCTAssertEqual(PhoneTranscriptionWording.closeCardHint, "Removes this notice from the Library.")
        for words in [
            PhoneTranscriptionWording.languageHint, PhoneTranscriptionWording.transcribeHint,
            PhoneTranscriptionWording.offerTranscribeHint, PhoneTranscriptionWording.modelNotInstalled(language: "English"),
            PhoneTranscriptionWording.closeWhileTranscribing, PhoneTranscriptionWording.stoppedBySystem(bookTitle: "Moby-Dick"),
        ] {
            XCTAssertFalse(words.contains("Mac"), words)
        }
        #if os(iOS)
        // On the iPhone itself, a transcription's own errors name the iPhone.
        XCTAssertEqual(
            TranscriptionError.modelNotInstalled("English").errorDescription,
            PhoneTranscriptionWording.modelNotInstalled(language: "English")
        )
        XCTAssertEqual(TranscriptionError.unavailableOnThisMac.errorDescription, PhoneSettingsWording.speechModelUnavailable)
        #endif
    }

    /// Settings' switch is the Mac's, by its title and its hint.
    func testTheOfferSwitchIsTheMacs() {
        let offer = PhoneSettingsSwitch.offerTranscriptionAfterImport
        XCTAssertEqual(offer.title, "Offer to transcribe after importing an audiobook")
        XCTAssertEqual(offer.label, offer.title)
        XCTAssertEqual(offer.hint, TranscriptionWording.offerHint)
    }
}
