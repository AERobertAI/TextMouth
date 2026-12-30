import XCTest
@testable import TextMouth
@testable import TextMouthParsers

extension Chapter {
    /// Exercise the reader's range builder in single-chapter speech tests.
    func skippedRanges(for skips: [SkippedHeading]) -> [Range<Int>] {
        guard !skips.isEmpty else { return [] }
        let index = BookContentIndex.build(fromChapters: [self], format: .txt)
        return SkippedSections(skips, in: index).ranges[0] ?? []
    }
}

@MainActor
final class LibraryAndSectionPolicyTests: XCTestCase {
    func testEditSelectionToggleAddsID() {
        let id = UUID()
        XCTAssertEqual(LibrarySelectionPolicy.toggled([], id: id), [id])
    }

    func testEditSelectionToggleRemovesID() {
        let id = UUID()
        XCTAssertTrue(LibrarySelectionPolicy.toggled([id], id: id).isEmpty)
    }

    func testEditSelectionCanAccumulateMultipleIDs() {
        let ids = [UUID(), UUID(), UUID()]
        let result = ids.reduce(into: Set<UUID>()) { selection, id in
            selection = LibrarySelectionPolicy.toggled(selection, id: id)
        }
        XCTAssertEqual(result, Set(ids))
    }

    func testEffectiveSelectionUnionsNativeAndEditSelections() {
        let shared = UUID(), nativeOnly = UUID(), editOnly = UUID()
        XCTAssertEqual(
            LibrarySelectionPolicy.effective(native: [shared, nativeOnly], edit: [shared, editOnly]),
            [shared, nativeOnly, editOnly]
        )
    }

    /// The books selected are the listed books either selection holds, in
    /// the list's order: a folder's row selected in the list is no book, and
    /// a book no longer listed is not counted. The edit bar and the Edit
    /// button's hint both count these; until October 10, 2026 the hint
    /// counted edit mode's checks alone, and the bar every ID either
    /// selection held (REV13).
    func testTheBooksSelectedAreTheListedBooksEitherSelectionHolds() {
        let books = ["Atlas", "Bridges", "Canals"].map {
            Book(title: $0, format: .txt, filePath: "/nowhere/\($0).txt", md5Hash: $0)
        }
        let folderRow = UUID(), unlisted = UUID()

        let selected = LibrarySelectionPolicy.selected(
            in: books,
            native: [books[2].id, folderRow],
            edit: [books[0].id, unlisted]
        )

        XCTAssertEqual(selected.map(\.title), ["Atlas", "Canals"])
        XCTAssertEqual(LibrarySelectionPolicy.selected(in: books, native: [], edit: []), [])
        XCTAssertEqual(LibrarySelectionPolicy.selected(in: [], native: [folderRow], edit: [unlisted]), [])
    }

    /// Go Back, Go Forward and Up One Level move among the folders in Folders
    /// alone. Every other view keeps the folder last shown there: until
    /// December 29, 2026 the keys changed that one, unseen, and VoiceOver said
    /// its name and books over All Items.
    func testTheFolderKeysDoNothingInAViewThatShowsNoFolder() {
        let library = Library(folders: [BookFolder(name: "Fiction")])
        for category in LibraryCategory.allCases {
            let history = FolderNavigationHistory()
            history.recordVisit(to: "Fiction")
            let isFolders = category == .folders
            /// Where `step` leads from `path` in the view of `category`.
            func path(after step: FolderStep, from path: String) -> String? {
                history.path(after: step, at: LibraryLocation(category: category, folderPath: path), in: library)
            }
            XCTAssertEqual(path(after: .up, from: "Fiction"), isFolders ? "" : nil, "\(category)")
            XCTAssertEqual(path(after: .back, from: "Fiction"), isFolders ? "" : nil, "\(category)")
            XCTAssertEqual(history.currentPath, isFolders ? "" : "Fiction", "\(category)")
            XCTAssertEqual(path(after: .forward, from: ""), isFolders ? "Fiction" : nil, "\(category)")
        }
    }

    /// A folder deleted, renamed or moved since it was visited is passed over
    /// both ways. Until December 29, 2026 Go Back went to an empty folder of
    /// its old name. Where no other folder is left nothing moves, and the next
    /// visit is recorded as always.
    func testBackAndForwardPassOverAFolderThatIsGone() {
        let history = FolderNavigationHistory()
        var library = Library(folders: ["Essays", "Fiction", "Plays"].map { BookFolder(name: $0) })
        var shown = ""
        /// Shows `path`, as a window does, and records the visit.
        func show(_ path: String) {
            shown = path
            history.recordVisit(to: path)
        }
        /// Takes `step`; returns the folder it led to, or nil.
        func take(_ step: FolderStep) -> String? {
            let path = history.path(after: step, at: LibraryLocation(category: .folders, folderPath: shown), in: library)
            if let path { show(path) }
            return path
        }
        ["Essays", "Fiction", "Plays"].forEach(show)
        library.folders.removeAll { $0.name == "Fiction" }

        XCTAssertEqual(take(.back), "Essays")
        XCTAssertEqual(take(.forward), "Plays")
        XCTAssertNil(take(.forward))

        // The folder shown goes too, and the window to the top, as ShownFolderFollowing takes it.
        library.folders = []
        show("")
        XCTAssertNil(take(.back), "There is nothing but the top, which shows already")
        library.folders = [BookFolder(name: "Essays")]
        show("Essays")
        XCTAssertEqual(take(.back), "", "The visit after a key that led nowhere wasn't recorded")
    }

    /// Remove's question can be canceled, the removal refused, and a book's
    /// files may not go: the checks and Edit Mode stay until every book asked
    /// about has left the library. Until December 29, 2026 the Mac's Library
    /// let go of them as it asked, so Cancel lost every check.
    func testARemovalEndsTheSelectionOnlyOnceItsBooksAreGone() {
        let books = ["Atlas", "Bridges", "Canals"].map {
            Book(title: $0, format: .txt, filePath: "/nowhere/\($0).txt", md5Hash: $0)
        }
        let asked: Set<UUID> = [books[0].id, books[1].id]
        /// Whether the selection ends while the library holds `left`, with `checked` checked in Edit Mode.
        func ends(checked: Set<UUID>, left: [Book]) -> Bool {
            LibrarySelectionPolicy.removalEndsSelection(
                asked: asked, selected: LibrarySelectionPolicy.selected(in: left, native: [], edit: checked), in: left
            )
        }

        XCTAssertFalse(ends(checked: asked, left: books), "Canceled, or refused: both books are still there.")
        XCTAssertFalse(ends(checked: asked, left: Array(books[1...])), "One book's files couldn't be deleted.")
        XCTAssertTrue(ends(checked: asked, left: [books[2]]), "Both books are gone.")
        XCTAssertFalse(ends(checked: [books[2].id], left: [books[2]]), "Another book is checked, and stays so.")
        XCTAssertFalse(
            LibrarySelectionPolicy.removalEndsSelection(asked: [], selected: [], in: books),
            "Books that come or go by themselves end no selection."
        )
    }

    /// The edit bar offers Deselect All only once every listed book is
    /// selected, and never while no book is listed, when it offers Select
    /// All, dimmed, where it offered Deselect All (REV13).
    func testTheEditBarOffersNoDeselectAllWhileNothingIsListed() {
        XCTAssertFalse(EditModeBar.offersDeselectAll(selectedCount: 0, totalCount: 0))
        XCTAssertEqual(EditModeBar.selectAllLabel(selectedCount: 0, totalCount: 0), "Select all books")
        XCTAssertFalse(EditModeBar.offersDeselectAll(selectedCount: 2, totalCount: 3))
        XCTAssertTrue(EditModeBar.offersDeselectAll(selectedCount: 3, totalCount: 3))
        XCTAssertEqual(EditModeBar.selectAllLabel(selectedCount: 3, totalCount: 3), "Deselect all books")
        XCTAssertEqual(EditModeBar.selectAllLabel(selectedCount: 2, totalCount: 3), "Select all 3 books")
    }

    func testSelectAllUsesEveryVisibleBookID() {
        let ids = (0..<10).map { _ in UUID() }
        XCTAssertEqual(Set(ids).count, 10)
    }

    func testContextMenuOnSelectedBookTargetsFullSelection() {
        let clicked = UUID(), other = UUID()
        XCTAssertEqual(
            LibrarySelectionPolicy.contextTargets(clickedID: clicked, effectiveSelection: [clicked, other]),
            [clicked, other]
        )
    }

    func testContextMenuOnUnselectedBookTargetsOnlyClickedBook() {
        let clicked = UUID()
        XCTAssertEqual(
            LibrarySelectionPolicy.contextTargets(clickedID: clicked, effectiveSelection: [UUID(), UUID()]),
            [clicked]
        )
    }

    func testContextMenuWithSingleSelectionTargetsClickedBook() {
        let clicked = UUID()
        XCTAssertEqual(
            LibrarySelectionPolicy.contextTargets(clickedID: clicked, effectiveSelection: [clicked]),
            [clicked]
        )
    }

    func testClearingAfterMoveResetsBothSelectionsAndEditMode() {
        assertClearSelectionState()
    }

    func testClearingAfterRemoveResetsBothSelectionsAndEditMode() {
        assertClearSelectionState()
    }

    func testFolderNavigationCanClearAllSelectionState() {
        assertClearSelectionState()
    }

    func testCategoryChangeCanClearAllSelectionState() {
        assertClearSelectionState()
    }

    func testDoneCanClearAllSelectionState() {
        assertClearSelectionState()
    }

    /// An empty choice leaves every offset in place.
    func testEmptySkipListLeavesTextAndMapUnchanged() {
        let result = filtered("Alpha Beta", headings: headings, skipping: [])
        XCTAssertEqual(result.text, "Alpha Beta")
        XCTAssertEqual(result.offsetMap, .identity)
    }

    /// An ID that names no heading removes nothing.
    func testNoHeadingsLeavesTextAndMapUnchanged() {
        let result = filtered("Alpha Beta", headings: [], skipping: ["missing", middle.id])
        XCTAssertEqual(result.text, "Alpha Beta")
        XCTAssertEqual(result.offsetMap, .identity)
    }

    /// Leave both neighbours of the middle section.
    func testSkippingMiddleHeadingRemovesItsRange() {
        let result = filtered(sampleText, headings: headings, skipping: [middle.id])
        XCTAssertEqual(result.text, String(repeating: "A", count: 20) + String(repeating: "C", count: 20))
    }

    /// A skip at the start leaves the first word of the next section.
    func testSkippingFirstHeadingRemovesFrontMatter() {
        let result = filtered(sampleText, headings: headings, skipping: [first.id])
        XCTAssertFalse(result.text.contains("A"))
        XCTAssertTrue(result.text.hasPrefix("B"))
    }

    /// A skip with no following heading takes the rest of the chapter.
    func testSkippingLastHeadingRemovesBackMatter() {
        let result = filtered(sampleText, headings: headings, skipping: [last.id])
        XCTAssertEqual(result.text, String(repeating: "A", count: 20) + String(repeating: "B", count: 20))
    }

    /// Two skips leave the section between them.
    func testSkippingMultipleSectionsRemovesEachRange() {
        let result = filtered(sampleText, headings: headings, skipping: [first.id, last.id])
        XCTAssertEqual(result.text, String(repeating: "B", count: 20))
    }

    /// Seek either way at the seam between the two surviving sections.
    func testSkippedRangeOffsetMapConvertsFilteredOffsetToSource() {
        let result = filtered(sampleText, headings: headings, skipping: [middle.id])
        XCTAssertEqual(result.offsetMap.toSource(20), 40)
        XCTAssertEqual(result.offsetMap.toTarget(40), 20)
    }

    /// An offset beyond the end cannot remove any words.
    func testOutOfBoundsHeadingOffsetsAreClampedSafely() {
        let heading = Heading(level: 1, text: "Beyond", characterOffset: 999)
        let result = filtered("short", headings: [heading], skipping: [heading.id])
        XCTAssertEqual(result.text, "short")
        XCTAssertEqual(result.offsetMap, .identity)
    }

    private var sampleText: String {
        String(repeating: "A", count: 20)
            + String(repeating: "B", count: 20)
            + String(repeating: "C", count: 20)
    }

    private let first = Heading(level: 1, text: "A", characterOffset: 0)
    private let middle = Heading(level: 1, text: "B", characterOffset: 20)
    private let last = Heading(level: 1, text: "C", characterOffset: 40)
    private var headings: [Heading] { [first, middle, last] }

    /// Run the reader's filter with the IDs saved by an earlier version.
    private func filtered(_ text: String, headings: [Heading], skipping ids: [String]) -> (text: String, offsetMap: OffsetMap) {
        let chapter = Chapter(text: text, headings: headings)
        let ranges = chapter.skippedRanges(for: ids.compactMap { SkippedHeading(id: $0) })
        return SkippedSectionFilter.removing(ranges, from: text)
    }

    private func assertClearSelectionState(file: StaticString = #filePath, line: UInt = #line) {
        var native: Set<UUID> = [UUID()]
        var edit: Set<UUID> = [UUID(), UUID()]
        var isEditMode = true
        LibrarySelectionPolicy.clear(native: &native, edit: &edit, isEditMode: &isEditMode)
        XCTAssertTrue(native.isEmpty, file: file, line: line)
        XCTAssertTrue(edit.isEmpty, file: file, line: line)
        XCTAssertFalse(isEditMode, file: file, line: line)
    }
}
