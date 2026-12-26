import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Deleting the original file of a book just imported honors "Move to Trash
/// instead of deleting" through the app's one deletion helper, and a
/// deletion that fails is reported with the file's path, in the words of
/// the mode in force, and with a retry (TODO S09). A file left behind is
/// not an unsaved change. Tests that let the real deletion run turn the
/// Trash off; with it on, the deletion is injected, so nothing reaches the
/// real Trash. An original a test means to delete lies outside the data
/// directory, in the sandbox's scratch folder, as a real one does: one
/// inside the data directory, or inside a book package, is never deleted.
@MainActor
final class OriginalFileDeletionTests: XCTestCase {
    // MARK: - Failures

    /// A deletion that fails leaves the file, is reported with its path in
    /// the words of permanent deletion, and is no unsaved change: the book
    /// is already safe in the library.
    func testAFailedDeletionIsReportedWithTheFilesPath() throws {
        let center = cleanSharedFailureCenter()
        let (original, _) = try lockedOriginal("Locked Original.epub")
        let model = LibraryViewModel(initializeServices: false)

        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: original)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        let failure = try XCTUnwrap(center.outstandingFailures().first)
        XCTAssertEqual(failure.subject, .originalFile(path: original.path, movesToTrash: false))
        XCTAssertEqual(failure.subsystem, .originalFileCleanup)
        XCTAssertEqual(failure.path, original.path)
        XCTAssertTrue(
            failure.sentence.hasPrefix("The original file “Locked Original.epub” could not be deleted: "),
            failure.sentence
        )
        XCTAssertFalse(center.hasUnsavedChanges, "a file left behind loses nothing")
    }

    /// Retry deletes the file once it can be deleted, and settles the
    /// failure; VoiceOver hears that it is removed.
    func testRetryDeletesTheFileAndSettlesTheFailure() throws {
        let center = cleanSharedFailureCenter()
        let (original, unlock) = try lockedOriginal("Retried Original.epub")
        let model = LibraryViewModel(initializeServices: false)
        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: original)
        }
        XCTAssertEqual(center.outstandingFailures().count, 1)

        unlock()
        let recorder = recordingAnnouncements {
            withTrashPreference(movesToTrash: false) {
                center.retry(.originalFileCleanup)
            }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(center.outstandingFailures().isEmpty)
        XCTAssertEqual(recorder.announcements.map(\.message), ["Original files removed."])
    }

    /// "Delete After Import" deletes through the same path, so a failure
    /// there is reported too, not swallowed.
    func testDeleteAfterImportReportsAFailedDeletion() throws {
        let center = cleanSharedFailureCenter()
        let (original, _) = try lockedOriginal("Imported Original.epub")
        let model = LibraryViewModel(initializeServices: false)
        let config = ConfigService.shared
        let previous = config.config.importDeleteBehavior
        config.config.importDeleteBehavior = .deleteAfterImport
        defer { config.config.importDeleteBehavior = previous }

        withTrashPreference(movesToTrash: false) {
            XCTAssertNil(
                model.originalFileQuestion(for: original, of: nil, request: ImportRequest()),
                "Delete After Import asks nothing"
            )
        }

        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(original.path)])
        XCTAssertFalse(model.showError, "the failure goes to the banner, not the modal alert")
    }

    // MARK: - Another File at the Original's Path (B265)

    /// The question about the original may be answered hours after the
    /// import. A new edition saved at the same path by then, of another size
    /// or only of a later date, isn't what the library has, and Move to Trash
    /// took it. It stays now, and the banner says why, with no Retry, which
    /// could never succeed. A file nobody touched goes, as before.
    func testAFileSavedOverTheOriginalSinceItsImportStays() throws {
        let center = cleanSharedFailureCenter()
        useAfterImportingBehavior(.askEachTime)
        let library = makeIntegrationLibraryFolder("Changed Original")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        /// What happens to the file before the answer, and whether the file is kept then.
        let changes: [(name: String, change: (URL) throws -> Void, isKept: Bool)] = [
            ("Another size", { try Data("Low water at seven, not at six.".utf8).write(to: $0) }, true),
            ("Same size", { url in
                try Data("Low water at ten. Same size".utf8).write(to: url)
                try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
            }, true),
            ("Untouched", { _ in }, false),
        ]
        for (name, change, isKept) in changes {
            center.reset()
            let original = try makeSandboxDirectory("ChangedOriginal").appendingPathComponent("\(name).txt")
            // The name in the text makes each a book of its own, not a duplicate of the one before.
            try Data("Low water at six. \(name)".utf8).write(to: original)
            model.importSingleFileAsync(from: original, toFolder: library.path)
            waitForQueuedImports(in: model)
            XCTAssertEqual(model.importDecisions.current?.originalFile?.url, original, name)

            try change(original)
            let changed = try Data(contentsOf: original)
            withTrashPreference(movesToTrash: false) {
                XCTAssertTrue(model.answerCurrentImportDecision(.deleteOriginal).succeeded, name)
            }

            XCTAssertEqual(try? Data(contentsOf: original), isKept ? changed : nil, name)
            XCTAssertTrue(model.importDecisions.isEmpty, name)
            XCTAssertEqual(
                center.outstandingFailures().map(\.sentence),
                isKept ? ["The original file “\(name).txt” could not be deleted: It changed after TextMouth began to import it."] : [],
                name
            )
            XCTAssertTrue(center.outstandingFailures().allSatisfy { $0.retry == nil }, name)
        }
    }

    /// A download can put a different file at the same path with exactly
    /// the old size and date. The file's number changes even then. Neither
    /// a single book nor any volume of such a set may go (B265, FU122).
    func testAnotherFileWithTheOriginalsSizeAndDateStays() throws {
        let center = cleanSharedFailureCenter()
        let model = LibraryViewModel(initializeServices: false)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for isSet in [false, true] {
            center.reset()
            let folder = try makeSandboxDirectory("SameStamp")
            let first = folder.appendingPathComponent(isSet ? "Set.part1.rar" : "Notes.txt")
            let changed = isSet ? folder.appendingPathComponent("Set.part2.rar") : first
            if isSet { try Data("Part one".utf8).write(to: first) }
            try Data("Page one".utf8).write(to: changed)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: changed.path)
            let before = try XCTUnwrap(FileStamp(of: changed))
            var request = ImportRequest().importing(first)
            if isSet {
                let stamp = try XCTUnwrap(ImportRequest().importing(changed).originalStamp)
                request = request.reading(laterVolumes: [changed], stamps: [changed: stamp])
            }
            XCTAssertNotNil(request.originalStamp)
            try Data("Page two".utf8).write(to: changed, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: changed.path)
            XCTAssertEqual(FileStamp(of: changed), before)

            let deleted = CallLog<URL>()
            model.deleteOriginalFile(at: first, unchangedSince: request.originalStamp, and: request.laterOriginals) {
                deleted.record($0)
            }

            XCTAssertEqual(deleted.calls, [])
            XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(changed.path)])
            XCTAssertNil(center.outstandingFailures().first?.retry)
        }
    }

    /// The same for a ZIP archive, which its import reads in another way.
    func testAnArchiveSavedOverTheOriginalSinceItsImportStays() throws {
        let center = cleanSharedFailureCenter()
        useAfterImportingBehavior(.askEachTime)
        let archive = try makeTemporaryZip(prefix: "ChangedArchive", entries: ["Tides.txt": Data("Low water at six.".utf8)])
        addTeardownBlock { try? FileManager.default.removeItem(at: archive) }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.importZipAsync(from: archive, toFolder: makeIntegrationLibraryFolder("Changed Archive").path)
        waitForQueuedImports(in: model)
        XCTAssertEqual(model.importDecisions.current?.originalFile?.url, archive)

        try Data("the second half of a download".utf8).write(to: archive)
        withTrashPreference(movesToTrash: false) {
            model.answerCurrentImportDecision(.deleteOriginal)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path), "the new archive went")
        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(archive.path)])
    }

    /// A deletion that failed can be retried from the banner a day later. By
    /// then the path may hold another file too, which the retry leaves alone.
    func testARetryLeavesAFileSavedOverTheOriginalAlone() throws {
        let center = cleanSharedFailureCenter()
        let (original, unlock) = try lockedOriginal("Retried Edition.epub")
        let model = LibraryViewModel(initializeServices: false)
        let imported = try XCTUnwrap(ImportRequest().importing(original).originalStamp)
        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: original, unchangedSince: imported)
        }
        XCTAssertNotNil(center.outstandingFailures().first?.retry, "a deletion that failed can be tried again")

        unlock()
        try Data("the second edition".utf8).write(to: original)
        withTrashPreference(movesToTrash: false) {
            center.retry(.originalFileCleanup)
        }

        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "the second edition")
        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(original.path)])
        XCTAssertNil(center.outstandingFailures().first?.retry)
    }

    /// In a folder that can't be looked into, as on a share that lost its
    /// connection, nothing tells whether the file is still the one imported.
    /// It stays, the banner says why, and Retry deletes it once it can be
    /// looked at. An import that begins while it can't be marks it as one to
    /// keep, since no later look could say what was read.
    func testAnOriginalThatCannotBeExaminedStays() throws {
        let center = cleanSharedFailureCenter()
        let folder = try makeSandboxDirectory("UnseenOriginal")
        let original = try writeOriginal(named: "Unseen.epub", in: folder)
        let request = ImportRequest().importing(original)
        XCTAssertTrue(request.appliesAfterImportingBehavior)
        XCTAssertTrue(ImportRequest().importing(folder).appliesAfterImportingBehavior, "a folder is kept in its own way")
        let model = LibraryViewModel(initializeServices: false)
        let deleted = CallLog<URL>()
        XCTAssertEqual(chmod(folder.path, 0), 0)
        addTeardownBlock { _ = chmod(folder.path, 0o755) }

        XCTAssertFalse(ImportRequest().importing(original).appliesAfterImportingBehavior)
        model.deleteOriginalFile(at: original, unchangedSince: request.originalStamp) { deleted.record($0) }
        XCTAssertEqual(deleted.calls, [])
        let failure = try XCTUnwrap(center.outstandingFailures().first)
        XCTAssertNotNil(failure.retry)
        XCTAssertFalse(failure.sentence.contains("It changed after"), failure.sentence)

        XCTAssertEqual(chmod(folder.path, 0o755), 0)
        center.retry(.originalFileCleanup)
        XCTAssertEqual(deleted.calls, [original])
        XCTAssertTrue(center.outstandingFailures().isEmpty)
    }

    // MARK: - A Set of Volumes

    /// The volumes a book was read from go together or not at all (FU122): a
    /// later volume saved over since it was read keeps the whole set, and so
    /// does one that may not be deleted, which Retry takes once it may be. Only
    /// the volume that stops the set now is reported, or the banner would count
    /// one that no longer does.
    func testAVolumeThatCannotGoKeepsItsWholeSet() throws {
        let center = cleanSharedFailureCenter()
        let folder = try makeSandboxDirectory("VolumeSet")
        let first = try writeOriginal(named: "Set.part1.rar", in: folder)
        let second = try writeOriginal(named: "Set.part2.rar", in: folder)
        let model = LibraryViewModel(initializeServices: false)
        let firstStamp = try XCTUnwrap(OriginalFileStamp(of: first))
        let secondStamp = try XCTUnwrap(OriginalFileStamp(of: second))
        let deleted = CallLog<String>()
        /// Deletes the set, recording what would have gone.
        func delete() {
            model.deleteOriginalFile(at: first, unchangedSince: firstStamp, and: [(second, secondStamp)]) {
                deleted.record($0.lastPathComponent)
            }
        }

        /// Locks the file at `url`, as Finder does, or unlocks it.
        func lock(_ url: URL, _ isLocked: Bool) throws {
            try FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: url.path)
        }
        addTeardownBlock {
            for url in [first, second] { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        }

        try lock(second, true)
        delete()
        XCTAssertEqual(deleted.calls, [], "a locked volume keeps the first")
        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(second.path)])

        try lock(second, false)
        try lock(first, true)
        center.retry(.originalFileCleanup)
        XCTAssertEqual(deleted.calls, [], "a locked first volume keeps the second")
        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(first.path)])

        try lock(first, false)
        center.retry(.originalFileCleanup)
        XCTAssertEqual(deleted.calls, ["Set.part1.rar", "Set.part2.rar"])
        XCTAssertTrue(center.outstandingFailures().isEmpty)

        try Data("another file under the second volume's name".utf8).write(to: second)
        delete()
        XCTAssertEqual(deleted.calls.count, 2, "a changed volume keeps the first")
        XCTAssertEqual(center.outstandingFailures().map(\.key), [.originalFile(second.path)])
        XCTAssertNil(center.outstandingFailures().first?.retry)
    }

    /// A volume renamed or moved between the question and the answer keeps the
    /// others where they are: without it they are no archive any more (FU122).
    /// The report says that they stay, and Retry removes the set once the
    /// volume is back. A set that is gone altogether leaves nothing to report.
    func testAVolumeRenamedSinceTheImportKeepsTheOthers() throws {
        let center = cleanSharedFailureCenter()
        let folder = try makeSandboxDirectory("RenamedVolume")
        let volumes = try ["Set.part1.rar", "Set.part2.rar", "Set.part3.rar"].map { try writeOriginal(named: $0, in: folder) }
        let first = try XCTUnwrap(volumes.first)
        let second = try XCTUnwrap(volumes.dropFirst().first)
        let later = try volumes.dropFirst().map { (url: $0, stamp: Optional(try XCTUnwrap(OriginalFileStamp(of: $0)))) }
        let model = LibraryViewModel(initializeServices: false)
        let renamed = folder.appendingPathComponent("Kept.part2.rar")
        try FileManager.default.moveItem(at: second, to: renamed)

        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: first, unchangedSince: OriginalFileStamp(of: first), and: later)
        }
        XCTAssertEqual(try names(in: folder), ["Kept.part2.rar", "Set.part1.rar", "Set.part3.rar"])
        XCTAssertEqual(center.outstandingFailures().map(\.sentence), ["""
            The original file “Set.part2.rar” could not be deleted: It is no longer where it was when TextMouth imported it. \
            The book's other original files stay too.
            """])

        try FileManager.default.moveItem(at: renamed, to: second)
        withTrashPreference(movesToTrash: false) { center.retry(.originalFileCleanup) }
        XCTAssertEqual(try names(in: folder), [])
        XCTAssertTrue(center.outstandingFailures().isEmpty)

        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: first, unchangedSince: nil, and: later)
        }
        XCTAssertTrue(center.outstandingFailures().isEmpty, "nothing is left to remove")
    }

    /// A volume that is refused only once those before it have gone is
    /// reported alone, and Retry goes on from there: the ones TextMouth itself
    /// removed aren't taken for ones the user moved away.
    func testARetryGoesOnAfterAVolumeRefusedMidway() throws {
        let center = cleanSharedFailureCenter()
        let folder = try makeSandboxDirectory("RefusedMidway")
        let volumes = try ["Set.part1.rar", "Set.part2.rar", "Set.part3.rar"].map { try writeOriginal(named: $0, in: folder) }
        let model = LibraryViewModel(initializeServices: false)
        let asked = CallLog<String>()

        model.deleteOriginalFile(at: volumes[0], and: volumes.dropFirst().map { ($0, nil) }) { volume in
            asked.record(volume.lastPathComponent)
            // The system refuses the second volume the first time only.
            if asked.calls == ["Set.part1.rar", "Set.part2.rar"] { throw WriteRefused() }
            try FileManager.default.removeItem(at: volume)
        }
        XCTAssertEqual(try names(in: folder), ["Set.part2.rar", "Set.part3.rar"])
        let failure = try XCTUnwrap(center.outstandingFailures().first)
        XCTAssertEqual(failure.path, volumes[1].path)
        XCTAssertTrue(failure.sentence.hasSuffix("The volume is read-only."), "the first is gone: \(failure.sentence)")

        center.retry(.originalFileCleanup)
        XCTAssertEqual(asked.calls, ["Set.part1.rar", "Set.part2.rar", "Set.part2.rar", "Set.part3.rar"])
        XCTAssertEqual(try names(in: folder), [])
        XCTAssertTrue(center.outstandingFailures().isEmpty)
    }

    /// The question about a set names every file it would remove. A long set
    /// names the first five and counts the others: VoiceOver would read
    /// dozens of names before the listener learned what happens to them.
    func testTheQuestionAboutASetNamesItsVolumes() {
        /// The question about a set of `count` volumes.
        func question(volumes count: Int) -> OriginalFileDeletionWording {
            let names = (1...count).map { "Set.part\($0).rar" }
            return OriginalFileDeletionWording(movesToTrash: false, fileName: names[0], otherFileNames: Array(names.dropFirst()))
        }
        XCTAssertEqual(question(volumes: 3).confirmationTitle, "Delete Original Files Permanently?")
        XCTAssertEqual(question(volumes: 3).confirmationMessage, """
            The book was imported. Delete the original files “Set.part1.rar”, “Set.part2.rar”, and “Set.part3.rar” \
            permanently? They cannot be recovered.
            """)
        XCTAssertEqual(question(volumes: 60).confirmationMessage, """
            The book was imported. Delete the original files “Set.part1.rar”, “Set.part2.rar”, “Set.part3.rar”, \
            “Set.part4.rar”, “Set.part5.rar”, and 55 more permanently? They cannot be recovered.
            """)
    }

    // MARK: - The Trash

    /// With the Trash preference on, the original goes through the Trash
    /// path of the app's deletion helper, never the permanent one.
    func testWithTheTrashOnTheOriginalGoesToTheTrash() throws {
        let center = cleanSharedFailureCenter()
        let original = try makeTestDirectory("TrashedOriginal").appendingPathComponent("Trashed Original.epub")
        try Data("original".utf8).write(to: original)
        let trashed = CallLog<URL>()
        let removed = CallLog<URL>()
        let model = LibraryViewModel(initializeServices: false)

        withTrashPreference(movesToTrash: true) {
            model.deleteOriginalFile(at: original) { url in
                try FileImportService.removeItemRespectingTrashSetting(
                    at: url,
                    trashItem: { trashed.record($0) },
                    removeItem: { removed.record($0) }
                )
            }
        }

        XCTAssertEqual(trashed.calls, [original])
        XCTAssertEqual(removed.calls, [])
        XCTAssertTrue(center.outstandingFailures().isEmpty)
    }

    /// A move to the Trash that fails is reported in the words of the
    /// Trash, which is where the file was going.
    func testAFailedMoveToTheTrashSaysSo() {
        let center = cleanSharedFailureCenter()
        let original = URL(fileURLWithPath: "/nonexistent/Trash Refused.epub")
        let model = LibraryViewModel(initializeServices: false)

        withTrashPreference(movesToTrash: true) {
            model.deleteOriginalFile(at: original) { _ in throw WriteRefused() }
        }

        XCTAssertEqual(
            center.outstandingFailures().first?.sentence,
            "The original file “Trash Refused.epub” could not be moved to the Trash: The volume is read-only."
        )
    }

    /// The failure sentence says where the file was going, and names it
    /// when its name is known.
    func testTheFailureSentenceSaysWhereTheFileWasGoing() {
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: true, fileName: "Notes.epub")
                .failureSentence(reason: "The disk is full."),
            "The original file “Notes.epub” could not be moved to the Trash: The disk is full."
        )
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: false).failureSentence(reason: "The disk is full."),
            "The original file could not be deleted: The disk is full."
        )
    }

    // MARK: - The Confirmation and Storage Settings

    /// The Delete Original File confirmation says where the file goes, in
    /// both modes: its title, its button, and its message, which names the
    /// file when it can.
    func testTheConfirmationSaysWhereTheFileGoes() {
        let trash = OriginalFileDeletionWording(movesToTrash: true, fileName: "Notes.epub")
        XCTAssertEqual(trash.confirmationTitle, "Move Original File to Trash?")
        XCTAssertEqual(trash.buttonTitle, "Move to Trash")
        XCTAssertEqual(
            trash.confirmationMessage,
            "The book was imported. Move the original file “Notes.epub” to the Trash? "
                + "You can recover it from the Trash until the Trash is emptied."
        )

        let permanent = OriginalFileDeletionWording(movesToTrash: false, fileName: "Notes.epub")
        XCTAssertEqual(permanent.confirmationTitle, "Delete Original File Permanently?")
        XCTAssertEqual(permanent.buttonTitle, "Delete Permanently")
        XCTAssertEqual(
            permanent.confirmationMessage,
            "The book was imported. Delete the original file “Notes.epub” permanently? "
                + "It cannot be recovered."
        )
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: false).confirmationMessage,
            "The book was imported. Delete the original file permanently? It cannot be recovered."
        )
    }

    /// Storage settings explain the import preference in the words of the
    /// Trash toggle beside it.
    func testStorageSettingsExplainTheImportPreferenceInTheWordsOfTheTrash() {
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: true).automaticDeletionExplanation,
            "The original file will be moved to the Trash after a successful import."
        )
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: false).automaticDeletionExplanation,
            "The original file will be permanently deleted after a successful import."
        )
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: true).askingExplanation,
            "You will be asked whether to move the original file to the Trash after each import."
        )
        XCTAssertEqual(
            OriginalFileDeletionWording(movesToTrash: false).askingExplanation,
            "You will be asked whether to delete the original file permanently after each import."
        )
    }

    /// The library's confirmation follows the Trash preference in force,
    /// which the deletion reads too, and names the file it asks about.
    func testTheLibrarysConfirmationFollowsThePreferenceAndNamesTheFile() {
        let model = LibraryViewModel(initializeServices: false)
        let original = ImportDecision.OriginalFile(url: URL(fileURLWithPath: "/Downloads/Atlas.epub"), bookID: nil)
        model.ask(ImportDecision(kind: .originalFile(original), request: ImportRequest()))

        withTrashPreference(movesToTrash: true) {
            XCTAssertEqual(
                model.currentImportDecisionWording?.originalFile,
                OriginalFileDeletionWording(movesToTrash: true, fileName: "Atlas.epub")
            )
        }
        withTrashPreference(movesToTrash: false) {
            XCTAssertEqual(model.currentImportDecisionWording?.originalFile?.buttonTitle, "Delete Permanently")
        }
    }

    // MARK: - Folders Are Never Deleted

    /// A folder holding a file: the service removes nothing, throws nothing,
    /// and logs the folder by its name alone. Runs with the Trash off, so a
    /// missing guard would delete the test's own folder for good and never
    /// reach the user's real Trash.
    func testAFolderIsNeverDeletedAsAnOriginal() throws {
        let folder = try makeTestDirectory("KeptFolder")
        let inside = folder.appendingPathComponent("track.mp3")
        try Data("audio".utf8).write(to: inside)

        try withTrashPreference(movesToTrash: false) {
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: folder))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "the folder stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path), "its file stays")
        let lines = debugLogLines(containing: "ORIGINAL_KEPT: \(folder.lastPathComponent): ")
        XCTAssertEqual(lines.count, 1, "one event line")
        XCTAssertTrue(
            lines.first?.hasSuffix("is a folder, which an import never deletes") ?? false,
            "\(lines)"
        )
        XCTAssertEqual(debugLogLines(containing: folder.path), [], "the folder is named, never its path")
    }

    /// A symbolic link to a folder counts as the folder: both survive.
    func testASymbolicLinkToAFolderIsNeverDeletedAsAnOriginal() throws {
        let directory = try makeTestDirectory("KeptLinkParent")
        let target = directory.appendingPathComponent("Target Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let inside = target.appendingPathComponent("page.html")
        try Data("page".utf8).write(to: inside)
        let link = directory.appendingPathComponent("Link To Folder")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        try withTrashPreference(movesToTrash: false) {
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: link))
        }

        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "the link stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path), "the folder and its file stay")
    }

    /// Controls: a plain file is still removed, and a path that is already
    /// gone counts as removed without a throw. The file lies outside the
    /// data directory, as a real original does: one inside it is kept.
    func testAFileIsStillRemovedAndAMissingPathDoesNotThrow() throws {
        let directory = try makeSandboxDirectory("ControlOriginals")
        let file = directory.appendingPathComponent("Plain.epub")
        try Data("original".utf8).write(to: file)

        try withTrashPreference(movesToTrash: false) {
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: file))
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: directory.appendingPathComponent("Gone.epub")))
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the file is removed")
    }

    /// Through the model, with the default deletion: the folder stays and
    /// no failure banner is recorded, since nothing failed.
    func testTheModelLeavesAFolderAloneAndRecordsNoFailure() throws {
        let center = cleanSharedFailureCenter()
        let folder = try makeTestDirectory("ModelKeptFolder")
        try Data("daisy".utf8).write(to: folder.appendingPathComponent("ncc.html"))
        let model = LibraryViewModel(initializeServices: false)

        withTrashPreference(movesToTrash: false) {
            model.deleteOriginalFile(at: folder)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(center.outstandingFailures().isEmpty)
    }

    // MARK: - What Lies Inside a Book or the Data Directory Is Never Deleted

    /// A file inside a book package, as a track or a book's own file is when
    /// opened from inside another book's package in Finder (Show Package
    /// Contents): the service removes nothing, throws nothing, and logs the
    /// file by its name alone, once. The package lies outside the data
    /// directory, so the package alone keeps the file. Runs with the Trash
    /// off, so a missing guard would delete the test's own file for good
    /// and never reach the user's real Trash.
    func testAFileInsideABookPackageIsNeverDeletedAsAnOriginal() throws {
        let package = try makeSandboxDirectory("KeptPackageFile")
            .appendingPathComponent("Harbor Lectures.tmb", isDirectory: true)
        let track = try writeOriginal(
            named: "03 Breakwaters \(UUID().uuidString).mp3",
            in: package.appendingPathComponent("audio", isDirectory: true)
        )

        try withTrashPreference(movesToTrash: false) {
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: track))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: track.path), "the file stays in its package")
        assertKeptOnce(track, because: "is inside a book package, whose files an import never deletes")
    }

    /// A file inside the data directory, which holds the library: kept, with
    /// one line saying why. The test's folder is one of the data
    /// directory's own (`makeTestDirectory`), outside any package.
    func testAFileInsideTheDataDirectoryIsNeverDeletedAsAnOriginal() throws {
        let file = try writeOriginal(
            named: "Tide Tables \(UUID().uuidString).txt",
            in: try makeTestDirectory("KeptDataFile")
        )

        try withTrashPreference(movesToTrash: false) {
            XCTAssertNoThrow(try FileImportService.deleteOriginalFile(at: file))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the file stays in the data directory")
        assertKeptOnce(file, because: "is inside the data directory, whose files an import never deletes")
    }

    /// Where an original lies is read folder by folder, with symbolic links
    /// resolved on both sides: a file in Library2, beside a data directory
    /// named Library, is not inside it and may be deleted, while a file in
    /// Library is inside it, whether the file or the data directory is
    /// reached through a symbolic link.
    func testOnlyWhatReallyLiesInsideTheDataDirectoryIsKept() throws {
        let parent = try makeSandboxDirectory("DataDirectoryNeighbors")
        let library = parent.appendingPathComponent("Library", isDirectory: true)
        let inside = try writeOriginal(named: "notes.txt", in: library)
        let beside = try writeOriginal(named: "notes.txt", in: parent.appendingPathComponent("Library2", isDirectory: true))
        let link = parent.appendingPathComponent("Library Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: library)
        let kept = "is inside the data directory, whose files an import never deletes"

        XCTAssertNil(FileImportService.reasonToKeepOriginal(at: beside, dataDirectory: library))
        XCTAssertEqual(FileImportService.reasonToKeepOriginal(at: inside, dataDirectory: library), kept)
        XCTAssertEqual(FileImportService.reasonToKeepOriginal(at: inside, dataDirectory: link), kept)
        XCTAssertEqual(
            FileImportService.reasonToKeepOriginal(at: link.appendingPathComponent("notes.txt"), dataDirectory: library),
            kept
        )
    }

    // MARK: - Helpers

    /// Writes a small file named `name` into `folder`, making the folder
    /// first, and returns the file.
    private func writeOriginal(named name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data("original".utf8).write(to: file)
        return file
    }

    /// The names of what lies in `folder`, in order.
    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Asserts that the debug log holds exactly one line keeping `original`,
    /// naming it by its name, never its path, and saying `reason`.
    private func assertKeptOnce(
        _ original: URL,
        because reason: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let lines = debugLogLines(containing: "ORIGINAL_KEPT: \(original.lastPathComponent): ")
        XCTAssertEqual(lines.count, 1, "one event line: \(lines)", file: file, line: line)
        XCTAssertTrue(lines.first?.hasSuffix(reason) ?? false, "\(lines)", file: file, line: line)
        XCTAssertEqual(debugLogLines(containing: original.path), [], "the file is named, never its path", file: file, line: line)
    }

    /// A file named `name` in a folder of the test's own made read-only, so
    /// the file cannot be deleted until the returned function gives back
    /// write permission. The folder lies outside the data directory, as a
    /// real original does: one inside it is kept, never deleted.
    /// (`makeReadOnly` gives back the permission before the folder is
    /// removed: teardown blocks run last registered first.)
    private func lockedOriginal(_ name: String) throws -> (URL, @Sendable () -> Void) {
        let directory = try makeSandboxDirectory("LockedOriginal")
        let original = directory.appendingPathComponent(name)
        try Data("original".utf8).write(to: original)
        return (original, makeReadOnly(directory))
    }
}
