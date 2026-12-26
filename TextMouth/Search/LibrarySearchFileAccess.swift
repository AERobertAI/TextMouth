import Foundation
import os
import TextMouthBase

// MARK: - Reaching a Book's Files

/// What a missing content.md means. Only a sync pointer can identify
/// a previously downloaded search text. A web placeholder has no blob.
package enum LibrarySearchPlaceholder: Sendable {
    case pointer(ContentFileIdentity)
    case noSeparateText
}

/// How Search Library reaches a book's files, in a data directory that may
/// be in a cloud folder (FR02): whether an item is only in the cloud, and a
/// read that never downloads one. A search and the background preparation
/// ask nothing else of a book's files, and the search engine names only
/// this protocol. The app's `MaintenanceFileAccess` answers it as it does
/// for the maintenance passes; a test passes one that pretends some items
/// are dataless, since only a sync service makes dataless files.
package protocol LibrarySearchFileAccess: Sendable {
    /// A placeholder known locally, or nil for a book without text.
    func placeholder(of book: LibrarySearchBook) -> LibrarySearchPlaceholder?

    /// Whether the item at `url` is in the cloud: dataless itself, or behind
    /// a dataless folder, so that looking at it would download something.
    func isInCloud(_ url: URL) -> Bool

    /// Runs `body`, which reads the item at `url`, with dataless files left
    /// in the cloud, and returns what it returns: a read of a dataless file
    /// fails at once, with an error `DatalessFiles.isDownloadRefusal`
    /// recognizes, instead of downloading it.
    func read<Value>(_ url: URL, _ body: () throws -> Value) throws -> Value
}

extension LibrarySearchFileAccess {
    /// Access without a sync folder never reads a placeholder.
    package func placeholder(of book: LibrarySearchBook) -> LibrarySearchPlaceholder? { nil }
}

// MARK: - The App's Access

/// The access a search and a preparation use when they are given none: the
/// app's, which each app installs once, at launch, before anything can
/// search (`install(_:)`).
package enum LibrarySearchFiles {
    /// The installed access, under its lock, since searches read it from
    /// their own threads; nil until the app installs one.
    private static let installed = OSAllocatedUnfairLock<(any LibrarySearchFileAccess)?>(initialState: nil)

    /// The app's access. Before the app installs one (a mistake in the
    /// app's launch, or a test bundle without the app), the access reaches
    /// no file (`NoFileAccess`): every book counts as in the cloud, as the
    /// search then says, and the debug log says why. Nothing stops the
    /// process, and nothing reads a cloud library's files in a way that
    /// could download them.
    package static var live: any LibrarySearchFileAccess {
        if let access = installed.withLock({ $0 }) {
            return access
        }
        DiagnosticLog.event(.storage, "LIBRARY_SEARCH_FILE_ACCESS: none installed, so every book counts as in the cloud")
        return NoFileAccess()
    }

    /// Installs `access`, the app's `MaintenanceFileAccess.live`, as the
    /// access every search and preparation uses unless given another.
    package static func install(_ access: any LibrarySearchFileAccess) {
        installed.withLock { $0 = access }
    }
}

// MARK: - Before the App Installs Its Access

/// The access before the app installs its own: it reaches no file. Every
/// item counts as in the cloud, and every read is refused before `body`
/// runs, with the error a read of a dataless file fails with (`EDEADLK`,
/// with the item's path, as `MaintenanceFileAccess.refusal(of:)` makes
/// it), which `DatalessFiles.isDownloadRefusal` recognizes. Not private, so
/// that a test can search with it.
package struct NoFileAccess: LibrarySearchFileAccess {
    package func isInCloud(_ url: URL) -> Bool {
        true
    }

    package func read<Value>(_ url: URL, _ body: () throws -> Value) throws -> Value {
        throw POSIXError(.EDEADLK, userInfo: [NSFilePathErrorKey: url.path])
    }
}
