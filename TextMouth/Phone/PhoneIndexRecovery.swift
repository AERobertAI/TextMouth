import Foundation

/// The iPhone keeps a successful result on the sheet until the listener
/// closes it. Everything about the index itself belongs to the shared
/// library model, including the reason for a failed attempt.
@MainActor
struct PhoneIndexRecovery {
    /// The only two actions that can end recovery.
    enum Choice { case tryAgain, rebuild }

    /// A successful result, readable with braille even after sync starts.
    private(set) var result: LibraryIndexRecoveryOutcome?
    /// Even two identical failures should move focus back to Last attempt.
    private(set) var attempt = 0

    /// The model asks for the sheet at launch and from Recovery Options.
    func isPresented(in library: LibraryViewModel) -> Bool {
        library.showIndexRecoveryOptions || result != nil
    }

    /// Continue Reading, Escape, swipe down and Close all leave the index,
    /// the temporary library and the sync alone.
    mutating func dismiss(in library: LibraryViewModel) {
        library.showIndexRecoveryOptions = false
        result = nil
        attempt = 0
    }

    /// Try the chosen action once. A successful retry or rebuild leaves
    /// the full library in place before the first reading sync is requested.
    /// An automatic moment never confirms removals held for Sync Now.
    mutating func choose(
        _ choice: Choice,
        in library: LibraryViewModel,
        resume: @MainActor (SyncReason) -> Void = { PhoneIndexRecovery.resumeSync($0, using: .shared) }
    ) {
        guard library.showIndexRecoveryOptions, library.indexRecovery != nil else { return }
        let outcome = choice == .tryAgain ? library.retryLibraryIndex() : library.rebuildLibraryIndex()
        switch outcome {
        case .stillUnreadable, .rebuildFailed:
            attempt += 1
        case .restored, .rebuilt, .savedProvisionalLibrary:
            result = outcome
            resume(.active)
        case .notRecovering:
            break
        }
    }

    /// Read changes waiting in the folder. Also reconsider keys fetched
    /// before recovery interrupted an apply, even with no new files.
    static func resumeSync(_ reason: SyncReason, using center: SyncCenter) {
        guard center.status.isOn else { return }
        center.applyAtNextSync()
        center.moment(reason)
    }
}
