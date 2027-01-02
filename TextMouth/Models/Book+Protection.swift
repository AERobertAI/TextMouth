import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Book Protected by a Password (FR41)

/// One selection and one action, even if the selection changes under the
/// sheet. The library checks the actual file off the main thread before
/// showing any fields. A native password must first be removed as usual.
struct BookPasswordRequest: Identifiable {
    let book: Book
    let changing: Bool
    var id: UUID { book.id }
    var button: String { changing ? ProtectionWording.change : ProtectionWording.protect }
    var title: String { RemovalText.withEllipsis(button) }

    /// Making a menu must never fetch the book. Keep the command for
    /// audiobooks and cloud-only books so it can explain the restriction.
    init?(_ book: Book) {
        let scheme = book.format.isAudio ? nil : ProtectionDetector.keptScheme(ofFileAt: book.bookFileURL)
        guard scheme == nil || scheme == .sealed else { return nil }
        self.book = book
        changing = scheme == .sealed
    }
}

extension Book {
    /// The current row already names the wrapper. Unlike the wider
    /// display check this excludes native locks and an earlier edition
    /// still waiting for a replacement. Neither check opens a file.
    var isKnownWrapper: Bool {
        format == .comic && ProtectionDetector.keptScheme(ofFileAt: bookFileURL) == .sealed
    }

    /// A wrapper is a locked archive to an older app. Use the original
    /// reading format here for reader versions and for spoken information.
    var originalReadingFormat: BookFormat {
        guard isKnownWrapper else { return format }
        return SealedFile.libraryFormat(of: bookFileURL)
            ?? BookFormat.format(forExtension: bookFileURL.pathExtension.lowercased()) ?? format
    }

    /// A queued diagnostic may outlive its reader. Use the detector's
    /// existing answer without fetching a cloud file just for the log.
    /// Nothing of a temporary book's words or files goes there (FR131).
    var privateForLogs: Bool {
        !belongsToSharedLibrary || isProtectedForDisplay || (!format.isAudio && UnlockedSources.isUnlocked(bookFileURL))
    }

    /// Cloud progress can precede the first look at the file. Use an ID
    /// for a text book until its format can be checked.
    var cloudLogName: String { opaqueLogTag ?? (format.isAudio ? title : id.logTag) }

    /// Limit parser details and persistence failures to the affected
    /// book's ID, keeping their full explanation available to the UI.
    func withBookLogging<Value>(_ body: () throws -> Value) rethrows -> Value {
        guard privateForLogs else { return try body() }
        return try DiagnosticLog.$protectedBookID.withValue(id, operation: body)
    }

    /// `withBookLogging(_:)` for work that waits, in the caller's isolation.
    nonisolated(nonsending) func withAsyncBookLogging<Value>(
        _ body: nonisolated(nonsending) () async throws -> Value
    ) async rethrows -> Value {
        guard privateForLogs else { return try await body() }
        return try await DiagnosticLog.$protectedBookID.withValue(id, operation: body)
    }

    /// The password scheme protecting the book's own file, or nil. Found by
    /// looking at the file, not recorded: a record keeps no secret and no
    /// marker, so an older TextMouth reads every book as before.
    var protectionScheme: ProtectionScheme? {
        // An audiobook is never protected here: its tracks are not a file a
        // password locks, and a protected audiobook is not supported yet.
        guard !format.isAudio else { return nil }
        return ProtectionDetector.scheme(ofFileAt: bookFileURL, format: format, bookID: id)
    }

    /// Whether the book's file has a password. While it does, TextMouth
    /// keeps no plain copy of its text on disk: no text cache, no index of
    /// its headings, no search text, and no words around a saved place. A
    /// book unlocked for now always has one, whatever its file looks like
    /// meanwhile (`ProtectionDetector.isProtected(fileAt:format:)`).
    var isPasswordProtected: Bool {
        !format.isAudio && ProtectionDetector.isProtected(fileAt: bookFileURL, format: format, bookID: id)
    }

    /// `isPasswordProtected` for a list: from the answer already kept for the
    /// book's file, never by looking at the file, so a list never waits on
    /// one. Books not looked at yet read as books without a password until
    /// the library's background look (`LibraryViewModel.lookForProtectedBooks()`)
    /// has made its pass and refreshed the list.
    var isProtectedForDisplay: Bool {
        guard !format.isAudio else { return false }
        let source = bookFileURL
        if ProtectionDetector.keptScheme(ofFileAt: source) != nil { return true }
        // A queued save or sync can still hold the former plain row.
        // Consult only the in-memory answer for the replacement name.
        let name = SealedFile.libraryName(for: id, format: format)
        let wrapped = source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
        return ProtectionDetector.keptScheme(ofFileAt: wrapped) == .sealed
    }

    /// Whether a list should show the book as locked, by the same kept answer.
    var isLockedForDisplay: Bool {
        isProtectedForDisplay && !UnlockedSources.isUnlocked(bookFileURL)
    }

    /// Whether the book is protected and not unlocked for now. Every
    /// background pass skips such a book (the launch re-reads, cache
    /// rebuilds, metadata refreshes, Redo Text Extraction, and search
    /// indexing), without a prompt, an error line, or a retry.
    var isLocked: Bool {
        isPasswordProtected && !UnlockedSources.isUnlocked(bookFileURL)
    }
}
