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
    case voice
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
    /// Book Info's edits, not yet saved, or an export under way.
    var holdsWork: Bool { self == .bookInfo || self == .export }

    /// What this sheet, in front, does at the key for `asked`.
    func answer(toKeyFor asked: PhoneReaderSheet) -> KeyAnswer {
        if holdsWork { return .stays }
        return asked == self ? .closes : .givesWay
    }
}
