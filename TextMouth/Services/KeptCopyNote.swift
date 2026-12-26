import Foundation
import TextMouthBase

/// What a kept copy of one of the book's own files was (FU104). The copy's name holds only a digest, by which a second
/// attempt finds the same copy again, so its old name is noted as it is made.
///
/// The note is an extended attribute of the copy itself. So it is there as soon as the copy is, goes along wherever the
/// file is copied or moved, as when Replace Existing hands the copies on, and is deleted with it. A copy that TextMouth
/// 0.6.12 or earlier made has none, nor has one on a drive that keeps no such attributes: nothing knows its old name then.
struct KeptCopyNote: Codable, Equatable, Sendable {
    /// Where the file lay in the book's package, such as "alice.epub" or "Tapes/1.mp3".
    var path: String
    /// The version of the book the file belonged to, by its manifest's name. The tracks that one change took from an
    /// audiobook share it.
    var version: String

    /// The attribute's name.
    private static let attribute = "com.textmouth.keptCopy" // l10n: no (an extended attribute's name)
    /// The most bytes a note is read from, far more than a path and a version need.
    private static let largest = 16_384

    init(path: String, version: String) {
        self.path = path
        self.version = version
    }

    /// The note on the file at `url`, not on what a link there leads to; nil where there is none that can be read.
    init?(on url: URL) {
        var data = Data(count: Self.largest)
        let count = data.withUnsafeMutableBytes { getxattr(url.path, Self.attribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        guard count > 0, let note = try? JSONDecoder().decode(Self.self, from: data.prefix(count)) else { return nil }
        self = note
    }

    /// Puts this note on the copy at `url`. Where it can't be, only the old name is lost, never the copy.
    func write(on url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        // The copy of a locked or read-only file is so too, and would take no note (B340).
        SavedFile.unlock(url)
        _ = data.withUnsafeBytes { setxattr(url.path, Self.attribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
    }
}
