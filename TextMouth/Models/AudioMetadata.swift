import Foundation
import TextMouthParsers

/// Editable and read-only metadata extracted from audio files (MP3, M4A, M4B, etc.).
/// Mirrors the structure of EPUBMetadata for consistency in the metadata editor.
struct AudioMetadata: Codable {
    // Editable fields
    var title: String
    var artist: String
    var album: String
    var genre: String
    var year: String
    /// The book's series, its number there, and its narrator (FR110, FR114).
    var details: NamedDetails
    /// Optional in an old recording's saved metadata. An empty draft
    /// still lets the listener supply the publication details by hand.
    private var storedPublication: BookPublication?
    var publication: BookPublication {
        get { storedPublication ?? BookPublication() }
        set { storedPublication = newValue }
    }

    // Read-only fields (extracted from file, not user-editable)
    var duration: String
    var fileFormat: String

    init(
        title: String = "",
        artist: String = "",
        album: String = "",
        genre: String = "",
        year: String = "",
        details: NamedDetails = NamedDetails(),
        duration: String = "",
        fileFormat: String = ""
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.year = year
        self.details = details
        self.duration = duration
        self.fileFormat = fileFormat
    }
}
