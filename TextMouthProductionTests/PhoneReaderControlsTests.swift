import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `PhoneReaderControls` and `PhoneControlDescription`: every reader
/// control's words and traits, for plain states, by the spec's sections
/// under "The reader".
@MainActor
final class PhoneReaderControlsTests: XCTestCase {
    /// The phone still announces the stop while a panel covers the
    /// reader. The fallback without a report uses the same short line.
    func testSpeechRefusalNamesNeitherTheMacNorAWindow() {
        let stop = "Speech stopped because the speech engine refused this passage."
        XCTAssertEqual(SpeechRefusalWording.phoneAnnouncement, stop)
        XCTAssertEqual(SpeechRefusalWording.refusedHere(times: 2, onPhone: true),
                       "Refusals here since you opened the book: 2")
        #if os(iOS)
        XCTAssertEqual(SpeechService.engineRefusedAnnouncement, stop)
        XCTAssertEqual(SpeechRefusalWording.announcement, stop)
        XCTAssertEqual(SpeechRefusalWording.refusedHere(times: 1), "Refusals here since you opened the book: 1")
        #else
        XCTAssertEqual(SpeechService.engineRefusedAnnouncement, "Speech stopped: the Mac's speech engine refused this text.")
        XCTAssertEqual(SpeechRefusalWording.announcement,
                       "Speech stopped: the speech engine refused this passage. Details are in the book's window.")
        XCTAssertEqual(SpeechRefusalWording.refusedHere(times: 1), "Refused here: 1 time while this window has been open.")
        #endif
    }

    // MARK: - Order

    /// The elements after Back and the title, in VoiceOver's order: Book
    /// content, Skip backward just before Play and Skip forward just after it
    /// (FR54), and the grid of three columns under Play, Book Actions in
    /// place of the four actions it gathers (FR51), Previous in Folder and
    /// Next in Folder after it (FR88), and Show text as last of all (FR78),
    /// so no control moved to make room for it.
    func testTheControlsAreInTheSpecsOrder() {
        XCTAssertEqual(PhoneReaderControl.playRow, [.skipBackward, .play, .skipForward])
        XCTAssertEqual(PhoneReaderControl.screen(timerRuns: false), [
            .bookContent, .skipBackward, .play, .skipForward,
            .whereAmI, .navigationUnit, .speed,
            .addBookmark, .bookmarks, .headings,
            .goTo, .returnToPlace, .bookActions,
            .previousInFolder, .nextInFolder,
            .showTextAs,
        ])
        XCTAssertEqual(PhoneReaderControl.grid().count, 12)
        XCTAssertEqual(PhoneReaderControl.grid().first, .whereAmI)
        XCTAssertEqual(PhoneReaderControl.grid().last, .showTextAs)
    }

    /// Book Actions offers Move to Library… (FR101) once for an episode or
    /// an article in its feed, under the name its row gives it, after the
    /// commands for the audio or the text; and no more once the book is the
    /// library's own.
    func testBookActionsOffersTheFeedMoveUntilTheBookIsInTheLibrary() {
        let move = PhoneBookActionCommand.moveToLibrary
        XCTAssertEqual(move.title, "Move to Library…")
        for format in [BookFormat.audio, .txt] {
            var book = Book(
                title: "Transit", format: format, filePath: "/nowhere/Transit.tmb/item", md5Hash: "transit",
                tmbDirectoryName: "Transit.tmb", feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:transit")
            )
            XCTAssertEqual(move.title, FeedWording.title(of: .moveToLibrary, isArticle: !format.isAudio))
            let others: [PhoneBookActionCommand] = format.isAudio ? [.transcribe, .attachTranscript] : [.goToSpokenPassage]
            XCTAssertEqual(PhoneBookActionCommand.commands(for: book), others + [move])
            XCTAssertNil(move.audioCommand(for: book))
            book.feedLink = nil
            XCTAssertFalse(PhoneBookActionCommand.commands(for: book).contains(move))
        }
    }

    // MARK: - Next and Previous in Folder and in Reading List (FR88)

    /// A book read from the Reading List has the list's two moves on its
    /// screen, in a row of their own after the folder's and before Show text
    /// as, Previous before Next; any other book has the folder's alone. No
    /// other control changes its place either way, with or without a timer,
    /// and whatever VoiceOver passes over.
    func testTheReadingListsMovesShowOnlyForABookReadFromTheList() {
        for timerRuns in [false, true] {
            let plain = PhoneReaderControl.screen(timerRuns: timerRuns)
            let fromList = PhoneReaderControl.screen(timerRuns: timerRuns, readFromReadingList: true)
            XCTAssertEqual(PhoneReaderControl.screen(timerRuns: timerRuns, readFromReadingList: false), plain)
            XCTAssertFalse(plain.contains(.previousInReadingList), "\(plain)")
            XCTAssertFalse(plain.contains(.nextInReadingList), "\(plain)")
            XCTAssertEqual(fromList.filter { !PhoneReaderControl.readingListMoves.contains($0) }, plain, "another control moved")
            XCTAssertEqual(
                Array(fromList.suffix(5)),
                [.previousInFolder, .nextInFolder, .previousInReadingList, .nextInReadingList, .showTextAs]
            )
            XCTAssertEqual(
                PhoneReaderControl.voiceOverOrder(
                    timerRuns: timerRuns, voiceOverRuns: true, hidingSkips: true, readFromReadingList: true
                ),
                fromList.filter { !$0.isSkip }
            )
        }
        XCTAssertEqual(
            PhoneReaderControl.gridRows(readFromReadingList: true).suffix(3),
            [[.previousInFolder, .nextInFolder], [.previousInReadingList, .nextInReadingList], [.showTextAs]]
        )
    }

    /// Each of the four buttons makes the Mac's command of its name: through
    /// the folder or the Reading List, down for Next and up for Previous; no
    /// other control moves to another book.
    func testEachMoveButtonMakesTheMacsCommand() {
        let moves: [PhoneReaderControl: PhoneBookMove] = [
            .previousInFolder: PhoneBookMove(route: .folder, direction: .up),
            .nextInFolder: PhoneBookMove(route: .folder, direction: .down),
            .previousInReadingList: PhoneBookMove(route: .readingList, direction: .up),
            .nextInReadingList: PhoneBookMove(route: .readingList, direction: .down),
        ]
        for control in PhoneReaderControl.allCases {
            XCTAssertEqual(control.bookMove, moves[control], "\(control)")
        }
        XCTAssertEqual(PhoneBookMove(route: .folder, direction: .down).title, ShortcutAction.nextInFolder.title)
        XCTAssertEqual(PhoneBookMove(route: .folder, direction: .up).title, ShortcutAction.previousInFolder.title)
        XCTAssertEqual(PhoneBookMove(route: .readingList, direction: .down).title, ShortcutAction.nextInReadingList.title)
        XCTAssertEqual(PhoneBookMove(route: .readingList, direction: .up).title, ShortcutAction.previousInReadingList.title)
    }

    /// The four buttons say the Mac's command names, as buttons with no hint
    /// and no actions, which open no sheet and are not adjustable. The
    /// Reading List's two say where the book stands in the list as their
    /// value, the Mac's line under the window's title; the folder's two have
    /// no value, even for a book read from the list.
    func testTheMoveButtonsSayTheMacsCommandNames() {
        let labels: [PhoneReaderControl: String] = [
            .previousInFolder: "Previous in Folder",
            .nextInFolder: "Next in Folder",
            .previousInReadingList: "Previous in Reading List",
            .nextInReadingList: "Next in Reading List",
        ]
        let fromList = state { $0.readingListPlace = ReadingListPlace(position: 3, count: 12) }
        for (control, label) in labels {
            for described in [describe(control, in: state()), describe(control, in: fromList)] {
                XCTAssertEqual(described.label, label)
                XCTAssertEqual(described.hint, "", "\(control)")
                XCTAssertEqual(described.traits, .button, "\(control)")
                XCTAssertEqual(described.actions, [], "\(control)")
            }
            XCTAssertEqual(describe(control, in: state()).value, "", "\(control)")
            XCTAssertNil(control.sheet, "\(control)")
            XCTAssertNil(control.adjustment, "\(control)")
        }
        for control in PhoneReaderControl.readingListMoves {
            XCTAssertEqual(describe(control, in: fromList).value, "Reading list, book 3 of 12", "\(control)")
        }
        for control in PhoneReaderControl.folderMoves {
            XCTAssertEqual(describe(control, in: fromList).value, "", "\(control)")
        }
    }

    // MARK: - Show Text As

    /// Show text as is a button whose value is the way in force, "Show text
    /// as, Formatted text, button", with a hint that says what it does and
    /// names no gesture; it has no actions, opens no sheet, and is not
    /// adjustable (FR78).
    func testShowTextAsSaysTheWayInForce() {
        let values: [BookContentMode: String] = [.plain: "Plain text", .formatted: "Formatted text", .hidden: "Hidden"]
        for mode in BookContentMode.allCases {
            let button = describe(.showTextAs, in: state { $0.textShownAs = mode })
            XCTAssertEqual(button.label, "Show text as")
            XCTAssertEqual(button.value, values[mode], "\(mode)")
            XCTAssertEqual(button.hint, "Changes how the book's text is shown: formatted, plain, or hidden.")
            XCTAssertEqual(button.traits, .button)
            XCTAssertEqual(button.actions, [])
        }
        XCTAssertEqual(describe(.showTextAs, in: state()).value, "Plain text", "a state starts with plain text")
        XCTAssertNil(PhoneReaderControl.showTextAs.sheet)
        XCTAssertNil(PhoneReaderControl.showTextAs.adjustment)
        XCTAssertEqual(PhoneReaderControl.showTextAs.focusKind, .showTextAs)
    }

    /// Show text by (FR95) is on the screen only while formatted text can show
    /// one page at a time: after Show text as, in a row of its own, so no
    /// other control moves and Show text as stays the same button.
    func testShowTextByFollowsShowTextAsOnlyWhereItIsOffered() {
        for fromList in [false, true] {
            let rows = PhoneReaderControl.gridRows(readFromReadingList: fromList)
            XCTAssertEqual(PhoneReaderControl.gridRows(readFromReadingList: fromList, offersTextBy: true), rows + [[.showTextBy]])
            let screen = PhoneReaderControl.screen(timerRuns: false, readFromReadingList: fromList)
            XCTAssertFalse(screen.contains(.showTextBy))
            XCTAssertEqual(
                PhoneReaderControl.screen(timerRuns: false, readFromReadingList: fromList, offersTextBy: true),
                screen + [.showTextBy]
            )
        }
    }

    /// Show text by is a button whose value is the amount in force, "Show
    /// text by, Page, button"; it opens no sheet and is not adjustable.
    func testShowTextBySaysTheAmountInForce() {
        for (scope, value) in [(FormattedTextScope.chapter, "Chapter"), (.page, "Page")] {
            let button = describe(.showTextBy, in: state { $0.textShownBy = scope })
            XCTAssertEqual(button.label, "Show text by")
            XCTAssertEqual(button.value, value)
            XCTAssertEqual(button.hint, "Changes how much of this book's formatted text is shown at once: a chapter or a page.")
            XCTAssertEqual(button.traits, .button)
            XCTAssertEqual(button.actions, [])
        }
        XCTAssertNil(PhoneReaderControl.showTextBy.sheet)
        XCTAssertNil(PhoneReaderControl.showTextBy.adjustment)
    }

    /// While Show text as says Hidden, Book content is not on the screen and
    /// every other control keeps its place, Show text as still last; with or
    /// without a timer, and whatever VoiceOver passes over.
    func testBookContentLeavesTheScreenOnlyWhileTheTextIsHidden() {
        for timerRuns in [false, true] {
            let shown = PhoneReaderControl.screen(timerRuns: timerRuns)
            let hidden = PhoneReaderControl.screen(timerRuns: timerRuns, textHidden: true)
            XCTAssertEqual(PhoneReaderControl.screen(timerRuns: timerRuns, textHidden: false), shown)
            XCTAssertEqual(shown.first, .bookContent)
            XCTAssertFalse(hidden.contains(.bookContent), "\(hidden)")
            XCTAssertEqual(hidden, Array(shown.dropFirst()), "another control moved")
            XCTAssertEqual(hidden.last, .showTextAs)
            XCTAssertEqual(hidden.first, .skipBackward)
            let order = PhoneReaderControl.voiceOverOrder(
                timerRuns: timerRuns, voiceOverRuns: true, hidingSkips: true, textHidden: true
            )
            XCTAssertEqual(order.first, .play, "\(order)")
            XCTAssertEqual(order, hidden.filter { !$0.isSkip })
        }
    }

    /// What stands in Book content's place: the choice in force for a text
    /// book, the plain text for an audiobook whatever the choice, and the
    /// plain text, with its "Loading" words, while a book whose text would
    /// be formatted still loads or waits behind its password panel. (Phase 1
    /// as built showed an empty formatted view under the panel, where the
    /// iPhone's rule of frames took VoiceOver on the panel for VoiceOver in
    /// the text.)
    func testWhatStandsInBookContentsPlace() {
        /// The way shown for `mode` in a text book, loading or locked.
        func shown(_ mode: BookContentMode, loading: Bool = false, locked: Bool = false) -> BookContentMode {
            PhoneReaderControls.textShown(mode: mode, isAudioBook: false, isLoading: loading, isLocked: locked)
        }
        for mode in BookContentMode.allCases {
            XCTAssertEqual(shown(mode), mode)
            for (loading, locked) in [(false, false), (true, false), (false, true)] {
                XCTAssertEqual(PhoneReaderControls.textShown(mode: mode, isAudioBook: true, isLoading: loading, isLocked: locked), .plain)
            }
        }
        for (loading, locked) in [(true, false), (false, true), (true, true)] {
            XCTAssertEqual(shown(.formatted, loading: loading, locked: locked), .plain, "loading \(loading), locked \(locked)")
            XCTAssertEqual(shown(.plain, loading: loading, locked: locked), .plain)
            XCTAssertEqual(shown(.hidden, loading: loading, locked: locked), .hidden)
        }
    }

    /// The button goes round the three ways and comes back to the first.
    func testTheButtonGoesRoundTheThreeWays() {
        XCTAssertEqual(BookContentMode.plain.next, .formatted)
        XCTAssertEqual(BookContentMode.formatted.next, .hidden)
        XCTAssertEqual(BookContentMode.hidden.next, .plain)
        for mode in BookContentMode.allCases {
            XCTAssertEqual(mode.next.next.next, mode)
        }
    }

    // MARK: - The Screen and the Menu

    /// Book Actions holds Search in Book (FR54), Sleep Timer, Voice, Book
    /// Info, and Export this book, in that order, none of them on the screen
    /// as well; every control is on the screen or in the menu, never both
    /// (FR51).
    func testBookActionsGathersTheLessFrequentActions() {
        XCTAssertEqual(PhoneReaderControl.bookActionItems, [.searchInBook, .sleepTimer, .voice, .bookInfo, .export])
        // A book with pages read from the Reading List has every control there is.
        let screen = PhoneReaderControl.screen(timerRuns: false, readFromReadingList: true, offersTextBy: true)
        XCTAssertTrue(Set(screen).isDisjoint(with: PhoneReaderControl.bookActionItems), "\(screen)")
        XCTAssertEqual(Set(screen).union(PhoneReaderControl.bookActionItems), Set(PhoneReaderControl.allCases))
        for item in PhoneReaderControl.bookActionItems {
            XCTAssertNotNil(item.sheet, "\(item) opens no sheet from the menu")
        }
        let actions = describe(.bookActions, in: state())
        XCTAssertEqual(actions.label, "Book Actions")
        XCTAssertEqual(actions.hint, "Search, sleep timer, voice, book information, and export.")
        XCTAssertEqual(actions.value, "")
        XCTAssertEqual(actions.traits, .button)
        XCTAssertNil(PhoneReaderControl.bookActions.sheet, "Book Actions opens a menu, not a sheet")
    }

    /// Book Actions offers Speak Info and Speak Full Info on the Actions
    /// rotor, by the Mac's names and in its order (FR86), whatever the book
    /// does; no other control offers them.
    func testBookActionsOffersSpeakInfoAndSpeakFullInfoAsActions() {
        let changes: [(inout PhoneReaderState) -> Void] = [{ _ in }, { $0.isPlaying = true }, { $0.isLoading = true }]
        for change in changes {
            let actions = describe(.bookActions, in: state(change)).actions
            XCTAssertEqual(actions, [.spokenInfo(.brief), .spokenInfo(.full)])
            XCTAssertEqual(actions.map(\.name), ["Speak Info", "Speak Full Info"])
        }
        for control in PhoneReaderControl.allCases where control != .bookActions {
            let actions = describe(control, in: state()).actions
            XCTAssertFalse(actions.contains(.spokenInfo(.brief)) || actions.contains(.spokenInfo(.full)), "\(control)")
        }
    }

    /// VoiceOver reaches Skip backward and Skip forward by default, around
    /// Play (FR54); with Settings' "Hide skip buttons from VoiceOver" on, it
    /// passes over them while it runs, and without VoiceOver every control on
    /// the screen is reachable either way. Play stays adjustable.
    func testVoiceOverReachesTheSkipsUnlessSettingsHideThem() {
        XCTAssertEqual(PhoneReaderControl.allCases.filter { $0.isHiddenFromVoiceOver(hidingSkips: false) }, [])
        let hidden = PhoneReaderControl.allCases.filter { $0.isHiddenFromVoiceOver(hidingSkips: true) }
        XCTAssertEqual(hidden, [.skipBackward, .skipForward])
        for timerRuns in [false, true] {
            let screen = PhoneReaderControl.screen(timerRuns: timerRuns)
            XCTAssertEqual(PhoneReaderControl.voiceOverOrder(timerRuns: timerRuns, voiceOverRuns: true, hidingSkips: false), screen)
            XCTAssertEqual(PhoneReaderControl.voiceOverOrder(timerRuns: timerRuns, voiceOverRuns: false, hidingSkips: true), screen)
            let withoutSkips = PhoneReaderControl.voiceOverOrder(timerRuns: timerRuns, voiceOverRuns: true, hidingSkips: true)
            XCTAssertEqual(withoutSkips, screen.filter { !hidden.contains($0) })
            XCTAssertEqual(Array(withoutSkips.prefix(2)), [.bookContent, .play], "\(withoutSkips)")
        }
        XCTAssertTrue(describe(.play, in: state()).traits.contains(.adjustable), "Play must still move back and forward")
    }

    /// While a timer runs, the Sleep Timer shows under Play as well as in the
    /// menu, its value the time left; with none it is only in the menu.
    func testTheSleepTimerShowsUnderPlayOnlyWhileATimerRuns() {
        let running = PhoneReaderControl.screen(timerRuns: true)
        XCTAssertEqual(Array(running.prefix(5)), [.bookContent, .skipBackward, .play, .skipForward, .sleepTimer])
        XCTAssertEqual(Array(running.dropFirst(5)), PhoneReaderControl.grid())
        XCTAssertFalse(PhoneReaderControl.screen(timerRuns: false).contains(.sleepTimer))
    }

    /// Focus goes back to the Sleep Timer under Play while a timer still runs,
    /// and to Play once it has gone (turned off in its sheet, or run out under
    /// VoiceOver's focus), never to a control no longer on the screen. Every
    /// other control on the screen gets focus back itself.
    func testFocusReturnsToPlayWhenTheSleepTimerHasGone() {
        XCTAssertEqual(PhoneReaderControl.focusTarget(returningTo: .sleepTimer, timerRuns: true), .sleepTimer)
        XCTAssertEqual(PhoneReaderControl.focusTarget(returningTo: .sleepTimer, timerRuns: false), .play)
        for timerRuns in [false, true] {
            for control in PhoneReaderControl.screen(timerRuns: timerRuns) {
                XCTAssertEqual(PhoneReaderControl.focusTarget(returningTo: control, timerRuns: timerRuns), control)
            }
            // The menu's items have no button on the screen but the timer's.
            XCTAssertEqual(PhoneReaderControl.focusTarget(returningTo: .voice, timerRuns: timerRuns), .play)
        }
    }

    /// The grid's rows hold the controls in the grid's order, at most three
    /// to a row, with Add bookmark, Bookmarks, and Headings kept in one row,
    /// and each pair of moves to another book in a row of its own (FR88).
    /// The skips have left the grid for Play's row (FR54).
    func testTheGridRowsKeepOrderAndPairs() {
        for readFromList in [false, true] {
            let rows = PhoneReaderControl.gridRows(readFromReadingList: readFromList)
            let grid = PhoneReaderControl.grid(readFromReadingList: readFromList)
            XCTAssertEqual(rows.flatMap { $0 }, grid, "The rows change VoiceOver's order")
            for row in rows {
                XCTAssertLessThanOrEqual(row.count, 3, "\(row)")
            }
            let together: [[PhoneReaderControl]] = [
                [.addBookmark, .bookmarks, .headings],
                PhoneReaderControl.folderMoves,
            ] + (readFromList ? [PhoneReaderControl.readingListMoves] : [])
            for group in together {
                XCTAssertTrue(
                    rows.contains { row in group.allSatisfy { row.contains($0) } },
                    "\(group) are split across rows: \(rows)"
                )
            }
            XCTAssertFalse(grid.contains { $0.isSkip }, "A skip is still in the grid")
            // Book Actions ends the third row (FR51), the folder's moves have
            // the fourth (FR88), the Reading List's the fifth for a book read
            // from the list, and Show text as has the last to itself (FR78).
            XCTAssertEqual(rows.count, readFromList ? 6 : 5, "The grid changed its shape")
            XCTAssertEqual(rows[2], [.goTo, .returnToPlace, .bookActions])
            XCTAssertEqual(rows[3], [.previousInFolder, .nextInFolder])
            XCTAssertEqual(rows.last, [.showTextAs])
        }
    }

    /// Every control has a focus kind of its own, and every kind belongs to
    /// a control, so a landing on any control is the listener's.
    func testEveryControlHasItsOwnFocusKind() {
        let kinds = PhoneReaderControl.allCases.map(\.focusKind)
        XCTAssertEqual(Set(kinds).count, kinds.count)
        XCTAssertEqual(Set(kinds), Set(PhoneControlKind.allCases))
    }

    /// The controls that open a sheet name it; the others open none.
    func testTheControlsThatOpenASheet() {
        XCTAssertEqual(PhoneReaderControl.navigationUnit.sheet, .navigationUnit)
        XCTAssertEqual(PhoneReaderControl.headings.sheet, .headings)
        XCTAssertEqual(PhoneReaderControl.voice.sheet, .voice)
        XCTAssertEqual(PhoneReaderControl.export.sheet, .export)
        XCTAssertEqual(PhoneReaderControl.searchInBook.sheet, .search)
        XCTAssertNil(PhoneReaderControl.play.sheet)
        XCTAssertNil(PhoneReaderControl.addBookmark.sheet)
        XCTAssertEqual(Set(PhoneReaderControl.allCases.compactMap(\.sheet)), Set(PhoneReaderSheet.allCases))
    }

    // MARK: - Search in Book

    /// Search in Book is the Mac's command, a button with a hint saying what
    /// it opens, no value, and no actions; it is under Book Actions, first
    /// (FR54), and no longer on the screen.
    func testSearchInBook() {
        let search = describe(.searchInBook, in: state())
        XCTAssertEqual(search.label, "Search in Book")
        XCTAssertEqual(search.value, "")
        XCTAssertEqual(search.hint, "Opens a search of the book's text.")
        XCTAssertEqual(search.traits, .button)
        XCTAssertEqual(search.actions, [])
        XCTAssertEqual(PhoneReaderControl.bookActionItems.first, .searchInBook)
        for timerRuns in [false, true] {
            XCTAssertFalse(PhoneReaderControl.screen(timerRuns: timerRuns).contains(.searchInBook))
        }
        // Focus comes back to Book Actions after the search sheet, as for the
        // menu's other items: Search in Book has no button to come back to.
        XCTAssertEqual(PhoneReaderControl.focusTarget(returningTo: .bookActions, timerRuns: false), .bookActions)
    }

    // MARK: - Play

    /// Paused: "Play", adjustable, starting a media session, with the unit
    /// in its hint and no value.
    func testPlayWhilePaused() {
        let play = describe(.play, in: state())
        XCTAssertEqual(play.label, "Play")
        XCTAssertEqual(play.value, "")
        XCTAssertEqual(play.hint, "Moves back or forward by sentence.")
        XCTAssertEqual(play.traits, [.button, .adjustable, .startsMediaSession])
        XCTAssertEqual(play.actions, [])
    }

    /// Play has no actions in any state (FR55, replacing FR52's Sleep Timer
    /// action): a swipe up or down moves and a double tap plays or pauses, so
    /// VoiceOver never says "Actions available" on it.
    func testPlayHasNoActions() {
        let changes: [(inout PhoneReaderState) -> Void] = [
            { _ in }, { $0.isPlaying = true }, { $0.isLoading = true }, { $0.sleepTimerStatus = "9:57 remaining" },
        ]
        for change in changes {
            XCTAssertEqual(describe(.play, in: state(change)).actions, [])
        }
    }

    /// The three adjustable controls, and what a swipe up or down on each
    /// does: Play moves, Navigation unit and Speed step. Each says it is
    /// adjustable, and no other control does: not the Sleep Timer under Play,
    /// whose swipes pick its actions (the user's correction to FR55).
    func testWhatAdjustingEachControlDoes() {
        let adjustable: [PhoneReaderControl: PhoneControlAdjustment] = [
            .play: .move, .navigationUnit: .unit, .speed: .speed,
        ]
        for control in PhoneReaderControl.allCases {
            XCTAssertEqual(control.adjustment, adjustable[control], "\(control)")
            XCTAssertEqual(
                describe(control, in: state()).traits.contains(.adjustable), adjustable[control] != nil,
                "\(control)'s adjustable trait and its adjustment disagree"
            )
        }
    }

    /// Playing: "Pause", with an empty value, and without the media trait,
    /// so that VoiceOver saying "Play" after a pause confirms it.
    func testPlayWhilePlaying() {
        let play = describe(.play, in: state { $0.isPlaying = true; $0.moveWords = "Kept" })
        XCTAssertEqual(play.label, "Pause")
        XCTAssertEqual(play.value, "")
        XCTAssertEqual(play.traits, [.button, .adjustable])
    }

    /// After a paused move, Play's value is what the move said; while
    /// loading, "Loading".
    func testPlaysValueAfterAMoveAndWhileLoading() {
        XCTAssertEqual(describe(.play, in: state { $0.moveWords = "Heading: The Battle" }).value, "Heading: The Battle")
        XCTAssertEqual(describe(.play, in: state { $0.isLoading = true }).value, "Loading")
    }

    /// The hint names whatever unit is in force.
    func testPlaysHintNamesTheUnit() {
        XCTAssertEqual(describe(.play, in: state { $0.steps = PhoneSkipPair(forward: .seconds30, backward: .seconds30) }).hint, "Moves back or forward by 30 seconds.")
    }

    // MARK: - Where Am I?

    /// Where Am I?'s value is the place, computed when asked; it's a button
    /// starting a media session, with the Mac's two actions.
    func testWhereAmI() {
        let control = describe(.whereAmI, in: state())
        XCTAssertEqual(control.label, "Where Am I?")
        XCTAssertEqual(
            control.value,
            "The Battle, 12 minutes remaining in this heading, Page 112 of 300, 30 percent, 3 hours remaining"
        )
        XCTAssertEqual(control.hint, "")
        XCTAssertEqual(control.traits, [.button, .startsMediaSession])
        XCTAssertEqual(control.actions, [.whereAmIFullSummary, .copyReadingPosition])
        XCTAssertEqual(control.actions.map(\.name), ["Where Am I? Full Summary", "Copy Reading Position"])
    }

    /// Each action on the Actions rotor knows the command whose keys do the
    /// same, which it is named with (FR22); those no key runs have none, nor
    /// has a command of the audio editor's that can't act now (FR111).
    func testEachActionKnowsTheCommandWhoseKeysItNames() {
        let actions: [PhoneControlAction] = [
            .whereAmIFullSummary, .copyReadingPosition, .spokenInfo(.brief), .spokenInfo(.full), .resetSleepTimer,
            .editor(.editorCut, title: "Cut", canAct: true),
        ]
        XCTAssertEqual(actions.map(\.shortcut), [
            .whereAmIFull, .copyReadingPosition, .speakInfo, .speakFullInfo, .restartSleepTimer, .editorCut,
        ])
        for action in [
            .cancelSleepTimer, .secondSkip(forward: true, unit: .seconds30), .chooseStep(forward: true, unit: .seconds30),
            .editor(.editorCut, title: "Cut", canAct: false),
        ] as [PhoneControlAction] {
            XCTAssertNil(action.shortcut, action.name)
        }
    }

    /// While its announcement speaks, the Mac's stop label.
    func testWhereAmIWhileSpeaking() {
        XCTAssertEqual(
            describe(.whereAmI, in: state { $0.isWhereAmISpeaking = true }).label,
            "Stop Where Am I announcement"
        )
    }

    /// An audiobook adds its place in the recording; a book without pages or
    /// a heading leaves those out; a finished book says "Finished".
    func testWhereAmIsValueByKindOfBook() {
        var parts = whereAmIParts()
        parts.timeIntoRecording = 7_980
        XCTAssertEqual(
            PhoneReaderControls.whereAmIValue(parts),
            "The Battle, 12 minutes remaining in this heading, Page 112 of 300, 2 hours, 13 minutes in, 30 percent, 3 hours remaining"
        )

        parts = whereAmIParts()
        parts.heading = nil
        parts.remainingInHeading = nil
        parts.pageLabel = ""
        XCTAssertEqual(PhoneReaderControls.whereAmIValue(parts), "30 percent, 3 hours remaining")

        parts = whereAmIParts()
        parts.isFinished = true
        XCTAssertEqual(PhoneReaderControls.whereAmIValue(parts), "The Battle, Page 112 of 300, Finished")
    }

    /// With the setting that names the speed on, the time left says it, as
    /// the Mac's summary does.
    func testWhereAmINamesTheSpeedWhenTheSettingDoes() {
        var parts = whereAmIParts()
        parts.speed = .audio(2)
        XCTAssertTrue(PhoneReaderControls.whereAmIValue(parts).hasSuffix("3 hours remaining at 2.0 times speed"))
    }

    // MARK: - Navigation Unit and Speed

    /// Navigation unit: the Mac's label and the unit's name as its value,
    /// a button that's adjustable.
    func testNavigationUnit() {
        let control = describe(.navigationUnit, in: state { $0.steps = PhoneSkipPair(forward: .bookmark, backward: .bookmark) })
        XCTAssertEqual(control.label, "Navigation unit")
        XCTAssertEqual(control.value, "Bookmark")
        XCTAssertEqual(control.hint, "Chooses what Play and the skip buttons move by.")
        XCTAssertEqual(control.traits, [.button, .adjustable])
    }

    /// A text book's Speed in words per minute, stepping by 25.
    func testSpeedForATextBook() {
        let control = describe(.speed, in: state { $0.wordsPerMinute = 200 })
        XCTAssertEqual(control.label, "Speed")
        XCTAssertEqual(control.value, "200 words per minute")
        XCTAssertEqual(control.hint, "Changes the speed in steps of 25 words per minute.")
        XCTAssertEqual(control.traits, .adjustable)
    }

    /// An audiobook's Audio speed as a multiple, stepping by 0.1.
    func testSpeedForAnAudiobook() {
        let control = describe(.speed, in: state { $0.isAudioBook = true; $0.audioSpeed = 1.25 })
        XCTAssertEqual(control.label, "Audio speed")
        XCTAssertEqual(control.value, "1.25 times speed")
        XCTAssertEqual(control.hint, "Changes the speed in steps of 0.1 times")
        XCTAssertEqual(control.traits, .adjustable)
    }

    /// While a feed, a folder, or the Reading List around the book has
    /// settings of its own, Speed's value ends with whose speed a step
    /// changes (FR23): the place's, or the book's, which keeps its own.
    func testSpeedSaysWhoseSpeedAStepChanges() {
        let feed = PlaybackLayer(place: .feed(UUID()), name: "The Tactile Atlas", choices: PlaybackChoices(speed: 1.5))
        let followed = describe(.speed, in: state {
            $0.isAudioBook = true
            $0.audioSpeed = 1.5
            $0.liesInAPlace = true
            $0.playbackOwner = feed
        })
        XCTAssertEqual(followed.label, "Audio speed")
        XCTAssertEqual(followed.value, "1.5 times speed, for this feed")
        let apart = describe(.speed, in: state { $0.liesInAPlace = true })
        XCTAssertEqual(apart.value, "200 words per minute, for this book only")
    }

    // MARK: - The Grid's Buttons

    /// The heading buttons are gone for everyone (FR54): Play adjusted by
    /// the heading unit makes their moves, and Headings and Search in Book's
    /// neighbors are what the grid's second row holds now.
    func testTheHeadingButtonsAreGone() {
        let labels = PhoneReaderControl.allCases.map { describe($0, in: state()).label }
        XCTAssertFalse(labels.contains(ShortcutAction.previousHeading.title), "\(labels)")
        XCTAssertFalse(labels.contains(ShortcutAction.nextHeading.title), "\(labels)")
        XCTAssertTrue(PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: false).contains(.heading))
    }

    /// Add bookmark becomes Remove bookmark near a bookmark.
    func testAddBookmark() {
        XCTAssertEqual(describe(.addBookmark, in: state()).label, "Add bookmark")
        XCTAssertEqual(describe(.addBookmark, in: state { $0.isNearBookmark = true }).label, "Remove bookmark")
    }

    /// Bookmarks' value is the count, left out at none.
    func testBookmarksCount() {
        XCTAssertEqual(describe(.bookmarks, in: state()).value, "")
        XCTAssertEqual(describe(.bookmarks, in: state { $0.bookmarkCount = 1 }).value, "1 bookmark")
        XCTAssertEqual(describe(.bookmarks, in: state { $0.bookmarkCount = 3 }).value, "3 bookmarks")
        XCTAssertEqual(describe(.bookmarks, in: state()).hint, "Opens the list of bookmarks.")
    }

    /// Headings' value is the heading and its place.
    func testHeadingsValue() {
        let control = describe(.headings, in: state())
        XCTAssertEqual(control.label, "Headings")
        XCTAssertEqual(control.value, "The Battle, 2 of 3")
        XCTAssertEqual(control.hint, "Opens the list of headings.")
    }

    /// Go To, Return, Book Info: their words.
    func testGoToReturnAndBookInfo() {
        XCTAssertEqual(describe(.goTo, in: state()).label, "Go To")
        XCTAssertEqual(describe(.goTo, in: state()).hint, "Goes to a page, a percent, or a time.")
        XCTAssertEqual(describe(.returnToPlace, in: state()).label, "Return to previous reading position")
        XCTAssertEqual(describe(.returnToPlace, in: state()).hint, "Goes back to where the last jump began.")
        XCTAssertEqual(describe(.bookInfo, in: state()).label, "Book Info")
    }

    /// Book Info's hint follows the book, as the Mac's reader button does
    /// (FU62): a book of the listener's own says it edits, and an episode or
    /// article in its feed, whose Book Info only shows, says that.
    func testBookInfoHintFollowsWhetherTheBooksInfoIsReadOnly() {
        let own = describe(.bookInfo, in: state())
        XCTAssertEqual(own.hint, "Edit book metadata")
        XCTAssertEqual(own.hint, FeedItemBookInfoWording.readerButtonLabel(readOnly: false))

        let episode = describe(.bookInfo, in: state { $0.hasReadOnlyBookInfo = true })
        XCTAssertEqual(episode.hint, "Show book information")
        XCTAssertEqual(episode.hint, FeedItemBookInfoWording.readerButtonLabel(readOnly: true))

        // Only the hint differs: the label and the trait are one button's.
        XCTAssertEqual(episode.label, own.label)
        XCTAssertEqual(episode.traits, own.traits)
    }

    /// Book content keeps its twelve lines while they fit in 55 percent of the
    /// screen, and is cut to that share at the largest text sizes, so Play
    /// still shows under it; an unmeasured screen leaves the twelve lines.
    func testBookContentLeavesRoomForPlayAtTheLargestTextSizes() {
        // The default size on the smallest iPhone: 300 points of 560 fits.
        XCTAssertEqual(PhoneReaderControls.bookContentHeight(scaled: 300, visible: 560), 300)
        // The largest accessibility size, about 3.1 times the body's: cut.
        XCTAssertEqual(PhoneReaderControls.bookContentHeight(scaled: 935, visible: 750), 412.5, accuracy: 0.001)
        XCTAssertEqual(PhoneReaderControls.bookContentHeight(scaled: 300, visible: 0), 300)
    }

    /// Go To's value is the place, as the sheet's Page and Time fields start:
    /// the page and the time, the page left out in a book without pages, and
    /// nothing while loading (FR50). It is no button's visible title: Go To
    /// shows its name alone.
    func testGoToSaysThePageAndTheTime() {
        let place = state { $0.goToPage = "Page 112 of 300"; $0.goToTime = "1:02:03" }
        XCTAssertEqual(describe(.goTo, in: place).value, "Page 112 of 300, 1:02:03")
        XCTAssertEqual(describe(.goTo, in: state { $0.goToTime = "0:05:00" }).value, "0:05:00")
        XCTAssertEqual(describe(.goTo, in: state()).value, "")
        var loading = place
        loading.isLoading = true
        XCTAssertEqual(describe(.goTo, in: loading).value, "")
        XCTAssertEqual(describe(.goTo, in: place).label, "Go To", "The place belongs in the value, after the name")
    }

    /// Export this book is the Mac's toolbar button: its spoken label, its drawn
    /// title "Export", and its hint, a button with no value and no actions; it
    /// follows Book Info and comes before the skips.
    func testExportThisBook() {
        let export = describe(.export, in: state())
        XCTAssertEqual(export.label, "Export this book")
        XCTAssertEqual(export.visibleTitle, "Export")
        XCTAssertEqual(export.value, "")
        XCTAssertEqual(export.hint, "Opens the Export dialog: the book's audio, its text, or its own file.")
        XCTAssertEqual(export.traits, .button)
        XCTAssertEqual(export.actions, [])
        let order = PhoneReaderControl.allCases
        XCTAssertEqual(order.firstIndex(of: .export), order.firstIndex(of: .bookInfo).map { $0 + 1 })
        XCTAssertEqual(order.firstIndex(of: .skipBackward), order.firstIndex(of: .export).map { $0 + 1 })
        for control in PhoneReaderControl.allCases where control != .export {
            XCTAssertNil(describe(control, in: state()).visibleTitle, "\(control) draws words other than its label")
        }
    }

    /// Sleep Timer says "Off", or the Mac's spoken status; it is a button,
    /// not adjustable, that opens the sheet, with the sheet's Reset Timer and
    /// Cancel Timer as its actions, by the Mac's names (FR55).
    func testSleepTimerValue() {
        XCTAssertEqual(describe(.sleepTimer, in: state()).value, "Off")
        XCTAssertEqual(
            describe(.sleepTimer, in: state { $0.sleepTimerStatus = "stops at the end of this heading" }).value,
            "stops at the end of this heading"
        )
        let timer = describe(.sleepTimer, in: state { $0.sleepTimerStatus = "9:57 remaining" })
        XCTAssertEqual(timer.label, "Sleep Timer")
        XCTAssertEqual(timer.value, "9:57 remaining")
        XCTAssertEqual(timer.hint, "Opens the sleep timer.")
        XCTAssertEqual(timer.traits, .button)
        XCTAssertEqual(timer.actions, [.resetSleepTimer, .cancelSleepTimer])
        XCTAssertEqual(timer.actions.map(\.name), ["Reset Timer", "Cancel Timer"])
    }

    /// Voice for a text book, with the Mac's label as its hint; Audio
    /// Settings for an audiobook, with no hint repeating its label.
    func testVoice() {
        let text = describe(.voice, in: state())
        XCTAssertEqual(text.label, "Voice")
        XCTAssertEqual(text.hint, "Change voice for this book")
        let audio = describe(.voice, in: state { $0.isAudioBook = true })
        XCTAssertEqual(audio.label, "Audio Settings")
        XCTAssertEqual(audio.hint, "")
    }

    /// The skip buttons name the unit in force, and have no value or hint.
    func testTheSkipButtons() {
        let backward = describe(.skipBackward, in: state { $0.steps.backward = .heading })
        XCTAssertEqual(backward.label, "Skip backward: Heading")
        XCTAssertEqual(backward.value, "")
        XCTAssertEqual(backward.hint, "")
        XCTAssertEqual(backward.traits, .button)
        XCTAssertEqual(describe(.skipForward, in: state()).label, "Skip forward: Sentence")
    }

    /// The names of the primary and second steps are independent. Hiding
    /// both buttons keeps their actions on Play in reading order.
    func testSecondarySkipsAndDirectionalChoices() {
        let current = state {
            $0.steps = PhoneSkipPair(forward: .seconds30, backward: .seconds10)
            $0.secondSteps = PhoneSkipPair(forward: .heading, backward: .bookmark)
        }
        XCTAssertEqual(describe(.skipForward, in: current).label, "Skip forward: 30 seconds")
        XCTAssertEqual(describe(.skipBackward, in: current).label, "Skip backward: 10 seconds")
        XCTAssertEqual(describe(.skipForward, in: current).actions.map(\.name), ["Skip forward: Heading"])
        XCTAssertEqual(describe(.skipBackward, in: current).actions.map(\.name), ["Skip backward: Bookmark"])
        XCTAssertEqual(describe(.navigationUnit, in: current).actions.map(\.name),
                       ["Backward navigation unit: 10 seconds", "Forward navigation unit: 30 seconds"])
        var hidden = current
        hidden.hidesSkips = true
        XCTAssertEqual(describe(.play, in: hidden).actions.map(\.name), ["Skip backward: Bookmark", "Skip forward: Heading"])
    }

    /// Only controls that have actions should cause VoiceOver to offer them.
    func testControlsWithActionsAndMediaSessionTraits() {
        let withActions: Set<PhoneReaderControl> = [
            .whereAmI, .sleepTimer, .bookActions, .navigationUnit, .skipBackward, .skipForward
        ]
        for control in PhoneReaderControl.allCases {
            let description = describe(control, in: state())
            XCTAssertEqual(description.actions.isEmpty, !withActions.contains(control), "\(control)")
            if control != .play && control != .whereAmI {
                XCTAssertFalse(description.traits.contains(.startsMediaSession), "\(control)")
            }
            XCTAssertFalse(description.label.isEmpty, "\(control)")
        }
    }

    // MARK: - Book Content

    /// Book content: the Mac's label, static text, and a hint by the state.
    func testBookContent() {
        let paused = describe(.bookContent, in: state())
        XCTAssertEqual(paused.label, "Book content")
        XCTAssertEqual(paused.hint, "Plays from here.")
        XCTAssertEqual(paused.traits, .staticText)
        XCTAssertEqual(paused.actions, [])
        XCTAssertEqual(
            describe(.bookContent, in: state { $0.isPlaying = true }).hint,
            "Brings the text to the sentence being spoken."
        )
    }

    /// While loading, Book content reads "Loading" and the title; an
    /// audiobook without a transcript says it has no text, and its heading.
    func testBookContentsStandIns() {
        XCTAssertEqual(PhoneReaderControls.bookContentStandIn(in: state { $0.isLoading = true }), "Loading Moby-Dick")
        XCTAssertEqual(
            PhoneReaderControls.bookContentStandIn(in: state { $0.isAudioBook = true }),
            "This audiobook has no text. The Battle."
        )
        XCTAssertNil(PhoneReaderControls.bookContentStandIn(in: state { $0.isAudioBook = true; $0.hasTranscript = true }))
        XCTAssertNil(PhoneReaderControls.bookContentStandIn(in: state()))
    }

    // MARK: - Helpers

    /// What `control` says in `state`.
    private func describe(_ control: PhoneReaderControl, in state: PhoneReaderState) -> PhoneControlDescription {
        PhoneReaderControls.description(of: control, in: state)
    }

    /// A paused text book at "The Battle", the second of three headings,
    /// moving by sentence, changed as `change` says.
    private func state(_ change: (inout PhoneReaderState) -> Void = { _ in }) -> PhoneReaderState {
        let headings = [
            Heading(level: 1, text: "Prologue", chapterIndex: 0, characterOffset: 0),
            Heading(level: 1, text: "The Battle", chapterIndex: 1, characterOffset: 0),
            Heading(level: 1, text: "Coda", chapterIndex: 2, characterOffset: 0),
        ]
        var state = PhoneReaderState(
            bookTitle: "Moby-Dick",
            isLoading: false,
            loadFailure: nil,
            isPlaying: false,
            isAudioBook: false,
            hasTranscript: false,
            steps: PhoneSkipPair(forward: .sentence, backward: .sentence),
            secondSteps: PhoneSkipPair(forward: .seconds30, backward: .seconds30),
            hidesSkips: false,
            moveWords: nil,
            isWhereAmISpeaking: false,
            whereAmI: whereAmIParts(),
            wordsPerMinute: 200,
            audioSpeed: 1,
            isNearBookmark: false,
            bookmarkCount: 0,
            headingPosition: HeadingPosition(in: headings, chapterIndex: 1, characterOffset: 40),
            sleepTimerStatus: ""
        )
        change(&state)
        return state
    }

    /// The spec's example place: "The Battle, 12 minutes remaining in this
    /// heading, Page 112 of 300, 30 percent, 3 hours remaining".
    private func whereAmIParts() -> PhoneWhereAmIParts {
        PhoneWhereAmIParts(
            heading: "The Battle",
            remainingInHeading: 720,
            pageLabel: "Page 112 of 300",
            timeIntoRecording: nil,
            percentComplete: 30,
            timeRemaining: 10_800,
            speed: nil,
            isFinished: false
        )
    }
}
