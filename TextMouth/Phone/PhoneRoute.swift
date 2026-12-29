import Combine
import Foundation

/// A screen pushed on the iPhone app's one navigation stack, whose root is the
/// Library. `PhoneAppModel.path` holds them, and `NavigationStack(path:)` binds
/// to it, so imports, the Continue row, and reopening all push the reader the
/// same way.
enum PhoneRoute: Hashable, Sendable {
    /// A folder of the Library, by its path.
    case folder(path: String)
    /// The open book's reader. It names no book on purpose: `PhoneSession`
    /// holds the reader, so going on to the next book changes what this screen
    /// shows with nothing pushed or rebuilt, and VoiceOver's focus stays.
    case reader
    /// Settings, pushed from the Library's root.
    case settings
    /// Search Library, pushed from the Library or a reader. A result
    /// pushes the reader over it, so Back from the book returns to the
    /// results.
    case librarySearch

    /// `path` with the reader's screen on top: pushed when it is not there,
    /// and otherwise everything above it taken away. Keep a new search
    /// below its result, even when the search started from the reader.
    static func showingReader(on path: [PhoneRoute]) -> [PhoneRoute] {
        guard let index = path.firstIndex(of: .reader) else { return path + [.reader] }
        if path.last == .librarySearch { return Array(path[..<index]) + [.librarySearch, .reader] }
        return Array(path[...index])
    }

    /// From a result, return to its search. Otherwise keep the book under
    /// the search until a match is chosen, so Back can return to it.
    static func showingLibrarySearch(on path: [PhoneRoute]) -> [PhoneRoute] {
        guard let index = path.firstIndex(of: .librarySearch) else { return path + [.librarySearch] }
        return Array(path[...index])
    }

    /// `path` without the reader's screen, and without whatever was pushed
    /// over it: the screen the reader was opened from is on top again. A path
    /// that never showed the reader is returned as it is.
    static func leavingReader(_ path: [PhoneRoute]) -> [PhoneRoute] {
        guard let index = path.firstIndex(of: .reader) else { return path }
        return Array(path[..<index])
    }

    /// The path that shows the folder at `folderPath` ("Novels/Series"), with
    /// each of its parents under it, so Back goes up one folder at a time.
    static func showingFolder(_ folderPath: String) -> [PhoneRoute] {
        let names = folderPath.split(separator: "/", omittingEmptySubsequences: true)
        return names.indices.map { .folder(path: names[...$0].joined(separator: "/")) }
    }

    /// Whether `path` shows the reader's screen, on top or under another.
    static func showsReader(_ path: [PhoneRoute]) -> Bool {
        path.contains(.reader)
    }

    /// Whether `path` has Search Library's screen on top, where the listener
    /// is: not under the reader a result opened, which closed it.
    static func showsLibrarySearch(_ path: [PhoneRoute]) -> Bool {
        path.last == .librarySearch
    }

    /// Only the visible Library screen may handle a folder shortcut.
    /// An empty folder path denotes the root, including its other views.
    static func showsLibrary(at folder: String, on path: [PhoneRoute]) -> Bool {
        folder.isEmpty ? path.isEmpty : path.last == .folder(path: folder)
    }
}

/// The Mac records paths. On the phone, sync can replace a folder at
/// the very same path while a Forward button is still on screen.
final class PhoneFolderHistory: FolderNavigationHistory {
    /// One identity per recorded visit, including nil for the root.
    private var visited: [UUID?] = [nil]

    /// A reader visit ends an arrival announcement even when returning
    /// to exactly the same path. It does not change Forward history.
    private var screen = UUID()

    /// Check the visit and folder again after a push settles and before
    /// any retry. Returning to the same path starts another visit.
    @MainActor
    func arrivalIsCurrent(at path: String) -> @MainActor () -> Bool {
        let arrival = screen
        return { [weak self] in
            guard let self, self.screen == arrival, self.currentPath == path,
                  self.visited.indices.contains(self.index), let id = self.visited[self.index] else { return false }
            return self.folders.contains { $0.id == id && $0.fullPath == path }
        }
    }

    /// A removed folder must hide Forward even when the current view
    /// lists no folders and its book rows have not changed.
    @Published private(set) var folders: [BookFolder] = []

    /// Ignore reading-position checkpoints and other book-only changes.
    @MainActor
    func observeFolders(in library: LibraryViewModel) {
        library.$library.map(\.folders).removeDuplicates().assign(to: &$folders)
    }

    /// Follow the stack itself. A back swipe, the Back menu jumping several
    /// levels, and an escape dismissing a folder all change the same path.
    /// Settings, the reader and Search Library are never folder visits.
    func followStack(from old: [PhoneRoute], to new: [PhoneRoute]) {
        guard old != new else { return }
        screen = UUID()
        let shared = zip(old, new).prefix { $0 == $1 }.count
        for route in old.dropFirst(shared).reversed() {
            if case .folder = route, let path = goBack() {
                // Acknowledge each individual pop, just as the Mac does
                // when the current path changes after a Back command.
                recordVisit(to: path)
            }
        }
        for route in new.dropFirst(shared) {
            guard case .folder(let path) = route else { continue }
            let fresh = !isNavigating
            recordVisit(to: path, pushedScreen: true)
            if fresh {
                // Branching by hand also drops the old forward identities.
                if index < visited.count { visited.removeSubrange(index...) }
                visited.append(folders.first { $0.fullPath == path }?.id)
            }
        }
    }

    /// Both the path and the identity must still describe the same visit.
    var forwardID: UUID? {
        guard canGoForward, visited.indices.contains(index + 1),
              let id = visited[index + 1] else { return nil }
        let next = history[index + 1]
        return folders.contains { $0.id == id && $0.fullPath == next } ? id : nil
    }

    /// A stale button cannot take a second step or follow a replacement.
    func takeForward(_ expected: UUID?, from step: Int) -> PhoneRoute? {
        guard step == index, !isNavigating, let expected, forwardID == expected, let path = goForward() else { return nil }
        return .folder(path: path)
    }
}
