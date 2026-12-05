import Foundation
import TextMouthParsers

/// Says which pictures' words speech leaves out of a chapter, by the
/// Pictures setting (`PictureReading`).
///
/// A picture's words are part of the chapter's reading text whatever the
/// setting says, so every saved place stays where it is. Speech
/// preparation removes the words that are not spoken in the same pass that
/// removes skipped sections (`ChapterSpeechInputs.prepare()`), which maps
/// every offset between the text and what is spoken.
enum PictureLineFilter {
    /// The places, as UTF-16 ranges of a chapter's text, of the words of
    /// `pictures` that `reading` does not speak, in order: none while every
    /// description is read, the computer's alone under the author's-only
    /// choice, and every picture's under "Not at all".
    static func silentRanges(of pictures: [PictureLine], under reading: PictureReading) -> [Range<Int>] {
        guard reading != .all else { return [] }
        return pictures
            .filter { !reading.speaks($0.source) && $0.length > 0 && $0.characterOffset >= 0 }
            .map(\.range)
            .sorted { $0.lowerBound < $1.lowerBound }
    }
}
