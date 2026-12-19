import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Criteria for matching duplicate books. Checked criteria combine, so none
/// is offered that two others make together: Same Title checked with Same
/// Author groups by both, as a "Same Title & Author" checkbox did until
/// October 6, 2026. The one difference: books without an author, which Same
/// Author leaves out, are grouped by Same Title alone.
enum DuplicateFilter: String, CaseIterable, Identifiable {
    // The raw values name a group's identity, so they never change with
    // the interface language; `title` is what the checkboxes show and say.
    case md5Hash = "Identical File (MD5)" // l10n: no (stored id: the raw value is the group's identity; `title` is shown)
    case isbn = "Same ISBN" // l10n: no (stored id: the raw value is the group's identity; `title` is shown)
    case title = "Same Title" // l10n: no (stored id: the raw value is the group's identity; `title` is shown)
    case author = "Same Author" // l10n: no (stored id: the raw value is the group's identity; `title` is shown)

    var id: String { rawValue }

    /// The criterion's name: its checkbox's title and label, in the
    /// interface language.
    var title: String {
        switch self {
        case .md5Hash:
            // Translators: A match criterion of Find Duplicate Books: the files' contents are exactly the same. MD5 is the name of the checksum used to compare them.
            return InterfaceText.line("duplicateFilter.title.md5Hash", "Identical File (MD5)")
        case .isbn:
            // Translators: A match criterion of Find Duplicate Books: the books have the same ISBN, the book's international number. ISBN stays as written.
            return InterfaceText.line("duplicateFilter.title.isbn", "Same ISBN")
        case .title:
            // Translators: A match criterion of Find Duplicate Books: the books have the same title.
            return InterfaceText.line("duplicateFilter.title.sameName", "Same Title")
        case .author:
            // Translators: A match criterion of Find Duplicate Books: the books have the same author.
            return InterfaceText.line("duplicateFilter.title.author", "Same Author")
        }
    }

    /// Description shown in the UI
    var hint: String {
        switch self {
        case .md5Hash:
            // Translators: Hint of the Identical File criterion of Find Duplicate Books.
            return InterfaceText.line("duplicateFilter.hint.md5Hash", "Exact file content match — the strongest indicator")
        case .isbn:
            // Translators: Hint of the Same ISBN criterion of Find Duplicate Books. EPUB is a book format and ISBN is the book's international number; both stay as written.
            return InterfaceText.line("duplicateFilter.hint.isbn", "EPUB books with the same ISBN identifier")
        case .title:
            // Translators: Hint of the Same Title criterion of Find Duplicate Books.
            return InterfaceText.line("duplicateFilter.hint.title", "Books with the same title, regardless of author")
        case .author:
            // Translators: Hint of the Same Author criterion of Find Duplicate Books.
            return InterfaceText.line("duplicateFilter.hint.author", "All books by the same author")
        }
    }
}

/// A group of books that matched a duplicate filter.
/// ID is deterministic so SwiftUI can maintain list identity across state changes.
struct DuplicateGroup: Identifiable {
    let id: String
    let matchKey: String
    let matchTypes: [DuplicateFilter]
    let books: [Book]

    /// What matched, naming each criterion checked: "Same Title", or "Same
    /// Title and Same Author" for criteria checked together.
    var matchDescription: String {
        CountWording.list(matchTypes.map(\.title))
    }

    init(matchKey: String, matchTypes: [DuplicateFilter], books: [Book]) {
        self.id = "\(matchTypes.map(\.rawValue).joined(separator: "+")):\(matchKey)"
        self.matchKey = matchKey
        self.matchTypes = matchTypes
        self.books = books
    }
}

/// Pure duplicate grouping used by the view and production tests. Multiple
/// selected filters are an AND operation: a book is eligible only when every
/// filter has a value, and books share a group only when every value matches.
enum DuplicateFinderEngine {
    static func findDuplicates(
        books: [Book],
        filters: Set<DuplicateFilter>,
        isbnCache: [UUID: String]
    ) -> [DuplicateGroup] {
        let orderedFilters = DuplicateFilter.allCases.filter { filters.contains($0) }
        guard !orderedFilters.isEmpty else { return [] }

        var buckets: [[String]: [Book]] = [:]
        for book in books {
            var compositeKey: [String] = []
            for filter in orderedFilters {
                guard let component = keyComponent(for: book, filter: filter, isbnCache: isbnCache) else {
                    compositeKey = []
                    break
                }
                compositeKey.append(component)
            }
            guard compositeKey.count == orderedFilters.count else { continue }
            buckets[compositeKey, default: []].append(book)
        }

        return buckets
            .filter { $0.value.count >= 2 }
            .map { key, matchingBooks in
                DuplicateGroup(
                    matchKey: displayKey(
                        components: key,
                        filters: orderedFilters,
                        books: matchingBooks
                    ),
                    matchTypes: orderedFilters,
                    books: matchingBooks
                )
            }
            .sortedStably { $0.matchKey.localizedCaseInsensitiveCompare($1.matchKey) == .orderedAscending }
    }

    private static func keyComponent(
        for book: Book,
        filter: DuplicateFilter,
        isbnCache: [UUID: String]
    ) -> String? {
        switch filter {
        case .md5Hash:
            return book.md5Hash.isEmpty ? nil : book.md5Hash
        case .isbn:
            guard let isbn = isbnCache[book.id] else { return nil }
            let normalized = normalize(isbn)
            return normalized.isEmpty ? nil : normalized
        case .title:
            let normalized = normalize(book.title)
            return normalized.isEmpty ? nil : normalized
        case .author:
            let normalized = normalize(book.author)
            return normalized.isEmpty || normalized == "unknown" ? nil : normalized
        }
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The group's heading: what its books share, one value for each
    /// criterion in the criteria's order, joined with semicolons; a title
    /// and an author matched together read as one, "Shared by One Author".
    private static func displayKey(
        components: [String],
        filters: [DuplicateFilter],
        books: [Book]
    ) -> String {
        var values: [String] = []
        for (filter, component) in zip(filters, components) {
            switch filter {
            case .md5Hash:
                values.append(books.first?.title ?? component)
            case .isbn:
                values.append(DuplicateFinderWording.isbnValue(component.uppercased()))
            case .title:
                values.append(component.capitalized)
            case .author:
                // The criteria keep their declared order, so a title, when
                // checked, is the value appended just before the author.
                if filters.contains(.title), let title = values.popLast() {
                    values.append(DuplicateFinderWording.titleByAuthor(title, author: component.capitalized))
                } else {
                    values.append(component.capitalized)
                }
            }
        }
        return SentenceWording.semicolonJoined(values)
    }
}

/// How the Duplicate Finder removes the books selected in it (TODO A08). It
/// deletes their files, to the Trash or permanently as the preference
/// chooses, through the library's Trash-aware path, and asks first when
/// "Confirm before removing a book" is on.
enum DuplicateRemoval {
    /// What pressing the removal button does first.
    enum Step: Equatable {
        /// Ask, in these words; nothing is removed until the user confirms.
        case confirm(RemovalWording)
        /// Remove at once.
        case removeNow
    }

    /// The phone has no Trash. Always confirm this batch, even when an
    /// ordinary single-book removal would go ahead without asking.
    static let phonePreferences = RemovalPreferences(confirmsFirst: true, movesToTrash: false)

    /// The question's message on the phone: one book in the Library's own
    /// words (`PhoneRowWording.removalMessage(syncIsOn:)`), several in the
    /// plural warning with their count. Both end with what happens to the
    /// Mac's library, which loses the books too while sync is on.
    static func phoneWarning(_ wording: RemovalWording, syncIsOn: Bool) -> String {
        guard wording.count != 1 else {
            return wording.subject + "\n" + PhoneRowWording.removalMessage(syncIsOn: syncIsOn)
        }
        return SentenceWording.joined([
            wording.confirmationMessage,
            PhoneRowWording.removalReach(count: wording.count, syncIsOn: syncIsOn),
        ])
    }

    /// The question's message on either platform: what becomes of the books
    /// and, with sync on, of the other devices' copies. When `emptied` holds
    /// groups, that none of their books stays comes first: a finder of copies
    /// that takes every copy is the one thing a listener must not miss, and
    /// VoiceOver's reading is often cut short by the press.
    static func question(
        for wording: RemovalWording,
        emptying emptied: [DuplicateGroup],
        syncIsOn: Bool,
        isPhone: Bool = ThisDevice.isPhone
    ) -> String {
        let message = isPhone
            ? phoneWarning(wording, syncIsOn: syncIsOn)
            : SentenceWording.joined([wording.confirmationMessage] + RemovalWording.syncSentences(syncIsOn: syncIsOn))
        return ([DuplicateFinderWording.emptiedGroups(emptied)].compactMap { $0 } + [message]).joined(separator: "\n")
    }

    /// The groups that keep no book once the books of `selection` are
    /// removed: every book of theirs still in the library, `present`, is
    /// selected. A scan's groups outlive its books, so the one copy left
    /// after another was removed elsewhere counts as a whole group too.
    static func emptiedGroups(
        by selection: Set<UUID>,
        among groups: [DuplicateGroup],
        present: Set<UUID>
    ) -> [DuplicateGroup] {
        groups.filter { group in
            let left = group.books.lazy.map(\.id).filter(present.contains)
            return !left.isEmpty && left.allSatisfy(selection.contains)
        }
    }

    /// A rescan can leave one book of a pair. An invisible selection must
    /// never make the survivor a target on another page.
    static func stillShown(_ selection: Set<UUID>, in groups: [DuplicateGroup]) -> Set<UUID> {
        selection.intersection(groups.lazy.flatMap(\.books).map(\.id))
    }

    /// The first step of removing `books` under `preferences`.
    static func firstStep(removing books: [Book], preferences: RemovalPreferences) -> Step {
        guard preferences.confirmsFirst else { return .removeNow }
        return .confirm(RemovalWording(preferences.deletionMode, books: books))
    }

    /// Removes the books with these IDs that are still in the library,
    /// deleting their packages through the library's Trash-aware path, and
    /// returns the outcome in the words of the deleting mode. Books removed
    /// elsewhere since they were selected are skipped.
    @MainActor
    static func remove(_ bookIDs: Set<UUID>, from libraryViewModel: LibraryViewModel) -> OperationOutcome {
        let books = libraryViewModel.library.books.filter { bookIDs.contains($0.id) }
        guard !books.isEmpty else { return .success(nil) }
        return libraryViewModel.removeBooksAndDeleteReturningOutcome(books)
    }
}

/// The ISBNs the Duplicate Finder matches by, read from each EPUB's
/// bookInfo.json and kept while the sheet stays open. Before each scan by
/// ISBN it is brought up to date (B36): an EPUB added since, or whose row
/// changed since its read (an edit of its metadata), is read again, and a
/// book that is gone is dropped, so a scan never matches stale ISBNs and an
/// unchanged library reads nothing.
struct DuplicateISBNCache {
    /// What one read found: the book's row as it was then, by which a
    /// change is told, and its ISBN, nil when it has none.
    private struct Entry {
        let book: Book
        let isbn: String?
    }

    /// The reads so far, by book.
    private var entries: [UUID: Entry] = [:]

    /// The ISBN of each book that has one, as the engine matches them.
    var isbns: [UUID: String] {
        entries.compactMapValues(\.isbn)
    }

    /// The EPUBs of `books` whose ISBN must be read: those never read, and
    /// those whose row changed since. Only an EPUB with a package has one.
    func booksToRead(in books: [Book]) -> [Book] {
        books.filter { book in
            book.format == .epub && !book.tmbDirectoryName.isEmpty && entries[book.id]?.book != book
        }
    }

    /// Keeps what `read` found (`isbns`, by book; a book read without one
    /// is remembered as having none) and drops every book no longer among
    /// `books`, the library the reads were chosen from.
    mutating func update(keeping books: [Book], read: [Book], isbns: [UUID: String]) {
        let present = Set(books.map(\.id))
        entries = entries.filter { present.contains($0.key) }
        for book in read {
            entries[book.id] = Entry(book: book, isbn: isbns[book.id])
        }
    }
}

/// The Duplicate Finder's removal button, which says what it does: "Move 2
/// Selected to Trash" or "Delete 2 Selected Permanently", spoken in full.
struct DuplicateRemovalButton: View {
    /// The words for removing the selected books.
    let wording: RemovalWording
    let action: () -> Void

    var body: some View {
        Button(wording.selectionButtonTitle, role: .destructive, action: action)
            .accessibilityLabel(wording.selectionAccessibilityLabel)
    }
}

/// The pages the Duplicate Finder shows a scan's groups in (REV13): runs of
/// whole groups, in the scan's order, each listing at most `rowsPerPage`
/// books in all, unless one group alone lists more, which then has a page
/// of its own. Every book is a native checkbox, by far the costliest row
/// the sheet draws (see `DuplicateGroupList`), so a page is measured in
/// books, not groups: a page of identical files, two books a group, holds
/// about twenty groups, and a page of authors' books five or six.
struct DuplicateGroupPages: Equatable {
    /// The most books a page lists, unless one group alone lists more:
    /// about a quarter of a second of drawing (see `DuplicateGroupList`).
    static let rowsPerPage = 40

    /// The groups on each page, as ranges of their indices in the scan's
    /// order, none of them empty; no page for a scan that found no group.
    let ranges: [Range<Int>]

    /// The pages of groups listing `rowCounts` books each, in that order,
    /// each page listing at most `rowsPerPage` books unless its one group
    /// lists more.
    init(rowCounts: [Int], rowsPerPage: Int = Self.rowsPerPage) {
        var ranges: [Range<Int>] = []
        var start = 0
        var rows = 0
        for (index, count) in rowCounts.enumerated() {
            // A group that would take the page past its books begins the
            // next page, unless it would be the page's first.
            if index > start, rows + count > rowsPerPage {
                ranges.append(start..<index)
                start = index
                rows = 0
            }
            rows += count
        }
        if start < rowCounts.count {
            ranges.append(start..<rowCounts.count)
        }
        self.ranges = ranges
    }

    /// The pages of `groups`, as the sheet shows them.
    init(groups: [DuplicateGroup], rowsPerPage: Int = Self.rowsPerPage) {
        self.init(rowCounts: groups.map(\.books.count), rowsPerPage: rowsPerPage)
    }

    /// How many pages there are.
    var count: Int { ranges.count }

    /// `page` within the pages there are: the first for one before them,
    /// the last for one past them.
    func clamped(_ page: Int) -> Int {
        min(max(page, 0), max(ranges.count - 1, 0))
    }

    /// The indices of the groups on `page`, which is clamped first; none
    /// when there is no page.
    func groupIndices(onPage page: Int) -> Range<Int> {
        ranges.isEmpty ? 0..<0 : ranges[clamped(page)]
    }

    /// The page to show once the scan is made again, as after a removal,
    /// these being the pages of its `groups`: the page now holding the
    /// group with `groupID`, the one that headed the page shown before,
    /// when the scan still finds it, so the list stays where it was;
    /// otherwise `previousPage`, or the last page when there are fewer.
    func page(keeping groupID: String?, of groups: [DuplicateGroup], orElse previousPage: Int) -> Int {
        if let groupID, let index = groups.firstIndex(where: { $0.id == groupID }),
           let page = ranges.firstIndex(where: { $0.contains(index) }) {
            return page
        }
        return clamped(previousPage)
    }
}

/// The words of Find Duplicate Books that VoiceOver hears for what the
/// sheet shows as one row or line.
enum DuplicateFinderWording {
    /// The folder named for a book at the library's top level.
    static var libraryRoot: String {
        // Translators: The folder name Find Duplicate Books gives a book at the top level of the library, in a duplicate's spoken label.
        InterfaceText.line("common.libraryRoot", "Library Root")
    }

    /// A group's value for the ISBN criterion: "ISBN: 9780000000000".
    static func isbnValue(_ isbn: String) -> String {
        // Translators: The shared value of a group of duplicate books that match by ISBN, in the group's heading. %@ is the ISBN. ISBN stays as written.
        InterfaceText.line("common.isbnValue", "ISBN: \(isbn)")
    }

    /// A group's value when title and author are matched together: "Atlas by
    /// Dorothy Vance".
    static func titleByAuthor(_ title: String, author: String) -> String {
        // Translators: The shared title and author of a group of duplicate books that match by both, in the group's heading. %1$@ is the title and %2$@ is the author.
        InterfaceText.line("common.valueByValue", "\(title) by \(author)")
    }

    /// What the removal's question says first when nothing stays of a group,
    /// or of several; nil when every group keeps a book.
    static func emptiedGroups(_ groups: [DuplicateGroup]) -> String? {
        guard let first = groups.first else { return nil }
        guard groups.count > 1 else {
            // Translators: First sentence of Find Duplicate Books' question before it removes the selected books, when the listener selected every book of one group, so that no copy is left. %@ is the group's heading, such as a title, "ISBN: 9780000000000", or an author.
            return InterfaceText.line("duplicateFinder.emptiedGroup", "You selected every book in the group “\(first.matchKey)”, so none of them stays in your library.")
        }
        // Translators: First sentence of Find Duplicate Books' question before it removes the selected books, when the listener selected every book of two or more groups, so that no copy is left. %lld is how many groups.
        return InterfaceText.line("duplicateFinder.emptiedGroups", "You selected every book in \(number: groups.count) groups, so none of them stays in your library.")
    }

    /// A duplicate's row, everything it shows in one label: "Atlas, by
    /// Dorothy Vance, EPUB, in Travel, added October 6, 2026". The date the
    /// book was added tells two copies apart, so it is spoken, not only
    /// shown.
    static func bookLabel(_ book: Book) -> String {
        // Translators: A duplicate book's row, spoken and shown as one label in Find Duplicate Books. %1$@ is the title, %2$@ the author, %3$@ the format, %4$@ the library folder it is in, and %5$@ the date it was added.
        InterfaceText.line("duplicateFinder.bookLabel", "\(book.title), by \(book.author), \(book.format.displayName), in \(book.folderPath.isEmpty ? libraryRoot : book.folderPath), added \(book.dateAdded.interfaceFormatted(date: .long, time: .omitted))")
    }

    /// What the sheet shows when a scan finds nothing.
    static var noDuplicates: String {
        // Translators: What Find Duplicate Books shows when a scan finds nothing.
        InterfaceText.line("duplicateFinder.noDuplicates", "No duplicates found.")
    }

    /// The scan button's title.
    static var scanTitle: String {
        // Translators: Title of the button in Find Duplicate Books that scans the library for duplicates.
        InterfaceText.line("duplicateFinder.scanTitle", "Scan for Duplicates")
    }

    /// What the sheet shows before its first scan, naming the scan button
    /// by its title, which reads as what to do; it said "press Scan", a
    /// button with another name (TODO A10).
    static var notScannedYet: String {
        // Translators: What Find Duplicate Books shows before its first scan. %@ is the title of the scan button.
        InterfaceText.line("duplicateFinder.notScannedYet", "Check the criteria above, then \(scanTitle).")
    }

    /// What a scan found, read from its results and spoken when the scan
    /// ends: "No duplicates found with the selected criteria", "1 duplicate
    /// group found", "3 duplicate groups found".
    static func scanResult(groupCount: Int) -> String {
        guard groupCount > 0 else {
            // Translators: Spoken and read when a scan of Find Duplicate Books ends having found nothing.
            return InterfaceText.line("duplicateFinder.scanResult.duplicates", "No duplicates found with the selected criteria")
        }
        // Translators: Spoken and read when a scan of Find Duplicate Books ends. %lld is the number of groups of duplicate books found.
        return InterfaceText.line("duplicateFinder.scanResult.groups", "\(number: groupCount) duplicate groups found")
    }

    /// Says what a scan the user asked for found, as the removal's outcome
    /// is said, since VoiceOver stays on the Scan button as the results
    /// appear below it.
    @MainActor
    static func announceScanResult(groupCount: Int) {
        VoiceOverAnnouncer.announce(scanResult(groupCount: groupCount))
    }

    // MARK: Pages (REV13)

    /// The line over the page of groups shown while a scan's groups take
    /// more than one page (`DuplicateGroupPages`), shown and spoken alike,
    /// and announced as Previous Groups or Next Groups turns to its page:
    /// "Showing groups 1 to 7 of 116", or, for a page holding one group,
    /// "Showing group 12 of 116". `range` is a page's group indices.
    static func pageLine(groups range: Range<Int>, of total: Int) -> String {
        if range.count == 1 {
            // Translators: The line over a page of one group of duplicate books. %1$@ is the group's place and %2$@ is how many groups were found.
            return InterfaceText.line("duplicateFinder.pageLine.group", "Showing group \(range.upperBound.interfaceFormatted()) of \(total.interfaceFormatted())")
        }
        // Translators: The line over a page of groups of duplicate books. %1$@ is the place of the first group shown, %2$@ is the place of the last, and %3$@ is how many groups were found.
        return InterfaceText.line("duplicateFinder.pageLine.groups", "Showing groups \((range.lowerBound + 1).interfaceFormatted()) to \(range.upperBound.interfaceFormatted()) of \(total.interfaceFormatted())")
    }

    /// The title of the button turning to the page of groups before.
    static var previousPageTitle: String {
        // Translators: Title of the button in Find Duplicate Books that shows the page of groups before the current one.
        InterfaceText.line("duplicateFinder.previousPageTitle", "Previous Groups")
    }
    /// What that button does.
    static var previousPageHint: String {
        // Translators: VoiceOver hint of the Previous Groups button of Find Duplicate Books.
        InterfaceText.line("duplicateFinder.previousPageHint", "Shows the groups before these.")
    }
    /// The title of the button turning to the page of groups after.
    static var nextPageTitle: String {
        // Translators: Title of the button in Find Duplicate Books that shows the page of groups after the current one.
        InterfaceText.line("duplicateFinder.nextPageTitle", "Next Groups")
    }
    /// What that button does.
    static var nextPageHint: String {
        // Translators: VoiceOver hint of the Next Groups button of Find Duplicate Books.
        InterfaceText.line("duplicateFinder.nextPageHint", "Shows the groups after these.")
    }

    // MARK: The Sheet

    /// The sheet's heading.
    static var sheetTitle: String {
        // Translators: Heading of the Find Duplicate Books sheet.
        InterfaceText.line("duplicateFinder.sheetTitle", "Find Duplicate Books")
    }

    /// The sheet's navigation title.
    static var navigationTitle: String {
        // Translators: Navigation title of the Find Duplicate Books sheet.
        InterfaceText.line("duplicateFinder.navigationTitle", "Find Duplicates")
    }

    /// The button that closes the sheet.
    static var doneTitle: String {
        // Translators: Title of the button that closes the Find Duplicate Books sheet.
        InterfaceText.line("common.done", "Done")
    }

    /// The line over the match criteria's checkboxes.
    static var criteriaHeading: String {
        // Translators: The line over the checkboxes of Find Duplicate Books that choose how books are matched. Checked criteria must all match together.
        InterfaceText.line("duplicateFinder.criteriaHeading", "Match criteria (checked filters are combined):")
    }

    /// The scan button's title while the ISBNs load.
    static var loadingISBNsTitle: String {
        // Translators: Title of the scan button in Find Duplicate Books while the books' ISBNs are being read first. ISBN stays as written.
        InterfaceText.line("duplicateFinder.loadingISBNsTitle", "Loading ISBNs...")
    }

    /// The scan button's hint.
    static var scanHint: String {
        // Translators: VoiceOver hint of the Scan for Duplicates button of Find Duplicate Books.
        InterfaceText.line("duplicateFinder.scanHint", "Searches the entire library for books matching the selected criteria")
    }

    /// The button of the removal's confirmation that keeps the books.
    static var cancelTitle: String {
        // Translators: Title of the button that cancels the removal of the duplicate books selected, in its confirmation.
        InterfaceText.line("common.cancel", "Cancel")
    }
}

/// The line saying which of a scan's groups the sheet shows, with the
/// buttons turning to the groups before and after, while the groups take
/// more than one page (`DuplicateGroupPages`). A button with no page to
/// turn to is dimmed, so each stays where it is.
struct DuplicateGroupPager: View {
    /// Which groups are shown (`DuplicateFinderWording.pageLine`).
    let line: String
    /// Whether a page comes before the one shown.
    let hasPrevious: Bool
    /// Whether a page comes after the one shown.
    let hasNext: Bool
    /// Turns to the page before.
    let onPrevious: () -> Void
    /// Turns to the page after.
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(line)
                .font(.callout)
            Spacer()
            Button(DuplicateFinderWording.previousPageTitle, action: onPrevious)
                .disabled(!hasPrevious)
                .accessibilityHint(DuplicateFinderWording.previousPageHint)
            Button(DuplicateFinderWording.nextPageTitle, action: onNext)
                .disabled(!hasNext)
                .accessibilityHint(DuplicateFinderWording.nextPageHint)
        }
    }
}

/// Sheet for finding and removing duplicate books across the library
struct DuplicateFinderView: View {
    @ObservedObject var libraryViewModel: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    /// Which filters are active
    @State private var activeFilters: Set<DuplicateFilter> = [.md5Hash]
    /// Books selected for removal
    @State private var selectedForRemoval: Set<UUID> = []
    /// Cached scan results — only recomputed on explicit scan, not on selection changes
    @State private var scanResults: [DuplicateGroup] = []
    /// The page of `scanResults` shown (`DuplicateGroupPages`), from 0.
    @State private var pageIndex = 0
    /// Whether the scan has been performed
    @State private var hasScanned = false
    /// ISBN cache: loaded on demand from bookInfo.json for EPUB books
    @State private var isbnCache = DuplicateISBNCache()
    /// Whether ISBN loading is in progress
    @State private var isLoadingISBNs = false
    /// Whether removing asks first and where deleted files go, kept current
    /// so the button and its confirmation say what removal will do.
    #if os(iOS)
    private let removalPreferences = DuplicateRemoval.phonePreferences
    @AccessibilityFocusState private var firstCriterion: DuplicateFilter?
    #else
    @State private var removalPreferences = RemovalPreferences(ConfigService.shared.config)
    #endif
    /// The removal waiting for the user's confirmation.
    @State private var pendingRemoval: PendingRemoval?
    /// What the last removal did, shown under the buttons.
    @State private var removalOutcome: OperationOutcome?

    /// A removal waiting for confirmation: the books it captured when it
    /// was requested, the groups it leaves without a book, and the words the
    /// confirmation shows.
    private struct PendingRemoval {
        let bookIDs: Set<UUID>
        let emptied: [DuplicateGroup]
        let wording: RemovalWording
    }

    /// Confirmation belongs to the sheet, so cancelling leaves every
    /// selection intact and confirming uses only the captured IDs.
    var body: some View {
        content
            .alert(
                pendingRemoval?.wording.confirmationTitle ?? "",
                isPresented: isConfirmingRemoval,
                presenting: pendingRemoval
            ) { removal in
                Button(removal.wording.buttonTitle, role: .destructive) {
                    finishRemoval(of: removal.bookIDs)
                }
                Button(DuplicateFinderWording.cancelTitle, role: .cancel) {}
            } message: { removal in
                Text(DuplicateRemoval.question(
                    for: removal.wording, emptying: removal.emptied, syncIsOn: SyncCenter.shared.status.isOn
                ))
            }
    }

    /// An ISBN scan reads package metadata before the same grouping pass.
    private var scanButton: some View {
        Button(isLoadingISBNs ? DuplicateFinderWording.loadingISBNsTitle : DuplicateFinderWording.scanTitle) {
            performScan()
        }
        .disabled(activeFilters.isEmpty || isLoadingISBNs)
        .accessibilityHint(DuplicateFinderWording.scanHint)
    }

    #if os(iOS)
    /// The filters, controls and paged results share one scrolling list.
    /// Separate rows keep every button reachable at accessibility sizes.
    private var content: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(DuplicateFilter.allCases) { filter in
                        Toggle(filter.title, isOn: binding(for: filter))
                            .accessibilityHint(filter.hint)
                            .accessibilityFocused($firstCriterion, equals: filter)
                            .disabled(isLoadingISBNs)
                    }
                    scanButton
                    if let message = removalOutcome?.message {
                        Text(message).phonePrimaryText()
                    }
                    if hasScanned {
                        Text(DuplicateFinderWording.scanResult(groupCount: scanResults.count))
                            .phonePrimaryText()
                        if !selectedBooks.isEmpty {
                            DuplicateRemovalButton(
                                wording: RemovalWording(.deletePermanently, books: selectedBooks),
                                action: requestRemoval
                            )
                            .disabled(isLoadingISBNs)
                        }
                    } else {
                        Text(DuplicateFinderWording.notScannedYet).phoneSecondaryText()
                    }
                } header: {
                    Text(DuplicateFinderWording.criteriaHeading).phoneSecondaryText()
                }
                if pages.count > 1 {
                    Text(pageLine).phonePrimaryText()
                    Button(DuplicateFinderWording.previousPageTitle) { turnPage(by: -1) }
                        .disabled(pageIndex == 0)
                        .accessibilityHint(DuplicateFinderWording.previousPageHint)
                    Button(DuplicateFinderWording.nextPageTitle) { turnPage(by: 1) }
                        .disabled(pageIndex + 1 >= pages.count)
                        .accessibilityHint(DuplicateFinderWording.nextPageHint)
                }
                ForEach(shownGroups) { group in
                    Section {
                        ForEach(group.books) { book in
                            Toggle(isOn: DuplicateGroupList.selectionBinding(for: book.id, in: $selectedForRemoval)) {
                                Text(DuplicateFinderWording.bookLabel(book)).phonePrimaryText()
                            }
                            .accessibilityLabel(RemovalMode.deletePermanently.spokenLabel(DuplicateFinderWording.bookLabel(book)))
                        }
                    } header: {
                        Text(AudioEditorWording.labeled(group.matchDescription, group.matchKey))
                            .phoneSecondaryText()
                    }
                }
            }
            .navigationTitle(DuplicateFinderWording.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(DuplicateFinderWording.doneTitle) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .onAppear { PhoneListFocus.focus(DuplicateFilter.md5Hash, state: $firstCriterion) }
        }
        .accessibilityAction(.escape) { dismiss() }
    }
    #else
    private var content: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(DuplicateFinderWording.sheetTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(DuplicateFinderWording.doneTitle) { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding()

            Divider()

            // Filter checkboxes
            VStack(alignment: .leading, spacing: 8) {
                Text(DuplicateFinderWording.criteriaHeading)
                    .font(.callout)
                    .foregroundColor(.secondary)

                ForEach(DuplicateFilter.allCases) { filter in
                    Toggle(isOn: binding(for: filter)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(filter.title)
                            Text(filter.hint)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .checkboxToggleStyle()
                    .accessibilityLabel(filter.title)
                    .accessibilityHint(filter.hint)
                }

                HStack {
                    scanButton

                    if hasScanned && !selectedBooks.isEmpty {
                        Spacer()
                        DuplicateRemovalButton(
                            wording: RemovalWording(removalPreferences.deletionMode, books: selectedBooks),
                            action: requestRemoval
                        )
                    }
                }
                .padding(.top, 4)

                // What the last removal did, also announced when it happened.
                if let outcome = removalOutcome, let message = outcome.message {
                    Text(message)
                        .font(.callout)
                        .foregroundColor(outcome.succeeded ? .secondary : .red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()

            Divider()

            // Results
            if !hasScanned {
                Spacer()
                Text(DuplicateFinderWording.notScannedYet)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if scanResults.isEmpty {
                Spacer()
                Text(DuplicateFinderWording.noDuplicates)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(DuplicateFinderWording.scanResult(groupCount: 0))
                Spacer()
            } else {
                if pages.count > 1 {
                    DuplicateGroupPager(
                        line: pageLine,
                        hasPrevious: pageIndex > 0,
                        hasNext: pageIndex < pages.count - 1,
                        onPrevious: { turnPage(by: -1) },
                        onNext: { turnPage(by: 1) }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    Divider()
                }
                DuplicateGroupList(groups: shownGroups, selection: $selectedForRemoval)
                    // Made anew for each page, so a page opens at its top.
                    .id(shownRange.lowerBound)
                    .accessibilityLabel(DuplicateFinderWording.scanResult(groupCount: scanResults.count))
            }
        }
        .frame(width: 600, height: 550)
        .navigationTitle(DuplicateFinderWording.navigationTitle)
        .trackingRemovalPreferences($removalPreferences)
    }
    #endif

    // MARK: - Scan Logic

    /// Start a scan and say what it found. A scan by ISBN first brings the
    /// ISBN cache up to date with the library: it reads the EPUBs added or
    /// changed since the last scan, and only those (B36).
    private func performScan() {
        removalOutcome = nil
        guard activeFilters.contains(.isbn) else {
            runScan()
            return
        }
        let books = libraryViewModel.booksForDuplicateScan
        let toRead = isbnCache.booksToRead(in: books)
        guard !toRead.isEmpty else {
            isbnCache.update(keeping: books, read: [], isbns: [:])
            runScan()
            return
        }
        isLoadingISBNs = true
        Task {
            let isbns = await loadISBNs(from: toRead)
            await MainActor.run {
                isbnCache.update(keeping: books, read: toRead, isbns: isbns)
                isLoadingISBNs = false
                runScan()
            }
        }
    }

    /// Run the duplicate scan and cache results. A scan the user asked for
    /// shows its first page of groups and says what it found. The scan made
    /// again `afterRemoval` stays quiet, since the removal's outcome is
    /// announced instead, and keeps the list where it was: on the page now
    /// holding the group that headed the page shown.
    private func runScan(afterRemoval: Bool = false) {
        let headingGroupID = afterRemoval ? shownGroups.first?.id : nil
        scanResults = DuplicateFinderEngine.findDuplicates(
            books: libraryViewModel.booksForDuplicateScan,
            filters: activeFilters,
            isbnCache: isbnCache.isbns
        )
        #if os(iOS)
        selectedForRemoval = DuplicateRemoval.stillShown(selectedForRemoval, in: scanResults)
        #endif
        pageIndex = afterRemoval ? pages.page(keeping: headingGroupID, of: scanResults, orElse: pageIndex) : 0
        hasScanned = true
        if !afterRemoval {
            DuplicateFinderWording.announceScanResult(groupCount: scanResults.count)
        }
    }

    // MARK: - Pages

    /// The pages the scan's groups are shown in.
    private var pages: DuplicateGroupPages {
        DuplicateGroupPages(groups: scanResults)
    }

    /// The indices of the groups on the page shown.
    private var shownRange: Range<Int> {
        pages.groupIndices(onPage: pageIndex)
    }

    /// The groups on the page shown.
    private var shownGroups: [DuplicateGroup] {
        Array(scanResults[shownRange])
    }

    /// The line saying which groups are shown, while there are pages.
    private var pageLine: String {
        DuplicateFinderWording.pageLine(groups: shownRange, of: scanResults.count)
    }

    /// Turns `offset` pages on, back for a negative one, and says which
    /// groups are shown now, since VoiceOver stays on the button pressed.
    private func turnPage(by offset: Int) {
        pageIndex = pages.clamped(pageIndex + offset)
        VoiceOverAnnouncer.announce(pageLine)
    }

    // MARK: - Removal

    /// The books selected for removal that are still in the library.
    private var selectedBooks: [Book] {
        libraryViewModel.library.books.filter { selectedForRemoval.contains($0.id) }
    }

    /// Whether the removal confirmation is showing; dismissing it drops the
    /// pending removal.
    private var isConfirmingRemoval: Binding<Bool> {
        Binding(
            get: { pendingRemoval != nil },
            set: { isShowing in
                if !isShowing { pendingRemoval = nil }
            }
        )
    }

    /// Removes the selected books, first asking inside this sheet when
    /// "Confirm before removing a book" is on.
    private func requestRemoval() {
        let books = selectedBooks
        guard !books.isEmpty else { return }
        let bookIDs = Set(books.map(\.id))
        switch DuplicateRemoval.firstStep(removing: books, preferences: removalPreferences) {
        case .confirm(let wording):
            let present = Set(libraryViewModel.library.books.map(\.id))
            let emptied = DuplicateRemoval.emptiedGroups(by: bookIDs, among: scanResults, present: present)
            pendingRemoval = PendingRemoval(bookIDs: bookIDs, emptied: emptied, wording: wording)
        case .removeNow:
            finishRemoval(of: bookIDs)
        }
    }

    /// Removes the books, shows what happened under the buttons and has
    /// VoiceOver announce it, keeps any book that stayed in the library
    /// selected so it can be tried again, and scans again.
    private func finishRemoval(of bookIDs: Set<UUID>) {
        let outcome = DuplicateRemoval.remove(bookIDs, from: libraryViewModel)
        removalOutcome = outcome
        if let message = outcome.message {
            VoiceOverAnnouncer.announce(message)
        }
        let remaining = Set(libraryViewModel.library.books.map(\.id))
        selectedForRemoval.formIntersection(remaining)
        runScan(afterRemoval: true)
    }

    // MARK: - Helpers

    private func binding(for filter: DuplicateFilter) -> Binding<Bool> {
        Binding(
            get: { activeFilters.contains(filter) },
            set: { isOn in
                if isOn {
                    activeFilters.insert(filter)
                } else {
                    activeFilters.remove(filter)
                    if filter == .isbn { isbnCache = DuplicateISBNCache() }
                }
                removalOutcome = nil
                hasScanned = false
                scanResults = []
                pageIndex = 0
                selectedForRemoval = []
            }
        )
    }

    /// Load the ISBN values of `books`, EPUBs with a package
    /// (`DuplicateISBNCache.booksToRead`), from their bookInfo.json
    private func loadISBNs(from books: [Book]) async -> [UUID: String] {
        await withTaskGroup(of: (UUID, String)?.self) { group in
            for book in books {
                group.addTask {
                    let tmbDir = book.tmbDirectory
                    guard let info = try? BookInfo.load(from: tmbDir),
                          let isbn = info.metadata.isbn, !isbn.isEmpty else {
                        return nil
                    }
                    return (book.id, isbn)
                }
            }
            var result: [UUID: String] = [:]
            for await pair in group {
                if let (id, isbn) = pair {
                    result[id] = isbn
                }
            }
            return result
        }
    }
}

/// The Duplicate Finder's results, one page of them: each group's heading,
/// then a native checkbox for each of its books, which checks it for
/// removal. The sheet labels the list with what the scan found.
struct DuplicateGroupList: View {
    /// The groups on the page shown, in the order the engine sorted them.
    let groups: [DuplicateGroup]
    /// The books checked for removal.
    @Binding var selection: Set<UUID>

    var body: some View {
        ScrollView {
            // Keep every group and book row alive while the sheet is
            // open, as the headings and bookmarks panels do:
            // LazyVStack recycles rows out of view, which can
            // invalidate VoiceOver's current element and send its
            // cursor back toward the top (TODO A10). That is costly:
            // measured on October 10, 2026, hosted at the sheet's size
            // in a Debug build, each book's native checkbox took 4 to 8
            // ms of the main thread and a quarter of a megabyte (a row
            // of text alone, 0.2 ms), so an author scan of a 700-book
            // library, 116 groups of 688 books, took 4 to 5.4 seconds
            // and 184 MB to show at once, and each check redrew it in
            // 0.14 to 0.24 seconds. So the sheet shows a page of at most
            // 40 books (`DuplicateGroupPages`): that scan's first page,
            // 36 books, took 0.23 seconds and 10 MB, and a check 21 ms.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    // Group header
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.matchDescription)
                            .font(.caption2)
                            .foregroundColor(.accentColor)
                        Text(group.matchKey)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    // Books in this group — each is a native checkbox Toggle
                    ForEach(group.books) { book in
                        Toggle(isOn: Self.selectionBinding(for: book.id, in: $selection)) {
                            DuplicateBookLabel(book: book)
                        }
                        .checkboxToggleStyle()
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .background(selection.contains(book.id)
                            ? Color.red.opacity(0.08) : Color.clear)
                        .accessibilityLabel(DuplicateFinderWording.bookLabel(book))
                        Divider().padding(.leading)
                    }
                }
            }
        }
    }

    /// Stable binding for a book's selection state
    static func selectionBinding(for bookID: UUID, in selection: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { selection.wrappedValue.contains(bookID) },
            set: { isOn in
                if isOn {
                    selection.wrappedValue.insert(bookID)
                } else {
                    selection.wrappedValue.remove(bookID)
                }
            }
        )
    }
}

/// The label content for a duplicate book row (used inside the native Toggle)
struct DuplicateBookLabel: View {
    let book: Book

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.body)
                    .fontWeight(.medium)

                HStack(spacing: 8) {
                    Text(book.author)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(book.format.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15))
                        .cornerRadius(3)

                    Text(book.folderPath.isEmpty ? DuplicateFinderWording.libraryRoot : book.folderPath)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Text(book.dateAdded, style: .date)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}
