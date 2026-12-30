import Foundation

// MARK: - File Identity

/// The device and inode of a file. Two hard links to the same file share
/// its identity. A symbolic link has an identity of its own (`itemAt:`)
/// and leads to a file with another (`of:`).
/// A file must not be removed while another record still reads it, or
/// when it is the copy that replaces it.
package struct FileIdentity: Codable, Hashable, Sendable {
    /// The device holding the file.
    let device: UInt64
    /// The file's inode number on that device.
    let inode: UInt64

    /// The identity of a file or directory, following symbolic links.
    package init?(of url: URL) {
        guard let status = Self.status(of: url) else { return nil }
        self.init(status)
    }

    /// The item at this name, even a dangling link. Quarantine compares
    /// hard links to the index itself without opening it or following it.
    package init?(itemAt url: URL) {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        self.init(status)
    }

    /// The file and volume numbers from the same lookup as a caller's
    /// other checks, including an export's `fstat` of an open file.
    package init(_ status: stat) {
        device = UInt64(truncatingIfNeeded: status.st_dev)
        inode = UInt64(status.st_ino)
    }

    /// Ask once for the file's size, date and identity. Separate lookups
    /// could describe two files if a download replaces one between them.
    fileprivate static func status(of url: URL) -> stat? {
        var status = stat()
        let examined = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return stat(path, &status) == 0
        }
        return examined ? status : nil
    }

    /// Whether this file, seen now, is the one `noted` in a file that may
    /// have outlasted a restart. Only the inode is compared there: a volume
    /// gets its device number as it is mounted, so the very same file can
    /// have another after a restart, or once its disk is attached again.
    /// Within one launch `==` is the comparison to use.
    package func isSameFile(asNoted noted: FileIdentity) -> Bool {
        inode == noted.inode
    }
}

/// What an import read before it may remove a file (B265). A replacement
/// can have exactly the same size and date. Keep its identity here, on
/// this device alone, out of the stamps saved with books and their caches.
package struct OriginalFileStamp: Codable, Equatable, Sendable {
    /// Which file the import read.
    package let identity: FileIdentity
    /// Its size and modification time at that moment.
    package let stamp: FileStamp
    /// A write can restore the modification time. Keep the status-change
    /// time for the current import only, out of saved conversion journals.
    private var statusChange: Int64?
    /// Only meaningful at the first read. Never persist a device's download state.
    package internal(set) var wasDataless = false
    private enum CodingKeys: String, CodingKey { case identity, stamp }

    /// A saved stamp still compares equal to the one it was made from.
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.stamp == rhs.stamp
    }

    /// A regular file only. An import never removes a folder.
    package init?(of url: URL) {
        guard let status = FileIdentity.status(of: url), status.st_mode & S_IFMT == S_IFREG else { return nil }
        identity = FileIdentity(status)
        wasDataless = DatalessFiles.isDataless(status)
        statusChange = FileStamp.nanoseconds(since1970: status.st_ctimespec)
        stamp = FileStamp(
            byteCount: Int64(status.st_size),
            modificationTimeNanoseconds: FileStamp.nanoseconds(since1970: status.st_mtimespec)
        )
    }

    /// What `read` read from the file at `url`, with the file's stamp from
    /// before that, to tell later whether it changed.
    ///
    /// The first read of a file only in the cloud brings it here. It then
    /// has another date, and perhaps another size, than it reported before,
    /// so such a file is measured after `read`.
    /// The same stat follows links and checks download state. Tests can
    /// also mark a local file as a placeholder with `isDataless`.
    package static func taken<Value>(
        of url: URL, isDataless: (URL) -> Bool = { _ in false }, reading read: () throws -> Value
    ) rethrows -> (value: Value, stamp: OriginalFileStamp?) {
        let file = OriginalFileStamp(of: url)
        let before = file?.wasDataless == true || isDataless(url) ? nil : file
        let value = try read()
        return (value, before ?? OriginalFileStamp(of: url))
    }

    /// The same file, allowing the usual rounding of its modification
    /// time. Unlocking a file or moving it back should still allow a retry.
    package func matches(_ other: OriginalFileStamp) -> Bool {
        identity == other.identity && stamp.byteCount == other.stamp.byteCount
            && stamp.hasSameModificationTime(as: other.stamp)
    }

    /// A refused package can be the only copy of the old words. Discard
    /// it only if even the archive's status is unchanged since extraction.
    package func stillHoldsArchive(_ other: OriginalFileStamp) -> Bool {
        self == other && statusChange != nil && statusChange == other.statusChange
    }

    /// Whether this file, seen now, is the one `noted` in a file that may
    /// have outlasted a restart (`FileIdentity.isSameFile(asNoted:)`): the
    /// same inode, with its size and its time to the nanosecond.
    package func isSameFile(asNoted noted: OriginalFileStamp) -> Bool {
        identity.isSameFile(asNoted: noted.identity) && stamp == noted.stamp
    }
}

/// What stat(2) reports about a regular file without reading it (or, for an
/// RTFD folder, about the files inside it): its size and when its content
/// last changed. A file whose stamp is unchanged is
/// taken to hold the same bytes; only a stamp that differs, or a check that
/// fails for another reason, leads to reading the file for its digest.
/// Stamps keep the time to the nanosecond, but compare it to the
/// microsecond (`hasSameModificationTime(as:)`).
package struct FileStamp: Codable, Hashable, Sendable {
    /// The file's size in bytes.
    package var byteCount: Int64
    /// When the file's content last changed, in nanoseconds since 1970. An
    /// integer keeps every digit through JSON, where bookInfo.json's ISO 8601
    /// dates would drop the fraction of a second and so never match again.
    package var modificationTimeNanoseconds: Int64

    package init(byteCount: Int64, modificationTimeNanoseconds: Int64) {
        self.byteCount = byteCount
        self.modificationTimeNanoseconds = modificationTimeNanoseconds
    }

    /// Whether `other` has the same modification time as this stamp, to the
    /// microsecond: both times truncated to whole microseconds are equal.
    ///
    /// A sync service can give a file back with its time moved below the
    /// microsecond. Dropbox keeps times as float64 seconds, so a file it
    /// evicts and downloads again comes back up to about 120 ns from the
    /// time it had (board #355); compared to the nanosecond, every such file
    /// looked rewritten and was read for its digest. A move that crosses a
    /// microsecond still reads as a new time, which costs one digest read
    /// and changes nothing else.
    package func hasSameModificationTime(as other: FileStamp) -> Bool {
        Self.wholeMicroseconds(modificationTimeNanoseconds) == Self.wholeMicroseconds(other.modificationTimeNanoseconds)
    }

    /// `nanoseconds` truncated to whole microseconds.
    private static func wholeMicroseconds(_ nanoseconds: Int64) -> Int64 {
        nanoseconds / 1_000
    }

    /// The stamp of the regular file at `url`, following symbolic links as
    /// reading the file does, or of the RTFD folder there (see below). Nil
    /// when nothing is there, when the item is any other folder or anything
    /// else that is not a regular file, or when it cannot be examined.
    ///
    /// An RTFD (Rich Text with Attachments) is a folder that stands for one
    /// document, so its stamp is a folder's: the total size of the regular
    /// files anywhere inside it, and the latest modification time among
    /// them. It passes over exactly what the RTFD's checksum passes over
    /// (`FolderContents.regularFilePaths(in:)`): hidden files and folders
    /// such as a Finder's .DS_Store, and symbolic links, so browsing the
    /// folder never changes its stamp, while changing, adding, or removing a
    /// file of it does (a removed file changes the total size; an added or
    /// rewritten one the time or the size). An RTFD with no regular file in
    /// it has no stamp. A regular file is measured exactly as ever.
    package init?(of url: URL) {
        guard let stamp = FolderContents.isRTFDFolder(url)
                ? Self.stamp(ofFolder: url)
                : Self.stamp(ofRegularFile: url) else { return nil }
        self = stamp
    }

    /// The stamp of the regular file at `url` from stat(2), following
    /// symbolic links; nil for anything else.
    private static func stamp(ofRegularFile url: URL) -> FileStamp? {
        OriginalFileStamp(of: url)?.stamp
    }

    /// The stamp of the RTFD folder at `folder`: the sum of the sizes and
    /// the latest modification time of the files its checksum reads. A file
    /// that vanishes while the folder is measured is left out, as it is
    /// absent next time; nil when a folder inside can't be listed or no file
    /// is left to measure. The sum saturates rather than overflowing.
    private static func stamp(ofFolder folder: URL) -> FileStamp? {
        guard let paths = try? FolderContents.allRegularFilePaths(in: folder) else { return nil }
        let stamps = paths.compactMap {
            stamp(ofRegularFile: folder.appendingPathComponent($0))
        }
        guard !stamps.isEmpty else { return nil }
        let total = stamps.reduce(Int64(0)) { sum, stamp in
            let (added, overflowed) = sum.addingReportingOverflow(stamp.byteCount)
            return overflowed ? .max : added
        }
        return FileStamp(
            byteCount: total,
            modificationTimeNanoseconds: stamps.map(\.modificationTimeNanoseconds).max() ?? 0
        )
    }

    /// `time` in nanoseconds since 1970. A time outside what `Int64` can
    /// count (before 1678 or after 2262), which no real file has, is held at
    /// the nearest limit instead of trapping on overflow. Every file time a
    /// stamp or an identity keeps (`ContentFileIdentity`) is converted here.
    package static func nanoseconds(since1970 time: timespec) -> Int64 {
        let seconds = Int64(time.tv_sec)
        let (scaled, overflowed) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !overflowed else { return seconds < 0 ? .min : .max }
        let (total, overflowedSum) = scaled.addingReportingOverflow(Int64(time.tv_nsec))
        return overflowedSum ? .max : total
    }
}
