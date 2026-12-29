import Foundation

// MARK: - A Book's Own Settings

extension Book {
    /// Nil while following Settings. None is an override of zero seconds.
    var ownHeadingPause: Double? {
        localHeadingPause.flatMap { $0 >= 0 ? SettingsPolicy.validatedHeadingPause($0) : nil }
    }

    /// Whether the book keeps a setting of its own in place of the global
    /// one: a voice, speed, or pitch (`hasLocalVoiceSettings`), headings it
    /// skips, what happens at its end, the unit of a skip forward or back,
    /// or a page of its formatted text at a time (gone back to a chapter, it
    /// shows as every book does). A feed item's package that holds one is
    /// kept once its file goes (`FeedItemPackage.holdsListenerState`), and
    /// Delete Download and the library's Remove name it as its "own settings"
    /// (`FeedWording.KeptParts`): one rule for both (REV13 feeds 11).
    var hasOwnSettings: Bool {
        hasLocalVoiceSettings
            || ownHeadingPause != nil
            || !(skippedHeadingIDs ?? []).isEmpty
            || localEndOfBookBehavior != nil
            || localSkipForwardUnit != nil
            || localSkipBackwardUnit != nil
            || ![nil, FormattedTextScope.chapter.rawValue].contains(formattedTextScope)
    }
}
