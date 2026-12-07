import Foundation

// MARK: - Files TextMouth Replaces Whole

/// A small file that TextMouth reads whole and replaces whole: here, the one
/// step that replaces it, which needs nothing of the app. The reading, and
/// the keeping of a file that can't be used, are the app's (`extension
/// SavedFile`, in Services/SavedFile+App.swift).
package enum SavedFile {
    // MARK: Replacing in one step

    /// Renames `from` to `to` with rename(2), which replaces whatever is at
    /// `to` in the same step, as `FileManager.moveItem` never does. Both must
    /// be on one volume, as a partial file beside its destination is.
    /// - Throws: The POSIX error the rename failed with.
    package static func renameReplacing(_ from: URL, _ to: URL) throws {
        let failure = from.withUnsafeFileSystemRepresentation { fromPath in
            to.withUnsafeFileSystemRepresentation { toPath -> Int32 in
                guard let fromPath, let toPath else { return EINVAL }
                return Darwin.rename(fromPath, toPath) == 0 ? 0 : errno
            }
        }
        guard failure == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
    }
}
