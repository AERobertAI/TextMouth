import Foundation
import TextMouthBase

// MARK: - The Identity of content.md

/// What stat(2) says about a book's content.md that any change to the file
/// changes: its size, its modification time, its inode number, and when its
/// status last changed. The status-change time (ctime) moves with every
/// write to the file and every change to its metadata, and, unlike the
/// modification time, which `touch -r` can put back, no program can set it.
/// A content.md whose identity is unchanged is the very file a cached
/// reading text was read from, even after an edit that kept its size and
/// date, which the text cache's own fingerprints take on trust (TODO T07).
package struct ContentFileIdentity: Codable, Hashable, Sendable {
    /// The file's size in bytes.
    package var byteCount: Int64
    /// When its content last changed, in nanoseconds since 1970.
    package var modificationTimeNanoseconds: Int64
    /// When its content or metadata last changed, in nanoseconds since 1970.
    package var statusChangeTimeNanoseconds: Int64
    /// Its inode number, which a file put in its place by a rename, a copy,
    /// or a download does not share.
    package var inode: UInt64

    package init(byteCount: Int64, modificationTimeNanoseconds: Int64, statusChangeTimeNanoseconds: Int64, inode: UInt64) {
        self.byteCount = byteCount
        self.modificationTimeNanoseconds = modificationTimeNanoseconds
        self.statusChangeTimeNanoseconds = statusChangeTimeNanoseconds
        self.inode = inode
    }

    /// The identity of the regular file at `url`, following symbolic links
    /// as reading it does. Nil when nothing is there, when it is not a
    /// regular file, or when it cannot be examined.
    package init?(of url: URL) {
        var status = stat()
        let examined = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return stat(path, &status) == 0
        }
        guard examined, status.st_mode & S_IFMT == S_IFREG else { return nil }
        self.init(
            byteCount: Int64(status.st_size),
            modificationTimeNanoseconds: FileStamp.nanoseconds(since1970: status.st_mtimespec),
            statusChangeTimeNanoseconds: FileStamp.nanoseconds(since1970: status.st_ctimespec),
            inode: UInt64(status.st_ino)
        )
    }
}
