import Foundation
import TextMouthBase

/// What the view editor says (the design of October 30, 2026,
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md, section 9, "The editor"): every
/// label, item, hint, error, and announcement of the sheet that makes and
/// changes a view, the count of what a draft lists, and the description of a
/// filter the Library tab's rows give as their hints. The same words on
/// screen, to VoiceOver, and on a braille display.
enum LibraryViewEditorWording {
    // MARK: - The Sheet and the Tab's Buttons

    /// The sheet's title for a new view.
    static var newTitle: String {
        // Translators: Library view editor: sheet title for a new view.
        InterfaceText.line("libraryViewEditor.newTitle", "New View")
    }
    /// The sheet's title for a view being changed.
    static func editTitle(_ name: String) -> String {
        // Translators: Library view editor: sheet title when editing. %@: view name.
        InterfaceText.line("libraryViewEditor.editTitle", "Edit \(name)")
    }
    /// The Library tab's button that makes a view.
    static var newViewButton: String {
        // Translators: Library tab button creating a view.
        InterfaceText.line("libraryViewEditor.newViewButton", "New View…")
    }
    /// Its hint.
    static var newViewHint: String {
        // Translators: Library tab: hint of New View button.
        InterfaceText.line("libraryViewEditor.newViewHint", "Makes a view of your own from the conditions you choose.")
    }
    /// The Library tab's button that changes the view selected.
    static var editButton: String {
        // Translators: Library tab button editing the selected view.
        InterfaceText.line("libraryViewEditor.editButton", "Edit…")
    }
    /// Its hint.
    static var editHint: String {
        // Translators: Library tab: hint of Edit button.
        InterfaceText.line("libraryViewEditor.editHint", "Changes the view's name, what it lists, its conditions, its sort, and its limit.")
    }
    /// Its hint for Folders and the Reading List, when it is dimmed.
    static var editDisabledHint: String {
        // Translators: Library tab: dimmed button hint for Folders and Reading List.
        InterfaceText.line("libraryViewEditor.editDisabledHint", "Folders and the Reading List list what they always have. You can move them, and hide the Reading List.")
    }

    // MARK: - Name and Kinds

    /// The name field's label.
    static var nameLabel: String {
        // Translators: Name field label for filter preset, audio marker, and Library view editor.
        InterfaceText.line("common.name", "Name")
    }
    /// The label of the checkboxes saying what the view lists.
    static var listsLabel: String {
        // Translators: Library view editor: label for item-kind checkboxes.
        InterfaceText.line("libraryViewEditor.listsLabel", "Lists")
    }
    /// A kind of row as its checkbox names it: "Books", "Episodes",
    /// "Articles", or "Feeds".
    static func kindName(_ kind: LibraryViewItemKind) -> String {
        switch kind {
        // Translators: Library and Search Library VoiceOver rotor; Folder Settings label; view filter checkbox.
        case .books: return InterfaceText.line("common.books", "Books")
        // Translators: Feed Settings count label and Library view filter row-kind checkbox. Title case.
        case .episodes: return InterfaceText.line("common.episodes", "Episodes")
        // Translators: Feed Settings count label and Library view filter row-kind checkbox. Title case.
        case .articles: return InterfaceText.line("common.articles", "Articles")
        // Translators: Library section heading, Folder Settings label, and view filter checkbox. Title case.
        case .feeds: return InterfaceText.line("common.feeds", "Feeds")
        }
    }
    /// What conditions test, under the kinds.
    static var listsCaption: String {
        // Translators: Library view editor: note under item-kind checkboxes.
        InterfaceText.line("libraryViewEditor.listsCaption", "Conditions about books test books, episodes, and articles; conditions about feeds test feeds. A condition never hides a row it does not test.")
    }

    // MARK: - Matching

    /// The match pop-up's label.
    static var matchLabel: String {
        // Translators: Library view editor: label of match pop-up.
        InterfaceText.line("libraryViewEditor.matchLabel", "Match")
    }
    /// A match as its pop-up names it.
    static func matchName(_ match: LibraryViewMatch) -> String {
        // Translators: Library view editor: match pop-up choice.
        match == .all ? InterfaceText.line("libraryViewEditor.matchName.conditions", "All Conditions") :
            // Translators: Library view editor: match pop-up choice.
            InterfaceText.line("libraryViewEditor.matchName.condition", "Any Condition")
    }

    // MARK: - Conditions

    /// The heading above the conditions.
    static var conditionsHeader: String {
        // Translators: Library view editor: heading above conditions.
        InterfaceText.line("libraryViewEditor.conditionsHeader", "Conditions")
    }
    /// What the editor says while the view has no condition.
    static var noConditions: String {
        // Translators: Library view editor: text shown when view has no conditions.
        InterfaceText.line("libraryViewEditor.noConditions", "No conditions: the view lists every item of the kinds chosen.")
    }
    /// A kind of test as a condition's test pop-up names it.
    static func testName(_ kind: LibraryViewCondition.Kind) -> String {
        switch kind {
        // Translators: Book Settings audiobook row; Export audio format pop-up; Library view filter condition.
        case .format: return InterfaceText.line("common.format", "Format")
        // Translators: Kind named in Speak Info for a folder; condition pop-up choice in Library view editor.
        case .folder: return InterfaceText.line("common.folder", "Folder")
        // Translators: Library view editor: condition test pop-up choice.
        case .readingState: return InterfaceText.line("libraryViewEditor.testName.readingState", "Reading State")
        // Translators: Library Reading List name, reader window prefix (instead of "Book"), and view filter condition.
        case .inReadingList: return InterfaceText.line("common.readingList", "Reading List")
        // Translators: Sort option (menu, view editor, title, announcements) and view filter condition.
        case .addedWithin: return InterfaceText.line("common.dateAdded", "Date Added")
        // Translators: Library view editor: condition test pop-up choice.
        case .openedWithin: return InterfaceText.line("libraryViewEditor.testName.openedWithin", "Date Opened")
        // Translators: Library view editor: condition test pop-up choice.
        case .titleOrAuthorContains: return InterfaceText.line("libraryViewEditor.testName.titleOrAuthorContains", "Title or Author")
        // The words Book Settings labels the two with.
        case .seriesContains: return BookDetailsWording.seriesField
        case .narratorContains: return BookDetailsWording.narratorField
        // Translators: Library view filter condition; alert title for mixed new feed items. Title case.
        case .hasNewItems: return InterfaceText.line("common.newItems", "New Items")
        // Translators: Library view editor: condition test pop-up choice.
        case .subscribed: return InterfaceText.line("libraryViewEditor.testName.subscribed", "Subscription")
        }
    }
    /// A condition's relation as its relation pop-up names it, by its test
    /// and whether it is negated.
    static func relationName(_ kind: LibraryViewCondition.Kind, isNegated: Bool) -> String {
        switch kind {
        case .format, .folder, .readingState:
            // Translators: Library view editor: condition relation pop-up choice.
            return isNegated ? InterfaceText.line("libraryViewEditor.relationName.format.not", "Is Not") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.relationName.format.is", "Is")
        case .inReadingList:
            // Translators: Library view editor: condition relation pop-up choice.
            return isNegated ? InterfaceText.line("libraryViewEditor.relationName.inReadingList.not", "Not in the Reading List") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.inReadingList.title", "In the Reading List")
        case .addedWithin, .openedWithin:
            // Translators: Library view editor: condition relation pop-up choice.
            return isNegated ? InterfaceText.line("libraryViewEditor.relationName.addedWithin.not", "Not Within the Last") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.relationName.addedWithin.last", "Within the Last")
        case .titleOrAuthorContains, .seriesContains, .narratorContains:
            // Translators: Library view editor: condition relation pop-up choice.
            return isNegated ? InterfaceText.line("libraryViewEditor.relationName.doesNotContain", "Does Not Contain") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.relationName.contains", "Contains")
        case .hasNewItems:
            // Translators: Library view editor: condition relation pop-up choice.
            return isNegated ? InterfaceText.line("libraryViewEditor.relationName.hasNewItems.none", "Has None New") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.hasNewItems.episodes", "Has New Episodes or Articles")
        case .subscribed:
            // Translators: View editor filter relation choice; status after unsubscribed feed title. Title case.
            return isNegated ? InterfaceText.line("common.unsubscribed", "Unsubscribed") :
                // Translators: Library view editor: condition relation pop-up choice.
                InterfaceText.line("libraryViewEditor.relationName.subscribed", "Subscribed")
        }
    }
    /// A reading state as the pop-up names it.
    static func stateName(_ state: LibraryReadingState) -> String {
        switch state {
        // Translators: Speak Info status for never-opened book; reading-state choice in Library view editor.
        case .unopened: return InterfaceText.line("common.unopened", "Unopened")
        // Translators: Library view editor: reading state pop-up choice.
        case .inProgress: return InterfaceText.line("libraryViewEditor.stateName.inProgress", "In Progress")
        // Translators: Completed book status (library, Speak Info, Where Am I?, Copy Position) and view filter choice.
        case .finished: return InterfaceText.line("common.finished", "Finished")
        }
    }
    /// The test pop-up's spoken label: "Condition 2".
    static func conditionLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of test pop-up. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.conditionLabel", "Condition \(String(number))")
    }
    /// The relation pop-up's spoken label.
    static func relationLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of relation pop-up. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.relationLabel", "Condition \(String(number)) relation")
    }
    /// The format pop-up's spoken label.
    static func formatLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of format pop-up. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.formatLabel", "Condition \(String(number)) format")
    }
    /// The folder pop-up's spoken label.
    static func folderLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of folder pop-up. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.folderLabel", "Condition \(String(number)) folder")
    }
    /// The subfolders checkbox's visible title.
    static var subfoldersTitle: String {
        // Translators: Library view editor: visible title of subfolders checkbox.
        InterfaceText.line("libraryViewEditor.subfoldersTitle", "Including Subfolders")
    }
    /// The subfolders checkbox's spoken label.
    static func subfoldersLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of subfolders checkbox. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.subfoldersLabel", "Condition \(String(number)) includes subfolders")
    }
    /// The reading state pop-up's spoken label.
    static func readingStateLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of reading state pop-up. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.readingStateLabel", "Condition \(String(number)) reading state")
    }
    /// The days field's spoken label.
    static func daysLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of days field. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.daysLabel", "Condition \(String(number)) days")
    }
    /// The caption after the days field.
    static var daysCaption: String {
        // Translators: Library view editor: caption after days field.
        InterfaceText.line("libraryViewEditor.daysCaption", "days")
    }
    /// The text field's spoken label.
    static func textLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of text field. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.textLabel", "Condition \(String(number)) text")
    }
    /// The remove button's visible title.
    static var removeTitle: String {
        // Translators: Button/action removing marker, bookmark, voice overrides, book/folder, or view filter.
        InterfaceText.line("common.remove", "Remove")
    }
    /// The remove button's spoken label.
    static func removeLabel(_ number: Int) -> String {
        // Translators: Library view editor: spoken label of remove button. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.removeLabel", "Remove condition \(String(number))")
    }
    /// The button that adds a condition.
    static var addCondition: String {
        // Translators: Library view editor: button adding a condition.
        InterfaceText.line("libraryViewEditor.addCondition", "Add Condition")
    }
    /// Its hint at the limit, when it is dimmed.
    static var conditionLimitHint: String {
        // Translators: Library view editor: hint when dimmed at limit. %lld: condition limit.
        InterfaceText.line("libraryViewEditor.conditionLimitHint", "A view holds at most \(number: LibraryViewFilter.conditionLimit) conditions.")
    }

    // MARK: - After the Conditions

    /// The checkbox that keeps one item per feed.
    static var onePerFeedTitle: String {
        // Translators: Library view editor: checkbox keeping one item per feed.
        InterfaceText.line("libraryViewEditor.onePerFeedTitle", "Only the Latest from Each Feed")
    }
    /// Its hint.
    static var onePerFeedHint: String {
        // Translators: Library view editor: hint of Only the Latest from Each Feed checkbox.
        InterfaceText.line("libraryViewEditor.onePerFeedHint", "Of each feed's episodes and articles, lists only the one you opened last.")
    }
    /// Its hint while the view lists no episodes or articles, when it is
    /// dimmed (review of October 31, 2026, finding 6).
    static var onePerFeedUnavailableHint: String {
        // Translators: Library view editor: dimmed hint when view lists no episodes or articles.
        InterfaceText.line("libraryViewEditor.onePerFeedUnavailableHint", "Applies only to a view that lists episodes or articles.")
    }
    /// Show at Most's hint while the view lists feeds alone, when it is
    /// dimmed (finding 6).
    static var limitUnavailableHint: String {
        // Translators: Library view editor: hint of Show at Most when dimmed for feeds-only views.
        InterfaceText.line("libraryViewEditor.limitUnavailableHint", "A limit chooses among books, episodes, and articles, never feeds.")
    }
    /// The sort field pop-up's label.
    static var sortByLabel: String {
        // Translators: Library view editor: label of sort field pop-up.
        InterfaceText.line("libraryViewEditor.sortByLabel", "Sort By")
    }
    /// The direction pop-up's label.
    static var orderLabel: String {
        // Translators: Library view editor: label of sort direction pop-up.
        InterfaceText.line("libraryViewEditor.orderLabel", "Order")
    }
    /// A direction as the pop-up names it.
    static func orderName(ascending: Bool) -> String {
        // Translators: Library view editor: sort direction pop-up choice.
        ascending ? InterfaceText.line("libraryViewEditor.orderName.ascending", "Ascending") :
            // Translators: Library view editor: sort direction pop-up choice.
            InterfaceText.line("libraryViewEditor.orderName.descending", "Descending")
    }
    /// What stands for the sort while the view lists feeds alone.
    static var feedsOnlySortNote: String {
        let hint = LibraryViewPickerWording.feedsOrderHint
        // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
        return InterfaceText.line("common.valuePeriod", "\(hint).")
    }
    /// The limit checkbox.
    static var limitTitle: String {
        // Translators: Library view editor: limit checkbox.
        InterfaceText.line("libraryViewEditor.limitTitle", "Show at Most")
    }
    /// The limit field's spoken label.
    static var limitFieldLabel: String {
        // Translators: Library view editor: spoken label of limit field.
        InterfaceText.line("libraryViewEditor.limitFieldLabel", "Most rows shown")
    }
    /// The pop-up of which rows a limit keeps.
    static var chosenByLabel: String {
        // Translators: Library view editor: pop-up choosing which rows a limit keeps.
        InterfaceText.line("libraryViewEditor.chosenByLabel", "Chosen By")
    }
    /// A limit's order as its pop-up names it.
    static func limitOrderName(_ order: LibraryViewLimit.Order) -> String {
        switch order {
        // Translators: Library view editor: limit order pop-up choice.
        case .lastOpened: return InterfaceText.line("libraryViewEditor.limitOrderName.lastOpened", "Opened Last")
        // Translators: Library view editor: limit order pop-up choice.
        case .dateAdded: return InterfaceText.line("libraryViewEditor.limitOrderName.dateAdded", "Added Last")
        // Translators: Library view editor: limit order pop-up choice.
        case .viewSort: return InterfaceText.line("libraryViewEditor.limitOrderName.viewSort", "First in the Sort")
        }
    }

    // MARK: - Problems and Announcements

    /// Save's problem with no name.
    static var nameMissing: String {
        // Translators: Library view editor: save error when name is empty.
        InterfaceText.line("libraryViewEditor.nameMissing", "Give the view a name.")
    }
    /// Save's problem with a name too long.
    static var nameTooLong: String {
        // Translators: Library view editor: save error when name is too long. %lld: character limit.
        InterfaceText.line("libraryViewEditor.nameTooLong", "A view's name can be at most \(number: LibraryViewDefinition.nameLimit) characters.")
    }
    /// Save's problem with a name another view has.
    static func nameTaken(_ name: String) -> String {
        // Translators: Library view editor: save error for duplicate name. %@: view name.
        InterfaceText.line("libraryViewEditor.nameTaken", "Another view is already named \(name). Choose another name.")
    }
    /// Save's problem with no kind listed.
    static var nothingListed: String {
        // Translators: Library view editor: save error when no item kind is chosen.
        InterfaceText.line("libraryViewEditor.nothingListed", "Choose at least one kind of item for the view to list.")
    }
    /// Save's problem with a title or author condition looking for nothing.
    static func textMissing(_ number: Int) -> String {
        // Translators: Library view editor: save error when text condition is empty. %@: condition number (no digit grouping).
        InterfaceText.line("libraryViewEditor.textMissing", "Condition \(String(number)) needs the text to look for.")
    }
    /// What VoiceOver says once a changed view is saved.
    static func saved(_ name: String) -> String {
        // Translators: Library view editor: announced after saving changes. %@: view name.
        InterfaceText.line("libraryViewEditor.saved", "Saved \(name).")
    }
    /// What VoiceOver says once a new view is added, with its place.
    static func added(_ name: String, number: Int, count: Int) -> String {
        // Translators: Library view editor: announced after adding a view. %1$@: name. %2$lld: position. %3$lld: total.
        InterfaceText.line("libraryViewEditor.added", "Added \(name), \(number: number) of \(number: count).")
    }

    // MARK: - The Count

    /// What a draft lists now: "Lists 23 books and 2 feeds.", each kind by
    /// its own noun (`CountWording`), rows told apart by `Book.listedKind`;
    /// "Lists nothing now." when it lists nothing.
    static func count(of rows: [Book], feeds: Int) -> String {
        var books = 0, episodes = 0, articles = 0
        for row in rows {
            switch row.listedKind {
            case .books: books += 1
            case .episodes: episodes += 1
            case .articles: articles += 1
            case .feeds: break
            }
        }
        var parts: [String] = []
        if books > 0 { parts.append(CountWording.books(books)) }
        if episodes > 0 { parts.append(CountWording.episodes(episodes)) }
        if articles > 0 { parts.append(CountWording.articles(articles)) }
        if feeds > 0 { parts.append(CountWording.feeds(feeds)) }
        if parts.isEmpty {
            // Translators: Library view editor: draft view summary when empty.
            return InterfaceText.line("libraryViewEditor.count.nothing", "Lists nothing now.")
        }
        let list = CountWording.list(parts)
        // Translators: Library view editor: draft view summary. %@: counts (like "23 books and 2 feeds").
        return InterfaceText.line("libraryViewEditor.count.lists", "Lists \(list).")
    }

    // MARK: - A Filter Described

    /// A filter as the Library tab's row hint describes it: "Lists books and
    /// feeds: reading state is Unopened and has new episodes or articles."
    /// The kinds, then the conditions joined by "and" (All) or "or" (Any),
    /// then "only the latest from each feed" and the limit, as they apply.
    /// `folderName` names a folder condition's folder: Library Root for nil,
    /// a folder's path, or that it is no longer in the library.
    static func description(of filter: LibraryViewFilter, folderName: (UUID?) -> String) -> String {
        let kinds = CountWording.list(
            LibraryViewItemKind.allCases.filter(filter.lists.contains).map { kindNameInSentence($0) })
        let conditions = filter.conditions.map { phrase(of: $0, folderName: folderName) }
        // The sentence's main clause: the kinds, then the conditions when there are any.
        var text: String
        if conditions.isEmpty {
            // Translators: Library view editor: start of filter description (period added later). %@: lowercase kinds (like "books and feeds").
            text = InterfaceText.line("libraryViewEditor.description.kinds", "Lists \(kinds)")
        } else {
            let list = filter.match == .all ? CountWording.list(conditions) : listWithOr(conditions)
            // Translators: Library view editor: start of filter description (period added later). %1$@: lowercase kinds. %2$@: conditions joined by "and" or "or".
            text = InterfaceText.line("libraryViewEditor.description.kindsAndConditions", "Lists \(kinds): \(list)")
        }
        // One per feed and a limit are said only where they apply (review of
        // October 31, 2026, finding 6), each after a semicolon.
        var tails: [String] = []
        if filter.onePerFeed, !filter.lists.isDisjoint(with: [.episodes, .articles]) {
            // Translators: Library view editor: end clause of filter description for newest item per feed.
            tails.append(InterfaceText.line("libraryViewEditor.description.latest", "only the latest from each feed"))
        }
        if let limit = filter.limit, filter.listsItems {
            let order = limitOrderNameInSentence(limit.chosenBy)
            // Translators: Library view editor: end clause of filter description. %1$lld: row limit. %2$@: lowercase sort choice (like "opened last").
            tails.append(InterfaceText.line("libraryViewEditor.description.most", "at most \(number: limit.count), \(order)"))
        }
        for tail in tails {
            // Translators: Joins text-recognition error groups, status-line parts (distinct from time commas), or filter clauses. %1$@: first. %2$@: next.
            text = InterfaceText.line("common.valueSemicolonValue", "\(text); \(tail)")
        }
        // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
        return InterfaceText.line("common.valuePeriod", "\(text).")
    }

    /// A kind of row in lower case, inside a description: "books",
    /// "episodes", "articles", or "feeds".
    private static func kindNameInSentence(_ kind: LibraryViewItemKind) -> String {
        switch kind {
        case .books:
            // Translators: Library view editor: books, lowercase in filter description.
            return InterfaceText.line("libraryViewEditor.kindNameInSentence.books", "books")
        case .episodes:
            // Translators: Library view editor: podcast episodes, lowercase in filter description.
            return InterfaceText.line("libraryViewEditor.kindNameInSentence.episodes", "episodes")
        case .articles:
            // Translators: Library view editor: news articles, lowercase in filter description.
            return InterfaceText.line("libraryViewEditor.kindNameInSentence.articles", "articles")
        case .feeds:
            // Translators: Library view editor: feeds, lowercase in filter description.
            return InterfaceText.line("libraryViewEditor.kindNameInSentence.feeds", "feeds")
        }
    }

    /// A limit's order in lower case, inside a description: "opened last",
    /// "added last", or "first in the sort".
    private static func limitOrderNameInSentence(_ order: LibraryViewLimit.Order) -> String {
        switch order {
        case .lastOpened:
            // Translators: Library view editor: limit choice in filter description, lowercase; most recently opened.
            return InterfaceText.line("libraryViewEditor.lastOpened", "opened last")
        case .dateAdded:
            // Translators: Library view editor: limit choice in filter description, lowercase; most recently added.
            return InterfaceText.line("libraryViewEditor.dateAdded", "added last")
        case .viewSort:
            // Translators: Library view editor: limit choice in filter description, lowercase; first rows in view sort.
            return InterfaceText.line("libraryViewEditor.viewSort", "first in the sort")
        }
    }

    /// The name a folder condition gives a folder no longer in the library.
    static var missingFolder: String {
        // Translators: Library view editor: missing folder text in filter description.
        InterfaceText.line("libraryViewEditor.missingFolder", "a folder no longer in the library")
    }

    /// One condition as a description says it: "format is EPUB", "not opened
    /// within the last 30 days". Each case, negated or not, is one whole
    /// string, so a language orders its words as it needs.
    static func phrase(of condition: LibraryViewCondition, folderName: (UUID?) -> String) -> String {
        let not = condition.isNegated
        switch condition.test {
        case .format(let format):
            let name = format.displayName
            return not
                // Translators: Library view editor: condition in filter description. %@: book format (like EPUB).
                ? InterfaceText.line("libraryViewEditor.phrase.format.formatNot", "format is not \(name)")
                // Translators: Library view editor: condition in filter description. %@: book format (like EPUB).
                : InterfaceText.line("libraryViewEditor.phrase.format.equals", "format is \(name)")
        case .folder(let id, let includingSubfolders):
            let name = folderName(id)
            switch (not, includingSubfolders) {
            case (false, false):
                // Translators: Library view editor: condition in filter description. %@: folder path, Library Root, or missing-folder note.
                return InterfaceText.line("libraryViewEditor.phrase.folder.equals", "folder is \(name)")
            case (false, true):
                // Translators: Library view editor: condition in filter description; includes subfolders. %@: folder path, Library Root, or missing-folder note.
                return InterfaceText.line("libraryViewEditor.phrase.folder.including", "folder is \(name), including subfolders")
            case (true, false):
                // Translators: Library view editor: condition in filter description. %@: folder path, Library Root, or missing-folder note.
                return InterfaceText.line("libraryViewEditor.phrase.folder.folderNot", "folder is not \(name)")
            case (true, true):
                // Translators: Library view editor: condition in filter description; includes subfolders. %@: folder path, Library Root, or missing-folder note.
                return InterfaceText.line("libraryViewEditor.folder.notIncludingSubfolders", "folder is not \(name), including subfolders")
            }
        case .readingState(let state):
            let name = stateName(state)
            return not
                // Translators: Library view editor: condition in filter description. %@: Unopened, In Progress, or Finished.
                ? InterfaceText.line("libraryViewEditor.phrase.readingState.readingNot", "reading state is not \(name)")
                // Translators: Library view editor: condition in filter description. %@: Unopened, In Progress, or Finished.
                : InterfaceText.line("libraryViewEditor.phrase.readingState.equals", "reading state is \(name)")
        case .inReadingList:
            return not
                // Translators: Library view editor: condition in filter description.
                ? InterfaceText.line("libraryViewEditor.phrase.inReadingList.not", "not in the reading list")
                // Translators: Library view editor: condition in filter description.
                : InterfaceText.line("libraryViewEditor.phrase.inReadingList.member", "in the reading list")
        case .addedWithin(let days):
            return addedPhrase(days: days, negated: not)
        case .openedWithin(let days):
            return openedPhrase(days: days, negated: not)
        case .titleOrAuthorContains(let text):
            return not
                // Translators: Library view editor: condition in filter description. %@: search text.
                ? InterfaceText.line("libraryViewEditor.titleOrAuthorContains.contain", "title or author does not contain “\(text)”")
                // Translators: Library view editor: condition in filter description. %@: search text.
                : InterfaceText.line("libraryViewEditor.titleOrAuthorContains.matches", "title or author contains “\(text)”")
        case .seriesContains(let text):
            return not
                // Translators: Library view editor: condition in filter description. %@: search text for book series.
                ? InterfaceText.line("libraryViewEditor.seriesContains.contain", "series does not contain “\(text)”")
                // Translators: Library view editor: condition in filter description. %@: search text for book series.
                : InterfaceText.line("libraryViewEditor.seriesContains.matches", "series contains “\(text)”")
        case .narratorContains(let text):
            return not
                // Translators: Library view editor: condition in filter description. %@: search text for audiobook narrator.
                ? InterfaceText.line("libraryViewEditor.narratorContains.contain", "narrator does not contain “\(text)”")
                // Translators: Library view editor: condition in filter description. %@: search text for audiobook narrator.
                : InterfaceText.line("libraryViewEditor.narratorContains.matches", "narrator contains “\(text)”")
        case .hasNewItems:
            return not
                // Translators: Library view editor: condition in filter description for a feed.
                ? InterfaceText.line("libraryViewEditor.phrase.hasNewItems.none", "has none new")
                // Translators: Library view editor: condition in filter description for a feed.
                : InterfaceText.line("libraryViewEditor.phrase.hasNewItems.episodes", "has new episodes or articles")
        case .subscribed:
            return not
                // Translators: Library view editor: condition in filter description for a feed.
                ? InterfaceText.line("libraryViewEditor.phrase.subscribed.unsubscribed", "unsubscribed")
                // Translators: Library view editor: condition in filter description for a feed.
                : InterfaceText.line("libraryViewEditor.phrase.subscribed.active", "subscribed")
        }
    }

    /// "added today" for one day, else "added within the last 7 days", with
    /// "not " in front when negated: whole strings, one for each case.
    private static func addedPhrase(days: Int, negated: Bool) -> String {
        switch (negated, days == 1) {
        case (false, true):
            // Translators: Library view editor: condition in filter description.
            return InterfaceText.line("libraryViewEditor.addedPhrase.today", "added today")
        case (true, true):
            // Translators: Library view editor: condition in filter description.
            return InterfaceText.line("libraryViewEditor.addedPhrase.notToday", "not added today")
        case (false, false):
            // Translators: Library view editor: condition in filter description. %lld: days.
            return InterfaceText.line("libraryViewEditor.addedPhrase.withinLastDays", "added within the last \(number: days) days")
        case (true, false):
            // Translators: Library view editor: condition in filter description. %lld: days.
            return InterfaceText.line("libraryViewEditor.addedPhrase.notWithinLastDays", "not added within the last \(number: days) days")
        }
    }

    /// "opened today" for one day, else "opened within the last 7 days",
    /// with "not " in front when negated.
    private static func openedPhrase(days: Int, negated: Bool) -> String {
        switch (negated, days == 1) {
        case (false, true):
            // Translators: Library view editor: condition in filter description.
            return InterfaceText.line("libraryViewEditor.openedPhrase.today", "opened today")
        case (true, true):
            // Translators: Library view editor: condition in filter description.
            return InterfaceText.line("libraryViewEditor.openedPhrase.notToday", "not opened today")
        case (false, false):
            // Translators: Library view editor: condition in filter description. %lld: days.
            return InterfaceText.line("libraryViewEditor.openedPhrase.withinLastDays", "opened within the last \(number: days) days")
        case (true, false):
            // Translators: Library view editor: condition in filter description. %lld: days.
            return InterfaceText.line("libraryViewEditor.openedPhrase.notWithinLastDays", "not opened within the last \(number: days) days")
        }
    }

    /// `items` joined as `CountWording.list` joins them, with "or" where it
    /// says "and": "A", "A or B", "A, B, or C", in the region's list style.
    static func listWithOr(_ items: [String], locale: Locale = InterfaceLanguage.current.locale) -> String {
        items.formatted(.list(type: .or).locale(locale))
    }
}
