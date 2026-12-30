import Darwin
import Foundation

/// Safe handling of dataless files: cloud files whose content is only in the
/// cloud, which any read downloads first, waiting on the network (Apple
/// TN3150, "Getting ready for dataless files").
package enum DatalessFiles {
    /// Whether the item at `url` is dataless: one lstat(2), which reads no
    /// content. It can still wait while a dataless parent folder is listed,
    /// so call it off the main thread. False when nothing is there.
    package static func isDataless(_ url: URL) -> Bool {
        var status = stat()
        let examined = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return lstat(path, &status) == 0
        }
        return examined && isDataless(status)
    }

    /// Reuse a file stamp's own lookup when checking a whole folder.
    static func isDataless(_ status: stat) -> Bool {
        status.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Runs `body` on this thread with dataless files left in the cloud: a
    /// read of one fails at once with `EDEADLK` (see `isDownloadRefusal(_:)`)
    /// instead of downloading it. Restores the thread's previous policy
    /// afterwards. For scans and checks that must never download; never wrap
    /// the read of a book the user is opening, which downloads it first.
    package static func withoutDownloading<T>(_ body: () throws -> T) rethrows -> T {
        let previous = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        let changed = setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_THREAD,
            IOPOL_MATERIALIZE_DATALESS_FILES_OFF
        ) == 0
        defer {
            if changed {
                _ = setiopolicy_np(
                    IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
                    IOPOL_SCOPE_THREAD,
                    previous >= 0 ? previous : IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT
                )
            }
        }
        return try body()
    }

    /// Whether `error`, or an error it wraps, is the refusal to read a
    /// dataless file inside `withoutDownloading(_:)` (`EDEADLK`).
    package static func isDownloadRefusal(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EDEADLK) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isDownloadRefusal(underlying)
        }
        return false
    }
}
