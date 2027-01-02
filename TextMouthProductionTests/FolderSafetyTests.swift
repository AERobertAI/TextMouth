import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Exercise folder edits against both the model and real temporary storage.
@MainActor
final class FolderSafetyTests: XCTestCase {
    /// Old library indexes can predate folder-name validation. A destructive
    /// command must reject their root/traversal paths even when no books match.
    /// The model starts no services, so the alert can only be the refusal's
    /// own: a full startup's could be the legacy migration's.
    func testDeletionRejectsUnsafeLegacyFolderPaths() throws {
        XCTAssertTrue(TextMouthPaths.root.path.contains("TextMouthTests-"))
        try TextMouthPaths.ensureDirectoryStructure()
        let sentinel = TextMouthPaths.libraryDir.appendingPathComponent("Retain-\(UUID().uuidString).txt")
        try Data("Retain library".utf8).write(to: sentinel)
        defer { try? FileManager.default.removeItem(at: sentinel) }
        for name in ["", ".", ".."] {
            let folder = BookFolder(name: name)
            let viewModel = LibraryViewModel(initializeServices: false)
            viewModel.library = Library(folders: [folder])

            viewModel.removeFolderAndEverything(folder)

            XCTAssertTrue(viewModel.showError, name)
            XCTAssertEqual(
                viewModel.errorMessage,
                "Could not remove folder: its library path is invalid or has changed.",
                name
            )
            XCTAssertEqual(viewModel.library.folders.map(\.id), [folder.id])
            XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "Retain library")
        }
    }

    /// Special components must never become a user-created library folder.
    func testCreationRejectsTraversalAndReservedNames() {
        for name in [".", "..", "  ..  ", "", "\0", "Book.TMB", "__recent__"] {
            var library = Library()
            XCTAssertNil(library.createFolder(name: name), name)
            XCTAssertTrue(library.folders.isEmpty, name)
        }
    }

    /// Preserve the established slash-to-hyphen behavior for ordinary titles.
    func testCreationNormalizesNamesAndRejectsUnsafeParents() {
        var library = Library()
        XCTAssertEqual(library.createFolder(name: "  Essays/Reports  ")?.name, "Essays-Reports")
        XCTAssertNil(library.createFolder(name: "Child", parentPath: "../Outside"))
        XCTAssertNil(library.createFolder(name: "Child", parentPath: "/Absolute"))
    }

    /// New names are stored in NFC with the user's casing, while decomposed
    /// names saved by older versions remain valid library paths.
    func testFolderNamesAreStoredComposedAndLegacyDecomposedPathsStayValid() throws {
        let decomposed = "Cafe\u{301} Notes"
        let composed = "Caf\u{E9} Notes"

        let normalized = try XCTUnwrap(BookFolder.normalizedName("  \(decomposed)  "))
        XCTAssertTrue(normalized.unicodeScalars.elementsEqual(composed.unicodeScalars))
        XCTAssertEqual(BookFolder.normalizedName("MiXeD Case"), "MiXeD Case")
        XCTAssertTrue(BookFolder.isValidLibraryPath("Work/\(decomposed)"))

        var library = Library()
        let folder = try XCTUnwrap(library.createFolder(name: decomposed))
        XCTAssertTrue(folder.name.unicodeScalars.elementsEqual(composed.unicodeScalars))
    }

    /// Reject a rename or move before any book or descendant paths change.
    func testRenameAndMoveRejectTraversal() throws {
        var library = Library()
        let folder = try XCTUnwrap(library.createFolder(name: "Original"))
        XCTAssertFalse(library.renameFolder(id: folder.id, to: ".."))
        XCTAssertFalse(library.moveFolder(id: folder.id, toParentPath: "../Outside"))
        XCTAssertEqual(library.folders.first?.fullPath, "Original")
    }

    /// A colliding file makes directory creation fail without leaving a row,
    /// and the alert gives the file system's own reason. The model starts no
    /// services, so the alert can only be this failure's.
    func testFailedDirectoryCreationDoesNotPublishFolder() throws {
        let name = "FolderCollision-\(UUID().uuidString)"
        let url = TextMouthPaths.libraryDir.appendingPathComponent(name)
        try TextMouthPaths.ensureDirectoryStructure()
        try Data("keep".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        // The reason the file system gives for a folder where the file is.
        var reason = ""
        XCTAssertThrowsError(try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)) {
            reason = $0.localizedDescription
        }
        let viewModel = LibraryViewModel(initializeServices: false)
        viewModel.library = Library()

        viewModel.createFolder(name: name, parentPath: "")

        XCTAssertTrue(viewModel.library.folders.isEmpty)
        XCTAssertTrue(viewModel.showError)
        XCTAssertEqual(viewModel.errorMessage, "Could not create folder: \(reason)")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "keep")
    }

    /// The destination chosen in either sheet has disappeared from the
    /// index during sync. Even its directory on disk cannot stand in for it.
    func testNewAndMovedFoldersRefuseAParentTakenAwaySinceTheChoice() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        let parent = BookFolder(name: "Removed-\(UUID().uuidString)")
        let source = BookFolder(name: "Source-\(UUID().uuidString)")
        let target = TextMouthPaths.libraryDir.appendingPathComponent(parent.fullPath)
        let original = TextMouthPaths.libraryDir.appendingPathComponent(source.fullPath)
        defer { removeLibraryFolders([parent.fullPath, source.fullPath]) }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        model.library = Library(folders: [parent, source])
        let choice = parent.fullPath
        model.library.folders.removeAll { $0.id == parent.id }

        let expected = OperationOutcome.failure(MoveToLibraryError.folderMissing.localizedDescription)
        XCTAssertEqual(model.createFolderReturningOutcome(name: "New", parentPath: choice), expected)
        let moved = await model.moveFolderReturningOutcome(source, toParent: choice)
        XCTAssertEqual(moved, expected)
        XCTAssertEqual(model.library.folders, [source])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    /// Renaming a tree must create empty descendants as well as book packages.
    func testRenamingEmptyFolderTreeCreatesDestinationDirectories() async throws {
        let name = "EmptyTree-\(UUID().uuidString)"
        let renamed = name + "-Renamed"
        let viewModel = LibraryViewModel()
        viewModel.library = Library()
        viewModel.createFolder(name: name, parentPath: "")
        viewModel.createFolder(name: "Child", parentPath: name)
        defer {
            for path in [name, renamed] {
                try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(path))
            }
        }
        let folder = try XCTUnwrap(viewModel.library.folders.first { $0.name == name })

        await viewModel.renameFolder(folder, to: renamed).value

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: TextMouthPaths.libraryDir.appendingPathComponent(renamed + "/Child").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: TextMouthPaths.libraryDir.appendingPathComponent(name).path
        ))
    }

    // MARK: - Equivalent Folder Names

    /// Both volume policies, so every rule runs whichever way the test
    /// machine's own volume behaves.
    private let bothPolicies: [FolderPathEquivalence] = [.caseInsensitive, .caseSensitive]

    /// A book record for model-only tests; nothing is written to disk.
    private func book(_ title: String, folder: String) -> Book {
        Book(title: title, format: .txt, filePath: "/tmp/\(title).txt", md5Hash: title, folderPath: folder)
    }

    /// The conflict a folder edit threw, or nil when the edit succeeded.
    /// Closures do not infer typed throws in this language mode, so the edit
    /// is taken as an untyped throwing closure and its error cast back.
    private func conflict(
        _ edit: () throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> FolderOperationConflict? {
        do {
            try edit()
            return nil
        } catch let conflict as FolderOperationConflict {
            return conflict
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
            return nil
        }
    }

    /// A case variant collides only where the volume ignores case, while a
    /// normalization variant collides on every volume. Refusals name the
    /// folder that already exists.
    func testCreationRejectsEquivalentNamesUnderEachVolumePolicy() {
        for rule in bothPolicies {
            var library = Library()
            XCTAssertNil(conflict { _ = try library.createFolderThrowing(name: "Reports", equivalence: rule) })
            XCTAssertNil(conflict { _ = try library.createFolderThrowing(name: "Caf\u{E9}", equivalence: rule) })

            XCTAssertEqual(
                conflict { _ = try library.createFolderThrowing(name: "Cafe\u{301}", equivalence: rule) },
                .nameInUse(proposedPath: "Caf\u{E9}", existingPath: "Caf\u{E9}")
            )
            let caseVariant = conflict {
                _ = try library.createFolderThrowing(name: "reports", equivalence: rule)
            }
            if rule.isCaseSensitive {
                XCTAssertNil(caseVariant)
                XCTAssertEqual(library.folders.map(\.fullPath), ["Reports", "Caf\u{E9}", "reports"])
            } else {
                XCTAssertEqual(caseVariant, .nameInUse(proposedPath: "reports", existingPath: "Reports"))
                XCTAssertEqual(library.folders.map(\.fullPath), ["Reports", "Caf\u{E9}"])
            }
        }
    }

    /// A parent typed in another spelling files the new folder under the
    /// stored spelling where the volume ignores case, so it lists there.
    func testCreationAdoptsTheStoredSpellingOfAnEquivalentParent() throws {
        var insensitive = Library()
        try insensitive.createFolderThrowing(name: "Reports", equivalence: .caseInsensitive)
        let child = try insensitive.createFolderThrowing(
            name: "Q1", parentPath: "REPORTS", equivalence: .caseInsensitive
        )
        XCTAssertEqual(child.parentPath, "Reports")
        XCTAssertEqual(insensitive.subfolders(of: "Reports").map(\.name), ["Q1"])

        var sensitive = Library()
        try sensitive.createFolderThrowing(name: "Reports", equivalence: .caseSensitive)
        let separate = try sensitive.createFolderThrowing(
            name: "Q1", parentPath: "REPORTS", equivalence: .caseSensitive
        )
        XCTAssertEqual(separate.parentPath, "REPORTS")
    }

    /// Changing only a folder's capitalization renames that same folder under
    /// either policy, carrying its books, subfolders, and sort setting. A
    /// sibling with an equivalent name blocks a rename only where the volume
    /// ignores case.
    func testRenameAllowsCaseOnlyChangeAndRejectsEquivalentSiblings() throws {
        for rule in bothPolicies {
            var library = Library()
            let reports = try library.createFolderThrowing(name: "reports", equivalence: rule)
            try library.createFolderThrowing(name: "Q1", parentPath: "reports", equivalence: rule)
            let archive = try library.createFolderThrowing(name: "Archive", equivalence: rule)
            library.addBook(book("Budget", folder: "reports/Q1"))
            library.setSortSetting(FolderSortSetting(sortField: .author, sortAscending: false), for: "reports")

            XCTAssertNil(conflict {
                try library.renameFolderThrowing(id: reports.id, to: "Reports", equivalence: rule)
            })
            XCTAssertEqual(library.folders.map(\.fullPath), ["Reports", "Reports/Q1", "Archive"])
            XCTAssertEqual(library.books.first?.folderPath, "Reports/Q1")
            XCTAssertEqual(library.sortSetting(for: "Reports").sortField, .author)
            XCTAssertEqual(
                conflict { try library.renameFolderThrowing(id: reports.id, to: "Reports", equivalence: rule) },
                .unchanged
            )

            let siblingRename = conflict {
                try library.renameFolderThrowing(id: archive.id, to: "REPORTS", equivalence: rule)
            }
            if rule.isCaseSensitive {
                XCTAssertNil(siblingRename)
            } else {
                XCTAssertEqual(siblingRename, .nameInUse(proposedPath: "REPORTS", existingPath: "Reports"))
                XCTAssertEqual(library.folders.first { $0.id == archive.id }?.name, "Archive")
            }
        }
    }

    /// A folder saved with a decomposed name can be renamed to the composed
    /// spelling of the same name under either policy; the stored name and the
    /// paths inside it change to the composed form.
    func testNormalizationOnlyRenameRewritesTheStoredSpelling() throws {
        for rule in bothPolicies {
            let legacy = BookFolder(name: "Cafe\u{301}")
            var library = Library(books: [book("Menu", folder: "Cafe\u{301}")], folders: [legacy])

            XCTAssertNil(conflict {
                try library.renameFolderThrowing(id: legacy.id, to: "Caf\u{E9}", equivalence: rule)
            })

            let renamed = try XCTUnwrap(library.folders.first)
            XCTAssertTrue(BookFolder.spellingsMatch(renamed.name, "Caf\u{E9}"))
            XCTAssertTrue(BookFolder.spellingsMatch(library.books[0].folderPath, "Caf\u{E9}"))
        }
    }

    /// `hasSameSpelling(as:)` compares stored Unicode scalars on strings and
    /// optional strings, distinguishing a composed accent from a decomposed one
    /// and distinguishing `nil` from an empty string (B339).
    func testHasSameSpellingComparesStoredUnicodeScalars() {
        let composed = "Caf\u{00E9}"
        let decomposed = "Cafe\u{0301}"
        XCTAssertTrue(composed.hasSameSpelling(as: composed))
        XCTAssertTrue(decomposed.hasSameSpelling(as: decomposed))
        XCTAssertFalse(composed.hasSameSpelling(as: decomposed))
        XCTAssertTrue(Optional<String>.none.hasSameSpelling(as: nil))
        XCTAssertFalse(Optional<String>.none.hasSameSpelling(as: ""))
        XCTAssertFalse(Optional(composed).hasSameSpelling(as: decomposed))
        XCTAssertTrue(Optional(composed).hasSameSpelling(as: composed))
    }

    /// `BookFolder.canRename(to:from:)` is the one rule for Mac and iPhone
    /// Rename Folder: untouched names (even an older decomposed one) stay
    /// disabled, typing the composed form enables Rename, typing a decomposed
    /// accent over an already-composed name stays disabled because
    /// `normalizedName` saves NFC, and spaces or invalid names stay disabled
    /// (B339).
    func testCanRenameAcceptsNewSpellingAndKeepsUnchangedDisabled() {
        let composed = "Caf\u{00E9}"
        let decomposed = "Cafe\u{0301}"

        XCTAssertFalse(BookFolder.canRename(to: decomposed, from: decomposed), "opening on an old decomposed name has nothing typed yet")
        XCTAssertTrue(BookFolder.canRename(to: composed, from: decomposed), "typing the composed form re-spells the old folder")
        XCTAssertFalse(BookFolder.canRename(to: composed, from: composed))
        XCTAssertFalse(BookFolder.canRename(to: decomposed, from: composed), "normalizedName saves NFC, matching the stored name")
        XCTAssertFalse(BookFolder.canRename(to: "Fiction  ", from: "Fiction"))
        XCTAssertTrue(BookFolder.canRename(to: "fiction", from: "Fiction"))
        XCTAssertFalse(BookFolder.canRename(to: "", from: "Fiction"))
        XCTAssertFalse(BookFolder.canRename(to: "Notes.tmb", from: "Fiction"))
        // The library keeps its own views' sort under this one, so no folder may have it. "All Books" is free.
        XCTAssertFalse(BookFolder.canRename(to: "__allItems__", from: "Fiction"))
        XCTAssertTrue(BookFolder.canRename(to: "All Books", from: "Fiction"))
    }

    /// Moving beside an equivalent name is refused only where the volume
    /// ignores case, and a refused move changes nothing.
    func testMoveRejectsEquivalentNamesAtTheDestinationOnlyWhereCaseIsIgnored() throws {
        for rule in bothPolicies {
            var library = Library()
            try library.createFolderThrowing(name: "Inbox", equivalence: rule)
            let reports = try library.createFolderThrowing(name: "Reports", parentPath: "Inbox", equivalence: rule)
            try library.createFolderThrowing(name: "Archive", equivalence: rule)
            try library.createFolderThrowing(name: "reports", parentPath: "Archive", equivalence: rule)
            library.addBook(book("Budget", folder: "Inbox/Reports"))

            let move = conflict {
                try library.moveFolderThrowing(id: reports.id, toParentPath: "Archive", equivalence: rule)
            }

            if rule.isCaseSensitive {
                XCTAssertNil(move)
                XCTAssertEqual(library.books[0].folderPath, "Archive/Reports")
            } else {
                XCTAssertEqual(move, .nameInUse(proposedPath: "Archive/Reports", existingPath: "Archive/reports"))
                XCTAssertEqual(library.folders.first { $0.id == reports.id }?.fullPath, "Inbox/Reports")
                XCTAssertEqual(library.books[0].folderPath, "Inbox/Reports")
            }
        }
    }

    /// On a case-insensitive volume a destination typed in another spelling
    /// resolves to the stored folder: it is filed under that spelling, is
    /// recognized as the folder's own subtree, or as its current parent.
    func testMoveResolvesDestinationSpellingOnCaseInsensitiveVolumes() throws {
        var library = Library()
        let work = try library.createFolderThrowing(name: "Work", equivalence: .caseInsensitive)
        let quarter = try library.createFolderThrowing(name: "Q1", parentPath: "Work", equivalence: .caseInsensitive)
        let notes = try library.createFolderThrowing(name: "Notes", equivalence: .caseInsensitive)

        XCTAssertEqual(
            conflict { try library.moveFolderThrowing(id: work.id, toParentPath: "WORK/q1", equivalence: .caseInsensitive) },
            .destinationInsideFolder(folderPath: "Work", destinationPath: "Work/Q1")
        )
        XCTAssertEqual(
            conflict { try library.moveFolderThrowing(id: quarter.id, toParentPath: "work", equivalence: .caseInsensitive) },
            .unchanged
        )
        XCTAssertNil(conflict {
            try library.moveFolderThrowing(id: notes.id, toParentPath: "wOrK/q1", equivalence: .caseInsensitive)
        })
        XCTAssertEqual(library.folders.first { $0.id == notes.id }?.parentPath, "Work/Q1")
        XCTAssertEqual(library.subfolders(of: "Work/Q1").map(\.name), ["Notes"])
    }

    /// A folder renamed or moved shortly before a quit that library.json missed is the same one at the next launch, which
    /// finds its books elsewhere: all is as if that had been saved. After several such edits no folder is there twice or
    /// gone, and no book moves (B381).
    func testAFolderWhoseBooksAreFoundElsewhereIsFollowed() throws {
        for seed in 1...400 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var saved = Library()
            for name in ["Atlas", "Boats", "Cliffs", "Docks", "Estuary", "Fog"] {
                let parents = [""] + saved.folders.filter { $0.depth < BookFolder.maxDepth }.map(\.fullPath)
                _ = saved.createFolder(name: name, parentPath: parents.randomElement(using: &random) ?? "")
            }
            for path in [""] + saved.folders.map(\.fullPath) {
                saved.setSortSetting(FolderSortSetting(sortField: .title, sortAscending: .random(using: &random)), for: path)
                for number in 0..<Int.random(in: 0...2, using: &random) {
                    saved.books.append(Book(title: "\(path) \(number)", format: .txt, filePath: "", md5Hash: "", folderPath: path))
                }
            }
            var edited = saved
            let edits = Int.random(in: 1...3, using: &random)
            for edit in 1...edits {
                let folder = try XCTUnwrap(edited.folders.randomElement(using: &random))
                if Bool.random(using: &random) {
                    edited.renameFolder(id: folder.id, to: "Renamed \(edit)")
                } else {
                    let parents = [""] + edited.folders.map(\.fullPath)
                    edited.moveFolder(id: folder.id, toParentPath: parents.randomElement(using: &random) ?? "")
                }
            }

            var found = saved, moves: [String: Set<String>] = [:]
            for (before, after) in zip(saved.books, edited.books) where before.folderPath != after.folderPath {
                moves[before.folderPath, default: []].insert(after.folderPath)
            }
            found.books = edited.books
            found.followBooks(moves)

            XCTAssertEqual(found.books, edited.books, "seed \(seed)")
            XCTAssertEqual(found.folders.map(\.id), saved.folders.map(\.id), "seed \(seed)")
            XCTAssertEqual(Set(found.folders.map(\.fullPath)).count, saved.folders.count, "seed \(seed)")
            guard edits == 1 else { continue }
            let expected = moves.isEmpty ? saved : edited
            XCTAssertEqual(found.folders, expected.folders, "seed \(seed)")
            XCTAssertEqual(found.folderSortSettings, expected.folderSortSettings, "seed \(seed)")
        }
    }

    /// Two books moved out of a folder separately cannot give either new
    /// shelf its ID, options or empty children, whatever saved last (B381).
    func testFollowingBooksThatWentSeparateWaysLeavesTheirFolderAlone() throws {
        for seed in 1...80 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var saved = Library()
            let folder = try saved.createFolderThrowing(name: "Articles")
            _ = try saved.createFolderThrowing(name: "Notes", parentPath: folder.fullPath)
            saved.setSortSetting(FolderSortSetting(sortField: .title, sortAscending: false), for: folder.fullPath)
            for edit in 1...4 {
                let from = try XCTUnwrap(saved.folders.first { $0.id == folder.id }).fullPath
                let places = ["Group \(edit)", "Other \(edit)"].shuffled(using: &random)
                let split = Bool.random(using: &random)
                let to = Set(places.prefix(split ? 2 : 1))
                let expected = split ? from : try XCTUnwrap(to.first)
                var found = saved
                found.books = to.map { Book(title: $0, format: .txt, filePath: "", md5Hash: "", folderPath: $0) }
                found.followBooks([from: to])
                XCTAssertEqual(found.folders.map(\.fullPath), [expected, expected + "/Notes"], "seed \(seed)")
                XCTAssertEqual(found.folders.map(\.id), saved.folders.map(\.id))
                XCTAssertEqual(Set(found.books.map(\.folderPath)), to)
                XCTAssertEqual(Set(found.folderSortSettings.keys), [expected])
                if Bool.random(using: &random) { saved = found }
            }
        }
    }

    /// A parent and its children all have books. Only those that moved
    /// together have a new common parent, even when a child changed name.
    func testFollowingAChildAndItsParentAfterSeparateRenames() throws {
        var saved = Library()
        _ = try saved.createFolderThrowing(name: "Old")
        for name in ["One", "Two"] { _ = try saved.createFolderThrowing(name: name, parentPath: "Old") }
        var split = saved
        split.followBooks(["Old/One": ["First/One"], "Old/Two": ["Second/Two"]])
        XCTAssertEqual(split.folders.map(\.fullPath), ["Old", "First/One", "Second/Two"])
        var together = saved
        together.followBooks(["Old": ["First"], "Old/One": ["First/Junior"], "Old/Two": ["First/Two"]])
        XCTAssertEqual(together.folders.map(\.fullPath), ["First", "First/Junior", "First/Two"])
        XCTAssertEqual(together.folders.map(\.id), saved.folders.map(\.id))
    }

    /// Refusals read as complete sentences that name the folders involved.
    func testConflictMessagesNameTheFoldersInvolved() {
        XCTAssertEqual(
            FolderOperationConflict.nameInUse(proposedPath: "Work/reports", existingPath: "Work/Reports").message,
            "A folder named \"Reports\" already exists in \"Work\". Names that differ only in "
                + "capitalization or accent encoding refer to the same folder on this disk."
        )
        XCTAssertEqual(
            FolderOperationConflict.nameInUse(proposedPath: "Sub", existingPath: "Sub").message,
            "A folder named \"Sub\" already exists in Library Root."
        )
        XCTAssertEqual(
            FolderOperationConflict.namesCollide(
                firstPath: "Old/Reports", secondPath: "Old/reports", parentPath: "Target"
            ).message,
            "The folders \"Reports\" and \"reports\" can't both move into \"Target\": "
                + "their names mean the same folder on this disk."
        )
        XCTAssertEqual(
            FolderOperationConflict.tooDeep("A/B/C/D/E").message,
            "That would put \"A/B/C/D/E\" 5 levels deep, but folders nest at most 4 levels."
        )
        XCTAssertEqual(
            FolderOperationConflict.destinationInsideFolder(folderPath: "A", destinationPath: "A/B").message,
            "Choose a destination outside \"A\". \"A/B\" is that folder or one of its subfolders."
        )
    }

    // MARK: - Removing a Folder and Moving Its Contents

    /// Asserts that a refused edit left folders, books, and sort settings as
    /// they were in `snapshot`.
    private func assertUnchanged(
        _ library: Library,
        since snapshot: Library,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(library.folders, snapshot.folders, file: file, line: line)
        XCTAssertEqual(library.books, snapshot.books, file: file, line: line)
        XCTAssertEqual(library.folderSortSettings, snapshot.folderSortSettings, file: file, line: line)
    }

    /// A library with "Old" (holding "Sub" and "Notes", with books in "Old"
    /// and "Old/Sub" and a sort setting on "Old/Sub") and "Target" (holding
    /// `targetChild`), built under `rule`. Returns the library and "Old".
    private func removalLibrary(
        targetChild: String,
        rule: FolderPathEquivalence
    ) throws -> (library: Library, old: BookFolder) {
        var library = Library()
        let old = try library.createFolderThrowing(name: "Old", equivalence: rule)
        try library.createFolderThrowing(name: "Sub", parentPath: "Old", equivalence: rule)
        try library.createFolderThrowing(name: "Notes", parentPath: "Old", equivalence: rule)
        try library.createFolderThrowing(name: "Target", equivalence: rule)
        try library.createFolderThrowing(name: targetChild, parentPath: "Target", equivalence: rule)
        library.addBook(book("Loose", folder: "Old"))
        library.addBook(book("Filed", folder: "Old/Sub"))
        library.setSortSetting(FolderSortSetting(sortField: .author, sortAscending: false), for: "Old/Sub")
        return (library, old)
    }

    /// A subfolder whose name is already used at the destination refuses the
    /// removal under both policies when spelled identically, and where the
    /// volume ignores case when only the capitalization differs.
    func testRemovalRejectsSubfolderNamesAlreadyUsedAtTheDestination() throws {
        for rule in bothPolicies {
            let fixture = try removalLibrary(targetChild: "Notes", rule: rule)
            var library = fixture.library
            XCTAssertEqual(
                conflict {
                    try library.removeFolderThrowing(id: fixture.old.id, movingContentsTo: "Target", equivalence: rule)
                },
                .nameInUse(proposedPath: "Target/Notes", existingPath: "Target/Notes")
            )
            XCTAssertFalse(library.removeFolder(id: fixture.old.id, movingContentsTo: "Target", equivalence: rule))
            assertUnchanged(library, since: fixture.library)
        }

        for rule in bothPolicies {
            let fixture = try removalLibrary(targetChild: "sub", rule: rule)
            var library = fixture.library
            let removal = conflict {
                try library.removeFolderThrowing(id: fixture.old.id, movingContentsTo: "Target", equivalence: rule)
            }
            if rule.isCaseSensitive {
                XCTAssertNil(removal)
                XCTAssertEqual(
                    library.folders.map(\.fullPath).sorted(),
                    ["Target", "Target/Notes", "Target/Sub", "Target/sub"]
                )
            } else {
                XCTAssertEqual(removal, .nameInUse(proposedPath: "Target/Sub", existingPath: "Target/sub"))
                assertUnchanged(library, since: fixture.library)
            }
        }
    }

    /// Subfolders whose names differ only in case would collide with each
    /// other when moved together onto a case-insensitive volume.
    func testRemovalRejectsSubfoldersThatWouldCollideWithEachOther() {
        for rule in bothPolicies {
            let old = BookFolder(name: "Old")
            let original = Library(folders: [
                old,
                BookFolder(name: "Reports", parentPath: "Old"),
                BookFolder(name: "reports", parentPath: "Old"),
            ])
            var library = original

            let removal = conflict {
                try library.removeFolderThrowing(id: old.id, movingContentsTo: "", equivalence: rule)
            }

            if rule.isCaseSensitive {
                XCTAssertNil(removal)
                XCTAssertEqual(library.folders.map(\.fullPath), ["Reports", "reports"])
            } else {
                XCTAssertEqual(
                    removal,
                    .namesCollide(firstPath: "Old/Reports", secondPath: "Old/reports", parentPath: "")
                )
                assertUnchanged(library, since: original)
            }
        }
    }

    /// The destination can be neither the removed folder nor anything inside
    /// it, including a spelling the volume treats as the same folder.
    func testRemovalRejectsDestinationsInsideTheRemovedFolder() throws {
        for rule in bothPolicies {
            let fixture = try removalLibrary(targetChild: "Other", rule: rule)
            var library = fixture.library
            for destination in ["Old", "Old/Sub"] {
                XCTAssertEqual(
                    conflict {
                        try library.removeFolderThrowing(id: fixture.old.id, movingContentsTo: destination, equivalence: rule)
                    },
                    .destinationInsideFolder(folderPath: "Old", destinationPath: destination)
                )
            }
            assertUnchanged(library, since: fixture.library)
        }

        let fixture = try removalLibrary(targetChild: "Other", rule: .caseInsensitive)
        var library = fixture.library
        XCTAssertEqual(
            conflict {
                try library.removeFolderThrowing(
                    id: fixture.old.id, movingContentsTo: "OLD/sub", equivalence: .caseInsensitive
                )
            },
            .destinationInsideFolder(folderPath: "Old", destinationPath: "Old/Sub")
        )
        assertUnchanged(library, since: fixture.library)
    }

    /// Moving contents deeper must keep every relocated subfolder within
    /// `BookFolder.maxDepth`.
    func testRemovalRejectsSubtreesThatWouldExceedTheDepthLimit() throws {
        for rule in bothPolicies {
            var library = Library()
            let top = try library.createFolderThrowing(name: "A", equivalence: rule)
            try library.createFolderThrowing(name: "B", parentPath: "A", equivalence: rule)
            try library.createFolderThrowing(name: "C", parentPath: "A/B", equivalence: rule)
            try library.createFolderThrowing(name: "X", equivalence: rule)
            try library.createFolderThrowing(name: "Y", parentPath: "X", equivalence: rule)
            try library.createFolderThrowing(name: "Z", parentPath: "X/Y", equivalence: rule)
            library.addBook(book("Deep", folder: "A/B/C"))
            let original = library

            XCTAssertEqual(
                conflict { try library.removeFolderThrowing(id: top.id, movingContentsTo: "X/Y/Z", equivalence: rule) },
                .tooDeep("X/Y/Z/B/C")
            )
            assertUnchanged(library, since: original)
        }
    }

    /// The destination must be the library root or an existing folder, and
    /// the folder being removed must still be in the library.
    func testRemovalRejectsMissingOrInvalidDestinations() throws {
        let fixture = try removalLibrary(targetChild: "Other", rule: .caseInsensitive)
        var library = fixture.library

        XCTAssertEqual(
            conflict { try library.removeFolderThrowing(id: fixture.old.id, movingContentsTo: "Nowhere") },
            .destinationNotFound("Nowhere")
        )
        XCTAssertEqual(
            conflict { try library.removeFolderThrowing(id: fixture.old.id, movingContentsTo: "../Outside") },
            .invalidPath("../Outside")
        )
        XCTAssertEqual(
            conflict { try library.removeFolderThrowing(id: UUID(), movingContentsTo: "") },
            .folderNotFound
        )
        assertUnchanged(library, since: fixture.library)
    }

    /// The removed folder's own name is free for its contents, a destination
    /// in another spelling resolves to the stored folder, and books and sort
    /// settings keep their structure.
    func testRemovalReusesTheRemovedNameAndResolvesDestinationSpelling() throws {
        for rule in bothPolicies {
            var library = Library()
            let outer = try library.createFolderThrowing(name: "Books", equivalence: rule)
            try library.createFolderThrowing(name: "Books", parentPath: "Books", equivalence: rule)
            library.addBook(book("Inner", folder: "Books/Books"))

            XCTAssertNil(conflict {
                try library.removeFolderThrowing(id: outer.id, movingContentsTo: "", equivalence: rule)
            })
            XCTAssertEqual(library.folders.map(\.fullPath), ["Books"])
            XCTAssertEqual(library.books.first?.folderPath, "Books")
        }

        let fixture = try removalLibrary(targetChild: "Other", rule: .caseInsensitive)
        var library = fixture.library
        XCTAssertNil(conflict {
            try library.removeFolderThrowing(
                id: fixture.old.id, movingContentsTo: "tArGeT", equivalence: .caseInsensitive
            )
        })
        XCTAssertEqual(
            library.folders.map(\.fullPath).sorted(),
            ["Target", "Target/Notes", "Target/Other", "Target/Sub"]
        )
        XCTAssertEqual(library.books.first { $0.title == "Loose" }?.folderPath, "Target")
        XCTAssertEqual(library.books.first { $0.title == "Filed" }?.folderPath, "Target/Sub")
        XCTAssertEqual(library.sortSetting(for: "Target/Sub").sortField, .author)
        XCTAssertNil(library.folderSortSettings["Old/Sub"])
    }

    // MARK: - Directory Cleanup

    /// Cleanup matches directories to folders with the volume's rule: where
    /// case is ignored, an empty directory spelled `reports` is the folder
    /// `Reports` and stays, while an untracked empty directory still goes.
    func testEmptyDirectoryCleanupKeepsEquivalentlySpelledFolders() throws {
        let fileManager = FileManager.default
        let libraryDir = fileManager.temporaryDirectory
            .appendingPathComponent("TextMouthCleanup-\(UUID().uuidString)/Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: libraryDir.deletingLastPathComponent()) }
        let tracked = libraryDir.appendingPathComponent("reports/Q1", isDirectory: true)
        let untracked = libraryDir.appendingPathComponent("Leftover", isDirectory: true)
        try fileManager.createDirectory(at: tracked, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: untracked, withIntermediateDirectories: true)
        let library = Library(folders: [
            BookFolder(name: "Reports"),
            BookFolder(name: "q1", parentPath: "Reports"),
        ])

        FileImportService.removeEmptyLibrarySubdirectories(
            library: library,
            libraryDirectory: libraryDir,
            equivalence: .caseInsensitive
        )

        XCTAssertTrue(fileManager.fileExists(atPath: tracked.path))
        XCTAssertFalse(fileManager.fileExists(atPath: untracked.path))
    }

    /// A library folder of this test's own, holding the folder "Shelf", which no library names.
    private func makeUntrackedShelf() throws -> (library: URL, shelf: URL) {
        let library = try makeSandboxDirectory("tidying")
        let shelf = library.appendingPathComponent("Shelf", isDirectory: true)
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        return (library, shelf)
    }

    /// A selected path can lead to a folder through a link. An import
    /// walking the folder's contents must skip the link itself (R42).
    func testFolderChecksDistinguishALinkFromItsDestination() throws {
        let (library, shelf) = try makeUntrackedShelf()
        let link = library.appendingPathComponent("Étage")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)
        XCTAssertTrue(link.isFolder)
        XCTAssertFalse(link.isExistingFile)
        XCTAssertFalse(FolderContents.isFolder(link))
        XCTAssertTrue(FolderContents.isFolder(shelf))
        try FileManager.default.removeItem(at: shelf)
        XCTAssertFalse(link.isFolder)
        XCTAssertFalse(link.isExistingFile)
        XCTAssertFalse(shelf.isFolder)
        XCTAssertFalse(shelf.isExistingFile)
        XCTAssertFalse(FolderContents.exists(atPath: "", asFolder: true))
        XCTAssertFalse(FolderContents.exists(atPath: "", asFolder: false))
        XCTAssertFalse(FolderContents.isFolder(library.appendingPathComponent("Missing")))
    }

    /// A link to a file counts as a file when looking up a manifest or
    /// companion. Only the link's destination determines its kind.
    func testAnExistingFileCanBeReachedThroughALink() throws {
        let folder = try makeSandboxDirectory("files")
        let file = folder.appendingPathComponent("Mémo")
        let link = folder.appendingPathComponent("Reference")
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertTrue(file.isExistingFile)
        XCTAssertTrue(link.isExistingFile)
        XCTAssertFalse(link.isFolder)
    }

    /// A folder that can't be listed is not an empty one: it stays, with the book in it (B253).
    func testTheTidyingLeavesAFolderItCannotList() throws {
        let (library, shelf) = try makeUntrackedShelf()
        let book = shelf.appendingPathComponent("Ferry Timetables.tmb/book.txt")
        try FileManager.default.createDirectory(at: book.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("The first boat leaves at six.".utf8).write(to: book)
        XCTAssertEqual(chmod(shelf.path, 0o300), 0)
        defer { chmod(shelf.path, 0o700) }

        FileImportService.removeEmptyLibrarySubdirectories(library: Library(), libraryDirectory: library)

        XCTAssertEqual(chmod(shelf.path, 0o700), 0)
        XCTAssertEqual(try Data(contentsOf: book), Data("The first boat leaves at six.".utf8))
    }

    /// A book that comes into a folder just before the step that removes it stays, and so do the folders above it, while
    /// an empty folder beside them goes (B253).
    func testABookThatComesBeforeTheRemovalStays() throws {
        let (library, shelf) = try makeUntrackedShelf()
        let inner = shelf.appendingPathComponent("Inner", isDirectory: true)
        let empty = library.appendingPathComponent("Empty", isDirectory: true)
        for folder in [inner, empty] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let book = inner.appendingPathComponent("Ferry Timetables.txt")

        FileImportService.removeEmptyLibrarySubdirectories(library: Library(), libraryDirectory: library) { folder in
            if folder.lastPathComponent == "Inner" { try? Data("arrived".utf8).write(to: book) }
            return FolderContents.removeIfEmpty(folder)
        }

        XCTAssertEqual(try Data(contentsOf: book), Data("arrived".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path), "the tidying still tidies")
    }

    /// A file that another thread writes into a folder at the very moment of its removal is there afterward, or its writer
    /// was told that it failed. Listing the folder first and then deleting it lost such files in silence (B253).
    func testNothingWrittenDuringARemovalIsLost() throws {
        let place = try makeSandboxDirectory("meanwhile")
        var lost = 0
        for round in 0..<3000 {
            let folder = place.appendingPathComponent("Shelf \(round)", isDirectory: true)
            let book = folder.appendingPathComponent("Ferry Timetables.txt")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let isWritten = OSAllocatedUnfairLock(initialState: false), writer = DispatchGroup()
            DispatchQueue.global(qos: .userInitiated).async(group: writer) {
                usleep(UInt32(round % 60))
                let succeeded = (try? Data("The first boat leaves at six.".utf8).write(to: book)) != nil
                isWritten.withLock { $0 = succeeded }
            }

            FolderContents.removeIfEmpty(folder)
            writer.wait()

            if isWritten.withLock({ $0 }), !FileManager.default.fileExists(atPath: book.path) { lost += 1 }
        }
        XCTAssertEqual(lost, 0, "files written into a folder went with it")
    }

    /// Only an empty folder goes: none that holds a hidden file or another folder, no file, and no link to a folder.
    func testOnlyAnEmptyFolderIsRemoved() throws {
        let (library, shelf) = try makeUntrackedShelf()
        let hidden = library.appendingPathComponent("Hidden", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data().write(to: hidden.appendingPathComponent(".note"))
        let file = library.appendingPathComponent("file.txt"), link = library.appendingPathComponent("Link")
        try Data("words".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)

        for item in [library, hidden, file, link, library.appendingPathComponent("Never Made")] {
            XCTAssertFalse(FolderContents.removeIfEmpty(item), item.lastPathComponent)
        }
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: library.path).sorted(), ["Hidden", "Link", "Shelf", "file.txt"]
        )
        XCTAssertTrue(FolderContents.removeIfEmpty(shelf))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shelf.path))
    }

    // MARK: - Explaining Refused Edits

    /// Deletes top-level folders a view-model test created in the test root.
    private func removeLibraryFolders(_ paths: [String]) {
        for path in paths {
            try? FileManager.default.removeItem(
                at: TextMouthPaths.libraryDir.appendingPathComponent(path, isDirectory: true)
            )
        }
    }

    /// Creating, renaming, or moving onto a name the volume treats as taken
    /// is refused with a message naming the existing folder and changes
    /// nothing. Rename and move used to fail silently.
    func testRefusedCreateRenameAndMoveExplainTheConflict() async throws {
        let reports = "Reports-\(UUID().uuidString)"
        let archive = "Archive-\(UUID().uuidString)"
        defer { removeLibraryFolders([reports, archive]) }
        let sameFolderHint = " Names that differ only in capitalization or accent encoding "
            + "refer to the same folder on this disk."

        try await FolderPathEquivalence.withLibraryRule(.caseInsensitive) {
            let viewModel = LibraryViewModel(initializeServices: false)
            viewModel.library = Library()
            viewModel.createFolder(name: reports, parentPath: "")
            viewModel.createFolder(name: "q1", parentPath: reports)
            viewModel.createFolder(name: archive, parentPath: "")
            viewModel.createFolder(name: "Q1", parentPath: archive)
            XCTAssertFalse(viewModel.showError)
            let snapshot = viewModel.library.folders

            /// Presses OK in the alert, and waits until it has closed, as the
            /// next message would.
            @MainActor func closeAlert() async {
                viewModel.showError = false
                let hasClosed = await eventually(timeout: 10) { !viewModel.isAlertUp }
                XCTAssertTrue(hasClosed, "the alert never closed")
            }

            viewModel.createFolder(name: reports.uppercased(), parentPath: "")
            XCTAssertTrue(viewModel.showError)
            XCTAssertEqual(
                viewModel.errorMessage,
                "Could not create folder: A folder named \"\(reports)\" already exists in Library Root."
                    + sameFolderHint
            )

            await closeAlert()
            let archiveFolder = try XCTUnwrap(viewModel.library.folders.first { $0.fullPath == archive })
            await viewModel.renameFolder(archiveFolder, to: reports.lowercased()).value
            XCTAssertTrue(viewModel.showError)
            XCTAssertEqual(
                viewModel.errorMessage,
                "Could not rename \"\(archive)\": A folder named \"\(reports)\" already exists in Library Root."
                    + sameFolderHint
            )

            await closeAlert()
            let quarter = try XCTUnwrap(viewModel.library.folders.first { $0.fullPath == "\(archive)/Q1" })
            await viewModel.moveFolder(quarter, toParent: reports).value
            XCTAssertTrue(viewModel.showError)
            XCTAssertEqual(
                viewModel.errorMessage,
                "Could not move \"Q1\": A folder named \"q1\" already exists in \"\(reports)\"."
                    + sameFolderHint
            )

            XCTAssertEqual(viewModel.library.folders, snapshot)
        }
    }

    /// Renaming a folder to the name it already has stays a silent no-op.
    func testRenamingToTheCurrentNameIsSilent() async throws {
        let name = "Same-\(UUID().uuidString)"
        defer { removeLibraryFolders([name]) }
        let viewModel = LibraryViewModel(initializeServices: false)
        viewModel.library = Library()
        viewModel.createFolder(name: name, parentPath: "")
        let folder = try XCTUnwrap(viewModel.library.folders.first)

        await viewModel.renameFolder(folder, to: "  \(name)  ").value

        XCTAssertFalse(viewModel.showError)
        XCTAssertEqual(viewModel.library.folders, [folder])
    }
}
