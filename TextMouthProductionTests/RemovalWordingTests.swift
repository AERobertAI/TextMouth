import XCTest
@testable import TextMouth

/// Removal wording says exactly what happens to the files in each mode:
/// kept in the library folder, moved to the Trash, or deleted permanently,
/// for one book or several, and the words VoiceOver speaks agree with the
/// words on screen (TODO A08).
final class RemovalWordingTests: XCTestCase {
    // MARK: - Modes

    /// The Trash preference chooses the deleting mode.
    func testTrashPreferenceChoosesTheDeletingMode() {
        XCTAssertEqual(RemovalMode.deleting(movesToTrash: true), .moveToTrash)
        XCTAssertEqual(RemovalMode.deleting(movesToTrash: false), .deletePermanently)
        XCTAssertEqual(RemovalPreferences(confirmsFirst: true, movesToTrash: false).deletionMode, .deletePermanently)
    }

    /// The preferences come from config.json's two removal fields.
    func testPreferencesReadConfigFields() {
        var config = ConfigService.AppConfig()
        config.confirmBeforeDelete = false
        config.moveToTrashInsteadOfDeleting = true

        XCTAssertEqual(RemovalPreferences(config), RemovalPreferences(confirmsFirst: false, movesToTrash: true))
    }

    // MARK: - One Book

    /// The listener agreed to the local wording. A review of edits gives sync time to start (B313).
    @MainActor
    func testPhoneRowRemovalCannotReachMoreDevicesAfterReview() async {
        let book = PhoneLibraryFixture.book("Dispatch")
        let library = PhoneLibraryFixture.model(books: [book])
        var sync = false
        var refused = false
        var removed = false
        library.unsavedEditsReview = { _ in
            { sync = true; return true }
        }
        library.whenReadyForPhoneRemoval(
            of: book, syncWhenAsked: sync, syncIsOn: { sync }, changed: { refused = true }
        ) { removed = true }
        let finished = await eventually(timeout: 10) { refused || removed }
        XCTAssertTrue(finished)
        XCTAssertTrue(sync)
        XCTAssertTrue(refused)
        XCTAssertFalse(removed)
    }

    /// Every word about removing one book names it and says what happens to
    /// its files.
    func testWordingForOneBookInEachMode() {
        let trash = RemovalWording(.moveToTrash, count: 1, title: "Field Notes")
        XCTAssertEqual(trash.buttonTitle, "Move to Trash")
        XCTAssertEqual(trash.accessibilityLabel, "Move “Field Notes” to the Trash")
        XCTAssertEqual(trash.selectionButtonTitle, "Move 1 Selected to Trash")
        XCTAssertEqual(trash.selectionAccessibilityLabel, "Move 1 selected book to the Trash")
        XCTAssertEqual(trash.confirmationTitle, "Move Book to Trash?")
        XCTAssertEqual(
            trash.confirmationMessage,
            "“Field Notes” will be removed from the library. Its files go to the Trash, "
                + "where you can recover them until the Trash is emptied."
        )
        XCTAssertEqual(trash.completionMessage, "Moved “Field Notes” to the Trash.")

        let permanent = RemovalWording(.deletePermanently, count: 1, title: "Field Notes")
        XCTAssertEqual(permanent.buttonTitle, "Delete Permanently")
        XCTAssertEqual(permanent.accessibilityLabel, "Delete “Field Notes” permanently")
        XCTAssertEqual(permanent.confirmationTitle, "Delete Book Permanently?")
        XCTAssertEqual(
            permanent.confirmationMessage,
            "“Field Notes” will be removed from the library. Its files are deleted permanently and cannot be recovered."
        )
        XCTAssertEqual(permanent.completionMessage, "Deleted “Field Notes” permanently.")

        let keep = RemovalWording(.keepFiles, count: 1, title: "Field Notes")
        XCTAssertEqual(keep.buttonTitle, "Remove from Library Only")
        XCTAssertEqual(keep.accessibilityLabel, "Remove “Field Notes” from the library and keep the files")
        XCTAssertEqual(
            keep.completionMessage,
            "Removed “Field Notes” from the library. Its files stay in the TextMouth library folder."
        )
    }

    // MARK: - Several Books

    /// Words about several books count them and speak of their files.
    func testWordingForSeveralBooksInEachMode() {
        let trash = RemovalWording(.moveToTrash, count: 3, title: "Ignored for several")
        XCTAssertNil(trash.title)
        XCTAssertEqual(trash.subject, "3 books")
        XCTAssertEqual(trash.buttonTitle, "Move 3 Books to Trash")
        XCTAssertEqual(trash.accessibilityLabel, "Move 3 books to the Trash")
        XCTAssertEqual(trash.selectionButtonTitle, "Move 3 Selected to Trash")
        XCTAssertEqual(trash.selectionAccessibilityLabel, "Move 3 selected books to the Trash")
        XCTAssertEqual(trash.confirmationTitle, "Move 3 Books to Trash?")
        XCTAssertEqual(
            trash.confirmationMessage,
            "3 books will be removed from the library. Their files go to the Trash, "
                + "where you can recover them until the Trash is emptied."
        )
        XCTAssertEqual(trash.completionMessage, "Moved 3 books to the Trash.")

        let permanent = RemovalWording(.deletePermanently, count: 2)
        XCTAssertEqual(permanent.selectionButtonTitle, "Delete 2 Selected Permanently")
        XCTAssertEqual(permanent.selectionAccessibilityLabel, "Delete 2 selected books permanently")
        XCTAssertEqual(permanent.confirmationTitle, "Delete 2 Books Permanently?")
        XCTAssertEqual(permanent.completionMessage, "Deleted 2 books permanently.")

        let keep = RemovalWording(.keepFiles, count: 4)
        XCTAssertEqual(keep.buttonTitle, "Remove 4 Books from Library Only")
        XCTAssertEqual(
            keep.completionMessage,
            "Removed 4 books from the library. Their files stay in the TextMouth library folder."
        )
    }

    /// Words built from books name the one book, or count several.
    func testWordingBuiltFromBooks() {
        XCTAssertEqual(RemovalWording(.moveToTrash, books: [book("Tide Tables")]).subject, "“Tide Tables”")
        XCTAssertEqual(RemovalWording(.moveToTrash, books: [book("A"), book("B")]).subject, "2 books")
    }

    // MARK: - Failures

    /// A failure lists each book that stayed, under a heading that says
    /// what could not be done and agrees in number.
    func testFailureMessagesSayWhatCouldNotBeDone() {
        XCTAssertEqual(
            RemovalMode.moveToTrash.failureMessage(["Atlas: The volume has no Trash."]),
            "This book could not be moved to the Trash and remains in the library:\nAtlas: The volume has no Trash."
        )
        XCTAssertEqual(
            RemovalMode.deletePermanently.failureMessage(["Atlas: Permission denied.", "Bestiary: Permission denied."]),
            "These books could not be deleted and remain in the library:\n"
                + "Atlas: Permission denied.\nBestiary: Permission denied."
        )
        XCTAssertEqual(
            RemovalMode.keepFiles.failureHeading(count: 1, noun: .book),
            "This book could not be removed from the library and remains in it:"
        )
        XCTAssertEqual(
            RemovalMode.keepFiles.failureHeading(count: 2, noun: .book),
            "These books could not be removed from the library and remain in it:"
        )
    }

    // MARK: - The Library's Choice

    /// The library's Remove Book dialog, for one book and for several, in
    /// each deleting mode: the title counts the books, the deleting button
    /// says what the Trash preference makes it do beside Remove from Library
    /// Only, and the message explains both buttons by the names they carry.
    func testRemoveBookDialogWordingForEveryModeAndCount() {
        let one = [book("Field Notes")]
        let several = [book("Atlas"), book("Bestiary"), book("Codex")]
        let trashFiles = "go to the Trash, where you can recover them until the Trash is emptied"
        let deletedFiles = "are deleted permanently and cannot be recovered"
        let keptFiles = "stay in the TextMouth library folder"
        let cases: [(books: [Book], movesToTrash: Bool, title: String, deleteButton: String, message: String)] = [
            (one, true, "Remove Book?", "Move to Trash",
             "Choose how to remove “Field Notes” from the library. With Move to Trash, its files \(trashFiles). "
                + "With Remove from Library Only, its files \(keptFiles)."),
            (one, false, "Remove Book?", "Delete Permanently",
             "Choose how to remove “Field Notes” from the library. With Delete Permanently, its files \(deletedFiles). "
                + "With Remove from Library Only, its files \(keptFiles)."),
            (several, true, "Remove 3 Books?", "Move to Trash",
             "Choose how to remove 3 books from the library. With Move to Trash, their files \(trashFiles). "
                + "With Remove from Library Only, their files \(keptFiles)."),
            (several, false, "Remove 3 Books?", "Delete Permanently",
             "Choose how to remove 3 books from the library. With Delete Permanently, their files \(deletedFiles). "
                + "With Remove from Library Only, their files \(keptFiles)."),
        ]

        for expected in cases {
            let wording = RemovalChoiceWording(books: expected.books, movesToTrash: expected.movesToTrash)
            let message = wording.message(syncIsOn: false)
            let name = "\(expected.books.count) book(s), Trash \(expected.movesToTrash ? "on" : "off")"
            XCTAssertEqual(wording.title, expected.title, name)
            XCTAssertEqual(wording.deleteButtonTitle, expected.deleteButton, name)
            XCTAssertEqual(wording.keepButtonTitle, "Remove from Library Only", name)
            XCTAssertEqual(message, expected.message, name)
            // Each button is explained by the very name it carries, so what
            // is read aloud matches what is shown.
            XCTAssertTrue(message.contains("With \(wording.deleteButtonTitle), "), name)
            XCTAssertTrue(message.contains("With \(wording.keepButtonTitle), "), name)
        }
    }

    /// The sentence shared by book, folder and feed confirmations on both platforms.
    private let syncWarning = "Sync is on, so what you remove here is also deleted on your other devices."

    /// While sync is on, the question ends by saying that the other devices
    /// delete their copies, whichever button is chosen: Remove from Library
    /// Only keeps the files on this Mac alone, and an iPhone, which has no
    /// Trash, deletes its copy for good (B108).
    func testTheRemoveQuestionNamesTheOtherDevicesWhileSyncIsOn() {
        for books in [[book("Field Notes")], [book("Atlas"), book("Bestiary")]] {
            for movesToTrash in [true, false] {
                let wording = RemovalChoiceWording(books: books, movesToTrash: movesToTrash)
                XCTAssertEqual(
                    wording.message(syncIsOn: true),
                    wording.message(syncIsOn: false) + " " + syncWarning,
                    "\(books.count) book(s), Trash \(movesToTrash ? "on" : "off")"
                )
            }
        }
    }

    /// Delete Feed reaches the other devices even if only they have downloads.
    /// The warning follows any advice about keeping a local download (B123).
    func testDeleteFeedNamesTheOtherDevicesOnlyWhileSyncIsOn() {
        for mode in [RemovalMode.moveToTrash, .deletePermanently] {
            for downloads in [0, 1] {
                // Compare the same question with only the sync setting changed.
                func message(syncIsOn: Bool) -> String {
                    FeedWording.deleteFeedMessage(
                        downloads: downloads, kept: 0, keptParts: [], noun: .episode,
                        folderPath: "Podcasts", mode: mode, syncIsOn: syncIsOn
                    )
                }
                let local = message(syncIsOn: false)
                XCTAssertFalse(local.contains(syncWarning), local)
                XCTAssertEqual(message(syncIsOn: true), local + " " + syncWarning, "\(mode), \(downloads) downloads")
            }
        }
    }

    // MARK: - The Library's Remove Command

    /// With confirmation on, the library's Remove command says it removes
    /// from the library and that it will ask how; with it off, it says where
    /// the files go. Menu titles say it all, since menus read titles only.
    func testLibraryRemoveCommandWording() {
        let asks = LibraryRemoveCommandWording(
            preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: true),
            count: 3
        )
        XCTAssertEqual(asks.menuTitle, "Remove 3 Books from Library...")
        XCTAssertEqual(asks.shortTitle, "Remove...")
        XCTAssertEqual(asks.accessibilityLabel, "Remove 3 books from the library")
        XCTAssertEqual(
            asks.accessibilityHint,
            "Asks whether to move the files to the Trash or keep them in the TextMouth library folder."
        )

        let asksAboutOne = LibraryRemoveCommandWording(
            preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: false),
            count: 1,
            title: "Field Notes"
        )
        XCTAssertEqual(asksAboutOne.menuTitle, "Remove from Library...")
        XCTAssertEqual(asksAboutOne.accessibilityLabel, "Remove “Field Notes” from the library")
        XCTAssertEqual(
            asksAboutOne.accessibilityHint,
            "Asks whether to delete the files permanently or keep them in the TextMouth library folder."
        )

        let trashes = LibraryRemoveCommandWording(
            preferences: RemovalPreferences(confirmsFirst: false, movesToTrash: true),
            count: 1,
            title: "Field Notes"
        )
        XCTAssertEqual(trashes.menuTitle, "Move to Trash")
        XCTAssertEqual(trashes.shortTitle, "Move to Trash")
        XCTAssertEqual(trashes.accessibilityLabel, "Move “Field Notes” to the Trash")
        XCTAssertEqual(
            trashes.accessibilityHint,
            "Its files go to the Trash, where you can recover them until the Trash is emptied."
        )

        let deletes = LibraryRemoveCommandWording(
            preferences: RemovalPreferences(confirmsFirst: false, movesToTrash: false),
            count: 3
        )
        XCTAssertEqual(deletes.menuTitle, "Delete 3 Books Permanently")
        XCTAssertEqual(deletes.shortTitle, "Delete Permanently")
        XCTAssertEqual(deletes.accessibilityLabel, "Delete 3 books permanently")
        XCTAssertEqual(deletes.accessibilityHint, "Their files are deleted permanently and cannot be recovered.")
    }

    /// The menu bar's Remove command names no count, and for each pair of
    /// preferences says what choosing it does: it asks first, or it moves
    /// the files to the Trash, or it deletes them permanently. It reads the
    /// same as the context-menu item for one book.
    func testMenuBarRemoveTitleForEveryPreferenceCombination() {
        let cases: [(confirmsFirst: Bool, movesToTrash: Bool, title: String)] = [
            (true, true, "Remove from Library..."),
            (true, false, "Remove from Library..."),
            (false, true, "Move to Trash"),
            (false, false, "Delete Permanently"),
        ]

        for expected in cases {
            let preferences = RemovalPreferences(
                confirmsFirst: expected.confirmsFirst,
                movesToTrash: expected.movesToTrash
            )
            XCTAssertEqual(
                LibraryRemoveCommandWording.menuBarTitle(preferences: preferences),
                expected.title,
                "\(preferences)"
            )
            XCTAssertEqual(
                LibraryRemoveCommandWording(preferences: preferences, count: 1).menuTitle,
                expected.title,
                "the context menu agrees for one book: \(preferences)"
            )
        }
    }

    // MARK: - Storage Settings

    /// Storage settings explain the removal preferences in the words the
    /// removals use: what deleting does in the mode in force, that Remove
    /// from Library Only keeps the files, and what each toggle changes.
    func testStorageSettingsExplanations() {
        let sync = "When sync is on, removing a book here can delete it on your other devices."
        XCTAssertEqual(PhoneSettingsSwitch.confirmBeforeRemoving.hint, sync)
        let trash = RemovalPreferences(confirmsFirst: true, movesToTrash: true)
        XCTAssertEqual(
            trash.deletionSummary,
            "When a book is deleted, its files go to the Trash, where you can recover them until the Trash is emptied. "
                + "With Remove from Library Only, its files stay in the TextMouth library folder. " + sync
        )
        XCTAssertEqual(
            trash.confirmationExplanation,
            "When on, removing a book first asks whether to move the files to the Trash "
                + "or keep them in the TextMouth library folder. "
                + "When off, removing a book will move the files to the Trash at once. " + sync
        )

        let permanent = RemovalPreferences(confirmsFirst: false, movesToTrash: false)
        XCTAssertEqual(
            permanent.deletionSummary,
            "When a book is deleted, its files are deleted permanently and cannot be recovered. "
                + "With Remove from Library Only, its files stay in the TextMouth library folder. " + sync
        )
        XCTAssertEqual(
            permanent.confirmationExplanation,
            "When on, removing a book first asks whether to delete the files permanently "
                + "or keep them in the TextMouth library folder. "
                + "When off, removing a book will delete the files permanently at once. " + sync
        )
        XCTAssertEqual(
            RemovalPreferences.trashPreferenceExplanation,
            "When on, a deleted book's files go to the Trash, where you can recover them until the Trash is emptied. "
                + "When off, its files are deleted permanently and cannot be recovered."
        )
    }

    // MARK: - Deleting a Folder

    /// Delete Everything says whether the folder's files go to the Trash or
    /// are deleted permanently, in both dialogs and in a failure.
    func testFolderWordingInEachDeletingMode() {
        let trash = FolderRemovalWording(mode: .moveToTrash, folderName: "Fiction", bookCount: 3)
        XCTAssertEqual(trash.buttonTitle, "Move Everything to Trash")
        XCTAssertEqual(
            trash.choiceMessage,
            "“Fiction” contains 3 books and may have subfolders. "
                + "With Move Contents Out, they stay in the library and only the folder is deleted. "
                + "With Move Everything to Trash, the folder and everything in it leave the library, "
                + "and their files go to the Trash, where you can recover them until the Trash is emptied."
        )
        XCTAssertEqual(trash.confirmationTitle, "Move Everything in “Fiction” to Trash?")
        XCTAssertEqual(
            trash.confirmationMessage,
            "“Fiction”, any subfolders, and the 3 books inside will be removed from the library. "
                + "Their files go to the Trash, where you can recover them until the Trash is emptied."
        )
        XCTAssertEqual(
            trash.failureMessage(["Atlas: The volume has no Trash."]),
            "This item could not be moved to the Trash and remains in the library:\nAtlas: The volume has no Trash."
        )

        let permanent = FolderRemovalWording(mode: .deletePermanently, folderName: "Fiction", bookCount: 1)
        XCTAssertEqual(permanent.buttonTitle, "Delete Everything Permanently")
        XCTAssertEqual(permanent.confirmationTitle, "Delete Everything in “Fiction” Permanently?")
        XCTAssertEqual(
            permanent.confirmationMessage,
            "“Fiction”, any subfolders, and the book inside will be removed from the library. "
                + "Their files are deleted permanently and cannot be recovered."
        )
        XCTAssertTrue(permanent.choiceMessage.hasPrefix("“Fiction” contains 1 book and may have subfolders."))
        XCTAssertEqual(
            FolderRemovalWording(mode: .deletePermanently, folderName: "Empty Shelf", bookCount: 0).confirmationMessage,
            "“Empty Shelf” and any subfolders will be removed from the library. "
                + "Their files are deleted permanently and cannot be recovered."
        )
        XCTAssertEqual(
            permanent.failureMessage(["Atlas: Permission denied.", "Fiction: Permission denied."]),
            "These items could not be deleted and remain in the library:\n"
                + "Atlas: Permission denied.\nFiction: Permission denied."
        )
    }

    /// While sync is on, Delete Everything's own question ends by saying
    /// that the other devices delete their copies too, in either mode.
    func testDeleteEverythingNamesTheOtherDevicesWhileSyncIsOn() {
        for mode in [RemovalMode.moveToTrash, .deletePermanently] {
            let wording = FolderRemovalWording(mode: mode, folderName: "Fiction", bookCount: 3, keptBookCount: 2)
            XCTAssertEqual(wording.confirmationMessage(syncIsOn: false), wording.confirmationMessage)
            XCTAssertEqual(
                wording.confirmationMessage(syncIsOn: true),
                wording.confirmationMessage + " " + syncWarning
            )
        }
    }

    /// A folder holding books a newer TextMouth added (kept rows, V03) says
    /// so last in both dialogs (stable020 review, finding 1): the choice
    /// that both choices keep them, and the confirmation that Delete
    /// Everything keeps them where they are, with every folder holding one.
    func testFolderWordingCountsTheBooksANewerTextMouthAdded() {
        let two = FolderRemovalWording(mode: .moveToTrash, folderName: "Fiction", bookCount: 3, keptBookCount: 2)
        XCTAssertEqual(
            two.choiceMessage,
            "“Fiction” contains 3 books and may have subfolders. "
                + "With Move Contents Out, they stay in the library and only the folder is deleted. "
                + "With Move Everything to Trash, the folder and everything in it leave the library, "
                + "and their files go to the Trash, where you can recover them until the Trash is emptied. "
                + "“Fiction” also holds 2 books a newer TextMouth added, which are kept."
        )
        XCTAssertEqual(
            two.confirmationMessage,
            "“Fiction”, any subfolders, and the 3 books inside will be removed from the library. "
                + "Their files go to the Trash, where you can recover them until the Trash is emptied. "
                + "But “Fiction” also holds 2 books a newer TextMouth added: "
                + "they are kept where they are, and so is every folder that holds one."
        )

        let one = FolderRemovalWording(mode: .deletePermanently, folderName: "Comics", bookCount: 0, keptBookCount: 1)
        XCTAssertTrue(
            one.choiceMessage.hasSuffix(" “Comics” also holds 1 book a newer TextMouth added, which is kept."),
            one.choiceMessage
        )
        XCTAssertEqual(
            one.confirmationMessage,
            "“Comics” and any subfolders will be removed from the library. "
                + "Their files are deleted permanently and cannot be recovered. "
                + "But “Comics” also holds 1 book a newer TextMouth added: "
                + "it is kept where it is, and so is every folder that holds it."
        )

        // A folder holding none says nothing of them, as before.
        let none = FolderRemovalWording(mode: .moveToTrash, folderName: "Fiction", bookCount: 3)
        XCTAssertFalse(none.choiceMessage.contains("newer TextMouth"))
        XCTAssertFalse(none.confirmationMessage.contains("newer TextMouth"))
    }

    // MARK: - Spoken and Visible Agree

    /// For every mode and count, the button VoiceOver hears starts with the
    /// same verb as the button on screen and names the same place for the
    /// files, so neither can promise something the other does not.
    func testSpokenAndVisibleWordsAgreeInEveryModeAndCount() {
        for mode in RemovalMode.allCases {
            for count in [1, 2, 12] {
                let wording = RemovalWording(mode, count: count, title: count == 1 ? "Solo" : nil)
                let pairs = [
                    (wording.buttonTitle, wording.accessibilityLabel),
                    (wording.selectionButtonTitle, wording.selectionAccessibilityLabel),
                ]
                for (visible, spoken) in pairs {
                    XCTAssertEqual(firstWord(visible), firstWord(spoken), "\(mode) \(count): \(visible) / \(spoken)")
                    let destination = destinationWord(for: mode)
                    XCTAssertTrue(visible.lowercased().contains(destination), visible)
                    XCTAssertTrue(spoken.lowercased().contains(destination), spoken)
                }
                XCTAssertTrue(
                    wording.confirmationMessage.contains(mode.filesSentence(plural: count != 1)),
                    "the confirmation says what happens to the files"
                )
            }
        }
    }

    // MARK: - Helpers

    /// A book record for wording tests; nothing is written to disk.
    private func book(_ title: String) -> Book {
        Book(title: title, format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString)
    }

    /// The first word of `text`.
    private func firstWord(_ text: String) -> String {
        String(text.split(separator: " ").first ?? "")
    }

    /// The word that tells where a mode's files end up.
    private func destinationWord(for mode: RemovalMode) -> String {
        switch mode {
        case .keepFiles: return "library"
        case .moveToTrash: return "trash"
        case .deletePermanently: return "permanently"
        }
    }
}
