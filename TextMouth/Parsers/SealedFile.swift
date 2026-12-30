import CommonCrypto
import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase

/// TextMouth's version 1 envelope (FR41). All integers are little endian.
/// The immutable header identifies a fresh file. Its password slot authenticates
/// that header and the derivation parameters. Each 64 KiB record authenticates
/// the header, its ordinal and whether it ends the file. A password change
/// writes an independent file with a new identity and new keys.
package struct SealedFile: Sendable {
    package static let chunkSize = 65_536
    private static let tagSize = 16
    private static let rounds: UInt32 = 600_000
    private static let version: UInt8 = 1
    private static let pbkdf2: UInt8 = 1
    private static let prefixSize = signature.count + 1 + 16
    private static let checkSize = 8
    // KDF, rounds, salt, then CryptoKit's nonce, wrapped AES-256 key and tag,
    // and the start of the SHA-256 of all of those bytes.
    package static let headerSize = prefixSize + 1 + 4 + 16 + 12 + 32 + tagSize + checkSize
    private let header: Data
    private let key: SymmetricKey

    /// A new package name would move the whole book. Give just the
    /// source a stable name that reveals its reader but no private words.
    package static func libraryName(for id: UUID, format: BookFormat) -> String {
        "\(id.uuidString).\(format.rawValue).cbz"
    }

    /// A verified wrapper may have been renamed. With no file to check,
    /// only the exact name belonging to this library row can tell a
    /// search to leave its earlier saved text alone.
    package static func libraryFormat(of file: URL, for id: UUID? = nil) -> BookFormat? {
        guard file.pathExtension == "cbz",
              let format = BookFormat(rawValue: file.deletingPathExtension().pathExtension),
              !format.isAudio else { return nil }
        if let id, file.lastPathComponent != libraryName(for: id, format: format) { return nil }
        return format
    }

    /// A different key for the reader's side files. The raw file key is used
    /// only for this file's numbered chunks, never for a second stream.
    package var readingKey: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("TextMouth.Reader.1".utf8), outputByteCount: 32)
    }

    /// Whether the file starts with our format marker, including future versions.
    package static func recognizes(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: signature.count)) == signature
    }

    /// Derive the wrapping key with CommonCrypto. Reject an untrusted work
    /// factor before spending anything, including on automatic Keychain tries.
    /// NFC makes a repeated password on another keyboard open the same file.
    static func passwordKey(_ password: Secret, salt: Data, rounds: UInt32 = rounds) throws -> SymmetricKey {
        guard !password.isEmpty, (Self.rounds...2_000_000).contains(rounds),
              ArchiveKeyBudget.forAttempt().spend(Int64(rounds)) else { throw UnlockFailure.unsupported }
        var bytes = Array(password.text.precomposedStringWithCanonicalMapping.utf8)
        var result = [UInt8](repeating: 0, count: 32)
        defer {
            RARKeys.wipe(&bytes)
            RARKeys.wipe(&result)
        }
        let status = bytes.withUnsafeBytes { buffer in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), buffer.bindMemory(to: Int8.self).baseAddress, buffer.count,
                [UInt8](salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &result, 32
            )
        }
        guard status == kCCSuccess else { throw UnlockFailure.damaged }
        return SymmetricKey(data: result)
    }

    /// Wrap the file key with a fresh salt and CryptoKit's random nonce.
    private static func wrapped(_ key: SymmetricKey, prefix: Data, password: Secret) throws -> Data {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        var header = prefix
        header.append(pbkdf2)
        header.appendLE(rounds)
        header.append(salt)
        let wrapping = try passwordKey(password, salt: salt)
        let box = try key.withUnsafeBytes { try AES.GCM.seal($0, using: wrapping, authenticating: header) }
        guard let bytes = box.combined else { throw UnlockFailure.damaged }
        header.append(bytes)
        header.append(check(of: header))
        return header
    }

    /// Tells a damaged header from a wrong password without the password.
    /// It protects nothing: the slot's tag and each record's do that.
    private static func check(of header: Data) -> Data {
        Data(SHA256.hash(data: header).prefix(checkSize))
    }

    /// Open just the password slot. The header's own check comes before
    /// the derivation, so a bad tag then means a wrong password. Nothing
    /// from a record is used before its own tag.
    package static func unlock(_ url: URL, password: Secret) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: headerSize), header.count == headerSize,
              header.starts(with: signature) else { throw UnlockFailure.damaged }
        let fields = [UInt8](header)
        guard fields[signature.count] == version, fields[prefixSize] == pbkdf2 else { throw UnlockFailure.unsupported }
        guard check(of: header.dropLast(checkSize)) == header.suffix(checkSize) else { throw UnlockFailure.damaged }
        let boundary = prefixSize + 21
        let wrapping = try passwordKey(
            password, salt: header.subdata(in: (prefixSize + 5)..<boundary), rounds: fields.littleEndianWord32(at: prefixSize + 1)
        )
        let box = try AES.GCM.SealedBox(combined: header.dropFirst(boundary).dropLast(checkSize))
        guard var bytes = try? AES.GCM.open(box, using: wrapping, authenticating: header.prefix(boundary)) else {
            throw UnlockFailure.wrongPassword
        }
        defer { bytes.resetBytes(in: bytes.indices) }
        return Self(header: header, key: SymmetricKey(data: bytes))
    }

    /// Only the writer of a new random key can seal records. Number zero
    /// is used even when the complete plaintext is empty.
    private func record(_ number: UInt64, last: Bool) throws -> (nonce: AES.GCM.Nonce, aad: Data) {
        var nonce = Data(repeating: 0, count: 4)
        nonce.appendLittleEndian(number)
        var aad = header.prefix(Self.prefixSize)
        aad.append(nonce.suffix(8))
        aad.append(last ? 1 : 0)
        return (try AES.GCM.Nonce(data: nonce), aad)
    }

    /// Create a new file, never open an existing path for writing. Flush,
    /// reopen with the proposed password, authenticate through EOF and compare
    /// the SHA-256 of what came out with what went in before returning.
    private static func verified(
        _ url: URL, password: Secret, write: (FileHandle) throws -> SHA256.Digest
    ) throws -> Self {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(errno: errno) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            let digest = try write(file)
            try file.close()
            try SavedFile.flushToDisk(url)
            let result = try unlock(url, password: password)
            guard try result.read(url) == digest else { throw UnlockFailure.damaged }
            return result
        } catch {
            try? file.close()
            unlink(url.path)
            throw error
        }
    }

    /// Write a stream of pieces of any size. Hold back a full chunk until
    /// another byte arrives, so even an exact multiple has a marked last chunk.
    package static func create(
        at url: URL, password: Secret, writing produce: (_ append: (Data) throws -> Void) throws -> Void
    ) throws -> Self {
        let key = SymmetricKey(size: .bits256)
        let identity = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let header = try wrapped(key, prefix: signature + Data([version]) + identity, password: password)
        let envelope = Self(header: header, key: key)
        return try verified(url, password: password) { file in
            try file.write(contentsOf: header)
            var buffer = Data()
            var hash = SHA256()
            var number: UInt64 = 0
            /// Emit one chunk, releasing any Foundation buffers before the next.
            func emit(last: Bool) throws {
                try autoreleasepool {
                    let record = try envelope.record(number, last: last)
                    let box = try AES.GCM.seal(buffer, using: key, nonce: record.nonce, authenticating: record.aad)
                    try file.write(contentsOf: box.ciphertext)
                    try file.write(contentsOf: box.tag)
                    hash.update(data: buffer)
                    buffer.removeAll(keepingCapacity: true)
                    number += 1
                }
            }
            try produce { piece in
                var remaining = piece
                while !remaining.isEmpty {
                    if buffer.count == chunkSize { try emit(last: false) }
                    let count = min(chunkSize - buffer.count, remaining.count)
                    buffer.append(remaining.prefix(count))
                    remaining = remaining.dropFirst(count)
                }
            }
            try emit(last: true)
            try file.write(contentsOf: directory(at: file.offset()))
            return hash.finalize()
        }
    }

    /// Consume authenticated chunks through the final tag and compatibility
    /// marker. Keep any output staged until the whole stream succeeds.
    @discardableResult
    package func read(_ url: URL, consume: (Data) throws -> Void = { _ in }) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        let tailSize = UInt64(Self.directory(at: 0).count)
        guard size >= UInt64(header.count + Self.tagSize) + tailSize else { throw UnlockFailure.damaged }
        let directory = Self.directory(at: size - tailSize)
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: header.count) == header else { throw UnlockFailure.damaged }
        var remaining = size - UInt64(header.count) - tailSize
        var hash = SHA256()
        var number: UInt64 = 0
        while remaining > 0 {
            try autoreleasepool {
                let count = Int(min(remaining, UInt64(Self.chunkSize + Self.tagSize)))
                guard count >= Self.tagSize, let bytes = try file.read(upToCount: count), bytes.count == count else {
                    throw UnlockFailure.damaged
                }
                remaining -= UInt64(count)
                let part = try record(number, last: remaining == 0)
                let box = try AES.GCM.SealedBox(
                    nonce: part.nonce, ciphertext: bytes.dropLast(Self.tagSize), tag: bytes.suffix(Self.tagSize)
                )
                guard let plain = try? AES.GCM.open(box, using: key, authenticating: part.aad) else { throw UnlockFailure.damaged }
                hash.update(data: plain)
                try consume(plain)
                number += 1
            }
        }
        guard try file.read(upToCount: directory.count) == directory,
              try file.read(upToCount: 1)?.isEmpty != false else { throw UnlockFailure.damaged }
        return hash.finalize()
    }

    // MARK: - A lock older TextMouths recognize

    /// A single strong-encryption ZIP marker. Its flags (encrypted, strong)
    /// tell the pre-FR41 reader to ask, then refuse unsupported encryption.
    /// No book bytes are a ZIP entry. The immutable header includes the marker.
    private static let signature: Data = {
        var local = Data([0x50, 0x4b, 3, 4, 63, 0, 0x41, 0])
        local.append(Data(repeating: 0, count: 18))
        local.append(contentsOf: [8, 0, 0, 0])
        local.append(contentsOf: "TMSEALED".utf8)
        return local
    }()

    /// The directory names only the marker at offset zero. Always use a
    /// ZIP64 end record so its size is fixed even past four GiB. The
    /// offset is the file position after writing the final tag.
    static func directory(at offset: UInt64) -> Data {
        var directory = Data([0x50, 0x4b, 1, 2, 63, 0])
        directory.append(signature[4..<30])
        directory.append(Data(repeating: 0, count: 14))
        directory.append(signature.suffix(8))
        let size = UInt64(directory.count)
        directory.appendLE(UInt32(0x0606_4b50))
        directory.appendLittleEndian(44)
        directory.append(contentsOf: [63, 0, 63, 0])
        directory.append(Data(repeating: 0, count: 8))
        for value in [1, 1, size, offset] { directory.appendLittleEndian(value) }
        directory.appendLE(UInt32(0x0706_4b50))
        directory.appendLE(UInt32(0))
        directory.appendLittleEndian(offset + size)
        directory.appendLE(UInt32(1))
        directory.append(contentsOf: [0x50, 0x4b, 5, 6, 0, 0, 0, 0, 1, 0, 1, 0])
        directory.appendLE(UInt32(size))
        directory.appendLE(UInt32(clamping: offset))
        directory.appendLE(UInt16(0))
        return directory
    }
}

private extension Data {
    /// The counter and the ZIP64 offsets use the same byte order.
    mutating func appendLittleEndian(_ value: UInt64) {
        appendLE(UInt32(truncatingIfNeeded: value))
        appendLE(UInt32(value >> 32))
    }
}
