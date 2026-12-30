#if os(macOS)
import AppKit
#endif
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The view editor (the design of October 30, 2026,
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md, sections 7 and 9): every sentence
/// it says, the count of what a draft lists and the description of a
/// filter, the drafts of conditions, the view and sort a draft makes, the
/// problems Save finds in their order, saving through the Library tab's
/// actions, and the sheet hosted at its size, every control within it.
///
/// Each test runs on the main actor where it needs it, not the class as a
/// whole, as `UnopenedCategoryTests` explains.
final class LibraryViewEditorTests: XCTestCase {
    /// The isolated data root's index, put back after a test that saves.
    private var sandbox: LibraryIndexSandbox?

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
    }

    // MARK: - Wording

    /// Every label, item, error, and announcement, exactly.
    func testEveryWording() {
        typealias W = LibraryViewEditorWording
        XCTAssertEqual([W.newTitle, W.editTitle("Unopened"), W.newViewButton, W.editButton], ["New View", "Edit Unopened", "New View…", "Edit…"])
        XCTAssertEqual(W.newViewHint, "Makes a view of your own from the conditions you choose.")
        XCTAssertEqual(W.editHint, "Changes the view's name, what it lists, its conditions, its sort, and its limit.")
        XCTAssertEqual(
            W.editDisabledHint,
            "Folders and the Reading List list what they always have. You can move them, and hide the Reading List."
        )
        XCTAssertEqual([CommonWording.cancel, CommonWording.save, W.nameLabel, W.listsLabel], ["Cancel", "Save", "Name", "Lists"])
        XCTAssertEqual(LibraryViewItemKind.allCases.map(W.kindName), ["Books", "Episodes", "Articles", "Feeds"])
        XCTAssertEqual(
            W.listsCaption,
            "Conditions about books test books, episodes, and articles; conditions about feeds test feeds. A condition never hides a row it does not test."
        )
        XCTAssertEqual([W.matchLabel, W.matchName(.all), W.matchName(.any)], ["Match", "All Conditions", "Any Condition"])
        XCTAssertEqual(W.conditionsHeader, "Conditions")
        XCTAssertEqual(W.noConditions, "No conditions: the view lists every item of the kinds chosen.")
        XCTAssertEqual(
            LibraryViewCondition.Kind.allCases.map(W.testName),
            ["Format", "Folder", "Reading State", "Reading List", "Date Added", "Date Opened", "Title or Author", "Series", "Narrator", "New Items", "Subscription"]
        )
        XCTAssertEqual(
            LibraryViewCondition.Kind.allCases.map { "\(W.relationName($0, isNegated: false))/\(W.relationName($0, isNegated: true))" },
            [
                "Is/Is Not", "Is/Is Not", "Is/Is Not", "In the Reading List/Not in the Reading List",
                "Within the Last/Not Within the Last", "Within the Last/Not Within the Last",
                "Contains/Does Not Contain", "Contains/Does Not Contain", "Contains/Does Not Contain", "Has New Episodes or Articles/Has None New", "Subscribed/Unsubscribed",
            ]
        )
        XCTAssertEqual(LibraryReadingState.allCases.map(W.stateName), ["Unopened", "In Progress", "Finished"])
        XCTAssertEqual(
            [W.conditionLabel(2), W.relationLabel(2), W.formatLabel(2), W.folderLabel(2), W.subfoldersLabel(2), W.readingStateLabel(2), W.daysLabel(2), W.textLabel(2), W.removeLabel(2)],
            [
                "Condition 2", "Condition 2 relation", "Condition 2 format", "Condition 2 folder", "Condition 2 includes subfolders",
                "Condition 2 reading state", "Condition 2 days", "Condition 2 text", "Remove condition 2",
            ]
        )
        XCTAssertEqual([W.subfoldersTitle, W.daysCaption, W.removeTitle, W.addCondition], ["Including Subfolders", "days", "Remove", "Add Condition"])
        XCTAssertEqual(W.conditionLimitHint, "A view holds at most 20 conditions.")
        XCTAssertEqual(W.onePerFeedTitle, "Only the Latest from Each Feed")
        XCTAssertEqual(W.onePerFeedHint, "Of each feed's episodes and articles, lists only the one you opened last.")
        XCTAssertEqual([W.sortByLabel, W.orderLabel, W.orderName(ascending: true), W.orderName(ascending: false)], ["Sort By", "Order", "Ascending", "Descending"])
        XCTAssertEqual(W.feedsOnlySortNote, "Feeds are always listed by title.")
        XCTAssertEqual(LibrarySortState.manualOrderHasNoDirection, "Manual order has no direction")
        XCTAssertEqual([W.limitTitle, W.limitFieldLabel, W.chosenByLabel], ["Show at Most", "Most rows shown", "Chosen By"])
        XCTAssertEqual(LibraryViewLimit.Order.allCases.map(W.limitOrderName), ["Opened Last", "Added Last", "First in the Sort"])
        XCTAssertEqual(W.nameMissing, "Give the view a name.")
        XCTAssertEqual(W.nameTooLong, "A view's name can be at most 60 characters.")
        XCTAssertEqual(W.nameTaken("Unopened"), "Another view is already named Unopened. Choose another name.")
        XCTAssertEqual(W.nothingListed, "Choose at least one kind of item for the view to list.")
        XCTAssertEqual(W.textMissing(3), "Condition 3 needs the text to look for.")
        XCTAssertEqual(W.saved("Unread EPUBs"), "Saved Unread EPUBs.")
        XCTAssertEqual(W.added("Unread EPUBs", number: 7, count: 7), "Added Unread EPUBs, 7 of 7.")
        XCTAssertEqual(W.missingFolder, "a folder no longer in the library")
    }

    /// The count names each kind by its own noun, and says when there is
    /// nothing.
    func testTheCountOfWhatADraftLists() {
        let book = Book(title: "Atlas", format: .epub, filePath: "/a", md5Hash: "a", tmbDirectoryName: "a.tmb")
        var episode = Book(title: "Ep", format: .audio, filePath: "/e", md5Hash: "e", tmbDirectoryName: "e.tmb")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:e")
        var article = Book(title: "Art", format: .html, filePath: "/r", md5Hash: "r", tmbDirectoryName: "r.tmb")
        article.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:r")
        XCTAssertEqual(LibraryViewEditorWording.count(of: [], feeds: 0), "Lists nothing now.")
        XCTAssertEqual(LibraryViewEditorWording.count(of: [book], feeds: 2), "Lists 1 book and 2 feeds.")
        XCTAssertEqual(LibraryViewEditorWording.count(of: [book, book, episode, article], feeds: 0), "Lists 2 books, 1 episode, and 1 article.")
    }

    /// A filter described: its kinds, its conditions joined by "and" or
    /// "or", one feed's latest, and its limit.
    func testAFilterDescribed() {
        let folderID = UUID()
        let name: (UUID?) -> String = LibraryFolderChoices([LibraryFolderChoice(id: folderID, path: "Fiction/Short")]).name(of:)
        XCTAssertEqual(
            LibraryViewDefinition.shipped(.recent).filter.map { LibraryViewEditorWording.description(of: $0, folderName: name) },
            "Lists books, episodes, and articles: reading state is not Unopened; only the latest from each feed; at most 10, opened last."
        )
        XCTAssertEqual(
            LibraryViewDefinition.shipped(.allItems).filter.map { LibraryViewEditorWording.description(of: $0, folderName: name) },
            "Lists books and feeds."
        )
        let filter = LibraryViewFilter(
            lists: [.books],
            match: .any,
            conditions: [
                LibraryViewCondition(test: .format(.epub)),
                LibraryViewCondition(test: .folder(id: folderID, includingSubfolders: true), isNegated: true),
                LibraryViewCondition(test: .folder(id: nil, includingSubfolders: false)),
                LibraryViewCondition(test: .folder(id: UUID(), includingSubfolders: false)),
                LibraryViewCondition(test: .inReadingList),
                LibraryViewCondition(test: .addedWithin(days: 1)),
                LibraryViewCondition(test: .openedWithin(days: 30), isNegated: true),
                LibraryViewCondition(test: .titleOrAuthorContains("Austen"), isNegated: true),
                LibraryViewCondition(test: .hasNewItems, isNegated: true),
                LibraryViewCondition(test: .subscribed),
            ],
            limit: LibraryViewLimit(count: 20, chosenBy: .dateAdded)
        )
        XCTAssertEqual(
            LibraryViewEditorWording.description(of: filter, folderName: name),
            "Lists books: format is EPUB, folder is not Fiction/Short, including subfolders, folder is Library Root, "
                + "folder is a folder no longer in the library, in the reading list, added today, not opened within the last 30 days, "
                + "title or author does not contain “Austen”, has none new, or subscribed; at most 20, added last."
        )
        XCTAssertEqual(LibraryViewEditorWording.listWithOr(["A", "B"]), "A or B")
        XCTAssertEqual(LibraryViewEditorWording.listWithOr(["A"]), "A")
        XCTAssertEqual(LibraryViewEditorWording.listWithOr([]), "")
    }

    // MARK: - Drafts

    /// A condition's draft makes the condition it was made from, and keeps
    /// every other kind's value while its kind changes; days and text are
    /// kept within their limits.
    @MainActor
    func testConditionDrafts() {
        let tests: [LibraryViewCondition] = [
            LibraryViewCondition(test: .format(.pdf), isNegated: true),
            LibraryViewCondition(test: .folder(id: UUID(), includingSubfolders: false)),
            LibraryViewCondition(test: .readingState(.finished)),
            LibraryViewCondition(test: .inReadingList),
            LibraryViewCondition(test: .addedWithin(days: 3)),
            LibraryViewCondition(test: .openedWithin(days: 40)),
            LibraryViewCondition(test: .titleOrAuthorContains("Moby")),
            LibraryViewCondition(test: .hasNewItems),
            LibraryViewCondition(test: .subscribed, isNegated: true),
        ]
        for condition in tests {
            XCTAssertEqual(LibraryViewConditionDraft(condition).condition, condition)
        }
        var draft = LibraryViewConditionDraft(LibraryViewCondition(test: .titleOrAuthorContains("  Moby  ")))
        draft.kind = .format
        draft.format = .daisy
        draft.kind = .titleOrAuthorContains
        XCTAssertEqual(draft.condition, LibraryViewCondition(test: .titleOrAuthorContains("Moby")))
        draft.kind = .addedWithin
        draft.days = 99_999
        XCTAssertEqual(draft.condition, LibraryViewCondition(test: .addedWithin(days: 3_650)))
        XCTAssertEqual(LibraryViewConditionDraft.newCondition().condition, LibraryViewCondition(test: .format(.epub)))
    }

    /// A new draft makes a view of the listener's own; an edited one keeps
    /// the view's identity and visibility; the sort keeps the directions
    /// the view remembered.
    @MainActor
    func testTheViewAndSortADraftMakes() throws {
        let model = LibraryViewEditorModel()
        XCTAssertEqual(model.title, "New View")
        model.name = "  Unread EPUBs "
        model.conditions = [.newCondition()]
        model.limitIsOn = true
        model.limitCount = 0
        let made = model.definition()
        XCTAssertEqual(made.id, .custom(model.id))
        XCTAssertEqual(made.name, "Unread EPUBs")
        XCTAssertEqual(made.visibility, .always)
        XCTAssertEqual(made.filter?.limit, LibraryViewLimit(count: 1, chosenBy: .viewSort))

        var unopened = LibraryViewDefinition.shipped(.unopened)
        unopened.visibility = .hidden
        let edit = LibraryViewEditorModel(editing: unopened, sort: .unopenedDefault)
        XCTAssertEqual(edit.title, "Edit Unopened")
        XCTAssertEqual(edit.sortField, .dateAdded)
        XCTAssertFalse(edit.sortAscending)
        XCTAssertEqual(edit.definition(), unopened)
        edit.sortField = .title
        edit.sortAscending = true
        let shown = FolderSortSetting(sortField: .dateAdded, sortAscending: false, rememberedDirections: [.author: false])
        XCTAssertEqual(
            edit.sortSetting(from: shown),
            FolderSortSetting(sortField: .title, sortAscending: true, rememberedDirections: [.author: false, .dateAdded: false])
        )
    }

    /// Save finds the first problem in the order the sheet shows its
    /// controls, and none at last; no more than 20 conditions are added.
    @MainActor
    func testTheProblemsSaveFindsInTheirOrder() {
        let list = LibraryViewDefinitionList.shipped
        let model = LibraryViewEditorModel()
        XCTAssertEqual(model.firstProblem(in: list), "Give the view a name.")
        model.name = String(repeating: "N", count: 61)
        XCTAssertEqual(model.firstProblem(in: list), "A view's name can be at most 60 characters.")
        model.name = " unopened "
        XCTAssertEqual(model.firstProblem(in: list), "Another view is already named unopened. Choose another name.")
        XCTAssertEqual(model.nameProblem(in: list), model.firstProblem(in: list))
        model.name = "Mine"
        model.lists = []
        XCTAssertNil(model.nameProblem(in: list), "Other Save problems do not belong on Name")
        XCTAssertEqual(model.firstProblem(in: list), "Choose at least one kind of item for the view to list.")
        model.lists = [.books]
        model.addCondition()
        var text = LibraryViewConditionDraft.newCondition()
        text.kind = .titleOrAuthorContains
        text.text = "   "
        model.conditions.append(text)
        XCTAssertEqual(model.firstProblem(in: list), "Condition 2 needs the text to look for.")
        model.removeCondition(text.id)
        XCTAssertNil(model.firstProblem(in: list))
        XCTAssertNil(LibraryViewEditorModel(editing: .shipped(.unopened), sort: .unopenedDefault).firstProblem(in: list))

        for _ in 0..<25 {
            model.addCondition()
        }
        XCTAssertEqual(model.conditions.count, 20)
        XCTAssertFalse(model.canAddCondition)
    }

    // MARK: - Saving

    /// Save adds a new view at the end with its sort, or puts an edited one
    /// in its place, saying which; a problem saves nothing.
    @MainActor
    func testSavingThroughTheLibraryTab() throws {
        let actions = LibraryViewsSettingsActions(
            store: LibraryViewDefinitionStore(preferences: makeSandboxedPreferences("library-view-editor")),
            library: LibraryViewModel(initializeServices: false)
        )
        let model = LibraryViewEditorModel()
        XCTAssertEqual(actions.save(model), .problem("Give the view a name."))
        XCTAssertEqual(actions.store.list, .shipped)

        model.name = "Unread EPUBs"
        model.sortField = .author
        model.sortAscending = false
        XCTAssertEqual(actions.save(model), .saved(id: .custom(model.id), announcement: "Added Unread EPUBs, 7 of 7."))
        let saved = try XCTUnwrap(actions.store.list.view(.custom(model.id)))
        let key = try XCTUnwrap(saved.sortSettingsKey)
        XCTAssertEqual(actions.library.library.folderSortSettings[key]?.sortField, .author)
        XCTAssertEqual(actions.library.library.folderSortSettings[key]?.sortAscending, false)

        let edit = LibraryViewEditorModel(editing: .shipped(.allItems), sort: .defaultSort)
        edit.name = "Everything"
        XCTAssertEqual(actions.save(edit), .saved(id: .category(.allItems), announcement: "Saved Everything."))
        XCTAssertEqual(actions.store.list.view(.category(.allItems))?.name, "Everything")
        XCTAssertNil(actions.library.library.folderSortSettings["__allItems__"])
    }

    #if os(macOS)
    // MARK: - The Sheet

    /// The sheet, with 20 conditions, a folder whose path is long, and a
    /// name of 60 characters: every control lies where it can be reached,
    /// none passes the sheet's right edge, and no condition's pop-up is
    /// wider than its bound (review of October 31, 2026, finding 14).
    @MainActor
    func testTheSheetFitsItsSize() throws {
        let model = LibraryViewEditorModel()
        model.name = String(repeating: "N", count: 60)
        model.lists = [.books, .episodes]
        let folder = LibraryFolderChoice(id: UUID(), path: String(repeating: "Long Folder/", count: 16) + "End")
        // Every kind of test, over and again, twenty in all.
        for kind in Array(repeating: LibraryViewCondition.Kind.allCases, count: 3).joined().prefix(20) {
            var draft = LibraryViewConditionDraft.newCondition()
            draft.kind = kind
            draft.folderID = folder.id
            model.conditions.append(draft)
        }
        // Each condition draws a pop-up for its test and one for its
        // relation, and a third for a format, a folder, or a reading state.
        let valueKinds: Set<LibraryViewCondition.Kind> = [.format, .folder, .readingState]
        let conditionPopUpCount = 2 * model.conditions.count + model.conditions.filter { valueKinds.contains($0.kind) }.count
        // With Match above them, and Sort By, Order, and Chosen By below.
        let popUpCount = conditionPopUpCount + 4
        let size = LibraryViewEditorSheet.size
        let hosted = hostOffscreen(
            LibraryViewEditorSheet(model: model, folders: LibraryFolderChoices([folder]), count: { "Lists nothing now." }, onCancel: {}, onSave: {}),
            size: size
        )
        defer { takeDown(hosted.window) }
        let page = hosted.hostingView
        let drawnInTime = waitUntil(timeout: 15) {
            page.layoutSubtreeIfNeeded()
            return self.clientPopUps(in: page).count >= popUpCount
        }
        settle(page, seconds: 0.2)
        let popUps = clientPopUps(in: page)
        XCTAssertTrue(drawnInTime, "\(popUps.count) pop-ups were drawn, not \(popUpCount)")

        let controls = visibleControls(in: page)
        XCTAssertEqual(controls.filter { !isReachable($0, in: page) }.map { describe($0, in: page) }, [])
        XCTAssertEqual(
            controls.filter { $0.convert($0.bounds, to: page).maxX > size.width + 0.5 }.map { describe($0, in: page) },
            []
        )
        // The conditions' pop-ups, told apart by their place, since many of
        // them share a label and their menus are filled only as they open.
        // From the top, Match comes first, and Sort By, Order, and Chosen By
        // last.
        // `clientPopUps(in:)` gives them top down.
        let conditionPopUps = popUps.dropFirst().dropLast(3)
        XCTAssertEqual(conditionPopUps.count, conditionPopUpCount)
        XCTAssertEqual(
            conditionPopUps.filter { $0.frame.width > LibraryViewEditorSheet.popUpWidth + 0.5 }.map { "'\($0.label)' at \($0.frame)" },
            []
        )
    }

    #endif

    // MARK: - The Review of October 31, 2026

    /// A view listing feeds alone saves no limit and no "only the latest
    /// from each feed", and its description says neither; one listing
    /// books alone saves no "only the latest" (finding 6).
    @MainActor
    func testSettingsThatCannotApplyAreNeitherSavedNorDescribed() {
        let model = LibraryViewEditorModel()
        model.lists = [.feeds]
        model.limitIsOn = true
        model.onePerFeed = true
        XCTAssertFalse(model.limitApplies)
        XCTAssertFalse(model.onePerFeedApplies)
        XCTAssertNil(model.filter.limit)
        XCTAssertFalse(model.filter.onePerFeed)
        let feedsAlone = LibraryViewFilter(lists: [.feeds], onePerFeed: true, limit: LibraryViewLimit(count: 5, chosenBy: .lastOpened))
        let description = LibraryViewEditorWording.description(of: feedsAlone) { _ in "" }
        XCTAssertEqual(description, "Lists feeds.")
        XCTAssertFalse(description.contains("at most"))

        model.lists = [.books]
        XCTAssertTrue(model.limitApplies)
        XCTAssertFalse(model.onePerFeedApplies)
        XCTAssertEqual(model.filter.limit, LibraryViewLimit(count: 10, chosenBy: .viewSort))
        XCTAssertFalse(model.filter.onePerFeed)
        XCTAssertEqual(
            LibraryViewEditorWording.onePerFeedUnavailableHint,
            "Applies only to a view that lists episodes or articles."
        )
        XCTAssertEqual(
            LibraryViewEditorWording.limitUnavailableHint,
            "A limit chooses among books, episodes, and articles, never feeds."
        )
    }

    /// The count of a draft whose limit is chosen by First in the Sort
    /// follows the draft's own sort, as Save will show it (finding 8).
    @MainActor
    func testTheCountFollowsTheDraftsSort() throws {
        let library = LibraryViewModel(initializeServices: false)
        library.finishedBookIDs = { [] }
        let start = Date(timeIntervalSince1970: 1_791_000_000)
        func row(_ title: String, _ format: BookFormat, feed: UUID?, daysLater: Double) -> Book {
            var book = Book(title: title, format: format, filePath: "/\(title)", md5Hash: title, tmbDirectoryName: "\(title).tmb")
            book.dateAdded = start.addingTimeInterval(daysLater * 86_400)
            book.feedLink = feed.map { FeedBookLink(feedID: $0, itemID: "guid:\(title)") }
            return book
        }
        let feed = UUID()
        library.library = Library(books: [
            row("Atlas", .epub, feed: nil, daysLater: 0),
            row("Bestiary", .epub, feed: nil, daysLater: 1),
            row("Cartography", .epub, feed: nil, daysLater: 2),
            row("Xylophone Hour", .audio, feed: feed, daysLater: 10),
            row("Yodel Hour", .audio, feed: feed, daysLater: 11),
            row("Zither Hour", .audio, feed: feed, daysLater: 12),
        ])
        let actions = LibraryViewsSettingsActions(
            store: LibraryViewDefinitionStore(preferences: makeSandboxedPreferences("library-view-editor-count")),
            library: library
        )
        let model = LibraryViewEditorModel()
        model.name = "Five"
        model.lists = [.books, .episodes]
        model.limitIsOn = true
        model.limitCount = 3
        model.limitChosenBy = .viewSort
        model.sortField = .title
        model.sortAscending = true
        XCTAssertEqual(actions.countSentence(for: model), "Lists 3 books.")
        model.sortField = .dateAdded
        model.sortAscending = false
        XCTAssertEqual(actions.countSentence(for: model), "Lists 3 episodes.")
    }
}

extension LibraryViewEditorTests {
    /// The phone can add any test directly, in picker order, keeping the
    /// Mac's defaults and hard cap. The announcement names the actual test.
    @MainActor
    func testChoosingTheConditionAtAddTime() throws {
        let model = LibraryViewEditorModel()
        let reading = try XCTUnwrap(model.addCondition(.readingState))
        XCTAssertEqual(reading.condition.test, .readingState(.unopened))
        XCTAssertEqual(LibraryViewEditorWording.phrase(of: reading.condition) { _ in "" }, "reading state is Unopened")
        let current = model.stillShows(reading, number: 1)
        XCTAssertTrue(current())
        XCTAssertFalse(model.stillShows(reading, number: 2)())
        model.removeCondition(reading.id)
        XCTAssertFalse(current())
        let kinds = LibraryViewCondition.Kind.allCases
        for kind in kinds { model.addCondition(kind) }
        XCTAssertEqual(model.filter.conditions.map { $0.test.kind }, kinds)
        for _ in 0..<LibraryViewFilter.conditionLimit { model.addCondition(.inReadingList) }
        XCTAssertNil(model.addCondition(.folder))
        XCTAssertEqual(model.conditions.count, 20)
    }

    /// Add Condition names what it added. On the Mac it said nothing, and
    /// the new controls stand above its button.
    @MainActor
    func testAnAddedConditionIsSaid() throws {
        let added = try XCTUnwrap(LibraryViewEditorModel().addCondition())
        XCTAssertEqual(
            LibraryViewEditorSheet.saidAdded(added, number: 1, folders: LibraryFolderChoices([])),
            "Condition 1: format is EPUB"
        )
    }

    /// Cancel asks for changes to any field, and not after undoing them.
    @MainActor
    func testDiscardComparesAllEditorInputs() throws {
        let model = LibraryViewEditorModel(editing: .shipped(.allItems), sort: .defaultSort)
        let before = model.inputs
        model.problem = "Check"
        XCTAssertFalse(model.needsDiscardConfirmation(since: before))
        // Compare each field alone so a missing one cannot hide behind another.
        @MainActor
        func check<Value>(_ field: ReferenceWritableKeyPath<LibraryViewEditorModel, Value>, _ value: Value) {
            let saved = model[keyPath: field]
            model[keyPath: field] = value
            XCTAssertTrue(model.needsDiscardConfirmation(since: before))
            model[keyPath: field] = saved
            XCTAssertFalse(model.needsDiscardConfirmation(since: before))
        }
        check(\.name, model.name + " ")
        check(\.lists, [.feeds])
        check(\.match, .any)
        check(\.onePerFeed, !model.onePerFeed)
        check(\.limitIsOn, !model.limitIsOn)
        check(\.limitCount, model.limitCount + 1)
        check(\.limitChosenBy, .dateAdded)
        check(\.sortField, .author)
        check(\.sortAscending, !model.sortAscending)
        let added = try XCTUnwrap(model.addCondition(.titleOrAuthorContains))
        XCTAssertTrue(model.needsDiscardConfirmation(since: before))
        let blank = model.inputs
        let index = try XCTUnwrap(model.conditions.firstIndex { $0.id == added.id })
        model.conditions[index].text = " "
        XCTAssertTrue(model.needsDiscardConfirmation(since: blank))
        model.removeCondition(added.id)
        XCTAssertFalse(model.needsDiscardConfirmation(since: before))
    }
}

extension LibraryViewEditorTests {
    /// Use the editor's binding, including after a change of kind. A stale
    /// choice for a removed row must never land on the next condition.
    @MainActor
    func testChoiceListsKeepTheDraftAndItsIdentity() throws {
        let model = LibraryViewEditorModel()
        let opening = model.inputs
        model.name = "Saved for later"
        let first = try XCTUnwrap(model.addCondition(.format))
        let other = try XCTUnwrap(model.addCondition(.inReadingList))
        let folder = LibraryFolderChoice(id: UUID(), path: "Talks")
        let sheet = LibraryViewEditorSheet(model: model, folders: LibraryFolderChoices([folder]), count: { "" }, onCancel: {}, onSave: {})
        let draft = sheet.binding(for: first.id)
        draft.format.wrappedValue = .pdf
        draft.isNegated.wrappedValue = true
        draft.kind.wrappedValue = .folder
        draft.folderID.wrappedValue = folder.id
        XCTAssertEqual(model.filter.conditions.first?.test, .folder(id: folder.id, includingSubfolders: true))
        draft.kind.wrappedValue = .readingState
        draft.readingState.wrappedValue = .finished
        XCTAssertEqual(model.filter.conditions.first, LibraryViewCondition(test: .readingState(.finished), isNegated: true))
        draft.kind.wrappedValue = .format
        XCTAssertEqual(model.filter.conditions.first?.test, .format(.pdf))
        XCTAssertEqual(model.conditions.map(\.id), [first.id, other.id])
        XCTAssertEqual(model.name, "Saved for later")
        XCTAssertTrue(model.needsDiscardConfirmation(since: opening))
        model.removeCondition(first.id)
        draft.kind.wrappedValue = .folder
        XCTAssertEqual(model.conditions, [other])
    }

    /// Library Root is a selectable nil, and an absent folder stays
    /// selected by ID without adding a duplicate when it returns.
    func testFolderOptionsIncludeOnlyTheSelectedMissingFolder() {
        let folders = ["Talks", "Talks/Travel"].map { LibraryFolderChoice(id: UUID(), path: $0) }
        let missing = UUID()
        let snapshot = LibraryFolderChoices(folders)
        let choices = snapshot.options(selected: missing)
        XCTAssertEqual(choices.map(\.id), [nil] + folders.map { Optional($0.id) } + [missing])
        XCTAssertEqual(choices.map(\.label), ["Library Root", "Talks", "Talks/Travel", "a folder no longer in the library"])
        for selected in [nil, folders.last?.id] {
            XCTAssertEqual(snapshot.options(selected: selected).map(\.id), choices.dropLast().map(\.id))
        }
    }

    /// The view definition keeps Match and Chosen By. The listener's
    /// sort is stored separately, with manual order always ascending.
    @MainActor
    func testEditorChoicesSurviveReopening() {
        let model = LibraryViewEditorModel()
        model.limitIsOn = true
        for match in LibraryViewMatch.allCases {
            model.match = match
            for order in LibraryViewLimit.Order.allCases {
                model.limitChosenBy = order
                let reopened = LibraryViewEditorModel(editing: model.definition(), sort: .defaultSort)
                XCTAssertEqual(reopened.match, match)
                XCTAssertEqual(reopened.limitChosenBy, order)
            }
        }
        for field in LibrarySortField.allCases {
            model.sortField = field
            for ascending in [false, true] {
                model.sortAscending = ascending
                let sort = model.sortSetting(from: .defaultSort)
                XCTAssertEqual(sort.sortField, field)
                XCTAssertEqual(sort.sortAscending, field == .manual || ascending)
            }
        }
    }

    /// Hear the whole test again without stepping through every control.
    @MainActor
    func testPhoneConditionValueTracksFolderRelationAndReadingState() {
        let folder = LibraryFolderChoice(id: UUID(), path: "Travel/Guides")
        var draft = LibraryViewConditionDraft(.init(test: .folder(id: folder.id, includingSubfolders: true)))
        XCTAssertEqual(LibraryViewEditorSheet.conditionValue(draft, folders: LibraryFolderChoices([folder])), "folder is Travel/Guides, including subfolders")
        draft.includingSubfolders = false
        draft.isNegated = true
        XCTAssertEqual(LibraryViewEditorSheet.conditionValue(draft, folders: LibraryFolderChoices([])), "folder is not a folder no longer in the library")
        draft.kind = .readingState
        XCTAssertEqual(LibraryViewEditorSheet.conditionValue(draft, folders: LibraryFolderChoices([])), "reading state is not Unopened")
    }
}
