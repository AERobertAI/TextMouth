import CryptoKit
import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// FR41's on-disk envelope, including the behavior of the old ZIP detector.
/// Only scratch files are used. No test contacts a credential store.
final class SealedFileTests: XCTestCase {
    private let password = Secret("sous-verré 5")
    private let chunk = SealedFile.chunkSize

    /// A fresh test-only path which the test removes even after a failed assertion.
    private func file() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Split the input at an offset unrelated to a record boundary.
    private func make(_ input: Data, at url: URL) throws -> SealedFile {
        try SealedFile.create(at: url, password: password) { append in
            try append(input.prefix(37))
            try append(input.dropFirst(37))
        }
    }

    /// A final tag is required even for zero bytes or an exact multiple.
    func testEmptyPartialExactAndLongStreams() throws {
        for size in [0, 1, chunk, chunk * 2, chunk * 3 + 17] {
            let input = Data(repeating: 0x78, count: size)
            let path = file()
            _ = try make(input, at: path)
            XCTAssertTrue(SealedFile.recognizes(path))
            let opened = try SealedFile.unlock(path, password: Secret("sous-verre\u{301} 5"))
            var sizes = [Int]()
            let digest = try opened.read(path) { part in
                sizes.append(part.count)
                XCTAssertLessThanOrEqual(part.count, self.chunk)
            }
            XCTAssertEqual(sizes.count, max(1, (size + chunk - 1) / chunk))
            XCTAssertEqual(digest, SHA256.hash(data: input))
        }
    }

    /// Change one bit at a known format offset, failing rather than trapping
    /// if a later layout no longer contains that byte.
    private func flipped(_ data: Data, at offset: Int) throws -> Data {
        guard data.indices.contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
        var copy = data
        copy[offset] ^= 1
        return copy
    }

    /// A fresh open authenticates each header field, the ciphertext, both
    /// tags, the compatibility record and its directory offset.
    func testEveryFieldIsCheckedOnRead() throws {
        let path = file()
        _ = try make(Data("A chapter in two parts.".utf8), at: path)
        let data = try Data(contentsOf: path)
        // ZIP marker, version, identity, KDF, rounds, salt, nonce, key, tag, the header's check.
        let fields = [0, 6, 30, 38, 39, 55, 56, 60, 76, 88, 120, 136, 144, 167, 183, data.count - 6]
        XCTAssertEqual(SealedFile.headerSize, 144)
        for offset in fields {
            try flipped(data, at: offset).write(to: path)
            XCTAssertThrowsError(try SealedFile.unlock(path, password: password).read(path), "byte \(offset)")
        }
        // Damage in the header is called damage, with the right password
        // and with a wrong one: only a whole header can say "wrong password".
        for offset in [30, 39, 60, 76, 88, 120, 136] {
            try flipped(data, at: offset).write(to: path)
            for attempt in [password, Secret("other")] {
                XCTAssertThrowsError(try SealedFile.unlock(path, password: attempt), "byte \(offset)") {
                    XCTAssertEqual($0 as? UnlockFailure, .damaged)
                }
            }
        }
    }

    /// The last flag, implicit length and counter catch a change in framing,
    /// even when every complete record came from the right file.
    func testReorderTruncationAndAppendAreRejected() throws {
        let path = file()
        let opened = try make(Data(repeating: 99, count: chunk * 3), at: path)
        let data = try Data(contentsOf: path)
        let prefix = data.prefix(SealedFile.headerSize)
        let record = chunk + 16
        let body = data.dropFirst(prefix.count)
        let first = body.prefix(record)
        let second = body.dropFirst(record).prefix(record)
        let suffix = body.dropFirst(2 * record)
        let swapped = prefix + second + first + suffix
        let missingLast = prefix + first + second + suffix.dropFirst(record)
        let doubled = prefix + first + first + suffix
        for changed in [swapped, doubled, missingLast, data.dropLast(), data.prefix(78), data + Data([0])] {
            try changed.write(to: path)
            XCTAssertThrowsError(try opened.read(path))
        }
    }

    /// Refuse the untrusted count before calling CommonCrypto. A password
    /// that doesn't open the key slot cannot retrieve even the first byte.
    func testWrongPasswordAndExcessiveWork() throws {
        let path = file()
        _ = try make(Data(), at: path)
        XCTAssertThrowsError(try SealedFile.unlock(path, password: Secret("other"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }
        let data = try Data(contentsOf: path)
        var count = Data()
        let smallBudget = ArchiveKeyBudget(rounds: 599_999)
        XCTAssertThrowsError(try smallBudget.sharing { try SealedFile.unlock(path, password: password) })
        XCTAssertTrue(smallBudget.refused, "A valid header must charge the automatic attempt")
        count.appendLE(UInt32(4_000_000_000))
        // Whoever asks for the work can also write the header's check, which needs no key.
        let asking = data.prefix(56) + count + data.dropFirst(60).prefix(76)
        let damaged = asking + Data(SHA256.hash(data: asking).prefix(8)) + data.dropFirst(SealedFile.headerSize)
        try damaged.write(to: path)
        let budget = ArchiveKeyBudget(rounds: 1)
        XCTAssertThrowsError(try budget.sharing { try SealedFile.unlock(path, password: password) }) {
            XCTAssertEqual($0 as? UnlockFailure, .unsupported)
        }
        XCTAssertFalse(budget.refused, "An invalid count should never be charged")
    }

    /// The previous edition opens independently until publication. The
    /// replacement uses fresh keys even if all its words are identical.
    func testPasswordChangeAndFreshKeys() throws {
        let old = file(), new = file(), other = file()
        let input = Data(repeating: 7, count: chunk + 1)
        let envelope = try make(input, at: old)
        _ = try make(input, at: other)
        let changed = Secret("a different password")
        let result = try SealedFile.create(at: new, password: changed) { append in _ = try envelope.read(old, consume: append) }
        XCTAssertEqual(try result.read(new), try envelope.read(old))
        XCTAssertNotEqual(result.readingKey, envelope.readingKey)
        XCTAssertEqual(try SealedFile.unlock(new, password: changed).read(new), try SealedFile.unlock(old, password: password).read(old))
        XCTAssertThrowsError(try SealedFile.unlock(new, password: password))
        let oldData = try Data(contentsOf: old)
        let body = oldData.dropFirst(SealedFile.headerSize)
        XCTAssertNotEqual(body, try Data(contentsOf: new).dropFirst(SealedFile.headerSize))
        XCTAssertNotEqual(body, try Data(contentsOf: other).dropFirst(SealedFile.headerSize))
        XCTAssertThrowsError(try envelope.read(other))
    }

    /// A position three bytes beyond four GiB must survive both ZIP64
    /// offsets. Check the compatibility bytes without making a huge file.
    func testDirectoryBeyondFourGiB() throws {
        let directory = SealedFile.directory(at: 4_294_967_299)
        let end = try XCTUnwrap(directory.range(of: Data([0x50, 0x4b, 6, 6])))
        let locator = try XCTUnwrap(directory.range(of: Data([0x50, 0x4b, 6, 7])))
        XCTAssertEqual(end.lowerBound, 54)
        XCTAssertEqual(directory.dropFirst(end.lowerBound + 48).prefix(8), Data([3, 0, 0, 0, 1, 0, 0, 0]))
        // The ZIP64 end follows the 54-byte directory. Only the legacy
        // field in the final 22 bytes is clamped to its 32-bit sentinel.
        XCTAssertEqual(directory.dropFirst(locator.lowerBound + 8).prefix(8), Data([57, 0, 0, 0, 1, 0, 0, 0]))
        XCTAssertEqual(directory.suffix(6), Data([255, 255, 255, 255, 0, 0]))
    }

    /// The previous version's detector and reader see a locked archive that
    /// cannot be made plain, even with the correct password.
    func testTheOldArchiveReaderFindsTheLockAndRefusesTheFile() throws {
        let path = file()
        _ = try make(Data("A plain book".utf8), at: path)
        XCTAssertEqual(EncryptedArchiveGuard.encryptedNames(inFileAt: path), ["TMSEALED"])
        XCTAssertThrowsError(try ZipDecryptor.decrypt(archiveAt: path, password: password)) {
            XCTAssertEqual($0 as? ZipDecryptor.Failure, .unsupported)
        }
    }

    /// A current reader recognizes the marker even if a stop left the old
    /// format on the row. The held file key expires with the last window.
    func testUnlockingUnderAnOrdinaryName() throws {
        let url = file()
        defer { ProtectionDetector.forget(url) }
        let opened = try make(Data("A plain book".utf8), at: url)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .txt), .sealed)
        XCTAssertEqual(ProtectionDetector.keptScheme(ofFileAt: url), .sealed)
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: url, format: .comic, password: Secret("wrong")))
        XCTAssertFalse(UnlockedSources.isUnlocked(url))
        try UnlockedSources.unlock(fileAt: url, format: .comic, password: password)
        XCTAssertEqual(UnlockedSources.readingKey(for: url), opened.readingKey)
        XCTAssertTrue(UnlockedSources.hold(url))
        UnlockedSources.release(url)
        XCTAssertNotNil(UnlockedSources.sealedFile(for: url))
        UnlockedSources.release(url)
        XCTAssertNil(UnlockedSources.sealedFile(for: url))
        XCTAssertNil(UnlockedSources.readingKey(for: url))
    }

    /// A partial write goes away. A path somebody else created stays untouched.
    func testInterruptedWriteAndExistingFile() throws {
        let output = file()
        XCTAssertThrowsError(try SealedFile.create(at: output, password: password) { append in
            try append(Data(repeating: 1, count: self.chunk + 2))
            throw CocoaError(.fileWriteOutOfSpace)
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let input = Data("untouched".utf8)
        try input.write(to: output)
        XCTAssertThrowsError(try make(Data(), at: output))
        XCTAssertEqual(try Data(contentsOf: output), input)
    }
}
