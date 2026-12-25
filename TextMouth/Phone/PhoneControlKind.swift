import Foundation

/// Each of the reader's own controls, in the spec's VoiceOver order: what the
/// focus rules and the focus registry name a control by. The system's Back
/// button and the title are not the reader's controls: VoiceOver wanders onto
/// them by itself, as a screen arrives.
enum PhoneControlKind: Hashable, Sendable, CaseIterable {
    /// Book content: the text around the place.
    case bookContent
    /// Play, or Pause.
    case play
    /// The unit the moves go by.
    case navigationUnit
    /// Moves back by the unit.
    case skipBackward
    /// Moves forward by the unit.
    case skipForward
    /// The speed.
    case speed
    /// Where Am I?
    case whereAmI
    /// Adds a bookmark at the place.
    case addBookmark
    /// The Bookmarks sheet.
    case bookmarks
    /// The Headings sheet.
    case headings
    /// The Search in Book sheet, under Book Actions (FR54).
    case searchInBook
    /// The Go To sheet.
    case goTo
    /// Return, to the place before the last jump.
    case returnToPlace
    /// The Book Actions menu (FR51), which focus returns to from the sheets
    /// its items open.
    case bookActions
    /// The Sleep Timer sheet.
    case sleepTimer
    /// The Voice & Speed sheet, or Audio Settings for an audiobook.
    case voice
    /// Book Info.
    case bookInfo
    /// The Export sheet.
    case export
    /// Show text as: the button that changes how the book's text is shown
    /// (FR78).
    case showTextAs
    /// Show text by: the button that changes how much of the book's formatted
    /// text shows at once (FR95).
    case showTextBy
    /// Previous in Folder (FR88).
    case previousInFolder
    /// Next in Folder (FR88).
    case nextInFolder
    /// Previous in Reading List (FR88), for a book read from the list.
    case previousInReadingList
    /// Next in Reading List (FR88), for a book read from the list.
    case nextInReadingList
}
