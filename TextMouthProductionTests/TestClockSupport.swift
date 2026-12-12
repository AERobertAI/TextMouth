import Foundation

/// A clock that only the test moves, which the code under test reads in
/// place of the system's: the library's cloud and sync commands, the feeds'
/// download progress, and the import progress (`ImportProgress(now:)`).
/// Shared with the iPhone's unit bundle, whose tests of the end of an import
/// that named a talking book's chapters read it too (FMT63, D4).
@MainActor
final class CommandClock {
    /// The time now, as the code under test sees it.
    var now = Date(timeIntervalSince1970: 1_790_000_000)

    /// Moves the time on by `seconds`.
    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}
