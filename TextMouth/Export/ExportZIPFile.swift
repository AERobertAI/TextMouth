import Foundation
import TextMouthBase
import ZIPFoundation

// MARK: - The ZIP File an Export Makes (FMT29)

/// The ZIP file that an EPUB, a Word (.docx), and an OpenDocument text export
/// each are: made whole or not at all, one file of it after another.
///
/// `write(to:…)` makes it, has the writer add its files, and reads the
/// finished ZIP back; a stopped or failed write leaves nothing behind.
package struct ExportZIPFile {
    /// The sentences a listener gets when the ZIP could not be written, which
    /// name the kind of file.
    package struct FailureWording: Sendable {
        /// The file did not read back whole, or the ZIP library refused it.
        package var couldNotBeWritten: String
        /// A write failed, for the system's reason.
        package var systemReason: @Sendable (_ reason: String) -> String
        /// A write failed, and the disk may be full.
        package var fullDisk: String

        /// The three sentences.
        package init(
            couldNotBeWritten: String,
            systemReason: @escaping @Sendable (_ reason: String) -> String,
            fullDisk: String
        ) {
            self.couldNotBeWritten = couldNotBeWritten
            self.systemReason = systemReason
            self.fullDisk = fullDisk
        }

        /// The sentences for a word processor's document.
        package static var document: FailureWording {
            FailureWording(
                // Translators: Why the export of a document (Word or OpenDocument) failed: the file was not written whole.
                couldNotBeWritten: InterfaceText.line("exportZIPFile.couldNotBeWritten", "The document could not be written."),
                systemReason: { reason in
                    // Translators: Why the export of a document (Word or OpenDocument) failed: the system gave a reason. %@ is the system's own words, such as "Read-only file system".
                    InterfaceText.line("exportZIPFile.systemReason", "The document could not be written: \(reason).")
                },
                // Translators: Why the export of a document (Word or OpenDocument) failed: the write failed and the disk may be full.
                fullDisk: InterfaceText.line("exportZIPFile.fullDisk", "The document could not be written, because the disk may be full.")
            )
        }

        /// The sentence for a write that failed with the system error `code`
        /// (the `errno` the failed write left): the disk may be full for the
        /// errors a full disk, a quota, or a size limit give, and, for a few
        /// others, the system's own words ("Read-only file system"). Any
        /// other, or none, is taken for a full disk, which is what the ZIP
        /// library's write failures nearly always are.
        package func sentence(errno code: Int32) -> String {
            switch code {
            case EIO, EROFS, EACCES, EPERM, ESTALE, ENXIO, ENODEV, ETIMEDOUT:
                return systemReason(String(cString: strerror(code)))
            default:
                return fullDisk
            }
        }
    }

    /// The ZIP being written.
    private let archive: Archive
    /// The date of every file in it.
    package let date: Date
    /// What a listener is told when a file can't be written.
    private let wording: FailureWording
    /// Whether the export is to stop, checked before each file and each piece
    /// of a long one.
    package let cancellation: BookExportCancellation
    /// Called with the path of each file once it is in the ZIP, and free to
    /// throw: a test's way to stop, or fail, the export exactly after a given
    /// file. The export itself sets none.
    private let afterEachFile: (@Sendable (String) throws -> Void)?
    /// The path of each file added so far, in order.
    package private(set) var writtenPaths: [String] = []

    // MARK: Making It

    /// Makes a ZIP at `url` of the files `addFiles` adds, each dated `date`;
    /// a file already there is an error, and is left as it was. A stopped or
    /// failed write removes the file it began, and a ZIP that does not hold
    /// every file once it is closed (a disk that filled while its last bytes
    /// were still being buffered) is a failure too, not an export.
    ///
    /// Errors that are the system's (a full disk, a folder that cannot be
    /// written) are thrown as they are, so the export names the system's
    /// words as every other writer's failure does; one of the ZIP library's,
    /// which says nothing a listener can use, is a sentence of `wording`.
    package static func write(
        to url: URL,
        date: Date,
        wording: FailureWording,
        cancellation: BookExportCancellation,
        afterEachFile: (@Sendable (String) throws -> Void)? = nil,
        addFiles: (inout ExportZIPFile) throws -> Void
    ) throws {
        // A book already stopped writes nothing, even one with no blocks.
        try cancellation.checkCancelled()
        let taken = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path, NSURLErrorKey: url])
        guard !FileManager.default.fileExists(atPath: url.path) else { throw taken }

        // A second writer can take the name after that check. Make and
        // verify a sibling, so even on failure we never remove that file.
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        do {
            let paths = try writtenPaths(
                at: temporary, date: date, wording: wording, cancellation: cancellation,
                afterEachFile: afterEachFile, addFiles: addFiles
            )
            try verify(temporary, holds: paths, cancellation: cancellation)
            try cancellation.checkCancelled()
            guard renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) != 0 else { return }
            var code = errno
            // A volume without exclusive rename can still copy exclusively.
            // On the Mac the scratch folder may be on an external drive.
            if code == ENOTSUP || code == EINVAL {
                let flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_EXCL | COPYFILE_NOFOLLOW | COPYFILE_MOVE)
                guard copyfile(temporary.path, url.path, nil, flags) != 0 else { return }
                code = errno
            }
            if code == EEXIST { throw taken }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        } catch {
            unlink(temporary.path)
            if error is Archive.ArchiveError || error is Data.DataError {
                throw TextExportError(wording.couldNotBeWritten)
            }
            throw error
        }
    }

    /// Writes the ZIP and closes it (it is closed when this returns, which is
    /// what flushes its last bytes), returning the path of each file in it.
    private static func writtenPaths(
        at url: URL,
        date: Date,
        wording: FailureWording,
        cancellation: BookExportCancellation,
        afterEachFile: (@Sendable (String) throws -> Void)?,
        addFiles: (inout ExportZIPFile) throws -> Void
    ) throws -> [String] {
        var file = ExportZIPFile(
            archive: try Archive(url: url, accessMode: .create),
            date: date,
            wording: wording,
            cancellation: cancellation,
            afterEachFile: afterEachFile
        )
        try addFiles(&file)
        return file.writtenPaths
    }

    /// Opens the ZIP at `url` again and checks it holds exactly the files
    /// `paths`, in order, each of which reads back whole and with the checksum
    /// the ZIP stores for it (the ZIP library returns the checksum of what
    /// it read and leaves the comparison to its caller). The ZIP library does
    /// not report a failure of its last flush, so a file cut short without its
    /// central directory reads as nothing here. Stop ends it between files,
    /// since a book's pictures may be hundreds of megabytes to read back.
    /// - Throws: one of the ZIP library's errors for a ZIP that isn't whole.
    package static func verify(_ url: URL, holds paths: [String], cancellation: BookExportCancellation? = nil) throws {
        let archive = try Archive(url: url, accessMode: .read)
        let entries = Array(archive)
        guard entries.map(\.path) == paths else {
            throw Archive.ArchiveError.unreadableArchive
        }
        for entry in entries {
            try cancellation?.checkCancelled()
            let checksum = try archive.extract(entry) { _ in }
            guard checksum == entry.checksum else {
                throw Archive.ArchiveError.invalidCRC32
            }
        }
    }

    // MARK: Adding Files

    /// Adds the file `path` holding `text` as UTF-8, stored or deflated.
    package mutating func add(_ path: String, _ text: String, compressed: Bool = true) throws {
        try add(path, Data(text.utf8), compressed: compressed)
    }

    /// Adds the file `path` holding `data`, stored or deflated.
    package mutating func add(_ path: String, _ data: Data, compressed: Bool) throws {
        try add(path, byteCount: Int64(data.count), compressed: compressed) { position, size in
            // The archive asks for chunks; the data is in memory whole.
            let start = Int(position)
            return data.subdata(in: start..<min(start + size, data.count))
        }
    }

    /// Adds the file `path`, deflated, that holds `opening`, then every
    /// string of `pieces`, then `closing`, without ever holding it whole: a
    /// ZIP names a file's size ahead of its bytes, so the pieces are made
    /// twice, once to be counted and once to be written, and each is let go
    /// before the next. `pieces` is copied for each pass, so its state must be
    /// its own (a struct with no reference that the passes would share).
    ///
    /// `opening` is asked once the pieces have been counted, with the
    /// iterator as it was left: what came up on the way, such as the styles
    /// the text needs, can be declared ahead of the text.
    /// - Returns: that iterator, for the files that follow.
    @discardableResult
    package mutating func add<Pieces: IteratorProtocol<String>>(
        _ path: String,
        opening: (Pieces) -> String,
        pieces: Pieces,
        closing: String
    ) throws -> Pieces {
        var counted = pieces
        var byteCount = closing.utf8.count
        while let piece = counted.next() {
            try cancellation.checkCancelled()
            byteCount += piece.utf8.count
        }
        let first = opening(counted)
        byteCount += first.utf8.count

        var written = pieces
        var last: String? = closing
        // The bytes made and not yet asked for: those of `held` from `start` on.
        var held = Data(first.utf8)
        var start = 0
        let cancellation = cancellation
        try add(path, byteCount: Int64(byteCount), compressed: true) { _, size in
            // A chunk shorter than `size` ends the file, so one is made only
            // when nothing is left to add to it.
            while held.count - start < size {
                try cancellation.checkCancelled()
                guard let piece = written.next() ?? last.take() else { break }
                // Only the few bytes left over move to the front.
                held.removeSubrange(0..<start)
                start = 0
                held.append(contentsOf: piece.utf8)
            }
            let end = min(start + size, held.count)
            defer { start = end }
            return held.subdata(in: start..<end)
        }
        return counted
    }

    /// Adds the file `path` of `byteCount` bytes, which `provider` gives in
    /// chunks, stored or deflated.
    private mutating func add(_ path: String, byteCount: Int64, compressed: Bool, provider: Provider) throws {
        try cancellation.checkCancelled()
        do {
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: byteCount,
                modificationDate: date,
                compressionMethod: compressed ? .deflate : .none,
                provider: provider
            )
        } catch is Data.DataError {
            // The ZIP library's failure to write a file's bytes: say why in a
            // sentence, with the system's reason read before anything else
            // can change it.
            throw TextExportError(wording.sentence(errno: errno))
        }
        writtenPaths.append(path)
        try afterEachFile?(path)
    }
}
