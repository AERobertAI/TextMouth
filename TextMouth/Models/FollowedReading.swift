import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Reading the Settings Choose

/// How a kind of book is read, where switches in Settings choose it for the
/// whole library: a spreadsheet's rows with their columns' names
/// (`TableReading`, FR58), the tables of any other book the same way
/// (`BookTableReading`, FR25), and a document's text with its margins
/// (`MarginReading`, DR15, DR16).
///
/// Each book records the reading its text was made with. A book added now is
/// read as the switches say, and changing one has the library's books of that
/// kind read again (`LibraryViewModel.follow(_:in:atLaunch:access:)`).
protocol FollowedReading: Equatable, Sendable {
    /// The switches that choose it.
    static var switches: [StoredPreference<Bool>] { get }
    /// How far this device's library has followed them.
    static var progress: StoredPreference<ReadingProgress<Self>> { get }
    /// What the switches in `preferences` say now.
    static func chosen(in preferences: UserDefaults) -> Self
    /// Whether books of `format` are read this way or that.
    static func concerns(_ format: BookFormat) -> Bool
    /// What a change of the switches did to the library, once all is done;
    /// nil when it did nothing, as in a library without such a book.
    /// - Parameters:
    ///   - changed: How many books now read as the switches say.
    ///   - kept: How many never will: the listener's own edited text, and
    ///     books locked with a password.
    ///   - waiting: How many couldn't be read, and wait for the next launch.
    func outcome(changed: Int, kept: Int, waiting: Int) -> String?
    /// The reading already in the book. May consult the package record, so
    /// ask off the main thread.
    static func present(in book: Book) -> Self
    /// Apply only switches the listener turned since the previous pass.
    /// Another device may have chosen the other switches for this book.
    func applyingChanges(since previous: Self, to reading: Self, of book: Book) -> Self
    /// Records this reading in `book`, one that nothing has read here yet.
    func record(in book: inout Book)
    /// The re-read that gives `book` this reading.
    func choice(for book: Book) -> TextRereadChoice
    /// Whether `book`, which is read another way now, may have anything that
    /// this reading would change; nil when only its file could tell, which
    /// isn't on this device. May look into the file, so ask off the main thread.
    func mayChange(_ book: Book, access: MaintenanceFileAccess) -> Bool?
}

extension FollowedReading {
    /// Every book of the kind is read again, unless a reading can tell better.
    func mayChange(_ book: Book, access: MaintenanceFileAccess) -> Bool? { true }
}

/// How far a device's library has followed the switches of one reading. Kept
/// in the preferences store so a pass that a quit stopped goes on at the next
/// launch; state and not a setting, so config.json never holds it.
///
/// The library is compared with the switches only when one changes, never at
/// every launch: a book's reading travels to the listener's other devices,
/// and two of them with their switches set apart would otherwise read the
/// same books again and again.
struct ReadingProgress<Reading: FollowedReading>: Equatable, Sendable {
    /// A change to a book with several independent choices. A delayed
    /// retry must leave a later choice from another device alone.
    struct Change: Equatable, Sendable {
        let from: Reading
        let to: Reading
    }

    /// What the switches said as the library last began to follow them.
    var reading: Reading
    /// The books still to be read again for it: each one when a pass begins,
    /// and afterwards those that couldn't be read, such as one only in the
    /// cloud, which the next launch tries again. One whose file is damaged or
    /// gone leaves after that launch.
    var waiting: [UUID] = []
    /// Only needed where the device's switches alone can't tell us what
    /// to do. A single on/off switch needs just the waiting list.
    var changes: [UUID: Change] = [:]

    /// Add a book if its reading needs to change. Keep any earlier change
    /// that still waits on this very reading, even over a quit.
    mutating func consider(_ book: Book, since previous: Self) {
        let present = Reading.present(in: book)
        var start = present
        if let pending = previous.changes[book.id], pending.from == present { start = pending.to }
        let target = reading.applyingChanges(since: previous.reading, to: start, of: book)
        guard target != present else { return }
        waiting.append(book.id)
        if Reading.switches.count > 1 { changes[book.id] = Change(from: present, to: target) }
    }
}

extension StoredPreference {
    /// The progress of a reading, kept under `key` as a dictionary: the
    /// reading under `readingKey`, in the form `write` gives it and `read`
    /// takes it from, and the books that wait. What can't be read is the
    /// start, which `read` gives for nil.
    static func readingProgress<Reading: FollowedReading>(
        _ key: String, readingKey: String, read: @escaping @Sendable (Any?) -> Reading, write: @escaping @Sendable (Reading) -> Any
    ) -> Self where Value == ReadingProgress<Reading> {
        Self(
            key: key,
            read: { store, key in
                let kept = store.dictionary(forKey: key) ?? [:]
                var progress = ReadingProgress(
                    reading: read(kept[readingKey]),
                    waiting: (kept["waiting"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
                )
                // The waiting IDs predate per-book changes. A pass saved
                // by an earlier build can still finish with its one value.
                if let changes = kept["changes"] as? [String: [Any]] {
                    for id in progress.waiting {
                        guard let pair = changes[id.uuidString], pair.count == 2,
                              let from = pair.first, let to = pair.last else { continue }
                        progress.changes[id] = .init(from: read(from), to: read(to))
                    }
                }
                return progress
            },
            write: { progress, store, key in
                var kept: [String: Any] = [readingKey: write(progress.reading), "waiting": progress.waiting.map(\.uuidString)]
                if !progress.changes.isEmpty {
                    var changes: [String: [Any]] = [:]
                    for (id, change) in progress.changes {
                        changes[id.uuidString] = [write(change.from), write(change.to)]
                    }
                    kept["changes"] = changes
                }
                store.set(kept, forKey: key)
            }
        )
    }
}
