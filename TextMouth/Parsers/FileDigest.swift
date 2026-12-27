import CryptoKit
import Foundation
import TextMouthBase

/// The digest of a file, streamed (FR43's blobs are named by SHA-256, and
/// every import fingerprints its file by MD5). One loop reads the file for
/// both, so a read that fails does so as a Swift error, never as the
/// Objective-C exception FileHandle's legacy readers raise when a disk is
/// unplugged, a share drops, or a cloud download fails mid-read.
/// The thrown error reaches the import's own report.
package enum FileDigest {
    /// The sixteen lowercase ASCII hexadecimal digits, indexed by nibble value `0...15`.
    fileprivate static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// How much of a file one read takes: a mebibyte.
    package static let chunkSize = 1024 * 1024

    /// The digest of the file at `url` under `Hash`, as lowercase hexadecimal
    /// digits, from the chunks `readChunk` reads from the open file in turn
    /// until it gives nil or an empty chunk (the end of the file).
    /// - Throws: `ContentFingerprintError.notARegularFile` for a folder (an
    ///   RTFD is one), which is never opened; the error opening the file;
    ///   or the first error `readChunk` throws.
    package static func hex<Hash: HashFunction>(
        of url: URL,
        using hash: Hash.Type,
        readingChunksWith readChunk: (FileHandle) throws -> Data?
    ) throws -> String {
        // A folder is refused with its own error before it is opened.
        if FolderContents.isFolder(url) { throw ContentFingerprintError.notARegularFile }
        let handle = try FileHandle(forReadingFrom: url)
        // A file only read from loses nothing if closing it fails, and the
        // legacy `closeFile()` would raise an exception there too.
        defer { try? handle.close() }

        var hasher = Hash()
        // Each read runs in its own autorelease pool, so what it autoreleases
        // is freed before the next read and a large file never fills memory.
        while let chunk = try autoreleasepool(invoking: { try readChunk(handle) }), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().lowercaseHex
    }

    /// The digest of the file at `url` under `Hash`, read a mebibyte at a time.
    package static func hex<Hash: HashFunction>(of url: URL, using hash: Hash.Type) throws -> String {
        try hex(of: url, using: hash, readingChunksWith: { handle in try handle.read(upToCount: chunkSize) })
    }

    /// The SHA-256 of the file at `url`, which names its blob in a sync folder.
    package static func sha256(of url: URL) throws -> String {
        try hex(of: url, using: SHA256.self)
    }
}

extension Sequence where Element == UInt8 {
    /// These bytes as two lowercase hexadecimal ASCII digits per byte (`"00"`
    /// through `"ff"`), matching `String(format: "%02x", byte)` for stored
    /// names, cache keys, and sync records.
    package var lowercaseHex: String {
        let digits = FileDigest.hexDigits
        var utf8: [UInt8] = []
        utf8.reserveCapacity(underestimatedCount * 2)
        for byte in self {
            utf8.append(digits[Int(byte >> 4)])
            utf8.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: utf8, as: UTF8.self)
    }
}
