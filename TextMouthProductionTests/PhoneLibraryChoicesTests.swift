import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers
@testable import TextMouthFeeds

/// `PhoneLibraryChoices`: what the Library view and Sort sheets offer, which
/// is current, and the Mac's words for each.
@MainActor
final class PhoneLibraryChoicesTests: XCTestCase {
    /// The caption names the three actions offered on a phone row.
    /// The deletion question says what happens to the list and the books.
    func testViewChoicesDescribeThePhoneScreen() {
        XCTAssertEqual(LibraryViewsSettingsWording.phoneVisibilityCaption,
                       "Show Always offers a view even when empty. Show When Applicable offers it only when it lists something. "
                           + "Hide leaves it out. The current view stays open until you choose another.")
        XCTAssertEqual(LibraryViewsSettingsWording.phoneDeleteMessage,
                       "This deletes the view’s conditions and sort. Its books, episodes, articles, and feeds stay in the library. "
                           + "If this view is open, another takes its place.")
    }

    /// In a folder with subfolders, Sort offers the Mac's fields, the direction,
    /// and Apply Sort to All Subfolders, with the shown field current.
    func testSortInAFolderWithSubfolders() {
        let location = LibraryLocation(category: .folders, folderPath: "Fiction")
        let sort = LibrarySortState(restoring: FolderSortSetting(sortField: .author, sortAscending: true))

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: true)

        XCTAssertEqual(
            choices.map(\.label),
            ["Title", "Author", "Series", "Date Added", "Last Opened", "File Size", "Manual Order",
             "Sort Descending", "Apply Sort to All Subfolders"]
        )
        XCTAssertTrue(choices.allSatisfy(\.isEnabled))
        XCTAssertEqual(PhoneLibraryChoices.currentSortChoice(at: location, sort: sort), .field(.author))
        XCTAssertEqual(PhoneLibraryChoices.sortLabel(at: location, sort: sort), "Sort books by Author, ascending")
    }

    /// In Manual Order the direction is dimmed, with the Mac's hint; a view
    /// other than Folders never offers Apply Sort to All Subfolders.
    func testManualOrderDimsTheDirection() throws {
        let location = LibraryLocation(category: .allItems, folderPath: "")
        let sort = LibrarySortState(restoring: FolderSortSetting(sortField: .manual, sortAscending: true))

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: true)

        let direction = try XCTUnwrap(choices.first { $0.id == .reverseDirection })
        XCTAssertFalse(direction.isEnabled)
        XCTAssertEqual(direction.hint, "Manual order has no direction")
        XCTAssertFalse(choices.contains { $0.id == .applyToSubfolders })
    }

    /// The Reading List offers its one order, current, under the Mac's words.
    func testTheReadingListsOneOrder() {
        let location = LibraryLocation(category: .readingList, folderPath: "")
        let sort = LibrarySortState(restoring: location.defaultSortSetting)

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: false)

        XCTAssertEqual(choices.map(\.label), ["Reading List Order"])
        XCTAssertEqual(PhoneLibraryChoices.currentSortChoice(at: location, sort: sort), .readingListOrder)
        XCTAssertEqual(PhoneLibraryChoices.sortLabel(at: location, sort: sort), "Sort books by Reading List Order")
        XCTAssertEqual(
            PhoneLibraryChoices.choose(.readingListOrder, at: location, in: PhoneLibraryFixture.model(books: [])),
            "Sorted by Reading List Order"
        )
    }

    // MARK: - The Reading List's Options (FR88)

    /// Reading List Options is offered at the Reading List alone, as the Mac
    /// shows its options bar there: in no other view, and in no folder.
    func testTheReadingListsOptionsAreOfferedAtTheReadingListAlone() {
        for category in LibraryCategory.allCases {
            XCTAssertEqual(
                PhoneReadingListOptions.areOffered(at: LibraryLocation(category: category, folderPath: "")),
                category == .readingList,
                "\(category)"
            )
        }
        XCTAssertFalse(PhoneReadingListOptions.areOffered(at: LibraryLocation(category: .folders, folderPath: "Fiction")))
    }

    /// The row says its name, what it does, and, as its value, what a book
    /// opened from the list does when it ends, in the Mac's words for each
    /// choice; a list starts at Play the book below.
    func testTheReadingListsOptionsRowSaysTheChoiceInForce() {
        XCTAssertEqual(PhoneReadingListOptions.title, "Reading List Options")
        XCTAssertEqual(
            PhoneReadingListOptions.hint,
            "Chooses what a book opened from the list does when it ends, and whether finished books are skipped or removed."
        )
        XCTAssertEqual(PhoneReadingListOptions.value(for: ReadingList()), "Play the book below")
        let values: [ReadingList.Continuation: String] = [
            .playBookBelow: "Play the book below", .playBookAbove: "Play the book above", .stop: "Stop",
        ]
        for continuation in ReadingList.Continuation.allCases {
            var list = ReadingList()
            list.continuation = continuation
            XCTAssertEqual(PhoneReadingListOptions.value(for: list), values[continuation], "\(continuation)")
            XCTAssertEqual(PhoneReadingListOptions.value(for: list), continuation.title)
        }
    }

    /// The sheet's words are the Mac's options bar's, but for the one hint
    /// that names a window, which the iPhone has not: its form names the
    /// reader, and the Mac's stays as it was.
    func testTheReadingListsOptionsUseTheMacsWords() {
        XCTAssertEqual(ReadingListWording.continuationLabel, "When a book ends")
        XCTAssertEqual(ReadingListWording.skipFinishedLabel, "Skip finished books")
        XCTAssertEqual(ReadingListWording.removeFinishedLabel, "Remove books when finished")
        XCTAssertEqual(ReadingListWording.removeFinishedHint(isPhone: false), ReadingListWording.removeFinishedHint)
        XCTAssertEqual(
            ReadingListWording.removeFinishedHint(isPhone: true),
            "Takes each finished book off the list when its reader moves on or closes. Books finished before you turn it on stay."
        )
        XCTAssertFalse(ReadingListWording.removeFinishedHint(isPhone: true).contains("window"))
    }

    /// The choices are saved by the library's own setters, which the sheet
    /// calls, each at once and each leaving the others as they were.
    func testEachOfTheReadingListsChoicesIsSavedWithTheList() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Emma")])
        XCTAssertEqual(model.readingList.continuation, .playBookBelow)
        XCTAssertTrue(model.readingList.skipsFinished)
        XCTAssertFalse(model.readingList.removesFinished)

        model.setReadingListRemovesFinished(true)
        XCTAssertTrue(model.readingList.removesFinished)
        model.setReadingListContinuation(.stop)
        XCTAssertEqual(model.readingList.continuation, .stop)
        model.setReadingListSkipsFinished(false)
        XCTAssertFalse(model.readingList.skipsFinished)

        XCTAssertTrue(model.readingList.removesFinished, "another choice undid it")
        XCTAssertEqual(PhoneReadingListOptions.value(for: model.readingList), "Stop")
    }

    /// The sheet offers the views the Mac's pop-up offers: with no feed, no
    /// Feeds view, since a view shown when applicable lists something; the
    /// phone filters none of them out any more (FR53).
    func testWithNoFeedTheSheetOffersWhatTheMacOffers() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Emma")])
        let list = LibraryViewDefinitionList.shipped
        // The library's own engine, which was never started and so holds no feed.
        let center = model.feeds

        let offered = PhoneLibraryChoices.views(in: model, list: list, current: .category(.folders), center: center)

        XCTAssertEqual(offered.map(\.id), model.offeredViews(in: list, current: .category(.folders), center: center).map(\.id))
        XCTAssertFalse(offered.contains { $0.id == .feeds }, "a Feeds view with no feed to list was offered")
        XCTAssertTrue(offered.contains { $0.id == .category(.allItems) })
    }
}

extension PhoneLibraryChoicesTests {
    /// Opening respects order. Hiding the current view, then changing its
    /// name and conditions, keeps its identity until it is actually deleted.
    func testAViewFollowsTheMacOnOpenHideEditAndDelete() throws {
        let book = PhoneLibraryFixture.book("Persuasion")
        let model = PhoneLibraryFixture.model(books: [book])
        let rows = PhoneLibraryFixture.rows(of: model)
        var list = LibraryViewDefinitionList.shipped
        let draft = LibraryViewEditorModel()
        draft.name = "My books"
        let view = draft.definition()
        XCTAssertTrue(list.add(view, after: .category(.folders)))
        XCTAssertTrue(list.move(view.id, by: -1))
        XCTAssertNil(rows.followViews(in: list, opening: true))
        XCTAssertEqual(rows.location.view.id, view.id)
        XCTAssertEqual(rows.rowIDs, [.book(book.id)])
        XCTAssertTrue(list.setVisibility(.hidden, of: view.id))
        XCTAssertNil(rows.followViews(in: list, opening: false))
        XCTAssertEqual(rows.location.view.visibility, .hidden)
        XCTAssertEqual(PhoneLibraryChoices.views(in: model, list: list, current: view.id, center: model.feeds).first?.id, view.id)
        XCTAssertFalse(PhoneLibraryChoices.views(in: model, list: list, current: nil, center: model.feeds).contains { $0.id == view.id })
        var changed = try XCTUnwrap(list.view(view.id))
        changed.name = "Only EPUBs"
        changed.filter = LibraryViewFilter(lists: [.books], conditions: [LibraryViewCondition(test: .format(.epub))])
        XCTAssertTrue(list.replace(changed))
        XCTAssertNil(rows.followViews(in: list, opening: false))
        XCTAssertEqual(rows.location.view.name, changed.name)
        XCTAssertFalse(rows.rowIDs.contains(.book(book.id)))
        XCTAssertTrue(list.delete(view.id))
        XCTAssertTrue(list.move(.category(.allItems), by: -1))
        XCTAssertEqual(rows.followViews(in: list, opening: false), "This view was deleted. Now showing All Items.")
        XCTAssertEqual(rows.location.view.id, .category(.allItems))
        XCTAssertNil(rows.followViews(in: list, opening: false), "Say the replacement just once")
    }

    /// A provider may outlast this visit. The same name after a sync
    /// need not mean the folder where the link was dropped.
    func testAWebAddressNeedsTheSameVisitViewAndFolder() {
        let folder = BookFolder(name: "Lectures")
        let library = PhoneLibraryFixture.model(books: [], folders: [folder])
        let screen = SheetConfirmations()
        let root = LibraryLocation(category: .allItems, folderPath: "")
        let rows = PhoneLibraryFixture.rows(of: library, at: root)
        let first = rows.addressDestination(in: screen)
        XCTAssertEqual(first(), root)
        screen.close()
        XCTAssertNil(first())

        let second = rows.addressDestination(in: screen)
        rows.editSelection = []
        XCTAssertNil(second())
        rows.editSelection = nil
        XCTAssertNil(second(), "Leaving Edit Mode revived an old paste")
        let third = rows.addressDestination(in: screen)
        rows.show(root)
        XCTAssertEqual(third(), root, "Refreshing the same view must keep its paste")
        rows.show(LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertNil(third())
        XCTAssertEqual(rows.addressDestination(in: screen)(), rows.location)
        rows.show(root)
        XCTAssertNil(third(), "Returning to All Items revived a drop from an earlier visit")
        XCTAssertEqual(rows.addressDestination(in: screen)(), root)

        let location = LibraryLocation(category: .folders, folderPath: folder.fullPath)
        let books = PhoneLibraryFixture.rows(of: library, at: location)
        let pending = books.addressDestination(in: screen)
        XCTAssertEqual(pending(), location)
        library.library.folders = [BookFolder(name: folder.name)]
        XCTAssertNil(pending(), "The replacement already exists before the next redraw")
        books.rebuild()
        XCTAssertNil(pending())
        XCTAssertEqual(books.addressDestination(in: screen)(), location)
    }

    /// A reader can cover the Library without changing its rows. Back
    /// must not revive the sort announcement from that earlier visit.
    func testASortConfirmationNeedsTheSameVisitAndOrder() {
        let library = PhoneLibraryFixture.model(books: [])
        let location = LibraryLocation(category: .allItems, folderPath: "")
        let rows = PhoneLibraryFixture.rows(of: library, at: location)
        let screen = SheetConfirmations()
        let first = rows.sortIsCurrent(in: screen)
        XCTAssertTrue(first())
        screen.close()
        let second = rows.sortIsCurrent(in: screen)
        XCTAssertFalse(first())
        XCTAssertTrue(second())
        let ascending = library.sortState(at: location).isAscending
        library.library.folderSortSettings[location.sortSettingsKey] = FolderSortSetting(sortField: .title, sortAscending: !ascending)
        XCTAssertFalse(second())
        let changed = rows.sortIsCurrent(in: screen)
        XCTAssertTrue(changed())
        rows.show(LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertFalse(changed())
    }

    /// Sort-only edits are saved outside the definitions. Arrival must
    /// refresh that list even though its view compares equal.
    func testASortOnlyEditRefreshesTheSameView() {
        let books = [PhoneLibraryFixture.book("Atlas"), PhoneLibraryFixture.book("Birds")]
        let model = PhoneLibraryFixture.model(books: books)
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .allItems, folderPath: ""))
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Atlas", "Birds"])
        model.library.folderSortSettings[rows.location.sortSettingsKey] = FolderSortSetting(sortField: .title, sortAscending: false)
        XCTAssertNil(rows.followViews(in: .shipped, opening: false))
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Birds", "Atlas"])
    }

    /// A pushed folder never turns into a filter view when the order changes.
    func testAViewsOrderDoesNotReplaceAPushedFolder() {
        let location = LibraryLocation(category: .folders, folderPath: "Shelf")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: []), at: location)
        var list = LibraryViewDefinitionList.shipped
        XCTAssertTrue(list.move(.category(.allItems), by: -1))
        XCTAssertNil(rows.followViews(in: list, opening: true))
        XCTAssertEqual(rows.location, location)
    }
}

extension PhoneLibraryChoicesTests {
    /// A custom feed-only view reads the phone's article setting, as do
    /// undownloaded items. No engine starts and no network request is made.
    func testCustomFeedViewAndFolderUseTheLibraryArticleSetting() throws {
        let store = TextMouthRuntime.current.preferences
        preservePreferences([LeadingArticles.preference.key], in: store)
        writeSetting(.ignoredWhenTypingAndSorting, as: LeadingArticles.preference, to: store)
        let folder = BookFolder(name: "Podcasts")
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Atlas")], folders: [folder])
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("PhoneViewFeeds"))
        environment.fetchStateFolder = nil
        environment.finishedBooksSource = nil
        environment.transfers = nil
        model.feedEngine = makeFeedEngine(on: environment)
        let address = try XCTUnwrap(URL(string: "https://example.org/weekly.xml"))
        var feed = Feed(feedURL: address, folderID: folder.id, subscribedDate: Date())
        feed.title = "The Weekly"
        let item = FeedItem(id: "guid:one", guid: "one", title: "The Interview", firstSeen: Date())
        model.feeds.store.add(FeedRecord(feed: feed, items: [item]))
        // A view's folder condition and a search both need the path, without a title sort.
        let episodes = LibraryViewEditorModel()
        episodes.lists = [.episodes]
        episodes.addCondition(.folder)
        let location = LibraryLocation(view: episodes.definition(), folderPath: "")
        var downloaded = PhoneLibraryFixture.book(item.title)
        downloaded.feedLink = FeedBookLink(feedID: feed.id, itemID: item.id)
        downloaded.tmbDirectoryName = "Interview.tmb"
        model.library.books.append(downloaded)
        #if DEBUG
        let sorts = model.feeds.store.titleSortCount
        #endif
        XCTAssertEqual(model.filterContext(for: location)?.feedFolderPaths, [feed.id: folder.fullPath])
        let place = LibrarySearchPlace(kind: .folder(path: folder.fullPath), name: folder.name)
        let found = model.librarySearchSource.books(LibrarySearchRequest(place: place, includesFeeds: true))
        XCTAssertEqual(found.map(\.id), [downloaded.id])
        XCTAssertEqual(found.first?.feedTitle, feed.title)
        #if DEBUG
        XCTAssertEqual(model.feeds.store.titleSortCount, sorts)
        #endif
        // The row assertions below exercise the undownloaded item.
        model.library.books.removeAll { $0.id == downloaded.id }

        let draft = LibraryViewEditorModel()
        draft.name = "Subscriptions"
        draft.lists = [.feeds]
        draft.addCondition(.subscribed)
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(view: draft.definition(), folderPath: ""))
        XCTAssertEqual(rows.rowIDs, [.feed(feed.id)])
        let first = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        XCTAssertEqual(first.title, "Weekly, The")
        XCTAssertTrue(first.label.hasPrefix("Weekly, The,"), first.label)
        rows.show(LibraryLocation(category: .folders, folderPath: folder.fullPath))
        let episode = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        XCTAssertEqual(episode.title, "Interview, The")
        XCTAssertTrue(episode.label.hasPrefix("Interview, The,"), episode.label)
    }
}

extension PhoneLibraryChoicesTests {
    /// The Feeds view and a custom view listing only feeds offer the
    /// Mac's single order, with no direction or book-specific actions.
    func testFeedsOnlyOfferTitleAndSayFeeds() throws {
        let draft = LibraryViewEditorModel()
        draft.lists = [.feeds]
        let library = PhoneLibraryFixture.model(books: [])
        let feeds = try XCTUnwrap(LibraryViewDefinition.shipped(LibraryViewID.feeds))
        for view in [feeds, draft.definition()] {
            let location = LibraryLocation(view: view, folderPath: "")
            let sort = library.sortState(at: location)
            let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: true)
            XCTAssertEqual(choices.map(\.id), [.feedsOrder])
            XCTAssertEqual(choices.first?.hint, "Feeds are always listed by title")
            XCTAssertEqual(PhoneLibraryChoices.currentSortChoice(at: location, sort: sort), .feedsOrder)
            XCTAssertEqual(PhoneLibraryChoices.sortLabel(at: location, sort: sort), "Sort feeds by Title")
            XCTAssertEqual(PhoneLibraryChoices.choose(.feedsOrder, at: location, in: library), "Feeds are listed by title")
            XCTAssertFalse(PhoneLibraryChoices.SortOffer(at: location, in: library).permits(.field(.author), at: location, in: library))
        }
    }

    /// A picker cannot reopen a newly hidden view or save a sort into
    /// another view or a replacement folder at the old path.
    func testStaleLibraryViewAndSortChoicesAreRefused() throws {
        let folder = BookFolder(name: "Books")
        let library = PhoneLibraryFixture.model(books: [], folders: [folder])
        let before = LibraryViewDefinitionList.shipped
        var list = before
        let id = LibraryViewID.category(.allItems)
        let folders = LibraryViewID.category(.folders)
        XCTAssertNotNil(PhoneLibraryChoices.resolve(id, offeredIn: before, now: list, current: folders, library: library))
        XCTAssertTrue(list.setVisibility(.hidden, of: id))
        XCTAssertNil(PhoneLibraryChoices.resolve(id, offeredIn: before, now: list, current: folders, library: library))
        let target = LibraryLocation(category: .folders, folderPath: folder.fullPath)
        let offer = PhoneLibraryChoices.SortOffer(at: target, in: library)
        XCTAssertTrue(offer.permits(.field(.author), at: target, in: library))
        XCTAssertFalse(offer.permits(.field(.author), at: LibraryLocation(category: .allItems, folderPath: ""), in: library))
        library.library.folders = [BookFolder(name: folder.name)]
        XCTAssertFalse(offer.permits(.field(.author), at: target, in: library))
        library.library.folders = []
        XCTAssertFalse(offer.permits(.field(.title), at: target, in: library))
    }
}
