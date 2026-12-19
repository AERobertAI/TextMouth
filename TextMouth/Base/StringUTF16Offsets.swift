import Foundation

/// TextMouth persists and exchanges text positions as UTF-16 offsets. This is
/// the coordinate system used by NSRange, NSRegularExpression, AppKit, and
/// AVSpeechSynthesizer callbacks. Central helpers prevent accidental mixing
/// with Swift's grapheme-cluster `String.count` and `offsetBy:` APIs.
extension String {
    package var utf16Length: Int { utf16.count }

    package func index(atUTF16Offset offset: Int) -> String.Index {
        characterStart(at: utf16.index(utf16.startIndex, offsetBy: max(0, min(offset, utf16.count))))
    }

    /// The start of the Character that holds `place`, the start of a UTF-16
    /// unit that may lie inside one.
    package func characterStart(at place: String.Index) -> String.Index {
        var start = place
        // The text's start is always a Character's, so this ends.
        while true {
            if let character = String.Index(start, within: self) { return character }
            utf16.formIndex(before: &start)
        }
    }

    package func utf16Offset(of index: String.Index) -> Int {
        index.utf16Offset(in: self)
    }

    /// Snap a UTF-16 offset backward to the beginning of its current word
    /// (`wordRange(at:within:)`).
    /// Out-of-range offsets are clamped so navigation never creates an invalid index.
    /// The reader's snap (`ReaderViewModel.snappedWordStart(in:at:)`) and a
    /// page's first word (`PageBreak`) both ask it, so it lives below both (FR76).
    package func snappedWordStart(at offset: Int) -> Int {
        let clampedOffset = min(max(0, offset), utf16Length)
        guard clampedOffset > 0, clampedOffset < utf16Length else { return clampedOffset }
        return utf16Offset(of: wordRange(at: index(atUTF16Offset: clampedOffset)).lowerBound)
    }
}
