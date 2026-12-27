import AVFoundation
import Foundation

// MARK: - A Feed's, a Folder's, or the Reading List's Own Settings (FR23)

/// How a reader takes the voice, speed, and pitch that a place around its
/// book has of its own.
///
/// What the reader plays at is the book's own setting, else the nearest
/// place's (`playbackLayers`), else the global one, each of the three by
/// itself. What the listener changes is kept in the nearest place whose
/// settings are switched on, so the next book there follows it, unless this
/// book already keeps a setting of its own; then, as with no such place, it
/// is kept in the book. VoiceOver says which (`BookPlayback`).
extension ReaderViewModel {

    // MARK: What Counts

    /// Takes the places whose own settings count for this book, out of
    /// `places`, and applies what that changes: as the reader opens, and
    /// whenever such a place's settings change (from its sheet, another
    /// reader, or a sync), the book moves, or it is read from the Reading
    /// List or no longer. Nothing is said: whoever changed them hears it
    /// where they did.
    func followPlaybackPlaces(_ places: PlaybackPlaces) {
        guard !hasClosed else { return }
        var layers = places.layers(around: book, fromReadingList: isOpenedFromReadingList)
        if !places.hasFolder(of: book) {
            // The library tells of a folder's new name before this copy of
            // the book has the new path, which asks again
            // (`applyLibraryUpdate(_:)`). What the folder gave counts until
            // then: the global settings, put in for that moment, could stop
            // a recording for as long as a new pitch takes to join it.
            layers += playbackLayers.filter { $0.place != .readingList }
        }
        guard layers != playbackLayers else { return }
        playbackLayers = layers
        applySpeechSettingsOfTheBook()
    }

    /// Takes them again as they are now, after this book moved, or began or
    /// stopped being read from the Reading List.
    func followPlaybackPlaces() {
        followPlaybackPlaces(libraryViewModel.playbackScopes.places)
    }

    /// The place whose own speed the book plays at; nil while the speed is
    /// the book's own or the global one.
    var speedPlace: PlaybackLayer? {
        book.localVoiceSettings.speed == nil ? playbackLayers.nearest(\.speed)?.layer : nil
    }

    /// Lets go of the voice, speed, and pitch this reader's copy of the book
    /// keeps, and plays at what counts then: also after the library took them
    /// from the book itself, and saved that.
    func dropOwnPlayback() {
        book.clearLocalVoiceSettings()
        applySpeechSettingsOfTheBook()
    }
}
