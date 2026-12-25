import Foundation
import TextMouthParsers

/// Provides the strict ordering used by library lists.
///
/// A Swift sort comparator must return false when two values are equivalent.
/// Negating an ascending Boolean does not produce a valid descending comparator
/// because equality then returns true in both directions. This helper compares
/// values explicitly and adds stable title/UUID tie-breakers.
///
/// Every order here reads titles as `articles`, the Library tab's Leading
/// articles setting, says (`LeadingArticles`): as written, as on main before
/// the setting, unless sorting passes over leading articles, when each title
/// is compared from where it files ("Hobbit" for "The Hobbit"), the Title
/// sort and every tie broken by title alike. A caller that names no setting
/// gets titles as written.
enum LibraryBookSorter {
    /// How many rows Recently Opened lists: the ten opened last, which its
    /// shipped Library view keeps too (`LibraryViewDefinition.shipped`).
    static let recentlyOpenedCount = 10

    /// Recent-library policy: omit unopened books, newest first, and cap the
    /// quick-access list to a small stable count. Of each feed's items, only
    /// the one opened last is listed, within the same count (FR11), so a
    /// week of one podcast takes one place, and resuming it stays one step.
    /// A limit below 1 lists nothing. The shipped Recently Opened view
    /// chooses its rows through the same `latestOpened(_:limit:onePerFeed:)`
    /// (`LibraryViewFilterEvaluator`), so the two cannot drift apart.
    static func recent(_ books: [Book], limit: Int = recentlyOpenedCount, articles: LeadingArticles = .partOfTitle) -> [Book] {
        latestOpened(books.filter { !$0.isUnopened }, limit: limit, onePerFeed: true, articles: articles)
    }

    /// The rows of `books` opened last first (`openedLastFirst`: by last
    /// opened, newest first, then the rows never opened, newest added
    /// first), with, when `onePerFeed`, only the first of each feed's items,
    /// and at most `limit` (nil: all; a limit below 1 lists nothing).
    /// Titles break ties as `articles` reads them.
    static func latestOpened(_ books: [Book], limit: Int?, onePerFeed: Bool, articles: LeadingArticles = .partOfTitle) -> [Book] {
        if let limit, limit < 1 {
            return []
        }
        // Each row's keys are read once, not at every comparison (TODO
        // PERF10), and positions are sorted rather than whole rows.
        let keys = books.map { SortKeys($0, articles: articles) }
        let byLastOpened = keys.indices.sorted { openedLastFirst(keys[$0], keys[$1]) }.map { books[$0] }
        var listedFeeds = Set<UUID>()
        var listed: [Book] = []
        for book in byLastOpened {
            // A feed's later items in this order were opened before the one
            // listed already.
            if onePerFeed, let feedID = book.feedLink?.feedID, !listedFeeds.insert(feedID).inserted {
                continue
            }
            listed.append(book)
            // Never true with no limit.
            if listed.count == limit {
                break
            }
        }
        return listed
    }

    /// Whether the row whose keys are `first` comes before the one whose
    /// keys are `second` in `latestOpened`'s order: opened later first, and
    /// every row opened before every row never opened. Rows never opened
    /// fall as a list sorted by Date Added, newest first, puts them, its
    /// title and identity breaking ties, so "the latest" of a feed's
    /// unplayed episodes is the newest, never one picked by the library's
    /// order (review of October 31, 2026, finding 7). Rows opened at one
    /// instant keep the order they came in, as they always have, so Recently
    /// Opened lists what it always did.
    private static func openedLastFirst(_ first: SortKeys, _ second: SortKeys) -> Bool {
        switch (first.wasOpened, second.wasOpened) {
        case (true, true):
            return first.lastOpened > second.lastOpened
        case (true, false):
            return true
        case (false, true):
            return false
        case (false, false):
            return areInIncreasingOrder(first, second, by: .dateAdded, ascending: false)
        }
    }

    /// Return the logical size of a file or all regular files contained in a
    /// directory package. Directory metadata alone does not include its contents.
    static func recursiveFileSize(at url: URL, fileManager: FileManager = .default) -> Int {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }

        if !isDirectory.boolValue {
            return (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total = 0
        for case let childURL as URL in enumerator {
            guard let values = try? childURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            total += values.fileSize ?? 0
        }
        return total
    }

    /// What one book is sorted by, read from it once per sort rather than at
    /// every comparison (TODO PERF10): comparing two books then unwraps no
    /// optional and makes no string, where the comparator used to make both
    /// books' ID strings afresh at every tie.
    struct SortKeys {
        /// The title as written.
        let title: String
        /// The title as sorts read it (`LeadingArticles.sortKey(of:language:)`):
        /// from where it files, its leading article left out, while sorting
        /// passes over articles; the title as written otherwise.
        let titleKey: String
        let author: String
        let dateAdded: Date
        /// When the book was last opened; the distant past if never.
        let lastOpened: Date
        /// Whether the book was ever opened, which `lastOpened` alone cannot
        /// tell from a book opened at the distant past.
        let wasOpened: Bool
        /// Its place in its folder's manual order; after every placed book
        /// (`Int.max`) if it has none.
        let manualOrder: Int
        /// Its ID as a string: the last tie-breaker.
        let idString: String
        /// Its size on disk, for File Size; 0 when it was not measured.
        let fileSize: Int
        /// Where it stands among the series, for the Series sort; nil for a
        /// book in none, and for every other sort, which reads none.
        var series: SeriesPlace?

        /// The keys of `book`, whose size on disk is `fileSize`, its title
        /// read as `articles` says, in the articles of English and of the
        /// book's metadata language. Its series is read only for the Series
        /// sort (`field`).
        init(_ book: Book, fileSize: Int = 0, articles: LeadingArticles = .partOfTitle, for field: LibrarySortField? = nil) {
            title = book.title
            titleKey = articles.sortKey(of: book.title, language: book.epubLanguage)
            author = book.author
            dateAdded = book.dateAdded
            lastOpened = book.lastOpened ?? .distantPast
            wasOpened = book.lastOpened != nil
            manualOrder = book.manualSortOrder ?? Int.max
            idString = book.id.uuidString
            self.fileSize = fileSize
            series = field == .series ? SeriesPlace(of: book, articles: articles) : nil
        }
    }

    /// A book's place for the Series sort (FU100): its series' name, and its
    /// number there.
    struct SeriesPlace {
        /// The series' name as written.
        let name: String
        /// The name as sorts read it, a leading article left out as a
        /// title's is.
        var nameKey: String
        /// The decimal number the book's number starts with, `1.5` of
        /// "1.5"; nil for one that starts with none, such as "IV".
        let number: Double?
        /// What follows that number, or the whole of a number that starts
        /// with none; "" when nothing does.
        let rest: String

        /// The place of `book`, or nil when it names no series. A decimal
        /// comma counts as a point, as typed where numbers are written so.
        init?(of book: Book, articles: LeadingArticles) {
            guard let name = book.details[.series]?.nonBlank else { return nil }
            self.name = name
            nameKey = articles.sortKey(of: name, language: book.epubLanguage)
            let written = book.details[.seriesNumber]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // By hand: a regular expression took twice as long as the sort.
            let whole = written.prefix(while: Self.isDigit)
            let after = written[whole.endIndex...]
            let fraction = [".", ","].contains(after.first) && !whole.isEmpty ? after.dropFirst().prefix(while: Self.isDigit) : ""
            number = Double(fraction.isEmpty ? String(whole) : "\(whole).\(fraction)")
            rest = String(fraction.isEmpty ? after : after[fraction.endIndex...])
        }

        /// Whether `character` is one of the digits 0 to 9.
        private static func isDigit(_ character: Character) -> Bool {
            character.isASCII && character.isNumber
        }

        /// Whether the book has any number in its series.
        var hasNumber: Bool {
            number != nil || !rest.isEmpty
        }
    }

    /// `books` in the order `field` and `ascending` give them, titles read
    /// as `articles` says. Each book's keys are read once, and positions
    /// rather than whole books are moved while sorting.
    /// - Parameter fileSizes: Each book's size on disk, by ID, for File
    ///   Size; a book missing from it counts as 0 bytes.
    static func sorted(
        _ books: [Book],
        by field: LibrarySortField,
        ascending: Bool,
        fileSizes: [UUID: Int] = [:],
        articles: LeadingArticles = .partOfTitle
    ) -> [Book] {
        var keys = books.map { SortKeys($0, fileSize: fileSizes[$0.id] ?? 0, articles: articles, for: field) }
        if field == .series, articles.sortsWithoutArticles {
            fileEachSeriesOnce(&keys)
        }
        return keys.indices
            .sorted { areInIncreasingOrder(keys[$0], keys[$1], by: field, ascending: ascending) }
            .map { books[$0] }
    }

    /// Gives every book of one series the same place among the series.
    /// Which article a name begins with depends on the book's language, and
    /// an audiobook's file seldom names one, so "La Marea" would file under
    /// M for its EPUBs and under L for its audiobooks. It files without the
    /// article as soon as one of its books is in the article's language.
    private static func fileEachSeriesOnce(_ keys: inout [SortKeys]) {
        let shortest = Dictionary(
            keys.compactMap(\.series).map { ($0.name.lowercased(), $0.nameKey) },
            uniquingKeysWith: { $1.count < $0.count ? $1 : $0 }
        )
        for index in keys.indices {
            guard let name = keys[index].series?.name, let key = shortest[name.lowercased()] else { continue }
            keys[index].series?.nameKey = key
        }
    }

    /// Whether `first` sorts before `second`, by their keys as
    /// `areInIncreasingOrder(_:_:by:ascending:)` for keys compares them.
    static func areInIncreasingOrder(
        _ first: Book,
        _ second: Book,
        by field: LibrarySortField,
        ascending: Bool,
        fileSizes: [UUID: Int] = [:],
        articles: LeadingArticles = .partOfTitle
    ) -> Bool {
        areInIncreasingOrder(
            SortKeys(first, fileSize: fileSizes[first.id] ?? 0, articles: articles, for: field),
            SortKeys(second, fileSize: fileSizes[second.id] ?? 0, articles: articles, for: field),
            by: field,
            ascending: ascending
        )
    }

    /// The strict order every library list uses: `field` in the chosen
    /// direction, then the title (ascending, ignoring case, in the user's
    /// locale, as `titleOrder` compares titles), then the ID string, so no
    /// two books ever compare equal.
    static func areInIncreasingOrder(
        _ first: SortKeys,
        _ second: SortKeys,
        by field: LibrarySortField,
        ascending: Bool
    ) -> Bool {
        // The Series sort keeps the books that lack a series, or a number,
        // last whichever way it runs.
        let (primary, reverses) = field == .series
            ? seriesOrder(first, second)
            : (comparison(first, second, by: field), true)
        if primary != .orderedSame {
            return ascending || !reverses ? primary == .orderedAscending : primary == .orderedDescending
        }

        let titleComparison = titleOrder(first, second)
        if titleComparison != .orderedSame {
            return titleComparison == .orderedAscending
        }

        return first.idString < second.idString
    }

    /// How two books' titles compare, for the Title sort and for every tie
    /// broken by title: by the text sorts read (`SortKeys.titleKey`),
    /// ignoring case, in the user's locale; and, when those are the same
    /// and a title differs from its key, which happens only while sorting
    /// passes over articles, by the titles as written, so "Hobbit" comes
    /// before "The Hobbit" and the two never tie. Titles read as written
    /// compare exactly as they always have.
    static func titleOrder(_ first: SortKeys, _ second: SortKeys) -> ComparisonResult {
        let byKey = first.titleKey.localizedCaseInsensitiveCompare(second.titleKey)
        guard byKey == .orderedSame, first.titleKey != first.title || second.titleKey != second.title else {
            return byKey
        }
        return first.title.localizedCaseInsensitiveCompare(second.title)
    }

    /// How two books compare in the Series sort (FU100), and whether Sort
    /// Descending turns that round: by series name, then by number, which it
    /// does; a book in a series before one in none, and a numbered book
    /// before an unnumbered one of its series, which it does not. Books that
    /// compare the same fall by title.
    private static func seriesOrder(_ first: SortKeys, _ second: SortKeys) -> (ComparisonResult, reverses: Bool) {
        guard let one = first.series, let other = second.series else {
            return (compare(first.series == nil ? 1 : 0, second.series == nil ? 1 : 0), false)
        }
        // Names that differ only in a leading article stay two series.
        var byName = one.nameKey.localizedCaseInsensitiveCompare(other.nameKey)
        if byName == .orderedSame {
            byName = one.name.localizedCaseInsensitiveCompare(other.name)
        }
        if byName != .orderedSame {
            return (byName, true)
        }
        guard one.hasNumber, other.hasNumber else {
            return (compare(one.hasNumber ? 0 : 1, other.hasNumber ? 0 : 1), false)
        }
        // A number that starts with no digit comes after every one that does.
        let byNumber = compare(one.number ?? .infinity, other.number ?? .infinity)
        return (byNumber != .orderedSame ? byNumber : one.rest.localizedStandardCompare(other.rest), true)
    }

    /// How two books compare by `field` alone.
    private static func comparison(
        _ first: SortKeys,
        _ second: SortKeys,
        by field: LibrarySortField
    ) -> ComparisonResult {
        switch field {
        case .title:
            return titleOrder(first, second)
        case .author:
            return first.author.localizedCaseInsensitiveCompare(second.author)
        case .dateAdded:
            return compare(first.dateAdded, second.dateAdded)
        case .lastOpened:
            return compare(first.lastOpened, second.lastOpened)
        case .fileSize:
            return compare(first.fileSize, second.fileSize)
        case .manual:
            return compare(first.manualOrder, second.manualOrder)
        case .series:
            // `seriesOrder` gives the Series sort its own.
            return .orderedSame
        }
    }

    /// How two comparable values compare, as a `ComparisonResult`.
    private static func compare<T: Comparable>(_ first: T, _ second: T) -> ComparisonResult {
        if first < second { return .orderedAscending }
        if first > second { return .orderedDescending }
        return .orderedSame
    }
}
