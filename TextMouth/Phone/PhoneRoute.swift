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
