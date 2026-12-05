import Foundation
import os

// MARK: - Reaching a Book's Files

/// How Search Library reaches a book's files, in a data directory that may
/// be in a cloud folder (FR02): whether an item is only in the cloud, and a
/// read that never downloads one. A search and the background preparation
/// ask nothing else of a book's files, and the search engine names only
/// this protocol. The app's `MaintenanceFileAccess` answers it as it does
/// for the maintenance passes; a test passes one that pretends some items
/// are dataless, since only a sync service makes dataless files.
protocol LibrarySearchFileAccess: Sendable {
    /// Whether the item at `url` is in the cloud: dataless itself, or behind
    /// a dataless folder, so that looking at it would download something.
    func isInCloud(_ url: URL) -> Bool

    /// Runs `body`, which reads the item at `url`, with dataless files left
    /// in the cloud, and returns what it returns: a read of a dataless file
    /// fails at once, with an error `DatalessFiles.isDownloadRefusal`
    /// recognizes, instead of downloading it.
    func read<Value>(_ url: URL, _ body: () throws -> Value) throws -> Value
}

// MARK: - The App's Access

/// The access a search and a preparation use when they are given none: the
/// app's, which each app installs once, at launch, before anything can
/// search (`install(_:)`).
enum LibrarySearchFiles {
    /// The installed access, under its lock, since searches read it from
    /// their own threads; nil until the app installs one.
    private static let installed = OSAllocatedUnfairLock<(any LibrarySearchFileAccess)?>(initialState: nil)

    /// The app's access. Reading it before the app installed one is a
    /// mistake in the app's launch, which stops the process rather than
    /// guess how a cloud library's files may be read.
    static var live: any LibrarySearchFileAccess {
        guard let access = installed.withLock({ $0 }) else {
            preconditionFailure("Search Library's file access is installed at launch, before anything searches")
        }
        return access
    }

    /// Installs `access`, the app's `MaintenanceFileAccess.live`, as the
    /// access every search and preparation uses unless given another.
    static func install(_ access: any LibrarySearchFileAccess) {
        installed.withLock { $0 = access }
    }
}
