import Combine
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `PhoneImportQuestion`: what the iPhone's question sheet shows for each
/// kind of import question, in the Mac's words and order, and which kinds the
/// phone answers itself, so that no question waits for ever.
final class PhoneImportQuestionTests: XCTestCase {

    // MARK: - Fixtures

    /// A book of `format` titled `title`, imported from `source`.
    private func book(_ title: String, format: BookFormat = .epub, source: String? = nil) -> Book {
        Book(
            title: title,
            format: format,
            filePath: "/tmp/\(title).\(format.rawValue)",
            md5Hash: "hash-\(title)",
            sourceFilePath: source
        )
    }

    /// The words of `decision`, as the library builds them on the phone, with
    /// files deleted, never moved to a Trash.
    private func wording(_ decision: ImportDecision) -> ImportDecisionWording {
        ImportDecisionWording(for: decision, position: 1, total: 1, movesToTrash: false)
    }

    // MARK: - Files Another App Sent

    /// Two failures with the same title and reason can offer different files to Try Again or Remove.
    /// Keep one binding as the phone's library alert does. Each dismissal must reach the
    /// model just once, even when the second file arrives as the first alert closes (B274).
    @MainActor
    func testTheNextAlertOffersItsOwnFileAndCanCloseToo() {
        let library = LibraryViewModel(initializeServices: false)
        library.listenerPlace = { .library }
        library.isScreenCovered = { false }
        let alert = Binding.droppingRepeats(library, \.showError)
        let first = URL(fileURLWithPath: "/tmp/Inbox/Receipts.epub")
        let second = URL(fileURLWithPath: "/tmp/Inbox/Invoices.epub")
        var presentations: [Bool] = []
        let watch = library.$showError.sink { presentations.append($0) }
        defer { watch.cancel() }

        library.presentAlert("Unreadable.", title: "Nothing Imported", keeping: [first])
        XCTAssertTrue(alert.wrappedValue)
        XCTAssertEqual(library.errorFiles, [first])
        alert.wrappedValue = false
        library.presentAlert("Unreadable.", title: "Nothing Imported", keeping: [second])
        alert.wrappedValue = false
        XCTAssertFalse(library.showError)
        XCTAssertEqual(presentations, [false, true, false])

        XCTAssertTrue(eventually { alert.wrappedValue })
        XCTAssertEqual(library.errorFiles, [second])
        XCTAssertEqual(library.errorTitle, "Nothing Imported")
        alert.wrappedValue = false
        alert.wrappedValue = false
        XCTAssertFalse(library.showError)
        XCTAssertEqual(presentations, [false, true, false, true, false])
    }

    // MARK: - Duplicates

    /// A duplicate shows the Mac's title and question, then Keep Both,
    /// Replace Existing, and Cancel, top to bottom, with the Mac's hints.
    func testDuplicateListsTheMacsThreeChoicesInOrder() throws {
        let duplicate = ImportDecision.DuplicateBook(
            book: book("Dune", source: "/tmp/PhoneImport/A/Dune.epub"),
            existing: book("Dune"),
            originalURL: nil,
            warning: nil
        )
        let decision = ImportDecision(kind: .duplicate(duplicate), request: ImportRequest())
        let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))

        XCTAssertEqual(question.decisionID, decision.id)
        XCTAssertEqual(question.title, "Duplicate Book Found")
        XCTAssertTrue(question.message.hasPrefix("“Dune.epub” matches “Dune”, already in your library."), question.message)
        XCTAssertEqual(question.choices.map(\.words.title), ["Keep Both", "Replace Existing", "Cancel"])
        XCTAssertEqual(question.choices.map(\.words.hint), [
            ImportDecisionChoiceWording.keepBoth.hint,
            ImportDecisionChoiceWording.replaceExisting.hint,
            ImportDecisionChoiceWording.cancelDuplicate.hint,
        ])
        XCTAssertEqual(question.choices.map { $0.answer(folderName: "") }, [.keepBoth, .replaceExisting, .cancel])
        XCTAssertNil(question.suggestedFolderName)
    }

    /// On the phone, the old copy's files are deleted: the question never
    /// says they go to a Trash.
    func testDuplicateSaysTheOldCopyIsDeletedNotTrashed() throws {
        let duplicate = ImportDecision.DuplicateBook(book: book("Dune"), existing: book("Dune"), originalURL: nil, warning: nil)
        let decision = ImportDecision(kind: .duplicate(duplicate), request: ImportRequest())
        let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))

        XCTAssertFalse(question.message.contains("Trash"), question.message)
        XCTAssertTrue(question.message.contains("The existing copy's files are deleted"), question.message)
    }

    /// Copies of different kinds take Replace Existing's other hint, which
    /// promises only the folder and the place on the reading list.
    func testDuplicateAcrossKindsTakesTheOtherHint() throws {
        let duplicate = ImportDecision.DuplicateBook(
            book: book("Dune", format: .audio),
            existing: book("Dune", format: .epub),
            originalURL: nil,
            warning: nil
        )
        let decision = ImportDecision(kind: .duplicate(duplicate), request: ImportRequest())
        let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))

        XCTAssertEqual(question.choices[1].words, ImportDecisionChoiceWording.replaceExistingAcrossKinds)
    }

    /// Replace Existing that takes a while tells VoiceOver so, naming the new copy, as the Mac's sheet does
    /// (`ImportDecisionSheetTests`). Read from the sheet's source, since the Mac's test host cannot draw an iPhone view.
    func testTheSheetSaysThatReplaceExistingWorks() throws {
        let duplicate = ImportDecision.DuplicateBook(book: book("Dune"), existing: book("Arrakis"), originalURL: nil, warning: nil)
        let decision = ImportDecision(kind: .duplicate(duplicate), request: ImportRequest())
        XCTAssertEqual(PhoneImportQuestion(decision: decision, wording: wording(decision))?.duplicateTitle, "Dune")

        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneImportQuestionSheet.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("question.duplicateTitle.map { DuplicateCopyWording.replacing(bookTitle: $0) }"))
        XCTAssertTrue(source.contains("saying: words, announce: { PhoneAnnouncer.say($0) }"), "Replace Existing works in silence")
    }

    // MARK: - A ZIP Archive's Books

    /// A ZIP archive's books offer Create Folder and No Thanks, with the
    /// archive's name in the field, and Create Folder answers with the
    /// field's text.
    func testZipFolderOffersCreateFolderAndNoThanks() throws {
        let batch = ImportDecision.ZipBatch(
            archiveURL: URL(fileURLWithPath: "/tmp/PhoneImport/B/Mac Books.zip"),
            books: [book("Dune"), book("Emma")],
            folderPath: ""
        )
        let decision = ImportDecision(kind: .zipFolder(batch), request: ImportRequest())
        let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))

        XCTAssertEqual(question.title, "Create Folder for Imported Books?")
        XCTAssertEqual(question.choices.map(\.words.title), ["Create Folder", "No Thanks"])
        XCTAssertEqual(question.suggestedFolderName, "Mac Books")
        XCTAssertEqual(question.choices[0].answer(folderName: "Novels"), .createFolder(named: "Novels"))
        XCTAssertEqual(question.choices[1].answer(folderName: "Novels"), .cancel)
    }

    /// Create Folder is dimmed for a name that makes no folder, by the Mac's
    /// rule; No Thanks never is.
    func testCreateFolderNeedsAName() throws {
        let batch = ImportDecision.ZipBatch(archiveURL: URL(fileURLWithPath: "/tmp/x.zip"), books: [], folderPath: "")
        let decision = ImportDecision(kind: .zipFolder(batch), request: ImportRequest())
        let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))

        XCTAssertFalse(question.isEnabled(question.choices[0], folderName: "   "))
        XCTAssertTrue(question.isEnabled(question.choices[0], folderName: "Novels"))
        XCTAssertTrue(question.isEnabled(question.choices[1], folderName: ""))
    }

    // MARK: - Answered by the Phone

    /// An original file's question is never shown: the phone keeps its own
    /// scratch copy. An offer to transcribe is shown, as on the Mac (DR27).
    func testAnOriginalFileIsAnsweredAtOnceAndAnOfferToTranscribeIsAsked() throws {
        let original = ImportDecision(
            kind: .originalFile(.init(url: URL(fileURLWithPath: "/tmp/PhoneImport/C/Dune.epub"), bookID: UUID())),
            request: ImportRequest()
        )
        let offer = ImportDecision(
            kind: .transcriptionOffer(.init(bookID: UUID(), bookTitle: "Dune", audioSeconds: 60)),
            request: ImportRequest()
        )

        XCTAssertNil(PhoneImportQuestion(decision: original, wording: wording(original)))
        XCTAssertEqual(PhoneImportQuestion.automaticAnswer(for: original.kind), .cancel)
        // The answer is one that question takes, so the queue moves on.
        XCTAssertTrue(ImportDecisionAnswer.cancel.fits(original.kind))

        // The offer to transcribe is asked, now that the iPhone transcribes (DR27): the Mac's title and question, then
        // Transcribe and Not Now, each answering as the Mac's button does, and never answered by the phone itself.
        let asked = try XCTUnwrap(PhoneImportQuestion(decision: offer, wording: wording(offer)))
        XCTAssertNil(PhoneImportQuestion.automaticAnswer(for: offer.kind))
        XCTAssertEqual(asked.title, "Transcribe the Audiobook?")
        XCTAssertEqual(asked.message, wording(offer).message)
        XCTAssertEqual(asked.choices.map(\.words.title), ["Transcribe", "Not Now"])
        XCTAssertEqual(asked.choices.map { $0.answer(folderName: "") }, [.transcribe, .cancel])
        XCTAssertTrue(asked.choices.allSatisfy { $0.answer(folderName: "").fits(offer.kind) })
        XCTAssertNil(asked.suggestedFolderName)
        XCTAssertNil(asked.duplicateTitle)
        // Transcribe's hint is the iPhone's, since the Mac's names the Mac; Not Now's is the Mac's own.
        XCTAssertEqual(asked.choices.first?.words.hint, PhoneTranscriptionWording.offerTranscribeHint)
        XCTAssertFalse(PhoneTranscriptionWording.offerTranscribeHint.contains("Mac"))
        XCTAssertEqual(asked.choices.last?.words, .notNow)
    }

    /// What an import asks still sends VoiceOver to its words. The
    /// question about unsaved text doesn't, since the user names each new
    /// place VoiceOver is sent to (B104): its sheet announces it.
    func testOnlyTheQuestionAboutUnsavedTextSendsVoiceOverNowhere() throws {
        let draft = TextDraft(title: "Minutes", author: "", text: "Paid in full.", folderPath: "", addsToReadingList: false)
        let kinds: [(ImportDecision.Kind, Bool)] = [
            (.duplicate(.init(book: book("Dune"), existing: book("Dune"), originalURL: nil, warning: nil)), true),
            (.zipFolder(.init(archiveURL: URL(fileURLWithPath: "/tmp/x.zip"), books: [], folderPath: "")), true),
            (.transcriptionOffer(.init(bookID: UUID(), bookTitle: "Dune", audioSeconds: 60)), true),
            (.textDrafts([draft]), false),
        ]
        for (kind, isSent) in kinds {
            let decision = ImportDecision(kind: kind, request: ImportRequest())
            let question = try XCTUnwrap(PhoneImportQuestion(decision: decision, wording: wording(decision)))
            XCTAssertEqual(question.sendsVoiceOver, isSent, question.title)
        }
    }

    /// The questions the sheet asks are never answered by the phone.
    func testShownQuestionsHaveNoAutomaticAnswer() {
        let duplicate = ImportDecision.DuplicateBook(book: book("Dune"), existing: book("Dune"), originalURL: nil, warning: nil)
        let batch = ImportDecision.ZipBatch(archiveURL: URL(fileURLWithPath: "/tmp/x.zip"), books: [], folderPath: "")
        XCTAssertNil(PhoneImportQuestion.automaticAnswer(for: .duplicate(duplicate)))
        XCTAssertNil(PhoneImportQuestion.automaticAnswer(for: .zipFolder(batch)))
    }
}
