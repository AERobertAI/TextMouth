import Foundation
import TextMouthBase

/// One pair of skips. Both pairs use the Mac's units.
struct PhoneSkipPair: Equatable, Sendable {
    var forward: SkipUnit
    var backward: SkipUnit

    /// The step for a button, an adjustment of Play, or a media command.
    func unit(forward movesForward: Bool) -> SkipUnit {
        movesForward ? forward : backward
    }

    /// Name both moves in the order of the buttons, also for Play's hint.
    var moves: String {
        SentenceWording.commaJoined([
            PhoneReaderVocabulary.skipBackward(by: backward),
            PhoneReaderVocabulary.skipForward(by: forward)
        ])
    }

    /// Preserve the short value when the directions agree.
    var value: String { forward == backward ? forward.title : moves }
}
