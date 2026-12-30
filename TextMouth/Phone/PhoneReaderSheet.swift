import Foundation

/// A sheet over the reader: the panels the reader opens, each over the reader
/// and each returning focus to the control that opened it. The reader's
/// screen presents one at a time, by this value; the panels' slice makes each.
enum PhoneReaderSheet: String, Identifiable, CaseIterable, Sendable {
    case bookmarks
    case headings
    case search
    case goTo
    case sleepTimer
    case bookInfo
    case export
    case navigationUnit

    /// The sheet itself, for SwiftUI's `sheet(item:)`.
    var id: String { rawValue }

    /// What a sheet does at a key that opens a sheet over the reader (FU89).
    enum KeyAnswer: Equatable, Sendable {
        /// It closes, as at its own key on the Mac.
        case closes
        /// It gives its place to the sheet the key is for.
        case givesWay
        /// It stays, and nothing opens.
        case stays
    }

    /// Whether closing the sheet by a key would lose what was done in it:
    /// details typed over Book Settings, not yet saved, or an export under way.
    var holdsWork: Bool { self == .bookInfo || self == .export }

    /// Whether the sheet lists places of the book it was opened over, and so closes as the next book takes the screen: a
    /// place chosen in it would be gone to in that one. The sleep timer goes on with the next book, and Book Settings and
    /// Export finish with the book they were opened for.
    var closesWithItsBook: Bool {
        switch self {
        case .bookmarks, .headings, .search, .goTo: return true
        case .sleepTimer, .bookInfo, .export, .navigationUnit: return false
        }
    }

    /// What this sheet, in front, does at the key for `asked`.
    func answer(toKeyFor asked: PhoneReaderSheet) -> KeyAnswer {
        if holdsWork { return .stays }
        return asked == self ? .closes : .givesWay
    }
}
