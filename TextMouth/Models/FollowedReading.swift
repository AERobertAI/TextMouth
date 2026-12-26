import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Reading the Settings Choose

/// How a kind of book is read, where switches in Settings choose it for the
/// whole library: a spreadsheet's rows with their columns' names
/// (`TableReading`, FR58), and a document's text with its margins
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
    /// Whether `book`'s text is read this way already. Reads its record where
    /// its row says nothing, so not on the main thread.
    func isReading(of book: Book) -> Bool
    /// Records this reading in `book`, one that nothing has read here yet.
    func record(in book: inout Book)
    /// The re-read that gives `book` this reading.
    func choice(for book: Book) -> TextRereadChoice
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
    /// What the switches said as the library last began to follow them.
    var reading: Reading
    /// The books still to be read again for it: each one when a pass begins,
    /// and afterwards those that couldn't be read, such as one only in the
    /// cloud, which the next launch tries again. One whose file is damaged or
    /// gone leaves after that launch.
    var waiting: [UUID] = []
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
                return ReadingProgress(
                    reading: read(kept[readingKey]),
                    waiting: (kept["waiting"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
                )
            },
            write: { progress, store, key in
                store.set([readingKey: write(progress.reading), "waiting": progress.waiting.map(\.uuidString)] as [String: Any], forKey: key)
            }
        )
    }
}
