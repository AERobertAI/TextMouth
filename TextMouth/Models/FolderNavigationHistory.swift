import Foundation
import TextMouthBase

/// How a key takes a Library window from one folder to another.
enum FolderStep {
    case back, forward, up
}

/// Tracks folder navigation history for a library window, providing
/// Finder-style back/forward navigation (Cmd+[ / Cmd+]).
/// The history records every folder the user visits. "Back" returns to
/// the previously visited folder (regardless of depth), while "Up" always
/// moves to the parent folder in the hierarchy.
class FolderNavigationHistory: ObservableObject {
    /// Ordered list of visited folder paths
    @Published private(set) var history: [String]
    /// Current position within the history stack
    @Published private(set) var index: Int

    /// True when a back/forward navigation is in progress,
    /// used to suppress recording the path change as a new history entry
    private(set) var isNavigating = false

    init(startingAt path: String = "") {
        self.history = [path]
        self.index = 0
    }

    /// Whether back navigation is available
    var canGoBack: Bool { index > 0 }

    /// Whether forward navigation is available
    var canGoForward: Bool { index < history.count - 1 }

    /// The current folder path at the head of history
    var currentPath: String { history[index] }

    /// Record a new folder visit. Trims any forward history beyond the
    /// current position, then appends the new path.
    /// Called from onChange(of: currentFolderPath). If the change was caused
    /// by goBack/goForward, the isNavigating flag suppresses recording and
    /// is then automatically cleared.
    /// The phone counts each pushed screen, even when a search in a
    /// folder finds that very folder. The Mac observes path changes only.
    func recordVisit(to path: String, pushedScreen: Bool = false) {
        if isNavigating {
            isNavigating = false
            return
        }
        guard pushedScreen || history[index] != path else { return }
        // Trim forward history
        if index < history.count - 1 {
            history.removeSubrange((index + 1)...)
        }
        history.append(path)
        index = history.count - 1
    }

    /// Navigate back in history. Returns the folder path to navigate to, the
    /// nearest that `isThere` accepts, or nil if there is none before.
    /// Sets isNavigating so the subsequent onChange → recordVisit is suppressed.
    @discardableResult
    func goBack(to isThere: (String) -> Bool = { _ in true }) -> String? {
        go(to: history[..<index].lastIndex(where: isThere))
    }

    /// Navigate forward in history. Returns the folder path to navigate to,
    /// the nearest that `isThere` accepts, or nil if there is none after.
    /// Sets isNavigating so the subsequent onChange → recordVisit is suppressed.
    @discardableResult
    func goForward(to isThere: (String) -> Bool = { _ in true }) -> String? {
        go(to: history[(index + 1)...].firstIndex(where: isThere))
    }

    /// Moves to the visit at `visit` and returns its path; with nil, stays.
    private func go(to visit: Int?) -> String? {
        guard let visit else { return nil }
        isNavigating = true
        index = visit
        return history[index]
    }

    /// The folder that `step` takes a Library window at `location` to, or nil
    /// where there is none. Only Folders shows a folder: in any other view a
    /// step changed the folder kept behind it, and VoiceOver said that
    /// folder's name and books over a list that hadn't changed. A folder
    /// deleted, renamed or moved since it was visited is passed over: the
    /// window went to an empty folder of its old name. Both until December
    /// 29, 2026.
    func path(after step: FolderStep, at location: LibraryLocation, in library: Library) -> String? {
        guard location.view.kind == .folders else { return nil }
        /// Whether `path` isn't the folder shown already, and is still there.
        func isThere(_ path: String) -> Bool {
            path != location.folderPath && (path.isEmpty || library.folders.contains { $0.fullPath == path })
        }
        switch step {
        case .back: return goBack(to: isThere)
        case .forward: return goForward(to: isThere)
        case .up: return Self.parentPath(of: location.folderPath)
        }
    }

    /// Compute the parent path for a given folder path (used by "Up One Level").
    /// Returns empty string for root or top-level folders.
    static func parentPath(of path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let parts = path.components(separatedBy: "/")
        if parts.count > 1 {
            return parts.dropLast().joined(separator: "/")
        }
        return ""
    }

    /// VoiceOver announcement used after folder navigation. Keeping this
    /// formatter beside the navigation model prevents view-only string copies
    /// from drifting away from the behavior covered by hosted tests.
    ///
    /// It counts the library's own books, and names beside them the
    /// `feedCount` feeds the Feeds section lists there, as in "Library, 743
    /// books, 2 feeds" (FR11): a feed's items are counted as their feed.
    static func announcement(for path: String, library: Library, feedCount: Int = 0) -> String {
        let folderName = path.isEmpty
            ? FolderNavigationWording.libraryName
            : (path.components(separatedBy: "/").last ?? FolderNavigationWording.libraryName)
        let bookCount = path.isEmpty
            ? library.libraryBookCount
            : library.totalBooksInFolderTree(path)
        return "\(folderName), \(CountWording.booksAndFeeds(books: bookCount, feeds: feedCount))"
    }
}
