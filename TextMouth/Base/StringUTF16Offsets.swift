import Foundation

/// TextMouth persists and exchanges text positions as UTF-16 offsets. This is
/// the coordinate system used by NSRange, NSRegularExpression, AppKit, and
/// AVSpeechSynthesizer callbacks. Central helpers prevent accidental mixing
/// with Swift's grapheme-cluster `String.count` and `offsetBy:` APIs.
extension String {
    package var utf16Length: Int { utf16.count }

    package func index(atUTF16Offset offset: Int) -> String.Index {
        let clamped = max(0, min(offset, utf16.count))
        var utf16Index = utf16.index(utf16.startIndex, offsetBy: clamped)
        while let index = String.Index(utf16Index, within: self) {
            return index
        }
        repeat {
            utf16.formIndex(before: &utf16Index)
        } while String.Index(utf16Index, within: self) == nil
        return String.Index(utf16Index, within: self) ?? startIndex
    }

    package func utf16Offset(of index: String.Index) -> Int {
        index.utf16Offset(in: self)
    }

    /// Snap a UTF-16 offset backward to the beginning of its current word.
    /// Out-of-range offsets are clamped so navigation never creates an invalid index.
    /// The reader's snap (`ReaderViewModel.snappedWordStart(in:at:)`) and a
    /// page's first word (`PageBreak`) both ask it, so it lives below both (FR76).
    package func snappedWordStart(at offset: Int) -> Int {
        guard !isEmpty else { return 0 }
        let clampedOffset = min(max(0, offset), utf16Length)
        guard clampedOffset > 0, clampedOffset < utf16Length else { return clampedOffset }

        var wordStart = index(atUTF16Offset: clampedOffset)
        while wordStart > startIndex && !self[index(before: wordStart)].isWhitespace {
            wordStart = index(before: wordStart)
        }
        return utf16Offset(of: wordStart)
    }
}
