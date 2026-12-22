import Foundation
import ZIPFoundation

// MARK: - An Entry by Its Name

/// An entry of a ZIP archive, by the name TextMouth reads for it (B188).
///
/// ZIPFoundation's `Entry.path` reads a name in DOS code page 437 unless the
/// entry is marked as UTF-8. The Mac's `zip` and `ditto` write UTF-8 without
/// marking it, so "café.xhtml" came out as "caf├⌐.xhtml", and a sound book was
/// refused for lacking a file it holds. Every reader therefore lists an
/// archive with `Archive.entries`, or looks its files up in an
/// `IndexedArchive`, and gets this, whose `path` is the right one.
package struct ArchiveEntry {
    /// ZIPFoundation's entry, which its archive extracts.
    package let entry: Entry
    /// The entry's path inside the archive (`ZipCentralDirectory.name(from:isMarkedUTF8:extra:)`).
    package let path: String

    /// The path as ZIPFoundation reads it, and as TextMouth did before B188.
    /// It differs from `path` only where that was wrong. A checksum that holds
    /// names is made with this one, so that the books in a library keep theirs.
    package var formerPath: String { entry.path }

    /// Whether this is a file, a folder, or a symbolic link.
    package var type: Entry.EntryType { entry.type }
    /// The CRC-32 the archive stores for the entry's bytes.
    package var checksum: CRC32 { entry.checksum }
    /// How many bytes the entry takes in the archive.
    package var compressedSize: UInt64 { entry.compressedSize }
    /// How many bytes the archive records for the entry once unpacked.
    package var uncompressedSize: UInt64 { entry.uncompressedSize }
    /// Whether the entry's bytes are compressed.
    package var isCompressed: Bool { entry.isCompressed }

    /// ZIPFoundation's `entry`, by the name `path`.
    package init(_ entry: Entry, path: String) {
        self.entry = entry
        self.path = path
    }
}

extension Archive {
    /// The archive's entries by their names, in the order, and as far, as
    /// ZIPFoundation lists them (`for entry in archive`). Each is read when
    /// it is asked for, so a reader that stops at a limit reads no further.
    /// The names come from one reading of the directory, whose records
    /// ZIPFoundation goes through in the same order.
    package var entries: some Sequence<ArchiveEntry> {
        let names = ZipCentralDirectory.names(in: self)
        return enumerated().lazy.map { index, entry in
            ArchiveEntry(entry, path: names.indices.contains(index) ? names[index] : entry.path)
        }
    }
}
