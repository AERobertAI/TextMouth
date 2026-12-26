import Foundation
import os

// MARK: - A File for One Alone

/// Locks a file while TextMouth holds it open, on a Mac, so that no other
/// TextMouth takes it.
///
/// An iPhone runs one TextMouth and takes no lock: iOS ends an app that holds
/// a file's lock while it is suspended (Apple's page on exit code 0xdead10cc).
package enum FileLocks {
    /// Whether this system keeps a lock on the files TextMouth holds.
    #if os(macOS)
    package static let areTaken = true
    #else
    package static let areTaken = false
    #endif

    /// The flags `open` takes for a file for one alone, which never waits
    /// for one another holds; none of them on an iPhone.
    package static let openFlags: Int32 = areTaken ? O_EXLOCK | O_NONBLOCK : 0
}

// MARK: - Where a Written Archive Goes

/// Where an archive TextMouth writes for itself goes: memory, or a file. A
/// RAR archive's stand-in (`ArchiveStandIn`) and a protected ZIP archive's plain
/// copy (`ZipDecryptor`) are written through it, so each writer has one body
/// whether the result is held for a reader in memory or written beside an
/// import (FR65).
package protocol ArchiveOutput {
    /// How many bytes have been written.
    var count: Int64 { get }
    /// Appends `bytes`.
    mutating func append(_ bytes: ArraySlice<UInt8>) throws
    /// Appends `data`.
    mutating func append(_ data: Data) throws
    /// Drops everything after the first `count` bytes.
    mutating func truncate(to count: Int64) throws
}

/// An archive held in memory.
package struct MemoryArchiveOutput: ArchiveOutput {
    /// The bytes written.
    package var data = Data()
    package var count: Int64 { Int64(data.count) }
    package mutating func append(_ bytes: ArraySlice<UInt8>) { data.append(contentsOf: bytes) }
    package mutating func append(_ more: Data) { data.append(more) }
    package mutating func truncate(to count: Int64) {
        // Never past the end, so a count from elsewhere cannot trap.
        let kept = Int(clamping: max(0, min(count, Int64(data.count))))
        data.removeSubrange(kept...)
    }
}

/// An archive written to a file, which the caller closes.
package struct FileArchiveOutput: ArchiveOutput {
    /// The file, open for writing.
    package let handle: FileHandle
    package var count: Int64 = 0

    /// A new, empty file at `url`, replacing any there, open for writing.
    /// - Throws: the file system's error when it cannot be made.
    package init(creatingFileAt url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = try FileHandle(forWritingTo: url)
    }

    /// What a stand-in's name ends with until its file is locked.
    static let makingExtension = "making" // l10n: no (temporary file name)

    /// The names of the stand-ins this process has made. An iPhone's sweep,
    /// which has no lock to go by, leaves them all: this one process writes,
    /// keeps and removes them (B271).
    static let madeHere = OSAllocatedUnfairLock(initialState: Set<String>())

    /// Creates a temporary stand-in exclusively and, on a Mac, locks it until
    /// the writer and the cache both release the handle. A launch sweep must
    /// never find an unlocked file of that name, and `open` makes a file
    /// before it locks it, so it is made under a name the sweep leaves alone
    /// while it is new, and renamed once locked (a rename keeps the lock, B89).
    /// The name is noted as made here before the file is (`madeHere`).
    init(creatingLockedFileAt url: URL) throws {
        let name = url.lastPathComponent
        _ = Self.madeHere.withLock { $0.insert(name) }
        let making = url.appendingPathExtension(Self.makingExtension)
        let descriptor = open(making.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | FileLocks.openFlags, 0o600)
        guard descriptor >= 0 else { throw Self.lastError() }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard renamex_np(making.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            let error = Self.lastError()
            unlink(making.path)
            throw error
        }
    }

    /// The system's error for the call that has just failed.
    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    package mutating func append(_ bytes: ArraySlice<UInt8>) throws {
        try append(Data(bytes))
    }
    package mutating func append(_ data: Data) throws {
        try handle.write(contentsOf: data)
        count += Int64(data.count)
    }
    package mutating func truncate(to count: Int64) throws {
        try handle.truncate(atOffset: UInt64(max(0, count)))
        self.count = max(0, count)
    }

    /// Closes the file; a close that fails leaves nothing to do.
    package func close() {
        try? handle.close()
    }
}
