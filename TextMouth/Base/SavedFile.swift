import Foundation

extension POSIXError {
    /// Keep a failed system call's code and any file details supplied by
    /// its caller. Use an I/O error for a code Foundation doesn't know.
    package init(errno code: Int32, userInfo: [String: Any] = [:]) {
        self.init(POSIXErrorCode(rawValue: code) ?? .EIO, userInfo: userInfo)
    }
}

// MARK: - Files TextMouth Replaces Whole

/// A small file that TextMouth reads whole and replaces whole: here, the
/// writing and the one step that replaces it, which need nothing of the app.
/// The reading, and the keeping of a file that can't be used, are the app's
/// (`extension SavedFile`, in Services/SavedFile+App.swift).
package enum SavedFile {
    // MARK: Replacing in one step

    /// Writes `data` at `url` in one step, over whatever is there. For TextMouth's own files it takes the place of `.atomic`,
    /// which only an export to a place the listener chose still uses itself.
    ///
    /// `.atomic` does the work, except over a file that its owner may not read. macOS 27.2.1 gives the new file the
    /// permissions of the old one, so what was just saved could not be read either, and every launch would begin with nothing
    /// again (B333). There TextMouth makes the new file itself, beside the old one, and renames it over that as the last step:
    /// - The new file has its permissions from the moment it is there: the old ones, and its owner's to read and write. Given
    ///   after the rename, they would be missing wherever TextMouth is stopped between the two.
    /// - The old file is never changed. The copy kept of it is a link to it (`LibraryIndexQuarantine`) and would change too, and
    ///   another program may have put it there.
    /// - Nor is it moved aside first: a stop would then leave no file, which a launch takes for a new library.
    ///
    /// So whatever fails, as in a folder nothing can be written in, over a locked file, or on a full disk, the old file is still
    /// there, and its copy. Two TextMouths each write a file of their own, and the later rename stays, as with `.atomic`.
    /// - Throws: why the file could not be written.
    package static func write(_ data: Data, to url: URL) throws {
        var old = stat()
        // The item at `url` itself, as `.atomic` looks at it: a link is replaced, and the file it leads to stays as it is.
        guard lstat(url.path, &old) == 0, old.st_mode & S_IRUSR == 0 else { return try data.write(to: url, options: .atomic) }
        let new = url.deletingLastPathComponent().appendingPathComponent(temporaryName())
        let descriptor = open(new.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, old.st_mode & 0o777 | S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(errno: errno) }
        do {
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try file.write(contentsOf: data)
            try flush(descriptor)
            try file.close()
            try renameReplacing(new, url)
        } catch {
            unlink(new.path)
            throw error
        }
    }

    /// A name for the new file until it takes its place, made as Foundation makes its own for `.atomic`, so that a move of the
    /// library and the sync leave it out too (`SaveTemporaryNames`).
    package static func temporaryName() -> String {
        ".dat.nosync\(String(getpid(), radix: 16, uppercase: true)).\(UUID().uuidString.prefix(6))"
    }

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
            throw POSIXError(errno: failure)
        }
    }

    /// Renames `from` to `to` atomically only if that name is free.
    /// Returns 0 or -1 with `errno` set. Callers handle a taken name
    /// or a volume without exclusive renames in different ways.
    package static func renameWithoutReplacing(_ from: String, _ to: String) -> Int32 {
        renamex_np(from, to, UInt32(RENAME_EXCL))
    }

    /// Moves `from` to `to`, over the file there if there is one, whose creation date and tags stay, as they don't with
    /// `renameReplacing(_:_:)`. Both files are TextMouth's own, in its library or in its folder for the sync, so it moves and
    /// replaces read-only ones too, as the copies of files on a CD are (B340). Never use it for a place that the listener
    /// chose: a file that they protected must stay as it is.
    /// - Throws: Why the file could not be moved. The file at `to` stays then.
    package static func moveReplacing(_ from: URL, _ to: URL) throws {
        // Or the file at `to` would be read-only from now on, and couldn't take the old one's tags.
        makeWritable(from)
        guard FileManager.default.fileExists(atPath: to.path) else { return try FileManager.default.moveItem(at: from, to: to) }
        makeWritable(to)
        _ = try FileManager.default.replaceItemAt(to, withItemAt: from)
    }

    // MARK: TextMouth's own copies of a book's file

    // The copy of a symbolic link is a link to the listener's own file. So these look at and change only the item at the URL
    // itself: `FileManager.setAttributes` would follow the link, and change that file (B205).

    /// Whether the file at `url` is locked, as the Finder's Get Info locks one.
    package static func isLocked(_ url: URL) -> Bool {
        flags(of: url) & UInt32(UF_IMMUTABLE) != 0
    }

    /// Unlocks the file at `url`, which TextMouth made, and makes it writable. A copy of a file locked in the Finder is locked
    /// too, and can't be changed, renamed, or deleted. Where this fails, the file's next use says why.
    package static func unlock(_ url: URL) {
        if isLocked(url) { lchflags(url.path, flags(of: url) & ~UInt32(UF_IMMUTABLE)) }
        makeWritable(url)
    }

    /// Gives the owner of the file or folder at `url`, which TextMouth made, the right to read and write it. A copy has the
    /// permissions of what was copied, and on a CD nobody may write (B340): `FileManager.replaceItemAt` refuses to replace such
    /// a file, and nothing in such a folder can be deleted. The dates and tags stay as they are, so a sync doesn't take the
    /// file for changed. A locked file keeps its permissions.
    package static func makeWritable(_ url: URL) {
        var item = stat()
        guard lstat(url.path, &item) == 0 else { return }
        // A folder has to be entered too.
        let needed = S_IRUSR | S_IWUSR | (item.st_mode & S_IFMT == S_IFDIR ? S_IXUSR : 0)
        if item.st_mode & needed != needed { lchmod(url.path, item.st_mode & ~S_IFMT | needed) }
    }

    /// Unlocks everything in `folder` and makes it writable, such as a package an import is copying the listener's files into.
    package static func unlockAll(in folder: URL) {
        forAll(in: folder, unlock)
    }

    /// Does `change`, such as `makeWritable(_:)`, to everything in `folder`, but not to the folder itself.
    package static func forAll(in folder: URL, _ change: (URL) -> Void) {
        FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.forEach { if let item = $0 as? URL { change(item) } }
    }

    /// Prepares the file at `url`, a copy just made of a book's file, for work on it: unlocked, writable, and dated now. By the
    /// book's own date it would pass for one that a stop left long ago.
    package static func prepareCopy(at url: URL) {
        unlock(url)
        utimensat(AT_FDCWD, url.path, nil, AT_SYMLINK_NOFOLLOW)
    }

    /// The flags of the file at `url`, and none where there is no file.
    private static func flags(of url: URL) -> UInt32 {
        var status = stat()
        return lstat(url.path, &status) == 0 ? status.st_flags : 0
    }

    // MARK: On the disk before it takes its place

    /// Asks the file system to put the file at `url` on the disk now, before
    /// it takes the place of the library's only copy of something: a power
    /// loss just after must not leave a name over bytes never written.
    /// - Throws: when the file cannot be opened or flushed.
    package static func flushToDisk(_ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try flush(handle.fileDescriptor)
    }

    /// The same for the file at `url`, or for every file in the folder there
    /// and below, such as a package about to join the library (B174). Files
    /// nobody may write to, as a copy of a locked book is, are flushed too.
    ///
    /// 3,000 files of 20 KB took about 0.1 seconds, and one of 500 MB just
    /// written, or a clone of it, less than 0.01 (measured on an M3).
    /// - Throws: when a file cannot be opened or flushed, as on a full disk.
    package static func flushAllToDisk(at url: URL) throws {
        var files = [url]
        if let below = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
            let found = below.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            // A file has nothing below it.
            if !found.isEmpty { files = found }
        }
        for file in files {
            let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
            guard descriptor >= 0 else { throw POSIXError(errno: errno) }
            defer { close(descriptor) }
            // One barrier, after the last, holds for all of them (fcntl(2)).
            if file == files.last { try flush(descriptor) } else if fsync(descriptor) != 0 { throw POSIXError(errno: errno) }
        }
    }

    /// Puts the open file, and every file handed to its drive before, on the
    /// disk ahead of anything written later.
    private static func flush(_ descriptor: Int32) throws {
        // fsync(2) alone leaves the drive free to write the rename first. FAT,
        // ExFAT, HFS+, and APFS have a barrier. Where there is none, emptying
        // the drive's cache does as well, and takes longer.
        if fcntl(descriptor, F_BARRIERFSYNC) == 0 || fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0 { return }
        throw POSIXError(errno: errno)
    }
}
