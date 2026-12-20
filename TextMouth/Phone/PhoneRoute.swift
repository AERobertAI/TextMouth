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
    /// Search Library, pushed from any Library screen (DR01). A result
    /// pushes the reader over it, so Back from the book returns to the
    /// results.
    case librarySearch

    /// `path` with the reader's screen on top: pushed when it is not there,
    /// and otherwise everything above it taken away. The stack never holds it
    /// twice, or Back would land on the same screen.
    static func showingReader(on path: [PhoneRoute]) -> [PhoneRoute] {
        guard let index = path.firstIndex(of: .reader) else { return path + [.reader] }
        return Array(path[...index])
    }

    /// `path` without the reader's screen, and without whatever was pushed
    /// over it: the screen the reader was opened from is on top again. A path
    /// that never showed the reader is returned as it is.
    static func leavingReader(_ path: [PhoneRoute]) -> [PhoneRoute] {
        guard let index = path.firstIndex(of: .reader) else { return path }
        return Array(path[..<index])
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
}

extension FolderNavigationHistory {
    /// Follow the stack itself. A back swipe, the Back menu jumping several
    /// levels, and an escape dismissing a folder all change the same path.
    /// Settings, the reader and Search Library are never folder visits.
    func followStack(from old: [PhoneRoute], to new: [PhoneRoute]) {
        let shared = zip(old, new).prefix { $0 == $1 }.count
        for route in old.dropFirst(shared).reversed() {
            if case .folder = route, let path = goBack() {
                // Acknowledge each individual pop, just as the Mac does
                // when the current path changes after a Back command.
                recordVisit(to: path)
            }
        }
        for route in new.dropFirst(shared) {
            if case .folder(let path) = route { recordVisit(to: path) }
        }
    }

    /// Don't open an empty screen for a folder removed since the visit.
    /// Keep the trail in case the folder returns before a fresh visit.
    func offersForward(in folders: [BookFolder]) -> Bool {
        guard canGoForward else { return false }
        let next = history[index + 1]
        return folders.contains { $0.fullPath == next }
    }
}
