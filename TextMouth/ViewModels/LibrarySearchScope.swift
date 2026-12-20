import Foundation
import TextMouthBase
import TextMouthSearch

// MARK: - Where Search Library Searches

/// What the "Search in" control chooses (DR02): the whole library, which is
/// the choice until the listener makes another, or the place the Library
/// shows now, a folder with its subfolders or a library view.
enum LibrarySearchScope: String, CaseIterable, Sendable {
    /// Every book of the library.
    case wholeLibrary
    /// The folder or view the Library shows (`LibrarySearchPlace`).
    case shownPlace
}

/// A place of the Library a search can be kept to (DR02): a folder with its
/// subfolders, or a view with the rows it lists. It is read anew when each
/// search starts, so a place renamed, emptied, or deleted since is searched
/// as it is now, under the name it has now.
struct LibrarySearchPlace: Equatable, Sendable {
    /// Which rows belong to the place.
    enum Kind: Equatable, Sendable {
        /// The folder at `path`, with every folder below it.
        case folder(path: String)
        /// A library view, with the IDs of the rows it lists now.
        case view(listed: Set<UUID>)
    }

    /// Which rows belong to the place.
    let kind: Kind
    /// The place's name, which the control, the results' heading, and the
    /// announcement say: the folder's own name, or the view's.
    let name: String

    /// Whether `other` is this very place: the same folder, or the view of
    /// the same name, whatever rows the view lists at the moment. A view's
    /// rows change as its books are opened (Unopened, Recently Opened), and
    /// that alone is no reason to take a search's results away.
    func isTheSamePlace(as other: LibrarySearchPlace) -> Bool {
        guard name == other.name else { return false }
        switch (kind, other.kind) {
        case (.folder(let path), .folder(let otherPath)):
            return path == otherPath
        case (.view, .view):
            return true
        case (.folder, .view), (.view, .folder):
            return false
        }
    }

    /// The place the Library shows at `location`, or nil where it shows
    /// nothing a search can be kept to: the top of Folders, which with its
    /// subfolders is the whole library, and a view that lists feeds alone,
    /// whose rows are feeds and not things to read. `listed` gives the rows
    /// a view lists now; it is not asked for a folder.
    static func shown(at location: LibraryLocation, listed: () -> [Book]) -> LibrarySearchPlace? {
        switch location.view.kind {
        case .folders:
            guard !location.folderPath.isEmpty else { return nil }
            return LibrarySearchPlace(kind: .folder(path: location.folderPath), name: location.name)
        case .readingList, .filter:
            guard !location.listsOnlyFeeds else { return nil }
            return LibrarySearchPlace(kind: .view(listed: Set(listed().map(\.id))), name: location.view.name)
        }
    }
}

/// What a search reads beside the library's rows to choose its books: the
/// place it is kept to, whether feeds are included, and the feeds' names and
/// folders.
struct LibrarySearchRequest: Equatable, Sendable {
    /// The place the search is kept to; nil searches the whole library.
    var place: LibrarySearchPlace?
    /// Whether the feeds' downloaded articles and episodes are searched
    /// too (DR03); they are not unless the listener asks.
    var includesFeeds = false
    /// Each feed's name by its ID, which its items' results say.
    var feedTitles: [UUID: String] = [:]
    /// Each feed's folder by its ID ("" at the top), which says whether its
    /// items are inside a folder searched; a feed without one is at the top.
    var feedFolderPaths: [UUID: String] = [:]

    /// The search of the whole library without feeds: Search Library's
    /// first choice, and what the background preparation prepares.
    static let wholeLibrary = LibrarySearchRequest()
}

extension LibrarySearchScope {
    /// The choice's title in the "Search in" control of either app, while
    /// the Library shows `place`: "Whole library", or the place by its kind
    /// and name, so the listener hears which folder or view a search would
    /// be kept to before choosing it.
    func title(showing place: LibrarySearchPlace?) -> String {
        switch (self, place?.kind) {
        case (.wholeLibrary, _):
            return LibrarySearchWording.wholeLibrary
        case (.shownPlace, .folder):
            return LibrarySearchWording.folderChoice(place?.name ?? "")
        case (.shownPlace, .view):
            return LibrarySearchWording.viewChoice(place?.name ?? "")
        case (.shownPlace, nil):
            return LibrarySearchWording.shownPlaceChoice
        }
    }
}

// MARK: - What a Model Asks Its App

/// What Search Library's model asks the app it runs in (DR02, DR03), as each
/// search starts: the place the Library shows, and the books of a request.
/// Each app gives its own library's; tests give made-up ones.
struct LibrarySearchSource {
    /// The place the Library shows now, or nil when it shows none a search
    /// can be kept to (`LibrarySearchPlace.shown(at:listed:)`).
    var shownPlace: @MainActor () -> LibrarySearchPlace?
    /// The books the search `request` describes reads, in the order they
    /// are listed. The app adds the feeds' names and folders to the request
    /// (`LibrarySearchSelection.books(in:request:)`).
    var books: @MainActor (LibrarySearchRequest) -> [LibrarySearchBook]
    /// The ID of every row any search could read, feeds' items among them,
    /// whose search texts a sweep keeps; nil where the books of a search of
    /// the whole library are all there is, as in tests of the search itself.
    var searchableIDs: (@MainActor () -> Set<UUID>)? = nil
    /// Just the choice's name and kind, without evaluating a view's
    /// filter or measuring files for a view limited by File Size.
    var choice: (@MainActor () -> LibrarySearchPlace?)? = nil
    /// A result's current package after a move, or nil after removal.
    var currentBook: (@MainActor (UUID) -> LibrarySearchBook?)? = nil
}

extension LibraryViewModel {
    /// What Search Library asks of this library (DR02, DR03), the same on
    /// the Mac and the iPhone: the place its Library shows now
    /// (`shownLocation`), with the rows a view lists now, and a request's
    /// books, the feeds' names and folders read only for a search that
    /// includes feeds.
    var librarySearchSource: LibrarySearchSource {
        LibrarySearchSource(
            shownPlace: { [weak self] in
                guard let self, let location = self.shownLocation else { return nil }
                return LibrarySearchPlace.shown(at: location) {
                    // A limited view sorted by File Size can enumerate
                    // folders for its ranking. Leave cloud files in place.
                    DatalessFiles.withoutDownloading {
                        self.books(listedAt: location, context: self.filterContext(for: location))
                    }
                }
            },
            books: { [weak self] request in
                guard let self else { return [] }
                var request = request
                if request.includesFeeds {
                    // No title sort is needed for a lookup. Only folder
                    // searches need paths, indexed once for all feeds.
                    let records = self.feeds.store.records
                    request.feedTitles = records.mapValues { $0.feed.title }
                    if case .folder = request.place?.kind {
                        let paths = Dictionary(self.library.folders.map { ($0.id, $0.fullPath) }, uniquingKeysWith: { first, _ in first })
                        request.feedFolderPaths = records.compactMapValues { paths[$0.feed.folderID] }
                    }
                }
                return LibrarySearchSelection.books(in: self.library, request: request)
            },
            searchableIDs: { [weak self] in
                Set(self?.library.books.lazy.filter { !$0.tmbDirectoryName.isEmpty }.map(\.id) ?? [])
            },
            choice: { [weak self] in
                guard let location = self?.shownLocation else { return nil }
                return LibrarySearchPlace.shown(at: location) { [] }
            },
            currentBook: { [weak self] id in
                guard let self, let book = self.bookByID(id), !book.tmbDirectoryName.isEmpty else { return nil }
                var current = LibrarySearchBook(book)
                current.feedTitle = book.feedLink.flatMap { self.feeds.store.record(of: $0.feedID)?.feed.title }
                return current
            }
        )
    }
}

extension LibrarySearchBook {
    /// The title the book's heading and its matches say: its own, and for a
    /// feed's item its feed's name after it (DR03), so a result is never
    /// heard without the feed it came from.
    var spokenTitle: String {
        feedTitle.map { LibrarySearchWording.titleFromFeed(title, feed: $0) } ?? title
    }
}

// MARK: - The Books a Search Reads

/// Chooses the books of a search (DR02, DR03): the one rule both apps'
/// Search Library and the background preparation follow.
enum LibrarySearchSelection {
    /// The rows of `library` the search `request` describes reads, in the
    /// order of their titles: the rows with a package (a row without one has
    /// no content.md), a feed's downloaded items only when the request
    /// includes feeds, each naming its feed, and only the rows of the
    /// request's place when it has one. A feed's item is in a folder when
    /// its feed is in it or below it, by the library's one rule of what is
    /// in a folder's tree (`Library.isPath(_:inTreeAt:)`).
    static func books(in library: Library, request: LibrarySearchRequest) -> [LibrarySearchBook] {
        let chosen = library.books.filter { book in
            guard !book.tmbDirectoryName.isEmpty else { return false }
            let feedID = book.feedLink?.feedID
            if book.isFeedItem, !request.includesFeeds { return false }
            switch request.place?.kind {
            case nil:
                return true
            case .folder(let path):
                // A feed's item names no folder of its own (FR11): it is
                // where its feed is.
                let own = book.isFeedItem ? feedID.flatMap { request.feedFolderPaths[$0] } ?? "" : book.folderPath
                return Library.isPath(own, inTreeAt: path)
            case .view(let listed):
                return listed.contains(book.id)
            }
        }
        return LibraryBookSorter.sorted(chosen, by: .title, ascending: true).map { book in
            var searched = LibrarySearchBook(book)
            searched.feedTitle = book.feedLink.flatMap { request.feedTitles[$0.feedID] }
            return searched
        }
    }
}
