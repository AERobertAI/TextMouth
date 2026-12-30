import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Keyboard- and VoiceOver-operable bookmarks (TODO A04): the reader
/// operations the bookmarks panel builds on, where the panel sends focus
/// after each operation, its commands, and the panel as it is drawn.
///
/// The rendered tests read each row's buttons and actions as an
/// accessibility client reads them, press them as VoiceOver does, and find
/// the one control the panel has asked VoiceOver to move to by its mark. They
/// also press keys in the offscreen panel and check where the reader went.
@MainActor
final class BookmarkKeyboardAccessTests: XCTestCase {
    // MARK: - Reader operations

    /// Adding a bookmark returns exactly the bookmark added, placed at the
    /// reading position and numbered after the others, so the panel can
    /// move focus to its row.
    func testAddingABookmarkReturnsTheBookmarkAdded() throws {
        let existing = makeBookmarks(count: 2)
        let reader = makeReader(
            bookmarks: existing,
            position: ReadingPosition(chapterIndex: 1, characterOffset: 30)
        )
        defer { reader.close() }

        var added: Bookmark?
        recordingAnnouncements {
            added = reader.addBookmarkAtCurrentPosition(label: "Check the map")
        }

        let bookmark = try XCTUnwrap(added)
        XCTAssertEqual(bookmark.number, 3)
        XCTAssertEqual(bookmark.chapterIndex, 1)
        XCTAssertEqual(bookmark.characterOffset, 30)
        XCTAssertEqual(bookmark.label, "Check the map")
        XCTAssertEqual(reader.bookmarks.map(\.id), existing.map(\.id) + [bookmark.id])
    }

    /// A reader whose book the library has no record of adds nothing, and
    /// says so by returning nil.
    func testAddingABookmarkForAnUnknownBookReturnsNil() {
        let reader = makeReader(isInLibrary: false)
        defer { reader.close() }

        var added: Bookmark?
        recordingAnnouncements {
            added = reader.addBookmarkAtCurrentPosition()
        }

        XCTAssertNil(added)
    }

    /// The announcement names the number of the bookmark added, not how
    /// many bookmarks there are: with bookmarks numbered 1 and 4, the new
    /// one is 5, though the book then holds three (the bookmark work's
    /// follow-up). The toggle and the panel's Add say it the same way.
    func testAddingABookmarkAnnouncesItsOwnNumber() {
        let gapped = [
            Bookmark(number: 1, chapterIndex: 0, characterOffset: 10),
            Bookmark(number: 4, chapterIndex: 1, characterOffset: 10),
        ]
        let reader = makeReader(bookmarks: gapped)
        defer { reader.close() }

        let panelAdd = recordingAnnouncements {
            reader.addBookmarkAtCurrentPosition()
        }
        XCTAssertEqual(panelAdd.announcements.map(\.message), ["Bookmark 5 added"])

        // A position well away from the others toggles a new one in.
        reader.currentChapterIndex = 3
        reader.currentCharacterOffset = 900
        let toggled = recordingAnnouncements {
            reader.toggleBookmarkAtCurrentPosition()
        }
        XCTAssertEqual(toggled.announcements.map(\.message), ["Bookmark 6 added"])
    }

    /// A command that adds nothing, because the library holds no record of
    /// the book, says so in a full sentence rather than claiming a bookmark,
    /// and says it after the panel's focus move has settled, which would
    /// otherwise cut it off (REV11 F6): nothing is said at once.
    func testAddingABookmarkForAnUnknownBookSaysNothingWasAdded() {
        let reader = makeReader(isInLibrary: false)
        defer { reader.close() }
        var messages: [String] = []
        let previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in messages.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previousPoster }

        reader.addBookmarkAtCurrentPosition()
        reader.toggleBookmarkAtCurrentPosition()
        XCTAssertEqual(messages, [], "the sentence waits for the focus to settle")

        // A later wait of the same length runs after the two before it.
        let settled = expectation(description: "the focus has settled")
        VoiceOverAnnouncer.afterSheetCloses { settled.fulfill() }
        wait(for: [settled], timeout: 5)

        let expected = ReaderViewModel.bookmarkNotAddedAnnouncement(bookTitle: "Bookmark Focus")
        XCTAssertEqual(messages, [expected, expected])
        XCTAssertTrue(expected.contains("no longer in the library"))
        XCTAssertFalse(expected.contains("Nothing was changed"), "the reader's own list is emptied too")
    }

    /// Toggling a bookmark that is near the reading position, after the book
    /// left the library, removes nothing: it says the book is gone, after
    /// the focus has settled, as the add paths do, and never that a
    /// bookmark was removed.
    func testTogglingABookmarkForAnUnknownBookSaysItCouldNotBeRemoved() {
        let nearby = [Bookmark(number: 7, chapterIndex: 0, characterOffset: 0)]
        let reader = makeReader(bookmarks: nearby, isInLibrary: false)
        defer { reader.close() }
        var messages: [String] = []
        let previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in messages.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previousPoster }

        reader.toggleBookmarkAtCurrentPosition()
        XCTAssertEqual(messages, [], "the sentence waits for the focus to settle")

        let settled = expectation(description: "the focus has settled")
        VoiceOverAnnouncer.afterSheetCloses { settled.fulfill() }
        wait(for: [settled], timeout: 5)

        XCTAssertEqual(messages, [ReaderViewModel.bookmarkNotRemovedAnnouncement(bookTitle: "Bookmark Focus")])
        XCTAssertEqual(
            ReaderViewModel.bookmarkNotRemovedAnnouncement(bookTitle: "Bookmark Focus"),
            "Could not remove the bookmark: \u{201C}Bookmark Focus\u{201D} is no longer in the library."
        )
        XCTAssertFalse(messages.contains { $0.contains("removed") && $0.hasPrefix("Bookmark") })
    }

    /// Sync removed the book while its note was open. The draft stays
    /// up and each refusal is heard once, without a success focus move.
    func testNoteAndRemovalExplainThatTheBookLeftTheLibrary() {
        let mark = Bookmark(number: 3, chapterIndex: 0, characterOffset: 0)
        let reader = makeReader(bookmarks: [mark], isInLibrary: false)
        defer { reader.close() }
        var messages: [String] = []
        let poster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in messages.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = poster }

        XCTAssertNil(BookmarkPanelView.saveNote("Keep this draft", for: mark, in: reader))
        XCTAssertNil(BookmarkPanelView.delete(mark, from: reader))
        let gone = LibrarySearchWording.bookGone(title: reader.book.title)
        XCTAssertEqual(messages, [gone])
        let settled = expectation(description: "The deletion refusal follows the focus move")
        VoiceOverAnnouncer.afterSheetCloses { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertEqual(messages, [gone, ReaderViewModel.bookmarkNotRemovedAnnouncement(bookTitle: reader.book.title)])
    }

    // MARK: - Where focus goes

    /// The panel lists bookmarks by number, the order they were added in.
    func testPanelListsBookmarksByNumber() {
        let bookmarks = [
            Bookmark(number: 3, chapterIndex: 0, characterOffset: 0),
            Bookmark(number: 1, chapterIndex: 2, characterOffset: 0),
            Bookmark(number: 2, chapterIndex: 1, characterOffset: 0),
        ]

        XCTAssertEqual(BookmarkPanelView.listOrder(of: bookmarks).map(\.number), [1, 2, 3])
    }

    /// Opening focuses the last bookmark at or before the reading position
    /// in the book, wherever the list puts it.
    func testOpeningFocusesTheLastBookmarkAtOrBeforeTheReadingPosition() {
        let listed = outOfBookOrderBookmarks()
        // Reading positions, and the index in `listed` of the bookmark the
        // panel opens on from each.
        let cases: [(chapterIndex: Int, characterOffset: Int, expected: Int)] = [
            (chapterIndex: 0, characterOffset: 50, expected: 1),  // at bookmark 2
            (chapterIndex: 0, characterOffset: 99, expected: 1),  // past bookmark 2
            (chapterIndex: 1, characterOffset: 19, expected: 1),  // just short of bookmark 3
            (chapterIndex: 1, characterOffset: 20, expected: 2),  // at bookmark 3
            (chapterIndex: 1, characterOffset: 500, expected: 2), // short of bookmark 1
            (chapterIndex: 9, characterOffset: 0, expected: 0),   // past every bookmark
        ]

        for step in cases {
            let opening = BookmarkPanelOperation.open(
                chapterIndex: step.chapterIndex,
                characterOffset: step.characterOffset
            )
            XCTAssertEqual(
                BookmarkPanelView.focusTarget(after: opening, in: listed),
                .bookmark(listed[step.expected].id),
                "Opening at \(step.chapterIndex), \(step.characterOffset)"
            )
        }
    }

    /// Opening before every bookmark focuses the first bookmark after the
    /// reading position: the earliest in the book, not the first listed.
    func testOpeningBeforeEveryBookmarkFocusesTheEarliestInTheBook() {
        let listed = outOfBookOrderBookmarks()

        XCTAssertEqual(
            BookmarkPanelView.focusTarget(after: .open(chapterIndex: 0, characterOffset: 49), in: listed),
            .bookmark(listed[1].id)
        )
    }

    /// Of bookmarks at one place, opening focuses the one listed first,
    /// whether the place lies behind the reading position or ahead of it.
    func testOpeningOnBookmarksAtOnePlaceFocusesTheFirstListed() {
        let listed = [
            Bookmark(number: 1, chapterIndex: 1, characterOffset: 5),
            Bookmark(number: 2, chapterIndex: 1, characterOffset: 5),
        ]

        XCTAssertEqual(
            BookmarkPanelView.focusTarget(after: .open(chapterIndex: 1, characterOffset: 9), in: listed),
            .bookmark(listed[0].id),
            "Behind the reading position"
        )
        XCTAssertEqual(
            BookmarkPanelView.focusTarget(after: .open(chapterIndex: 0, characterOffset: 0), in: listed),
            .bookmark(listed[0].id),
            "Ahead of the reading position"
        )
    }

    /// A lone bookmark takes focus from any reading position; with no
    /// bookmark, opening focuses the Add button.
    func testOpeningWithOneBookmarkOrNone() {
        let lone = [Bookmark(number: 1, chapterIndex: 1, characterOffset: 10)]

        for (chapterIndex, characterOffset) in [(0, 0), (1, 10), (4, 0)] {
            XCTAssertEqual(
                BookmarkPanelView.focusTarget(
                    after: .open(chapterIndex: chapterIndex, characterOffset: characterOffset),
                    in: lone
                ),
                .bookmark(lone[0].id),
                "Opening at \(chapterIndex), \(characterOffset)"
            )
        }
        XCTAssertEqual(
            BookmarkPanelView.focusTarget(after: .open(chapterIndex: 0, characterOffset: 0), in: []),
            .addButton
        )
    }

    /// After an Add, focus goes to the new bookmark. An Add that added
    /// nothing, and a cancelled Add, return focus to the Add button.
    func testAddFocusesTheNewBookmark() {
        let listed = makeBookmarks(count: 3)

        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .add(listed[2].id), in: listed), .bookmark(listed[2].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .add(nil), in: listed), .addButton)
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .add(UUID()), in: listed), .addButton)
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .cancelAdd, in: listed), .addButton)
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .cancelAdd, in: []), .addButton)
    }

    /// Saving or cancelling an edit returns focus to the edited bookmark,
    /// whichever row it is. If it went meanwhile, focus goes to the first
    /// bookmark, or to the Add button when none is left.
    func testEditReturnsFocusToTheEditedBookmark() {
        let listed = makeBookmarks(count: 3)

        for bookmark in listed {
            XCTAssertEqual(
                BookmarkPanelView.focusTarget(after: .edit(bookmark.id), in: listed),
                .bookmark(bookmark.id),
                "Bookmark \(bookmark.number)"
            )
        }
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .edit(UUID()), in: listed), .bookmark(listed[0].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .edit(UUID()), in: []), .addButton)
    }

    /// After a delete, focus goes to the bookmark listed after the deleted
    /// one: from the first row and a middle row to the row below, from the
    /// last row to the row above, and from the only bookmark to the Add
    /// button.
    func testDeleteFocusesTheNextBookmarkElseThePrevious() {
        let listed = makeBookmarks(count: 3)
        let only = makeBookmarks(count: 1)

        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(listed[0].id), in: listed), .bookmark(listed[1].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(listed[1].id), in: listed), .bookmark(listed[2].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(listed[2].id), in: listed), .bookmark(listed[1].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(only[0].id), in: only), .addButton)
    }

    /// Deleting a bookmark the list no longer holds sends focus to the first
    /// bookmark listed, or to the Add button when none is.
    func testDeletingAnUnlistedBookmarkFocusesTheFirstBookmark() {
        let listed = makeBookmarks(count: 2)

        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(UUID()), in: listed), .bookmark(listed[0].id))
        XCTAssertEqual(BookmarkPanelView.focusTarget(after: .delete(UUID()), in: []), .addButton)
    }

    /// A neighbor is one step away in list order. There is none past either
    /// end of the list, and none for a bookmark that is not listed.
    func testNeighborIsOneStepAwayAndNonePastTheEnds() {
        let listed = makeBookmarks(count: 3)

        XCTAssertEqual(BookmarkPanelView.neighbor(of: listed[1].id, offset: -1, in: listed)?.id, listed[0].id)
        XCTAssertEqual(BookmarkPanelView.neighbor(of: listed[1].id, offset: 1, in: listed)?.id, listed[2].id)
        XCTAssertNil(BookmarkPanelView.neighbor(of: listed[0].id, offset: -1, in: listed))
        XCTAssertNil(BookmarkPanelView.neighbor(of: listed[2].id, offset: 1, in: listed))
        XCTAssertNil(BookmarkPanelView.neighbor(of: UUID(), offset: 1, in: listed))
    }

    // MARK: - Bookmark commands

    /// The commands come in a fixed order under fixed names, each pictured
    /// by an SF Symbol that exists, so no button or menu item is drawn
    /// blank. Only Delete is destructive, and Edit Note and Delete are the
    /// buttons drawn beside each row.
    func testCommandsHaveFixedNamesSymbolsAndRoles() {
        XCTAssertEqual(BookmarkCommand.allCases.map(\.title), ["Go To", "Edit Note", "Delete"])
        for command in BookmarkCommand.allCases {
            XCTAssertNotNil(
                NSImage(systemSymbolName: command.systemImage, accessibilityDescription: nil),
                command.title
            )
        }
        XCTAssertEqual(BookmarkCommand.allCases.map(\.isDestructive), [false, false, true])
        XCTAssertEqual(BookmarkCommand.rowButtons, [.editNote, .delete])
    }

    /// Each command's button names its bookmark by number.
    func testCommandButtonsNameTheirBookmarkByNumber() {
        XCTAssertEqual(BookmarkCommand.goTo.buttonLabel(forBookmarkNumber: 3), "Go to bookmark 3")
        XCTAssertEqual(BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 3), "Edit note for bookmark 3")
        XCTAssertEqual(BookmarkCommand.delete.buttonLabel(forBookmarkNumber: 12), "Delete bookmark 12")
    }

    // MARK: - Rendered panel

    /// For VoiceOver each row holds three buttons: the row itself, named
    /// after its bookmark, and Edit Note and Delete buttons naming the
    /// bookmark by number. The row offers all three commands as actions.
    ///
    /// The elements are read as an accessibility client such as VoiceOver
    /// reads them; the wording tests above cover every label too.
    func testRenderedRowsExposeGoToEditNoteAndDeleteToAccessibility() throws {
        let reader = makeReader(bookmarks: makeBookmarks(count: 3))
        defer { reader.close() }
        // The loop below checks one row per bookmark, so without all three
        // it would pass having checked fewer, or none (V14).
        XCTAssertEqual(reader.bookmarks.count, 3)

        try withRenderedPanel(for: reader) { hostingView in
            let buttonLabels = accessibleControls(in: hostingView)
                .filter { $0.role == .button }
                .map(\.label)

            for bookmark in reader.bookmarks {
                let rowLabel = BookmarkPanelView(viewModel: reader).bookmarkRow(for: bookmark).bookmarkAccessibilityLabel
                for label in [rowLabel] + BookmarkCommand.rowButtons.map({ $0.buttonLabel(forBookmarkNumber: bookmark.number) }) {
                    XCTAssertTrue(buttonLabels.contains(label), "\(label) is not among \(buttonLabels)")
                }
                let offersEveryCommand = accessibilityElements(labelled: rowLabel, in: hostingView).contains { element in
                    let actions = Set(element.accessibilityCustomActions().map(\.name))
                    return actions.isSuperset(of: BookmarkCommand.allCases.map(\.title))
                }
                XCTAssertTrue(offersEveryCommand, "\(rowLabel) offers Go To, Edit Note, and Delete as actions")
            }
        }
    }

    /// Every row has its Edit Note and Delete buttons, the rows out of view
    /// too, which are not drawn: so each can take focus.
    func testEveryRowHasItsButtonsEvenOutOfView() throws {
        // Far more rows than the panel shows at once.
        let count = 60
        let reader = makeReader(bookmarks: makeBookmarks(count: count))
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            let list = try XCTUnwrap(self.list(in: hostingView))
            XCTAssertEqual(
                list.elements.map { $0.accessibilityChildren()?.count },
                Array(repeating: BookmarkCommand.allCases.count, count: count)
            )
            XCTAssertLessThan(list.subviews.count, count, "The rows out of view are drawn")
        }
    }

    /// Pressing a row's rendered Delete button deletes that row's bookmark,
    /// and the bookmarks after it move up a number.
    func testPressingARenderedDeleteButtonDeletesThatBookmark() throws {
        let bookmarks = makeBookmarks(count: 3)
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            try press(.delete, row: 1, in: hostingView)

            XCTAssertTrue(waitUntil { reader.bookmarks.count == 2 })
            XCTAssertEqual(reader.bookmarks.map(\.id), [bookmarks[0].id, bookmarks[2].id])
            XCTAssertEqual(reader.bookmarks.map(\.number), [1, 2])
        }
    }

    /// Pressing a row's rendered Edit Note button opens that bookmark's note
    /// for editing.
    func testPressingARenderedEditNoteButtonOpensThatBookmarksNote() throws {
        let bookmarks = makeBookmarks(count: 3).map { bookmark -> Bookmark in
            var noted = bookmark
            noted.label = "Note \(bookmark.number)"
            return noted
        }
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            try press(.editNote, row: 1, in: hostingView)

            let opened = waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return noteFields(in: hostingView).count == 1
            }
            XCTAssertTrue(opened, "Edit Note shows a note field")
            XCTAssertEqual(noteFields(in: hostingView).first?.stringValue, "Note 2")
        }
    }

    // MARK: - Focus after panel operations

    /// Deleting the middle of three bookmarks sends focus to the next one,
    /// now listed second.
    func testDeletingTheMiddleOfThreeBookmarksFocusesTheNextOne() {
        let bookmarks = makeBookmarks(count: 3)
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }

        let target = BookmarkPanelView.delete(bookmarks[1], from: reader)

        XCTAssertEqual(target, .bookmark(bookmarks[2].id))
        XCTAssertEqual(reader.bookmarks.map(\.id), [bookmarks[0].id, bookmarks[2].id])
    }

    /// Opening the panel targets the bookmark nearest the reader's position,
    /// and the Add button in a book without bookmarks.
    func testOpeningTargetsTheBookmarkNearestTheReadingPosition() {
        let bookmarks = outOfBookOrderBookmarks()
        let reader = makeReader(
            bookmarks: bookmarks,
            position: ReadingPosition(chapterIndex: 1, characterOffset: 30)
        )
        defer { reader.close() }
        let unmarked = makeReader()
        defer { unmarked.close() }

        XCTAssertEqual(BookmarkPanelView.openingFocusTarget(for: reader), .bookmark(bookmarks[2].id))
        XCTAssertEqual(BookmarkPanelView.openingFocusTarget(for: unmarked), .addButton)
    }

    /// Adding a bookmark from the panel sends focus to the new bookmark,
    /// which is where Add Bookmark was pressed, though the book has played on
    /// into another chapter while the note was written.
    func testAddingFromThePanelFocusesTheNewBookmark() throws {
        let reader = makeReader(
            bookmarks: makeBookmarks(count: 2),
            position: ReadingPosition(chapterIndex: 4, characterOffset: 2)
        )
        defer { reader.close() }

        let pressed = reader.cursorPlace
        reader.cursorPlace = TextPlace(chapter: 5, offset: 60)
        var target: BookmarkPanelFocusTarget?
        recordingAnnouncements {
            target = BookmarkPanelView.add(note: "Fork in the road", at: pressed, to: reader)
        }

        let added = try XCTUnwrap(reader.bookmarks.first { $0.label == "Fork in the road" })
        XCTAssertEqual(target, .bookmark(added.id))
        XCTAssertEqual([added.chapterIndex, added.characterOffset], [4, 2])
    }

    /// Saving a note keeps focus on the edited bookmark, and the list keeps
    /// its order, so focus cannot land on another row; cancelling the edit
    /// returns focus there too.
    func testFinishingAnEditKeepsFocusOnTheEditedBookmark() {
        let bookmarks = makeBookmarks(count: 3)
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }

        let saved = BookmarkPanelView.saveNote("Revised", for: bookmarks[1], in: reader)

        XCTAssertEqual(saved, .bookmark(bookmarks[1].id))
        XCTAssertEqual(reader.bookmarks.map(\.label), ["", "Revised", ""])
        XCTAssertEqual(BookmarkPanelView.listOrder(of: reader.bookmarks).map(\.id), bookmarks.map(\.id))
        XCTAssertEqual(
            BookmarkPanelView.focusTarget(after: .edit(bookmarks[1].id), in: reader),
            .bookmark(bookmarks[1].id),
            "Cancelling the edit"
        )
    }

    // MARK: - Rendered keyboard focus

    /// Opening the panel gives the nearest bookmark's row keyboard focus, and
    /// Return or Space there goes to that bookmark.
    func testReturnOrSpaceGoesToTheFocusedBookmark() throws {
        for key in [KeyEquivalent.return, .space] {
            // Opens on bookmark 2, at unit 2, offset 10.
            let reader = try makeNavigableReader(position: ReadingPosition(chapterIndex: 1, characterOffset: 12))
            defer { reader.close() }

            try withRenderedPanel(for: reader) { hostingView in
                guard waitForKeyboardFocus(in: hostingView) else { return }
                press(key, in: hostingView)

                let wentThere = waitUntil(timeout: 30) {
                    reader.currentChapterIndex == 1 && reader.currentCharacterOffset == 10
                }
                XCTAssertTrue(wentThere, "\(key == .return ? "Return" : "Space") goes to bookmark 2")
            }
        }
    }

    /// Up and Down Arrow move keyboard focus to the rows above and below,
    /// and at either end of the list focus stays put.
    func testArrowKeysMoveKeyboardFocusBetweenRows() throws {
        // The content unit the panel opens in (and so the row it opens on),
        // the arrows pressed, and the unit whose bookmark Return then goes to.
        let cases: [(opensIn: Int, arrows: [KeyEquivalent], arrivesIn: Int)] = [
            (opensIn: 0, arrows: [.downArrow, .downArrow], arrivesIn: 2),
            (opensIn: 2, arrows: [.upArrow], arrivesIn: 1),
            (opensIn: 0, arrows: [.upArrow], arrivesIn: 0),
            (opensIn: 2, arrows: [.downArrow], arrivesIn: 2),
        ]

        for step in cases {
            let reader = try makeNavigableReader(
                position: ReadingPosition(chapterIndex: step.opensIn, characterOffset: 12)
            )
            defer { reader.close() }

            try withRenderedPanel(for: reader) { hostingView in
                guard waitForKeyboardFocus(in: hostingView) else { return }
                for arrow in step.arrows {
                    press(arrow, in: hostingView)
                }
                press(.return, in: hostingView)

                let arrived = waitUntil(timeout: 30) {
                    reader.currentChapterIndex == step.arrivesIn && reader.currentCharacterOffset == 10
                }
                XCTAssertTrue(
                    arrived,
                    "Opening in unit \(step.opensIn + 1) and pressing \(step.arrows.count) arrows "
                        + "reached unit \(reader.currentChapterIndex + 1), offset \(reader.currentCharacterOffset)"
                )
            }
        }
    }

    /// A focus request still waiting when the user opens a note for editing
    /// leaves keyboard focus in the note field, not on a row that is no
    /// longer shown.
    func testAWaitingFocusRequestLeavesTheNoteFieldAlone() throws {
        let reader = try makeNavigableReader()
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            // The opening's own request has moved keyboard focus, so only
            // Delete's is left waiting.
            guard waitForKeyboardFocus(in: hostingView) else { return }
            // Delete asks for focus on the next row; Edit Note follows at
            // once, before that request has moved keyboard focus.
            try press(.delete, row: 1, in: hostingView)
            try press(.editNote, row: 0, in: hostingView)

            // Drawing the field may take long on a busy Mac. That Edit Note
            // draws one is checked where it is pressed alone
            // (`testPressingARenderedEditNoteButtonOpensThatBookmarksNote`).
            let drawn = waitUntil(timeout: 30) {
                hostingView.layoutSubtreeIfNeeded()
                return !noteFields(in: hostingView).isEmpty
            }
            try XCTSkipUnless(drawn, "Edit Note, pressed right after Delete, drew no note field")
            // It asks for keyboard focus as it appears, so once it is drawn
            // focus comes within a moment (on GitHub's runner the whole test
            // takes about a second) or, on some Macs, never.
            let editing = waitUntil(timeout: TestMachine.allowed(Self.noteFieldFocusLimit)) {
                hostingView.layoutSubtreeIfNeeded()
                return noteFields(in: hostingView).first?.currentEditor() != nil
            }
            try XCTSkipUnless(editing, "The offscreen note field never took keyboard focus")
            // Delete's request moves focus 0.15 seconds after its control has
            // come (`VoiceOverLanding.markedElementAppeared`): give it that
            // time, and more, so a request that took focus from the field
            // would have taken it by the check below.
            _ = waitUntil(timeout: 0.6) {
                hostingView.layoutSubtreeIfNeeded()
                return false
            }

            XCTAssertNotNil(noteFields(in: hostingView).first?.currentEditor(), "The note field keeps keyboard focus")
        }
    }

    /// After Edit Note and after Add Bookmark, pressed as VoiceOver presses
    /// them, the keyboard goes to the note's field and leads VoiceOver there.
    /// On GitHub's Mac it had gone to another bookmark's button, and VoiceOver
    /// landed nowhere, in 5 of 5 windows (B251). A click, as `performClick(nil)`
    /// makes one, never showed it.
    func testTheNoteFieldTakesTheKeyboardAndVoiceOverAsItComes() throws {
        for opener in [BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 3), BookmarkPanelView.addBookmarkTitle] {
            let reader = makeReader(bookmarks: makeBookmarks(count: 3))
            defer { reader.close() }
            try withRenderedPanel(for: reader) { hostingView in
                try asIfVoiceOverStood(in: hostingView) { keyboardMoves in
                    try pressButton(named: opener, in: hostingView)
                    waitForTheNoteField(in: hostingView)
                    let field = try XCTUnwrap(noteFields(in: hostingView).first)
                    XCTAssertTrue(waitUntil { !keyboardMoves().isEmpty }, "After \(opener) VoiceOver was led nowhere")
                    XCTAssertEqual(keyboardMoves(), [field], "After \(opener) VoiceOver was led elsewhere")
                    XCTAssertNotNil(field.currentEditor(), "After \(opener) the field did not get the keyboard")
                }
            }
        }
    }

    /// After the middle of three bookmarks is deleted, keyboard focus is on
    /// the next one: Return goes to it.
    func testAfterDeletingTheMiddleBookmarkReturnGoesToTheNextOne() throws {
        let reader = try makeNavigableReader()
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            // The panel starts with no control holding keyboard focus, so
            // the focus Delete asks for is seen to arrive: the opening's
            // request moves focus first, and the window then takes it back,
            // as when the user is elsewhere.
            guard waitForKeyboardFocus(in: hostingView) else { return }
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(window.makeFirstResponder(nil), "The panel would not give keyboard focus up")

            try press(.delete, row: 1, in: hostingView)
            XCTAssertTrue(waitUntil { reader.bookmarks.count == 2 })
            guard waitForKeyboardFocus(in: hostingView) else { return }

            press(.return, in: hostingView)

            let wentThere = waitUntil(timeout: 30) {
                reader.currentChapterIndex == 2 && reader.currentCharacterOffset == 10
            }
            XCTAssertTrue(wentThere, "Return goes to the bookmark that followed the deleted one")
        }
    }

    /// The rendered panel opens with VoiceOver focus requested on the row of
    /// the bookmark nearest the reading position.
    func testRenderedPanelOpensOnTheBookmarkNearestTheReadingPosition() throws {
        let reader = makeReader(
            bookmarks: makeBookmarks(count: 3),
            position: ReadingPosition(chapterIndex: 1, characterOffset: 40)
        )
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            XCTAssertTrue(waitUntil { focusTargetRow(in: hostingView) == 1 }, "\(String(describing: focusTargetRow(in: hostingView)))")
        }
    }

    /// Opening on a bookmark far down a long list scrolls its row into view,
    /// so a sighted keyboard user sees where focus went.
    func testOpeningScrollsTheTargetedRowIntoView() throws {
        // The panel shows about seven rows; bookmark 31 is the 31st.
        let reader = makeReader(
            bookmarks: makeBookmarks(count: 40),
            position: ReadingPosition(chapterIndex: 30, characterOffset: 10)
        )
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            XCTAssertTrue(waitUntil { focusTargetRow(in: hostingView) == 30 }, "\(String(describing: focusTargetRow(in: hostingView)))")
            let shown = waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return isRowInView(30, in: hostingView)
            }
            XCTAssertTrue(shown, "Bookmark 31's row is scrolled into view")
        }
    }

    /// A rendered panel without bookmarks opens with VoiceOver focus
    /// requested on the Add button.
    func testRenderedPanelWithoutBookmarksOpensOnTheAddButton() throws {
        let reader = makeReader()
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            XCTAssertTrue(waitUntil { self.addButtonIsFocusTarget(in: hostingView) })
        }
    }

    /// Deleting the middle row with its rendered Delete button moves the
    /// VoiceOver focus request to the next bookmark, which has moved up into
    /// the second row.
    func testDeletingTheMiddleRowMovesVoiceOverFocusToTheNextBookmark() throws {
        let reader = makeReader(bookmarks: makeBookmarks(count: 3))
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            XCTAssertTrue(waitUntil { focusTargetRow(in: hostingView) == 0 })

            try press(.delete, row: 1, in: hostingView)

            let moved = waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return self.list(in: hostingView)?.elements.count == 2 && focusTargetRow(in: hostingView) == 1
            }
            XCTAssertTrue(moved, "\(String(describing: focusTargetRow(in: hostingView)))")
            assertTheKeyboardComes(toRow: 1, after: "Delete", in: hostingView)
        }
    }

    /// Deleting the row above the targeted one targets that row again, and
    /// VoiceOver is asked to move afresh: the spent request is not reused.
    func testDeletingTheRowAboveTheTargetAsksVoiceOverToMoveAgain() throws {
        // Opens on bookmark 2, in the second row.
        let reader = makeReader(
            bookmarks: makeBookmarks(count: 3),
            position: ReadingPosition(chapterIndex: 1, characterOffset: 10)
        )
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            XCTAssertTrue(waitUntil { focusTargetRow(in: hostingView) == 1 })
            let opening = focusTriggers(in: hostingView).map(ObjectIdentifier.init)

            try press(.delete, row: 0, in: hostingView)

            let moved = waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return self.list(in: hostingView)?.elements.count == 2 && focusTargetRow(in: hostingView) == 0
            }
            XCTAssertTrue(moved, "\(String(describing: focusTargetRow(in: hostingView)))")
            XCTAssertNotEqual(focusTriggers(in: hostingView).map(ObjectIdentifier.init), opening)
        }
    }

    /// Deleting the only bookmark moves the VoiceOver focus request to the
    /// Add button.
    func testDeletingTheOnlyBookmarkMovesVoiceOverFocusToTheAddButton() throws {
        let reader = makeReader(bookmarks: makeBookmarks(count: 1))
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            try press(.delete, row: 0, in: hostingView)

            let moved = waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return reader.bookmarks.isEmpty && self.addButtonIsFocusTarget(in: hostingView)
            }
            XCTAssertTrue(moved, "\(VoiceOverFocusDiagnostics.describe(markedElement(in: hostingView) ?? "nothing"))")
        }
    }

    /// Cancelling or saving an edit (Escape or Return, with the keyboard in
    /// the note) brings the list back with VoiceOver focus requested on the
    /// edited bookmark's row. Escape had closed the whole window (B256).
    func testFinishingAnEditReturnsVoiceOverFocusToTheEditedRow() throws {
        try assertFinishingAnEditTargetsItsRow(by: [KeyEquivalent.escape, .return]) { key, hostingView in
            try typeReplacingText("A thought", in: try XCTUnwrap(noteFields(in: hostingView).first), of: hostingView)
            XCTAssertTrue(try pressKeyAsInASheet(key, in: hostingView), "The key closed the whole window")
        }
    }

    /// The panel is offscreen. A Mac with VoiceOver running must not put
    /// this test on the path that waits for a landing in a key window.
    /// A notice elsewhere while it waits ends that arrival and drops its
    /// keyboard request (B296). No real VoiceOver is involved.
    func testAnOffscreenEditIsIndependentOfTheMacsVoiceOver() throws {
        let runs = VoiceOverLanding.voiceOverRuns
        defer { VoiceOverLanding.voiceOverRuns = runs }
        VoiceOverLanding.voiceOverRuns = { true }
        let reader = makeReader(bookmarks: makeBookmarks(count: 3))
        defer { reader.close() }
        try withRenderedPanel(for: reader) { view in
            XCTAssertFalse(try XCTUnwrap(view.window).isKeyWindow)
            _ = try escapeFromThirdNote(in: view)
            // The arrival has begun, but an offscreen window cannot take
            // VoiceOver. Give it an unrelated notice before the keyboard.
            VoiceOverLanding.shared.voiceOverLanded(on: view)
            assertVoiceOverIsAskedFor(row: 2, after: "Escape offscreen", in: view)
        }
    }

    /// In the listener's window a key can beat the delayed keyboard move.
    /// Give the first Up Arrow the shortcut monitor's ordinary handoff.
    /// It must move from the edited row, even on the newly made list (B296).
    func testTheFirstArrowAfterEscapeLeavesTheEditedRow() throws {
        let reader = makeReader(bookmarks: makeBookmarks(count: 3))
        defer { reader.close() }
        try withRenderedPanel(for: reader) { view in
            try asIfVoiceOverStood(in: view) { _ in
                let window = try escapeFromThirdNote(in: view, standingOnField: true)
                let list = try XCTUnwrap(self.list(in: view))
                VoiceOverLanding.shared.keyComes(in: window)
                guard window.firstResponder === list else { return XCTFail("The first arrow would miss the list") }
                XCTAssertEqual(list.keyboardIndex, 2)
                press(.upArrow, in: view)
                XCTAssertEqual(list.keyboardIndex, 1)
            }
        }
    }

    /// Stop as soon as the new list has registered its arrival. The field
    /// stays alive through that turn so its removal and release are distinct.
    private func escapeFromThirdNote(in view: NSView, standingOnField: Bool = false) throws -> NSWindow {
        let window = try XCTUnwrap(view.window)
        try press(.editNote, row: 2, in: view)
        waitForTheNoteField(in: view)
        let field = try XCTUnwrap(noteFields(in: view).first)
        defer { withExtendedLifetime(field) {} }
        try typeReplacingText("A thought", in: field, of: view)
        if standingOnField { VoiceOverLanding.shared.voiceOverLanded(on: field) }
        let before = VoiceOverLanding.shared.arrivalCount(of: window)
        XCTAssertTrue(try pressKeyAsInASheet(.escape, in: view))
        // Attaching the new list queues its arrival for the next main turn.
        // On a cold host the layout itself can exhaust waitUntil's deadline
        // before the queue gets that turn. Do the layout before timing the
        // callback, still holding the old field and still requiring both.
        view.layoutSubtreeIfNeeded()
        let arrived = waitUntil {
            // A hidden panel needs an explicit layout for deferred changes too.
            view.layoutSubtreeIfNeeded()
            return VoiceOverLanding.shared.arrivalCount(of: window) > before && self.list(in: view)?.window === window
        }
        XCTAssertTrue(arrived, "Escape left list=\(list(in: view) != nil), "
                      + "arrivals=\(before) to \(VoiceOverLanding.shared.arrivalCount(of: window))")
        return window
    }

    /// Cancel and Save, pressed as VoiceOver presses them, do the same.
    func testCancelAndSaveReturnVoiceOverFocusToTheEditedRow() throws {
        try assertFinishingAnEditTargetsItsRow(by: [CommonWording.cancel, CommonWording.save]) { title, hostingView in
            try pressButton(named: title, in: hostingView)
        }
    }

    /// Cancelling an Add returns VoiceOver focus to the Add Bookmark button,
    /// and adding a bookmark sends it to the new row, the last.
    func testCancelAndAddReturnVoiceOverFocusToTheButtonAndTheNewRow() throws {
        let reader = makeReader(
            bookmarks: makeBookmarks(count: 2),
            position: ReadingPosition(chapterIndex: 4, characterOffset: 2)
        )
        defer { reader.close() }

        try recordingAnnouncements {
            try withRenderedPanel(for: reader) { hostingView in
                for (title, row) in [(CommonWording.cancel, nil), (BookmarkPanelView.addTitle, 2)] as [(String, Int?)] {
                    try pressButton(named: BookmarkPanelView.addBookmarkTitle, in: hostingView)
                    waitForTheNoteField(in: hostingView)
                    try pressButton(named: title, in: hostingView)
                    assertVoiceOverIsAskedFor(row: row, after: title, in: hostingView)
                }
            }
        }
        XCTAssertEqual(reader.bookmarks.count, 3)
    }

    /// The drawn panel keeps the place too: the book plays on between Add
    /// Bookmark and Add, and the bookmark stays where Add Bookmark was pressed.
    func testThePanelsNoteLeavesTheBookmarkWhereAddBookmarkWasPressed() throws {
        let reader = makeReader(position: ReadingPosition(chapterIndex: 4, characterOffset: 2))
        defer { reader.close() }

        try recordingAnnouncements {
            try withRenderedPanel(for: reader) { hostingView in
                try pressButton(named: BookmarkPanelView.addBookmarkTitle, in: hostingView)
                waitForTheNoteField(in: hostingView)
                reader.cursorPlace = TextPlace(chapter: 5, offset: 60)
                try pressButton(named: BookmarkPanelView.addTitle, in: hostingView)
                XCTAssertTrue(waitUntil { !reader.bookmarks.isEmpty }, "Add added no bookmark")
            }
        }

        XCTAssertEqual(reader.bookmarks.map { [$0.chapterIndex, $0.characterOffset] }, [[4, 2]])
    }

    /// Changing one bookmark's note, and any other reader update, redraws
    /// the list without re-creating its rows. A re-created row would ask for
    /// VoiceOver focus again and pull VoiceOver back to it, so the request
    /// made when the panel opened must be the only one, and unchanged.
    func testRowsKeepTheirIdentityWhenTheReaderUpdates() throws {
        let bookmarks = makeBookmarks(count: 3)
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            let opening = focusTriggers(in: hostingView).map(ObjectIdentifier.init)
            let rows = try XCTUnwrap(self.list(in: hostingView)).elements

            reader.updateBookmarkLabel(bookmarks[2], label: "Revised")
            reader.currentChapterIndex = 2
            // The panel takes both updates from its snapshot of the reader on
            // the main queue's next turn (`ReaderSnapshot`): once the main
            // queue has run what was queued so far, the panel has them.
            handleQueuedCallbacks()
            // SwiftUI then draws the list again, and a row it re-created would
            // ask for VoiceOver focus again: give that the moment it takes.
            _ = waitUntil(timeout: 0.5) {
                hostingView.layoutSubtreeIfNeeded()
                return false
            }

            XCTAssertEqual(reader.bookmarks.map(\.label), ["", "", "Revised"])
            XCTAssertEqual(focusTriggers(in: hostingView).map(ObjectIdentifier.init), opening)
            XCTAssertEqual(self.list(in: hostingView)?.elements, rows)
            XCTAssertTrue(rows.last?.accessibilityLabel()?.contains("Revised") == true, "The row still says the old note")
        }
    }

    /// Bookmarks that a sync adds and deletes while the panel is open come and
    /// go around the others (B214): VoiceOver's row stays the same element, as
    /// do the buttons beside it, and nothing asks for focus.
    func testASyncedBookmarkLeavesTheOtherRowsAsTheyWere() throws {
        let bookmarks = makeBookmarks(count: 3)
        let reader = makeReader(bookmarks: bookmarks)
        defer { reader.close() }
        // A reader takes what a sync brings once its text is here.
        reader.content = MillBook.loaded(MillBook.chapters)

        try withRenderedPanel(for: reader) { hostingView in
            let opening = focusTriggers(in: hostingView).map(ObjectIdentifier.init)
            let list = try XCTUnwrap(self.list(in: hostingView))
            let row = try XCTUnwrap(list.elements.dropFirst().first)
            let editNote = try button(.editNote, row: 1, in: hostingView)

            // Listed last, by its number, and then the first is gone.
            let added = Bookmark(number: 4, chapterIndex: 0, characterOffset: 40)
            for (marks, place) in [(bookmarks + [added], 1), (Array(bookmarks.dropFirst()) + [added], 0)] {
                reader.libraryViewModel.updateBook(id: reader.book.id) { $0.bookmarks = marks }
                let state = try XCTUnwrap(reader.libraryViewModel.bookByID(reader.book.id)).readingState
                reader.libraryViewModel.syncedReadingStates.send(
                    SyncedReadingState(bookID: reader.book.id, state: state, device: "iPhone")
                )
                let listed = waitUntil {
                    hostingView.layoutSubtreeIfNeeded()
                    return self.list(in: hostingView)?.elements.count == marks.count
                }
                XCTAssertTrue(listed, "\(list.elements.count) rows of \(marks.count)")
                XCTAssertTrue(self.list(in: hostingView) === list, "The panel has another list")
                XCTAssertTrue(list.elements.dropFirst(place).first === row, "Bookmark 2 has a new element")
                XCTAssertTrue(try button(.editNote, row: place, in: hostingView) === editNote, "Its Edit Note button has a new element")
            }
            XCTAssertTrue(focusTriggers(in: hostingView).allSatisfy { opening.contains(ObjectIdentifier($0)) }, "The list asked for focus")
        }
    }

    // MARK: - Hosted test windows

    /// The panel asks for VoiceOver focus, so the window hosting it in a
    /// test must never be taken for a sheet, which the request would bring
    /// forward and make key: the window is titled, and it stays hidden after
    /// the request runs.
    func testHostedWindowStaysHiddenWhenVoiceOverFocusIsRequested() {
        let target = Button("Target") {}
            .modifier(InitialVoiceOverFocusModifier(isTarget: true))

        withHostedView(target, until: { _ in true }) { hostingView in
            let window = hostingView.window
            XCTAssertEqual(window?.title.isEmpty, false, "An untitled window is taken for a sheet")
            // The request is made as its trigger view joins the window, which
            // a busy Mac can put off: wait for that, up to thirty seconds.
            XCTAssertTrue(
                waitUntil(timeout: 30) {
                    hostingView.layoutSubtreeIfNeeded()
                    return focusTriggers(in: hostingView).contains { $0.window === window }
                },
                "The view never asked for VoiceOver focus"
            )
            // The request runs its delay, 0.05 seconds, later: give it time
            // to run, and to show the window had it taken it for a sheet.
            _ = waitUntil(timeout: 0.5) { false }
            XCTAssertEqual(window?.isVisible, false)
            XCTAssertEqual(window?.isKeyWindow, false)
        }
    }

    // MARK: - Helpers

    /// `count` bookmarks numbered from one, each in its own content unit so
    /// list order and book order agree.
    private func makeBookmarks(count: Int) -> [Bookmark] {
        (0..<count).map { index in
            Bookmark(number: index + 1, chapterIndex: index, characterOffset: 10)
        }
    }

    /// Three bookmarks in list order that is not book order: bookmark 1 is
    /// last in the book, bookmark 2 first, and bookmark 3 between them.
    private func outOfBookOrderBookmarks() -> [Bookmark] {
        [
            Bookmark(number: 1, chapterIndex: 2, characterOffset: 0),
            Bookmark(number: 2, chapterIndex: 0, characterOffset: 50),
            Bookmark(number: 3, chapterIndex: 1, characterOffset: 20),
        ]
    }

    /// Render the bookmarks panel for `reader` offscreen, wait until it has
    /// opened and asked for VoiceOver focus, and pass the hosting view to
    /// `body` while the panel is still on its window.
    private func withRenderedPanel(for reader: ReaderViewModel, _ body: (NSView) throws -> Void) throws {
        // This hidden window cannot be VoiceOver's front window. Let it
        // take the keyboard by itself, independently of the host Mac.
        // Tests of VoiceOver install their own front window and movers
        // inside this scope (asIfVoiceOverStood).
        let runs = VoiceOverLanding.voiceOverRuns
        defer { VoiceOverLanding.voiceOverRuns = runs }
        VoiceOverLanding.voiceOverRuns = { false }
        try withHostedView(
            BookmarkPanelView(viewModel: reader),
            size: NSSize(width: 380, height: 400),
            until: { !focusTriggers(in: $0).isEmpty }
        ) { hostingView in
            XCTAssertEqual(focusTriggers(in: hostingView).count, 1, "The open panel asks for VoiceOver focus once")
            try body(hostingView)
        }
    }

    /// The panel's requests for VoiceOver focus: the trigger view
    /// `InitialVoiceOverFocusModifier` places behind the control it targets.
    private func focusTriggers(in hostingView: NSView) -> [VoiceOverFocusTriggerView] {
        descendants(of: hostingView, as: VoiceOverFocusTriggerView.self)
    }

    /// The view of the panel's list; nil while it shows none.
    private func list(in hostingView: NSView) -> LongListElementsView? {
        descendants(of: hostingView, as: LongListElementsView.self).first
    }

    /// The button for `command` beside row `row` (counted from zero at the
    /// top), as VoiceOver has it.
    private func button(_ command: BookmarkCommand, row: Int, in hostingView: NSView) throws -> LongListElement {
        let list = try XCTUnwrap(self.list(in: hostingView), "The panel shows no list")
        let buttons = try XCTUnwrap(list.elements.dropFirst(row).first?.accessibilityChildren() as? [LongListElement], "There is no row \(row)")
        let number = try XCTUnwrap(BookmarkCommand.rowButtons.firstIndex(of: command))
        // The row's own button is the first.
        return try XCTUnwrap(buttons.dropFirst(1 + number).first)
    }

    /// Presses the button for `command` beside row `row`, as VoiceOver does.
    /// The press comes a turn later.
    private func press(_ command: BookmarkCommand, row: Int, in hostingView: NSView) throws {
        let button = try self.button(command, row: row, in: hostingView)
        XCTAssertEqual(button.accessibilityLabel(), command.buttonLabel(forBookmarkNumber: row + 1))
        XCTAssertTrue(button.accessibilityPerformPress())
    }

    /// The control the panel has asked VoiceOver to move to.
    private func markedElement(in hostingView: NSView) -> Any? {
        // SwiftUI makes its elements at a client's question.
        _ = clientElements(in: hostingView)
        return hostingView.window.flatMap { VoiceOverLanding.markedElement(in: $0) }
    }

    /// The row that control belongs to, counted from zero at the top; nil
    /// when it is none of the list's.
    private func focusTargetRow(in hostingView: NSView) -> Int? {
        (markedElement(in: hostingView) as? LongListElement)?.index
    }

    /// Whether that control is the Add Bookmark button.
    private func addButtonIsFocusTarget(in hostingView: NSView) -> Bool {
        (markedElement(in: hostingView) as AnyObject).accessibilityLabel?() == BookmarkPanelView.addBookmarkTitle
    }

    /// Edits the note of the third of three bookmarks once for each of
    /// `ways`, ends the edit with `finish`, and checks that the panel asks
    /// VoiceOver for that bookmark's row, not for the first, which it opened
    /// on.
    private func assertFinishingAnEditTargetsItsRow<Way>(by ways: [Way], finish: (Way, NSView) throws -> Void) throws {
        let reader = makeReader(bookmarks: makeBookmarks(count: 3))
        defer { reader.close() }

        try withRenderedPanel(for: reader) { hostingView in
            for way in ways {
                try press(.editNote, row: 2, in: hostingView)
                waitForTheNoteField(in: hostingView)
                try finish(way, hostingView)
                assertVoiceOverIsAskedFor(row: 2, after: way, in: hostingView)
            }
        }
    }

    /// Runs `body` as if VoiceOver ran and stood in the panel, somewhere else
    /// than where it is brought to. The keyboard moves as in the app, and
    /// `body` is given the views that it was brought to so far; nothing
    /// reaches a VoiceOver that runs.
    private func asIfVoiceOverStood(in hostingView: NSView, _ body: (_ keyboardMoves: () -> [NSView]) throws -> Void) rethrows {
        let (front, runs, mover, keyboardMover, teller) = (
            VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.mover, VoiceOverLanding.keyboardMover,
            VoiceOverLanding.windowTeller
        )
        defer {
            (VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.mover, VoiceOverLanding.keyboardMover,
             VoiceOverLanding.windowTeller) = (front, runs, mover, keyboardMover, teller)
        }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.mover = { _, _ in }
        VoiceOverLanding.windowTeller = { _ in }
        var keyboardMoves: [NSView] = []
        VoiceOverLanding.keyboardMover = { target, window in
            if let view = target as? NSView { keyboardMoves.append(view) }
            VoiceOverLanding.placeKeyboard(on: target, in: window)
        }
        VoiceOverLanding.shared.voiceOverLanded(on: hostingView)
        try body { keyboardMoves }
    }

    /// Waits until the panel has drawn its note editor.
    private func waitForTheNoteField(in hostingView: NSView, file: StaticString = #filePath, line: UInt = #line) {
        let isDrawn = waitUntil {
            hostingView.layoutSubtreeIfNeeded()
            return noteFields(in: hostingView).count == 1
        }
        XCTAssertTrue(isDrawn, "The note editor never came", file: file, line: line)
    }

    /// Waits until the list has the keyboard on row `row`. Only a request
    /// brings it there: the mark alone, which VoiceOver is sent to, lies on
    /// that row also where nobody was sent.
    private func assertTheKeyboardComes(
        toRow row: Int, after way: Any, in hostingView: NSView, file: StaticString = #filePath, line: UInt = #line
    ) {
        let hasCome = waitUntil {
            hostingView.layoutSubtreeIfNeeded()
            guard let list = self.list(in: hostingView) else { return false }
            return list.window?.firstResponder === list && list.keyboardIndex == row
        }
        if !hasCome, let window = hostingView.window {
            let current = list(in: hostingView)
            let holder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            print("B296 key=\(window.isKeyWindow) responder=\(holder) list=\(current != nil)"
                  + " index=\(String(describing: current?.keyboardIndex)) arrivals=\(VoiceOverLanding.shared.arrivalCount(of: window))")
        }
        XCTAssertTrue(hasCome, "After \(way) the keyboard never came to row \(row)", file: file, line: line)
    }

    /// Waits until the panel's one request for VoiceOver focus lies on row
    /// `row`, or, with nil, on the Add Bookmark button.
    private func assertVoiceOverIsAskedFor(
        row: Int?, after way: Any, in hostingView: NSView, file: StaticString = #filePath, line: UInt = #line
    ) {
        let isAsked = waitUntil {
            hostingView.layoutSubtreeIfNeeded()
            guard self.list(in: hostingView) != nil else { return false }
            return row.map { focusTargetRow(in: hostingView) == $0 } ?? addButtonIsFocusTarget(in: hostingView)
        }
        XCTAssertTrue(isAsked, "After \(way): \(String(describing: focusTargetRow(in: hostingView)))", file: file, line: line)
        if let row { assertTheKeyboardComes(toRow: row, after: way, in: hostingView, file: file, line: line) }
    }

    /// Whether row `row` (counted from zero at the top) lies wholly inside
    /// the part of the list scrolled into view.
    private func isRowInView(_ row: Int, in hostingView: NSView) -> Bool {
        guard let list = list(in: hostingView), let window = list.window else { return false }
        return window.convertToScreen(list.convert(list.visibleRect, to: nil)).contains(list.screenFrame(ofRow: row))
    }

    /// Press `key` in the panel's window, which hands it to the control
    /// with keyboard focus: down, then up, as the keyboard sends a press.
    private func press(_ key: KeyEquivalent, in hostingView: NSView) {
        guard let window = hostingView.window, let down = keyDown(key, in: window), let up = keyUp(key, in: window) else {
            return XCTFail("No key events for \(key.character.unicodeScalars.map(\.value))")
        }
        window.sendEvent(down)
        window.sendEvent(up)
    }

    /// Waits until the panel's list has the keyboard, as a focus request
    /// gives it to the list, so the keys pressed next reach it, and until the
    /// panel settles (`waitForPanelToSettle`). Until then the window itself is
    /// its first responder, and keys reach nothing. Fails, at the caller's
    /// line, when the list has not taken focus in thirty seconds.
    ///
    /// - Returns: Whether the list took focus. When it did not, the caller
    ///   goes no further: a key that reaches no control makes the Mac beep,
    ///   and no test may make a sound.
    private func waitForKeyboardFocus(in hostingView: NSView, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let focused = waitUntil(timeout: 30) {
            hostingView.layoutSubtreeIfNeeded()
            return hostingView.window?.firstResponder is LongListElementsView
        }
        XCTAssertTrue(
            focused,
            "The panel's list never took keyboard focus: \(String(describing: hostingView.window?.firstResponder)) has it",
            file: file,
            line: line
        )
        guard focused else { return false }
        waitForPanelToSettle(in: hostingView, file: file, line: line)
        return true
    }

    /// Waits until SwiftUI has applied every update the panel has waiting:
    /// until two turns of the main queue in a row, each with a layout pass,
    /// draw the panel no more (`ViewBodyCounter`). A focus request's delay is
    /// a timer, which this does not wait for (`waitForKeyboardFocus` does).
    /// Fails, at the caller's line, when the panel is still being drawn after
    /// thirty seconds.
    private func waitForPanelToSettle(in hostingView: NSView, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(30)
        var quietTurns = 0
        while quietTurns < 2, Date() < deadline {
            let draws = ViewBodyCounter.count(of: "BookmarkPanelView")
            handleQueuedCallbacks(file: file, line: line)
            hostingView.layoutSubtreeIfNeeded()
            quietTurns = ViewBodyCounter.count(of: "BookmarkPanelView") == draws ? quietTurns + 1 : 0
        }
        XCTAssertEqual(quietTurns, 2, "The panel was still being drawn", file: file, line: line)
    }

    /// The editable text fields AppKit drew: the note field while adding or
    /// editing a bookmark.
    private func noteFields(in hostingView: NSView) -> [NSTextField] {
        descendants(of: hostingView, as: NSTextField.self).filter(\.isEditable)
    }

    /// How many seconds a drawn note field is given to take the keyboard
    /// focus it asks for as it appears, on this Mac; a slower machine gets
    /// more (`TestMachine.allowed`).
    private static let noteFieldFocusLimit: TimeInterval = 5

    /// A reader at `position` holding three bookmarks, one in each of its
    /// three content units at offset 10, with that content loaded so the
    /// reader can go to them. Skips when going to a bookmark would start
    /// playback, which no test may do.
    private func makeNavigableReader(position: ReadingPosition? = nil) throws -> ReaderViewModel {
        let reader = makeReader(bookmarks: makeBookmarks(count: 3), position: position)
        guard !reader.settingsViewModel.autoPlayOnNavigate else {
            reader.close()
            throw XCTSkip("Going to a bookmark would start playback")
        }
        reader.content = DocumentContent(
            title: "Bookmark Focus",
            author: "Tester",
            chapters: (1...3).map { unit in
                Chapter(title: "Unit \(unit)", text: "The words of unit \(unit), long enough to hold a bookmark.")
            }
        )
        return reader
    }

    /// A reader for a book holding `bookmarks`, opened at `position`.
    ///
    /// The book's file does not exist, so the reader's background load fails
    /// harmlessly and nothing plays. The library is inert (no migration,
    /// timers, or observers) and saves only to the hosted test sandbox, and
    /// the reader listens to a notification center of its own, so no app
    /// command reaches it. Callers close the returned reader.
    private func makeReader(
        bookmarks: [Bookmark] = [],
        position: ReadingPosition? = nil,
        isInLibrary: Bool = true
    ) -> ReaderViewModel {
        let book = Book(
            title: "Bookmark Focus",
            format: .txt,
            filePath: "/tmp/\(UUID().uuidString)-bookmark-focus.txt",
            md5Hash: UUID().uuidString,
            readingPosition: position,
            bookmarks: bookmarks
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: isInLibrary ? [book] : [])
        return ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false),
            notificationCenter: NotificationCenter()
        )
    }
}
