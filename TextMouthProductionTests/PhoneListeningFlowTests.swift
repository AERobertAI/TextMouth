import Combine
import XCTest
@testable import TextMouth

/// The iPhone's listening flow (FR88): a book opened from the Reading List is
/// read from the list, so the list's choices act; and Next and Previous in
/// Folder and in Reading List show the book moved to in the place of the book
/// left, whose place is kept.
///
/// It runs on the Mac's test host over `PhoneSession` and real readers of
/// silent audiobooks in a private world, as `PhoneSessionTests` does: its own
/// library, settings, notification center, and requests, with a media session
/// that shows the system nothing. Nothing is heard, and every announcement is
/// recorded, never posted.
@MainActor
final class PhoneListeningFlowTests: XCTestCase {
    /// Subscriptions a test keeps until it ends.
    private var subscriptions = Set<AnyCancellable>()
    /// What a phone's reader model posted, oldest first.
    private var posted: [VoiceOverAnnouncement] = []
    /// The delays that model asked to wait before posting.
    private var delays: [TimeInterval] = []

    // MARK: - Opening from the Reading List

    /// A book opened by its row at the Reading List is read from the list, as
    /// the snapshot the screen reads says, and its request is used up; the
    /// same book opened from any other view is read as any book, with no
    /// request left for a later reader to claim.
    func testOnlyABookOpenedAtTheReadingListIsReadFromTheList() throws {
        for category in LibraryCategory.allCases {
            // The case's own name, which has no space, labels the world.
            let flow = try makeFlow("PhoneListOpen\(String(describing: category))")
            flow.list([flow.first, flow.second])

            let reader = try XCTUnwrap(flow.open(flow.first, in: category))

            let fromList = category == .readingList
            XCTAssertEqual(reader.isOpenedFromReadingList, fromList, "\(category)")
            XCTAssertEqual(flow.session.snapshot?.isReadFromReadingList, fromList, "\(category)")
            XCTAssertFalse(flow.requests.hasRequest(for: flow.first.id), "\(category): a request was left behind")
            flow.session.closeReader()
        }
    }

    /// A book already open, opened again from the Reading List, keeps its
    /// reader, which claims the request as it is made: the book is read from
    /// the list from then on, and the snapshot follows.
    func testOpeningTheOpenBookFromTheReadingListMarksItsReader() throws {
        let flow = try makeFlow("PhoneListOpenAgain")
        flow.list([flow.first, flow.second])
        let reader = try XCTUnwrap(flow.open(flow.first, in: .allItems))
        waitForReaderToLoad(reader)
        XCTAssertFalse(reader.isOpenedFromReadingList)

        let again = try XCTUnwrap(flow.open(flow.first, in: .readingList))

        XCTAssertTrue(again === reader, "The open book was opened twice")
        XCTAssertTrue(reader.isOpenedFromReadingList)
        XCTAssertTrue(eventually { flow.session.snapshot?.isReadFromReadingList == true }, "The snapshot never followed")
        XCTAssertFalse(flow.requests.hasRequest(for: flow.first.id))
    }

    /// A book that left the library before its row was opened opens nothing
    /// and leaves no request for a later reader of it to claim.
    func testABookTheSessionRefusesLeavesNoRequest() throws {
        let flow = try makeFlow("PhoneListRefused")
        let gone = Book(title: "Gone", format: .audio, filePath: "/Users/reader/gone.m4b", md5Hash: UUID().uuidString)

        XCTAssertNil(flow.open(gone, in: .readingList))

        XCTAssertNil(flow.session.reader)
        XCTAssertFalse(flow.requests.hasRequest(for: gone.id))
    }

    /// A book that leaves the list while it is open is read as any book from
    /// then on, and the snapshot says so, so the screen's title and its
    /// Reading List buttons follow.
    func testABookTakenOffTheListIsNoLongerReadFromIt() throws {
        let flow = try makeFlow("PhoneListLeft")
        flow.list([flow.first, flow.second])
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { flow.session.snapshot?.isReadFromReadingList == true })

        flow.list([flow.second])

        XCTAssertTrue(eventually { flow.session.snapshot?.isReadFromReadingList == false }, "The snapshot never followed")
        XCTAssertFalse(reader.isOpenedFromReadingList)
    }

    // MARK: - The List's Choices Acting

    /// Remove books when finished, first: a book opened from the list that
    /// ends goes on to the book below it, which shows in its place, read from
    /// the list too, and plays; and the finished book leaves the list once
    /// its reader has moved on.
    func testRemoveBooksWhenFinishedTakesTheFinishedBookOffTheList() throws {
        let flow = try makeFlow("PhoneListRemoves")
        flow.list([flow.first, flow.second, flow.third], removesFinished: true)
        flow.world.library.observeFinishedBooks()
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)

        let recorder = recordingAnnouncements {
            reader.handleEndOfBook()
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.second.id },
                "The book below never took the finished book's place"
            )
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Starting: B Volume"])
        XCTAssertTrue(reader.hasClosed, "The finished book's reader is still open")
        XCTAssertTrue(
            eventually { !flow.world.library.readingList.contains(flow.first.id) },
            "The finished book never left the list"
        )
        XCTAssertEqual(flow.world.library.readingList.bookIDs, [flow.second.id, flow.third.id])
        let next = try XCTUnwrap(flow.session.reader)
        XCTAssertTrue(next.isOpenedFromReadingList, "The book gone on to is not read from the list")
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The next book never played")
    }

    /// With Remove books when finished off, as a list starts, the finished
    /// book stays on the list as listening goes on.
    func testAFinishedBookStaysOnTheListWhenTheChoiceIsOff() throws {
        let flow = try makeFlow("PhoneListKeeps")
        flow.list([flow.first, flow.second])
        flow.world.library.observeFinishedBooks()
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)

        reader.handleEndOfBook()

        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.second.id }, "The next book never opened")
        // Everything that takes a finished book off the list has run by
        // now: the list heard of the end a turn after it, and the reader
        // let go of the book as it asked for the next, before the session
        // showed it. One more turn of the main queue, and nothing waits.
        XCTAssertTrue(reader.hasClosed, "The finished book's reader is still open")
        waitForMainQueueTurn()
        XCTAssertEqual(flow.world.library.readingList.bookIDs, [flow.first.id, flow.second.id])
    }

    /// Remove books when finished, last: with nothing to go on to, the book
    /// heard last stays on the list while its reader's screen shows, and
    /// leaves it as the listener leaves that screen (B216). VoiceOver returns
    /// to the row that Remove from Reading List would send it to. Until then
    /// the book is kept for the next launch, since iOS may end the app first.
    func testLeavingAFinishedBookTakesItOffTheList() throws {
        let flow = try makeFlow("PhoneListFinishedLeft")
        let (library, second) = (flow.world.library, flow.second.id)
        flow.list([flow.first, flow.second, flow.third], continuation: .stop, removesFinished: true)
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .readingList, folderPath: ""))
        let left = try XCTUnwrap(PhoneFeedFocusRequest.returning(toBook: second, itemRow: nil, among: rows.rowIDs))
        let neighbor = try XCTUnwrap(rows.neighbor(of: .book(second)))
        let reader = try hearToItsEnd(flow.second, in: flow)
        XCTAssertEqual(flow.preferences.stringArray(forKey: PhoneSession.finishedInReadingListKey), [second.uuidString])

        flow.session.leaveReader()

        XCTAssertTrue(reader.hasClosed, "The finished book stayed open behind the Library")
        XCTAssertNil(flow.session.reader)
        XCTAssertEqual(library.readingList.bookIDs, [flow.first.id, flow.third.id])
        XCTAssertEqual(flow.preferences.stringArray(forKey: PhoneSession.finishedInReadingListKey), [])
        XCTAssertTrue(eventually { !rows.contains(.book(second)) }, "The finished book's row stayed")
        XCTAssertEqual(left.rowOnReturn(in: rows.rowIDs), neighbor)
    }

    /// A finished book left with something still to hear stays open, and on
    /// the list (B216): with a sleep timer set, and gone back over and paused.
    /// Heard to its end again, it goes.
    func testAFinishedBookWithSomethingLeftToHearStaysOnTheList() throws {
        preserveSleepTimers()
        let flow = try makeFlow("PhoneListFinishedStays")
        flow.list([flow.first, flow.second], continuation: .stop, removesFinished: true)
        let reader = try hearToItsEnd(flow.first, in: flow)
        /// Leaves the reader, which stays open with its book on the list.
        func assertStays(_ why: String) {
            flow.session.leaveReader()
            XCTAssertFalse(reader.hasClosed, "The reader closed \(why)")
            XCTAssertTrue(flow.world.library.readingList.contains(flow.first.id), "The book left the list \(why)")
        }

        reader.startSleepTimer(duration: .minutes(30))
        assertStays("with a sleep timer set")
        reader.cancelSleepTimer()
        reader.performSkip(unit: .seconds15, forward: false)
        reader.pause(playingPauseSound: false)
        assertStays("though it was gone back over")

        reader.handleEndOfBook()
        flow.session.leaveReader()
        XCTAssertTrue(reader.hasClosed)
        XCTAssertEqual(flow.world.library.readingList.bookIDs, [flow.second.id])
    }

    /// Listening can stop at a book's end though the list goes on, as with a
    /// sleep timer for the end of the book. Once that book's reader is left
    /// and the book is off the list, Play from the Library or the AirPods
    /// still goes on with the list's next book, not with the one after it in
    /// its folder, which its own end rule names (B216).
    func testPlayAfterLeavingAFinishedBookGoesOnThroughTheList() throws {
        // Play from anywhere asks the app's own store to read a book from the list.
        let flow = try makeFlow("PhoneListFinishedPlay", requests: .shared)
        let books = [flow.first, flow.third, flow.second]
        flow.list(books, continuation: .stop, removesFinished: true)
        _ = try hearToItsEnd(flow.first, in: flow)
        flow.list(books, removesFinished: true)
        flow.session.leaveReader()
        XCTAssertEqual(flow.world.library.readingList.bookIDs, [flow.third.id, flow.second.id])

        let recorder = recordingAnnouncements {
            XCTAssertTrue(flow.session.togglePlayPauseFromAnywhere())
            XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The next book never played")
        }

        let next = try XCTUnwrap(flow.session.reader)
        XCTAssertEqual(next.book.id, flow.third.id)
        XCTAssertTrue(next.isOpenedFromReadingList, "The next book is not read from the list")
        XCTAssertEqual(recorder.announcements.map(\.message), ["Starting: C Volume"])
    }

    /// When a book ends, Stop: the list's choice wins over the book's own
    /// Continue to Next Book, so nothing follows, and VoiceOver hears why.
    func testTheListsStopWinsOverTheBooksOwnEnd() throws {
        let flow = try makeFlow("PhoneListStops")
        flow.list([flow.first, flow.second], continuation: .stop)
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)

        let recorder = recordingAnnouncements {
            reader.handleEndOfBook()
            waitOutAnotherAsk()
        }

        XCTAssertEqual(
            recorder.announcements.map(\.message),
            ["Finished: A Volume. The reading list is set to stop when a book ends."]
        )
        XCTAssertTrue(flow.session.reader === reader, "Another book took the screen")
        XCTAssertFalse(reader.hasClosed)
    }

    /// When a book ends, Play the book above: the book above it in the list
    /// follows, whatever the folder's order says.
    func testPlayTheBookAboveGoesUpTheList() throws {
        let flow = try makeFlow("PhoneListAbove")
        // The list's order is not the folder's: C, A, B.
        flow.list([flow.third, flow.first, flow.second], continuation: .playBookAbove)
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)

        reader.handleEndOfBook()

        XCTAssertTrue(
            eventually(within: 30) { flow.session.reader?.book.id == flow.third.id },
            "The book above in the list never opened"
        )
    }

    /// Skip finished books: with it on, Next in Reading List passes over a
    /// finished book; with it off, it goes to the very next one.
    func testSkipFinishedBooksPassesOverAFinishedBook() throws {
        for skipsFinished in [true, false] {
            let flow = try makeFlow("PhoneListSkips\(skipsFinished)")
            flow.list([flow.first, flow.second, flow.third], skipsFinished: skipsFinished)
            ReadingStatsService.shared.markBookFinished(bookID: flow.second.id, title: flow.second.title)
            let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
            waitForReaderToLoad(reader)

            let recorder = recordingAnnouncements { reader.goThroughReadingList(.down) }

            let expected = skipsFinished ? flow.third : flow.second
            XCTAssertEqual(recorder.announcements.map(\.message), ["Opening: \(expected.title)"], "skips: \(skipsFinished)")
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == expected.id },
                "skips: \(skipsFinished): the book never opened"
            )
            flow.session.closeReader()
        }
    }

    // MARK: - The Folder's Choices Acting

    /// What Folder Settings sets for a folder (FR87) acts when one of its
    /// books ends, from whichever view the book was opened: chosen while the
    /// book is open, and against the global setting, "Play the book above"
    /// shows the book above in the finished one's place. A book read from the
    /// Reading List goes down the list instead, whose own choice comes first.
    /// The window chosen on the Mac is kept, and opens nothing here.
    func testAFoldersChoicesActFromWhicheverViewTheBookWasOpened() throws {
        for category in LibraryCategory.allCases {
            let flow = try makeFlow("PhoneFolderChoice\(String(describing: category))")
            let library = flow.world.library
            library.library.folders[0].listeningOptions = ListeningOptions(nextBookWindow: .newWindow)
            flow.list([flow.first, flow.second, flow.third])
            let reader = try XCTUnwrap(flow.open(flow.second, in: category))
            waitForReaderToLoad(reader)
            // The flow's books have a choice of their own, which would win.
            reader.setLocalEndOfBookBehavior(nil)

            // The model behind the sheet, set as a tap on its row sets it.
            let sheet = FolderSettingsModel(
                folderID: library.library.folders[0].id,
                library: library,
                feedFolders: .following(library.feeds),
                wordsPerMinute: 200,
                defaultAudioSpeed: AudioSpeed.normal,
                defaults: makeSandboxedPreferences("PhoneFolderChoice")
            )
            sheet.continuation = .playBookAbove
            reader.handleEndOfBook()

            let expected = category == .readingList ? flow.third : flow.first
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == expected.id },
                "\(category): \(expected.title) never took the finished book's place"
            )
            XCTAssertTrue(reader.hasClosed, "\(category): the finished book's reader is still open")
            XCTAssertNil(flow.session.listeningReader, "\(category): a book was left open behind the screen")
            XCTAssertEqual(sheet.nextBookWindow, .newWindow, "\(category): the Mac's choice of window was lost")
            flow.session.closeReader()
        }
    }

    // MARK: - Next and Previous in Folder

    /// In the middle of a folder, Next in Folder and Previous in Folder each
    /// say the book they open, once, and that book shows in the place of the
    /// book left, not playing, with no book left open behind it and nothing
    /// asking the navigation to change.
    func testNextAndPreviousInFolderShowTheBookInPlace() throws {
        let moves: [(ReadingList.Direction, KeyPath<Flow, Book>)] = [(.down, \.third), (.up, \.first)]
        for (direction, target) in moves {
            let flow = try makeFlow("PhoneFolderMove\(direction)")
            let shown = recordScreenRequests(of: flow.session)
            let reader = try XCTUnwrap(flow.open(flow.second, in: .folders))
            waitForReaderToLoad(reader)
            let expected = flow[keyPath: target]

            let recorder = recordingAnnouncements {
                reader.goThroughFolder(direction)
                XCTAssertTrue(
                    eventually(within: 30) { flow.session.reader?.book.id == expected.id },
                    "\(direction): the book never took the screen"
                )
            }

            XCTAssertEqual(recorder.announcements.map(\.message), ["Opening: \(expected.title)"], "\(direction)")
            XCTAssertTrue(reader.hasClosed, "\(direction): the book left is still open")
            XCTAssertNil(flow.session.listeningReader, "\(direction): the book left went on behind the screen")
            XCTAssertTrue(shown().isEmpty, "\(direction): the navigation was asked to change")
            let moved = try XCTUnwrap(flow.session.reader)
            waitForReaderToLoad(moved)
            // A request to play is claimed as the load ends, and none was
            // made; what the load's end does is done a turn after it.
            XCTAssertFalse(flow.world.autoplayRequests.hasRequest(for: expected.id), "\(direction): asked to play")
            waitForMainQueueTurn()
            XCTAssertFalse(moved.isPlaybackUnderWay, "\(direction): a book that was not playing started the next")
            XCTAssertFalse(moved.isOpenedFromReadingList)
            flow.session.closeReader()
        }
    }

    /// At a folder's start Previous in Folder, and at its end Next in Folder,
    /// say why nothing moved, and the book stays as it was.
    func testAtAFoldersStartAndEndNothingMovesAndVoiceOverHearsWhy() throws {
        let ends: [(ReadingList.Direction, KeyPath<Flow, Book>)] = [(.up, \.first), (.down, \.third)]
        for (direction, book) in ends {
            let flow = try makeFlow("PhoneFolderEnd\(direction)")
            let reader = try XCTUnwrap(flow.open(flow[keyPath: book], in: .folders))
            waitForReaderToLoad(reader)

            let recorder = recordingAnnouncements {
                assertBeginsNoMove(from: reader, "\(direction)") { reader.goThroughFolder(direction) }
            }

            XCTAssertEqual(recorder.announcements.map(\.message), ["No more books in folder."], "\(direction)")
            XCTAssertTrue(flow.session.reader === reader, "\(direction): another book took the screen")
            XCTAssertFalse(reader.hasClosed, "\(direction)")
            flow.session.closeReader()
        }
    }

    /// From a book that plays, Next in Folder says "Starting", and the next
    /// book shows in its place and plays.
    func testNextInFolderFromAPlayingBookPlaysTheNext() throws {
        let flow = try makeFlow("PhoneFolderPlays")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The first never played")

        let recorder = recordingAnnouncements {
            reader.goThroughFolder(.down)
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.second.id },
                "The next book never took the screen"
            )
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Starting: B Volume"])
        // The book left is closed before the next can play, so the two are
        // never heard together, and its place is in its row.
        XCTAssertTrue(reader.hasClosed)
        XCTAssertFalse(reader.isPlaybackUnderWay, "The book left still plays under the next")
        XCTAssertNil(flow.session.listeningReader, "The book left went on behind the screen")
        XCTAssertNotNil(flow.world.library.bookByID(flow.first.id)?.readingPosition, "The place of the book left was not saved")
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The next book never played")
        XCTAssertFalse(flow.world.autoplayRequests.hasRequest(for: flow.second.id), "The request to play was not claimed")
    }

    /// The book left keeps its place: moved to its second track and then
    /// left with Next in Folder, its row holds that place, and Previous in
    /// Folder comes back to it there.
    func testTheBookLeftKeepsItsPlace() throws {
        let flow = try makeFlow("PhoneFolderPlace")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        XCTAssertTrue(reader.navigatePreservingReturnPosition(chapterIndex: 1, characterOffset: 0), "The reader never moved")

        reader.goThroughFolder(.down)
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.second.id }, "The next book never opened")

        XCTAssertEqual(flow.world.library.bookByID(flow.first.id)?.readingPosition?.chapterIndex, 1, "The place was not saved")
        let second = try XCTUnwrap(flow.session.reader)
        waitForReaderToLoad(second)
        second.goThroughFolder(.up)
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.first.id }, "Previous never came back")
        let back = try XCTUnwrap(flow.session.reader)
        waitForReaderToLoad(back)
        XCTAssertEqual(back.currentChapterIndex, 1, "The book left did not open at its place")
    }

    /// A book going on behind the screen comes forward when the book on
    /// screen moves to it, as its row would bring it, and is not opened twice.
    func testAMoveToTheBookBehindBringsItForward() throws {
        let flow = try makeFlow("PhoneFolderBehind")
        let behind = try XCTUnwrap(flow.open(flow.second, in: .folders))
        waitForReaderToLoad(behind)
        let onScreen = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(onScreen)
        XCTAssertTrue(flow.session.listeningReader === behind)

        onScreen.goThroughFolder(.down)

        XCTAssertTrue(eventually(within: 30) { flow.session.reader === behind }, "The book behind never came forward")
        XCTAssertNil(flow.session.listeningReader)
        XCTAssertTrue(onScreen.hasClosed)
        XCTAssertFalse(behind.hasClosed)
    }

    // MARK: - Next and Previous in Reading List

    /// Next in Reading List and Previous in Reading List follow the list's
    /// order, not the folder's: the book below or above shows in place, read
    /// from the list too, and VoiceOver hears which, once.
    func testNextAndPreviousInReadingListFollowTheList() throws {
        let moves: [(ReadingList.Direction, KeyPath<Flow, Book>)] = [(.down, \.second), (.up, \.third)]
        for (direction, target) in moves {
            let flow = try makeFlow("PhoneListMove\(direction)")
            // The list's order is not the folder's: C, A, B.
            flow.list([flow.third, flow.first, flow.second])
            let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
            waitForReaderToLoad(reader)
            let expected = flow[keyPath: target]

            let recorder = recordingAnnouncements {
                reader.goThroughReadingList(direction)
                XCTAssertTrue(
                    eventually(within: 30) { flow.session.reader?.book.id == expected.id },
                    "\(direction): the book never took the screen"
                )
            }

            XCTAssertEqual(recorder.announcements.map(\.message), ["Opening: \(expected.title)"], "\(direction)")
            XCTAssertTrue(reader.hasClosed, "\(direction)")
            XCTAssertEqual(flow.session.reader?.isOpenedFromReadingList, true, "\(direction): not read from the list")
            XCTAssertTrue(
                eventually { flow.session.snapshot?.isReadFromReadingList == true },
                "\(direction): the snapshot never said so"
            )
            flow.session.closeReader()
        }
    }

    /// At the list's start and end, the Reading List's moves say why nothing
    /// moved, and the book stays.
    func testAtTheListsStartAndEndNothingMovesAndVoiceOverHearsWhy() throws {
        let ends: [(ReadingList.Direction, KeyPath<Flow, Book>, String)] = [
            (.up, \.first, "No previous book in the reading list."),
            (.down, \.third, "No next book in the reading list."),
        ]
        for (direction, book, words) in ends {
            let flow = try makeFlow("PhoneListEnd\(direction)")
            flow.list([flow.first, flow.second, flow.third])
            let reader = try XCTUnwrap(flow.open(flow[keyPath: book], in: .readingList))
            waitForReaderToLoad(reader)

            let recorder = recordingAnnouncements {
                assertBeginsNoMove(from: reader, "\(direction)") { reader.goThroughReadingList(direction) }
            }

            XCTAssertEqual(recorder.announcements.map(\.message), [words], "\(direction)")
            XCTAssertTrue(flow.session.reader === reader, "\(direction): another book took the screen")
            flow.session.closeReader()
        }
    }

    // MARK: - Through the Reader's Buttons

    /// The reader's button makes the move through the phone's model: what the
    /// command says is said by the model, a moment later and once, nothing
    /// else is announced as the book changes, and the model then reads the
    /// book moved to.
    func testAMoveButtonSaysTheBookMovedToOnce() throws {
        let flow = try makeFlow("PhoneMoveButton")
        let reader = try XCTUnwrap(flow.open(flow.second, in: .folders))
        waitForReaderToLoad(reader)
        let session = flow.session
        let model = makeModel(for: session, "PhoneMoveButton")
        let move = try XCTUnwrap(PhoneReaderControl.nextInFolder.bookMove)

        let recorder = recordingAnnouncements {
            model.go(move)
            XCTAssertTrue(eventually(within: 30) { session.reader?.book.id == flow.third.id }, "The book never took the screen")
            if let moved = session.reader { waitForReaderToLoad(moved) }
            // What the load's end does is done a turn after it.
            waitForMainQueueTurn()
        }

        XCTAssertEqual(posted.map(\.message), ["Opening: C Volume"])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
        XCTAssertEqual(recorder.announcements.map(\.message), [], "Something else was announced as the book changed")
        XCTAssertEqual(model.state?.bookTitle, "C Volume")
    }

    // MARK: - The Book Left, and the Book Moved To (the FR88 Review)

    /// A paused book, played to a place and paused there, is left at that
    /// place: Next in Folder only opens the next ("Opening", not
    /// "Starting"), which does not play, and the row of the book left holds
    /// the chapter it was paused in.
    func testAPausedBookIsLeftAtItsPlaceAndTheNextOnlyOpens() throws {
        let flow = try makeFlow("PhoneMovePaused")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        XCTAssertTrue(reader.navigatePreservingReturnPosition(chapterIndex: 1, characterOffset: 0), "The reader never moved")
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The first never played")
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == false }, "The first never paused")

        let recorder = recordingAnnouncements {
            reader.goThroughFolder(.down)
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.second.id },
                "The next book never took the screen"
            )
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Opening: B Volume"])
        XCTAssertTrue(reader.hasClosed)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(flow.world.library.bookByID(flow.first.id)?.readingPosition?.chapterIndex, 1, "The place was not saved")
        let next = try XCTUnwrap(flow.session.reader)
        waitForReaderToLoad(next)
        XCTAssertFalse(flow.world.autoplayRequests.hasRequest(for: flow.second.id), "The next book was asked to play")
        waitForMainQueueTurn()
        XCTAssertFalse(next.isPlaybackUnderWay, "A paused book started the next")
    }

    /// A text book being spoken is left as an audiobook is: its speech has
    /// stopped by the time the next book has its place, so nothing is spoken
    /// over the next, which plays, read from the list as the first was.
    func testATextBookBeingSpokenStopsAsTheNextTakesItsPlace() throws {
        let flow = try makeFlow("PhoneMoveSpoken")
        let text = try importMarkdown(
            "# Tide Tables\n\nThe ferry leaves the slip at first light.\n\nGulls follow it past the breakwater.\n",
            named: "Tide Tables.md",
            into: flow.world
        )
        flow.list([text, flow.second])
        let reader = try XCTUnwrap(flow.open(text, in: .readingList))
        waitForReaderToLoad(reader)
        XCTAssertFalse(reader.isAudioBook)
        XCTAssertNil(reader.loadErrorMessage)
        flow.session.togglePlayPause()
        // Spoken, or about to be: what a move reads as a book that plays.
        XCTAssertTrue(eventually(within: 30) { reader.isPlaybackUnderWay }, "The text book was never spoken")

        let recorder = recordingAnnouncements {
            reader.goThroughReadingList(.down)
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.second.id },
                "The next book never took the screen"
            )
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Starting: B Volume"])
        XCTAssertTrue(reader.hasClosed)
        XCTAssertFalse(reader.speechService.isSpeaking, "The book left is still spoken under the next")
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertNil(flow.session.listeningReader)
        XCTAssertEqual(flow.session.reader?.isOpenedFromReadingList, true)
        XCTAssertTrue(
            eventually(within: 30) { flow.session.snapshot?.bookID == flow.second.id && flow.session.snapshot?.isPlaying == true },
            "The next book never played"
        )
    }

    /// A running sleep timer goes with a move, from a paused book and from a
    /// playing one: the book moved to takes it, still running at its length,
    /// as the Mac's window keeps its timer through a switch. And Back from a
    /// book that was only opened, with nothing done in it, leaves that book
    /// open while the timer is its own: closing it would stop the timer
    /// without a word.
    func testARunningSleepTimerGoesWithAMoveAndBackLeavesItRunning() throws {
        preserveSleepTimers()
        for plays in [false, true] {
            let flow = try makeFlow("PhoneMoveTimer\(plays)")
            let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
            waitForReaderToLoad(reader)
            if plays {
                flow.session.togglePlayPause()
                XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The first never played")
            }
            let timer = reader.sleepTimerService
            timer.start(duration: .minutes(30), ownerID: reader.readerID, onExpire: {})

            reader.goThroughFolder(.down)
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.second.id },
                "plays: \(plays): the next book never took the screen"
            )
            let next = try XCTUnwrap(flow.session.reader)
            waitForReaderToLoad(next)

            XCTAssertTrue(reader.hasClosed, "plays: \(plays)")
            XCTAssertTrue(next.sleepTimerService === timer, "plays: \(plays): the phone's readers do not share its one timer")
            XCTAssertTrue(eventually { timer.ownerID == next.readerID }, "plays: \(plays): the book moved to never took the timer")
            XCTAssertTrue(timer.isActive, "plays: \(plays): the move stopped the timer")
            XCTAssertEqual(timer.duration, .minutes(30), "plays: \(plays)")
            assertSleepTimerShows(on: next, in: flow.session, "plays: \(plays)")
            if plays {
                XCTAssertTrue(
                    eventually(within: 30) { flow.session.snapshot?.isPlaying == true },
                    "The next book never played"
                )
            } else {
                flow.session.leaveReader()
                XCTAssertTrue(flow.session.reader === next, "Back closed the book the timer went to")
                XCTAssertFalse(next.hasClosed)
                XCTAssertTrue(timer.isActive, "Back stopped the timer without a word")
                XCTAssertEqual(timer.ownerID, next.readerID)
            }
            flow.session.closeReader()
        }
    }

    /// A timer for a place goes with another book played over the first (B68):
    /// End of heading waits for the end of the heading Play begins in there,
    /// here past a skipped section, since waiting for the heading Play is
    /// about to say would stop the book at once; and End of book waits for
    /// that book's end.
    func testATimerForAPlaceWaitsForItInTheOtherBookPlayed() throws {
        preserveSleepTimers()
        for duration in [SleepTimerDuration.endOfHeading, .endOfBook] {
            let context = duration.displayName
            let flow = try makeFlow("PhoneTimerPlace\(duration == .endOfBook)")
            let text = try importMarkdown(
                "# Imprint\n\nPrinted at the quay.\n\n# Moorings\n\nThe moorings are noted.\n\n# Tides\n\nThe tides are noted.\n",
                named: "Harbour Ledger.md",
                into: flow.world
            )
            let reader = try openAndPlayFirst(in: flow, context)
            // Paused, so that no end of its own comes first on a slow machine.
            reader.pause(playingPauseSound: false)
            reader.startSleepTimer(duration: duration)
            let timer = reader.sleepTimerService
            let other = try XCTUnwrap(flow.open(text, in: .allItems))
            waitForReaderToLoad(other)
            let imprint = try XCTUnwrap(other.headings.first { $0.text == "Imprint" }, "\(other.headings.map(\.text))")
            _ = recordingAnnouncements { other.toggleHeadingSkip(imprint) }

            flow.session.togglePlayPause()
            XCTAssertTrue(eventually(within: 30) { reader.hasClosed }, "\(context): the text book never took over")

            XCTAssertTrue(timer.isActive, "\(context): the timer ended")
            XCTAssertEqual(timer.duration, duration, context)
            XCTAssertEqual(timer.ownerID, other.readerID, "\(context): the book played never took the timer")
            XCTAssertEqual(other.sleepTimerNextHeading?.text, duration == .endOfHeading ? "Tides" : nil, context)
            XCTAssertTrue(other.isPlaybackUnderWay, "\(context): the timer stopped the book as it started")
            flow.session.closeReader()
        }
    }

    /// Play on the book on screen wins over a book that ended behind it, as
    /// the last press does: the next book there, announced or still loading,
    /// neither opens nor plays, and the timer on its way to it goes with the
    /// book played, without a word (B68).
    func testPlayingTheBookOnScreenEndsAHandOverBehindItAndTakesItsTimer() throws {
        preserveSleepTimers()
        for nextIsLoading in [false, true] {
            let context = nextIsLoading ? "while the next book loads" : "before the next book is asked for"
            let flow = try makeFlow("PhoneTimerHandOver\(nextIsLoading)")
            let ended = try openAndPlayFirst(in: flow, context)
            ended.startSleepTimer(duration: .minutes(30))
            let timer = ended.sleepTimerService
            let onScreen = try XCTUnwrap(flow.open(flow.third, in: .allItems))
            waitForReaderToLoad(onScreen)
            // The next book, once asked for, goes on loading behind the screen.
            flow.loads.queue = holdLoads().queue

            ended.handleEndOfBook()
            if nextIsLoading {
                XCTAssertTrue(
                    eventually(within: 30) { flow.session.listeningReader?.book.id == flow.second.id },
                    "\(context): the next book never went behind the screen"
                )
            }
            XCTAssertTrue(timer.isHeld(forBook: flow.second.id), "\(context): the timer is not on its way to the next book")
            let recorder = recordingAnnouncements {
                flow.session.togglePlayPause()
                XCTAssertTrue(
                    eventually(within: 30) { flow.session.listeningReader == nil },
                    "\(context): the book on screen never took over"
                )
                // By now the next book would have been asked for.
                waitOutAnotherAsk()
            }

            XCTAssertEqual(recorder.announcements.map(\.message), [], context)
            XCTAssertTrue(timer.isActive, "\(context): the timer ended")
            XCTAssertEqual(timer.ownerID, onScreen.readerID, "\(context): the book played never took the timer")
            XCTAssertTrue(flow.session.reader === onScreen, "\(context): the next book took the screen")
            XCTAssertTrue(onScreen.isPlaybackActivelyAdvancing, "\(context): the book on screen stopped")
            XCTAssertFalse(
                flow.world.autoplayRequests.hasRequest(for: flow.second.id),
                "\(context): the next book is still to play when it opens"
            )
            flow.session.closeReader()
        }
    }

    /// Back while the book moved to still loads leaves it open: VoiceOver
    /// said "Starting: B Volume", and the book plays once it has loaded, as
    /// a press of Play that waits for a load does. Before, Back closed it as
    /// a book opened by mistake, and nothing played.
    func testBackLeavesOpenTheNextBookThatIsAboutToPlay() throws {
        let flow = try makeFlow("PhoneMoveBackLoading")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The first never played")
        // The next book's load is held, so Back comes while it loads.
        let loads = holdLoads()
        flow.loads.queue = loads.queue

        reader.goThroughFolder(.down)
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.second.id }, "The next book never took the screen")
        let next = try XCTUnwrap(flow.session.reader)
        XCTAssertTrue(next.isLoading, "The load was not held")
        XCTAssertTrue(flow.world.autoplayRequests.hasRequest(for: flow.second.id), "No request to play waits")
        flow.session.leaveReader()

        XCTAssertTrue(flow.session.reader === next, "Back closed the book that was about to play")
        XCTAssertFalse(next.hasClosed)
        loads.letRead()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The book announced never played")
    }

    /// A second move made while the first move's book still loads goes on
    /// from it, and plays the book it ends at, since the first move was to
    /// play: the book passed through closes without playing, and no request
    /// to play it is left.
    func testASecondMoveBeforeTheFirstsBookStartedPlaysTheBookItEndsAt() throws {
        let flow = try makeFlow("PhoneMoveTwice")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "The first never played")
        let loads = holdLoads()
        flow.loads.queue = loads.queue
        reader.goThroughFolder(.down)
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.second.id }, "The second never took the screen")
        let passed = try XCTUnwrap(flow.session.reader)
        XCTAssertTrue(passed.isLoading, "The load was not held")
        let played = recordPlaying(of: flow.session)

        let recorder = recordingAnnouncements {
            passed.goThroughFolder(.down)
            XCTAssertTrue(
                eventually(within: 30) { flow.session.reader?.book.id == flow.third.id },
                "The third never took the screen"
            )
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Starting: C Volume"])
        XCTAssertTrue(passed.hasClosed, "The book passed through is still open")
        XCTAssertNil(flow.session.listeningReader)
        XCTAssertFalse(flow.world.autoplayRequests.hasRequest(for: flow.second.id), "A request to play the book passed through is left")
        loads.letRead()
        XCTAssertTrue(
            eventually(within: 30) { flow.session.snapshot?.bookID == flow.third.id && flow.session.snapshot?.isPlaying == true },
            "The book the moves ended at never played"
        )
        XCTAssertFalse(played().contains("B Volume"), "The book passed through played")
    }

    /// A press of Play that waited for a book's load is dropped when the
    /// listener moves on from that book before it has loaded: the load's end
    /// then plays nothing, so the book left is never heard over "Opening: B
    /// Volume", and the book moved to opens without playing. A command that
    /// finds no book that way leaves the press waiting.
    func testAMoveDropsAPressOfPlayThatWaitedForTheBookLeft() throws {
        // Exercise the full interval between announcing a move and opening its book.
        let flow = try makeFlow("PhoneMoveWaitingPlay", nextBookDelay: ReaderViewModel.continueToNextBookDelay)
        let loads = holdLoads()
        flow.loads.queue = loads.queue
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        XCTAssertTrue(reader.isLoading, "The load was not held")
        let session = flow.session
        let model = makeModel(for: session, "PhoneMoveWaitingPlay")
        session.togglePlayPause()
        XCTAssertTrue(session.playWhenLoaded)
        let played = recordPlaying(of: session)

        // At the folder's start nothing moves, and the press still waits.
        model.go(try XCTUnwrap(PhoneReaderControl.previousInFolder.bookMove))
        XCTAssertTrue(session.playWhenLoaded, "A command that moved nowhere dropped the press")

        // Time the actual change of reader. A slow load can make even an
        // immediate switch look late by the time letReadAndHandOver returns.
        let commanded = ProcessInfo.processInfo.systemUptime
        let opening = session.$reader.sink { next in
            guard next?.book.id == flow.second.id else { return }
            XCTAssertGreaterThanOrEqual(
                ProcessInfo.processInfo.systemUptime - commanded, ReaderViewModel.continueToNextBookDelay,
                "The reader moved before VoiceOver had time to say which book was opening"
            )
        }
        defer { opening.cancel() }
        model.go(try XCTUnwrap(PhoneReaderControl.nextInFolder.bookMove))
        XCTAssertFalse(session.playWhenLoaded, "The press still waits for the book left")
        // Let the book left finish loading while the move is pending.
        loads.letReadAndHandOver()
        XCTAssertTrue(eventually(within: 30) { session.reader?.book.id == flow.second.id }, "The next book never took the screen")
        let next = try XCTUnwrap(session.reader)
        waitForReaderToLoad(next)
        waitForMainQueueTurn()

        XCTAssertEqual(posted.map(\.message), ["No more books in folder.", "Opening: B Volume"])
        XCTAssertEqual(played(), [], "A book played though the listener had moved on from the press")
        XCTAssertFalse(next.isPlaybackUnderWay)
    }

    /// The button on a book that plays says "Starting", once, through the
    /// phone's model, and nothing else is announced as the book left closes
    /// and the next loads and plays.
    func testAMoveButtonOnAPlayingBookSaysStartingOnce() throws {
        let flow = try makeFlow("PhoneMoveButtonPlays")
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)
        let session = flow.session
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The first never played")
        let model = makeModel(for: session, "PhoneMoveButtonPlays")
        let move = try XCTUnwrap(PhoneReaderControl.nextInFolder.bookMove)

        let recorder = recordingAnnouncements {
            model.go(move)
            XCTAssertTrue(
                eventually(within: 30) { session.snapshot?.bookID == flow.second.id && session.snapshot?.isPlaying == true },
                "The next book never played"
            )
        }

        XCTAssertEqual(posted.map(\.message), ["Starting: B Volume"])
        XCTAssertEqual(recorder.announcements.map(\.message), [], "Something else was announced as the book changed")
        XCTAssertTrue(reader.hasClosed)
        XCTAssertFalse(reader.isPlaybackUnderWay)
    }

    /// A command's open names the book it moved from, which the iPhone's
    /// session reads to show the book in that book's place. The Mac's router
    /// makes of the same notification what it always did: the open of the
    /// book, and nothing else.
    func testAMovesOpenNamesTheBookMovedFromForThePhoneAlone() throws {
        let flow = try makeFlow("PhoneMoveNames")
        var heard: [Notification] = []
        flow.world.notifications.publisher(for: .openBookWindow)
            .sink { heard.append($0) }
            .store(in: &subscriptions)
        let reader = try XCTUnwrap(flow.open(flow.second, in: .folders))
        waitForReaderToLoad(reader)

        reader.goThroughFolder(.down)
        XCTAssertTrue(eventually(within: 30) { !heard.isEmpty }, "The move never asked for its book")

        XCTAssertEqual(heard.count, 1)
        let notification = try XCTUnwrap(heard.first)
        XCTAssertEqual(notification.object as? UUID, flow.third.id)
        XCTAssertEqual(notification.previousBookID, flow.second.id)
        XCTAssertEqual(GlobalAction(notification: notification), .openBookWindow(flow.third.id))
    }

    /// The Mac's Open the next book in has no effect on the iPhone, which
    /// has one reader's screen and no windows: set to A New Window, a move
    /// and a book's end still show the next book in the place of the book
    /// left, which closes, with no book left open behind the screen.
    func testOpenTheNextBookInANewWindowStillShowsTheBookInPlace() throws {
        let flow = try makeFlow("PhoneMoveNewWindow")
        flow.world.settings.nextBookWindow = .newWindow
        let reader = try XCTUnwrap(flow.open(flow.first, in: .folders))
        waitForReaderToLoad(reader)

        reader.goThroughFolder(.down)
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.second.id }, "The move never showed its book")
        XCTAssertTrue(reader.hasClosed, "The book left stayed open, as a Mac window would")
        XCTAssertNil(flow.session.listeningReader)

        let second = try XCTUnwrap(flow.session.reader)
        waitForReaderToLoad(second)
        second.handleEndOfBook()
        XCTAssertTrue(eventually(within: 30) { flow.session.reader?.book.id == flow.third.id }, "The end never showed the next book")
        XCTAssertTrue(second.hasClosed, "The finished book stayed open, as a Mac window would")
        XCTAssertNil(flow.session.listeningReader)
    }

    /// After the system's media services are reset, the book heard is closed
    /// and opened again: one read from the Reading List is read from it
    /// again, so the list's choices go on applying, and one read as any book
    /// stays so. With no book open, nothing opens.
    func testABookReopenedAfterAResetIsReadAsItWas() throws {
        let flow = try makeFlow("PhoneListReset")
        flow.list([flow.first, flow.second])
        XCTAssertNil(flow.session.reopenBookHeard(readingListRequests: flow.requests))

        let fromList = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(fromList)
        let again = try XCTUnwrap(flow.session.reopenBookHeard(readingListRequests: flow.requests))

        XCTAssertFalse(again === fromList, "The reader was not made anew")
        XCTAssertTrue(fromList.hasClosed)
        XCTAssertEqual(again.book.id, flow.first.id)
        XCTAssertTrue(again.isOpenedFromReadingList, "The book is no longer read from the list")
        XCTAssertEqual(flow.session.snapshot?.isReadFromReadingList, true)
        XCTAssertFalse(flow.requests.hasRequest(for: flow.first.id), "A request was left behind")

        flow.session.closeReader()
        let plain = try XCTUnwrap(flow.open(flow.second, in: .allItems))
        waitForReaderToLoad(plain)
        let plainAgain = try XCTUnwrap(flow.session.reopenBookHeard(readingListRequests: flow.requests))
        XCTAssertFalse(plainAgain.isOpenedFromReadingList, "A book read as any book became the list's")
        XCTAssertFalse(flow.requests.hasRequest(for: flow.second.id))
    }

    /// A finished book that Remove books when finished is to take off the list
    /// stays the list's through a reset, at its end or gone back over, so Play
    /// at its end goes on through the list (FU92). It leaves as its new
    /// reader is left.
    func testAFinishedBookReopenedAfterAResetIsStillTheLists() throws {
        let flow = try makeFlow("PhoneListResetFinished")
        flow.list([flow.first, flow.second], continuation: .stop, removesFinished: true)
        let list = { flow.world.library.readingList.bookIDs }
        var reader = try hearToItsEnd(flow.first, in: flow)

        for goingBack in [true, false] {
            if goingBack {
                reader.performSkip(unit: .seconds15, forward: false)
                reader.pause(playingPauseSound: false)
            }
            reader = try XCTUnwrap(flow.session.reopenBookHeard(readingListRequests: flow.requests))
            waitForReaderToLoad(reader)
            XCTAssertTrue(reader.isOpenedFromReadingList, "The book became an ordinary one, gone back over: \(goingBack)")
            XCTAssertEqual(list(), [flow.first.id, flow.second.id])
            reader.handleEndOfBook()
        }

        flow.session.leaveReader()
        XCTAssertTrue(reader.hasClosed)
        XCTAssertEqual(list(), [flow.second.id], "The finished book stayed on the list")
    }

    /// A book read from the Reading List when the app leaves the screen is
    /// kept as one read from the list, and the next launch opens it from the
    /// list again, by the session's one way of opening such a book. Before a
    /// row at the Reading List asked for the list, nothing ever kept "from
    /// the list" as true.
    func testABookReadFromTheListIsKeptAndReopenedFromTheList() throws {
        let flow = try makeFlow("PhoneListRelaunch")
        flow.list([flow.first, flow.second])
        let reader = try XCTUnwrap(flow.open(flow.first, in: .readingList))
        waitForReaderToLoad(reader)

        flow.session.noteAppLeavingForeground(readerScreenShowing: true)
        guard case .reopen(let reopening) = flow.session.takeReopeningAtLaunch(fileOpened: false) else {
            return XCTFail("Nothing was kept to reopen")
        }
        XCTAssertEqual(reopening.book.id, flow.first.id)
        XCTAssertTrue(reopening.showsReaderScreen)
        XCTAssertTrue(reopening.readFromReadingList, "The book was not kept as one read from the list")

        // The next launch has no reader, and opens the book as it was kept.
        flow.session.closeReader()
        let again = try XCTUnwrap(
            flow.session.open(reopening.book, readFromReadingList: reopening.readFromReadingList, readingListRequests: flow.requests)
        )
        XCTAssertTrue(again.isOpenedFromReadingList, "The book reopened is not read from the list")
        XCTAssertFalse(flow.requests.hasRequest(for: flow.first.id), "A request was left behind")
    }

    // MARK: - Support

    /// A world of three silent audiobooks in one folder, "A Volume", "B
    /// Volume", and "C Volume", each set to go on to the next book at its own
    /// end, with a session over it whose readers share one store of requests
    /// to be read from the Reading List.
    private struct Flow {
        let world: IntegrationWorld
        let session: PhoneSession
        /// Where the session keeps what the next launch reads.
        let preferences: UserDefaults
        let requests: ReadingListOpenRequests
        /// The queue the next reader made loads its book on, which a test
        /// sets to hold a load (`holdLoads()`).
        let loads: ReaderLoads
        let first: Book
        let second: Book
        let third: Book

        /// Makes `books`, in that order, the world's reading list, with the
        /// choices given, as library.json holds it. Nothing is saved.
        @MainActor
        func list(
            _ books: [Book],
            continuation: ReadingList.Continuation = .playBookBelow,
            skipsFinished: Bool = true,
            removesFinished: Bool = false
        ) {
            world.library.library.readingList = ReadingList(
                bookIDs: books.map(\.id),
                continuation: continuation,
                skipsFinished: skipsFinished,
                removesFinished: removesFinished
            )
        }

        /// Opens `book` as its row on a Library screen showing `category`
        /// opens it.
        @MainActor
        func open(_ book: Book, in category: LibraryCategory) -> ReaderViewModel? {
            let folderPath = category == .folders ? world.folder.path : ""
            return session.open(
                book,
                shownAt: LibraryLocation(category: category, folderPath: folderPath),
                readingListRequests: requests
            )
        }
    }

    /// Makes a `Flow`. The titles order the books in their folder, and the
    /// tracks are longer than any test runs. The session's readers are made
    /// here, over the world's notification center and requests and the
    /// flow's own Reading List requests, with a media session that installs
    /// nothing and the one sleep timer a phone's readers share; they close
    /// when the test ends, before the world is taken apart. The requests are
    /// a store of the flow's own unless given. Its readers ask for the next
    /// book after `nextBookDelay`, the tests' short one unless given.
    private func makeFlow(
        _ label: String,
        requests: ReadingListOpenRequests? = nil,
        nextBookDelay: TimeInterval = NextBookAsk.delay
    ) throws -> Flow {
        let world = try makeIntegrationWorld(label)
        let book: (String) throws -> Book = { title in
            try world.makeSilentAudioBook(title: title, trackDurations: [5, 5], endOfBook: .continueNext)
        }
        let first = try book("A Volume")
        let second = try book("B Volume")
        let third = try book("C Volume")
        world.library.library.folders = [BookFolder(name: world.folder.path)]
        world.settings.endOfBookBehavior = .continueNext

        let requests = requests ?? ReadingListOpenRequests()
        let preferences = makeSandboxedPreferences("\(label)Session")
        let loads = ReaderLoads()
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let phoneTimer = SleepTimerService()
        let session = PhoneSession(
            library: world.library,
            settings: world.settings,
            soundEffects: SoundEffectService(
                preferences: makeSandboxedPreferences("\(label)Sounds"),
                player: HeldSoundEffectPlayer(holding: false)
            ),
            notificationCenter: world.notifications,
            autoplayRequests: world.autoplayRequests,
            preferences: preferences,
            makeReader: { book in
                let reader = ReaderViewModel(
                    book: book,
                    libraryViewModel: world.library,
                    settingsViewModel: world.settings,
                    substitutionService: TextSubstitutionService(rules: []),
                    autoplayRequests: world.autoplayRequests,
                    readingListRequests: requests,
                    notificationCenter: world.notifications,
                    // A text book's speech is never rendered to audio: its
                    // look-ahead waits in a queue nothing runs.
                    renderScheduler: HeldRenderQueue(),
                    nowPlaying: media,
                    loadQueue: loads.queue,
                    sleepTimer: phoneTimer,
                    nextBookDelay: nextBookDelay
                )
                // Nothing a test plays is heard (B53).
                reader.silenceSpeechForTesting()
                return reader
            }
        )
        addTeardownBlock { session.closeReader() }
        return Flow(
            world: world, session: session, preferences: preferences, requests: requests, loads: loads,
            first: first, second: second, third: third
        )
    }

    /// Opens `book` from the Reading List, which drops its finished books, and
    /// tells its reader that it played and ended, as its player tells it.
    /// - Returns: The reader, resting at the end, with the book still listed.
    private func hearToItsEnd(_ book: Book, in flow: Flow) throws -> ReaderViewModel {
        let library = flow.world.library
        library.observeFinishedBooks()
        let reader = try XCTUnwrap(flow.open(book, in: .readingList))
        waitForReaderToLoad(reader)
        // The session keeps a book that has played as its screen is left.
        reader.isCurrentlyPlaying = true
        XCTAssertTrue(eventually { flow.session.snapshot?.isPlaying == true }, "The session never saw the book play")
        reader.handleEndOfBook()
        XCTAssertTrue(eventually { library.finishedBooksAwaitingRelease.contains(book.id) }, "The list never heard of the end")
        XCTAssertTrue(library.readingList.contains(book.id), "The book left the list under its reader")
        return reader
    }

    /// Opens `flow`'s first book from its row and plays it, failing the test
    /// when it never plays, and returns its reader.
    private func openAndPlayFirst(in flow: Flow, _ context: String) throws -> ReaderViewModel {
        let reader = try XCTUnwrap(flow.open(flow.first, in: .allItems))
        waitForReaderToLoad(reader)
        flow.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { flow.session.snapshot?.isPlaying == true }, "\(context): the first never played")
        return reader
    }

    /// A phone's reader model over `session`, as the app's is
    /// (`PhoneReaderModel.init(session:)`), but posting to `posted` and
    /// waiting no time, so nothing reaches VoiceOver and each delay asked
    /// for is recorded.
    private func makeModel(for session: PhoneSession, _ label: String) -> PhoneReaderModel {
        PhoneReaderModel(
            currentReader: { [weak session] in session?.reader },
            readers: Empty<ReaderViewModel?, Never>().eraseToAnyPublisher(),
            playOrPause: { [weak session] in session?.togglePlayPause() },
            preferences: makeSandboxedPreferences(label),
            post: { [weak self] in self?.posted.append($0) },
            schedule: { [weak self] delay, work in
                self?.delays.append(delay)
                work()
            },
            noteMoveBegan: { [weak session] in session?.noteMoveBegan() }
        )
    }

    /// Runs `command` on `reader`, and fails unless it began no move to
    /// another book. A reader counts each move it begins
    /// (`pendingMoveGeneration`) and asks for the move's book a moment later;
    /// a command that begins none leaves nothing waiting, so the check needs
    /// no wait for that moment, only the turn of the main queue the session
    /// would act in.
    private func assertBeginsNoMove(
        from reader: ReaderViewModel,
        _ context: String,
        _ command: () -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let movesBefore = reader.pendingMoveGeneration
        command()
        XCTAssertEqual(reader.pendingMoveGeneration, movesBefore, "\(context): a move began", file: file, line: line)
        waitForMainQueueTurn()
    }

    /// Records the title of the book on screen each time the session says
    /// it plays, and returns the titles when called.
    private func recordPlaying(of session: PhoneSession) -> () -> [String] {
        var playing: [String] = []
        session.$snapshot
            .sink { snapshot in
                if let snapshot, snapshot.isPlaying { playing.append(snapshot.title) }
            }
            .store(in: &subscriptions)
        return { playing }
    }

    /// Records each request to show the reader's screen, and returns them
    /// when called.
    private func recordScreenRequests(of session: PhoneSession) -> () -> [UUID] {
        var requested: [UUID] = []
        session.showReaderRequests.sink { requested.append($0) }.store(in: &subscriptions)
        return { requested }
    }
}

/// The queue a `Flow`'s session gives the next reader it makes for its
/// loads: nil, the app's own, until a test sets one that holds them
/// (`HeldLoads`), so the test chooses when a book finishes loading.
@MainActor
private final class ReaderLoads {
    var queue: DispatchQueue?
}
