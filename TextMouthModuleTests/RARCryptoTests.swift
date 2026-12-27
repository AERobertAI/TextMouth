import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The keys, cipher, and checksums of the RAR reader (FMT58), against
/// published vectors where there are any; the samples prove the rest
/// (`RARCorpusTests`: a member unpacks only with the key its password makes).
final class RARCryptoTests: XCTestCase {

    // MARK: - Helpers

    /// The bytes `hex` writes, two digits each; spaces are passed over.
    private func bytes(_ hex: String) -> [UInt8] {
        let digits = hex.filter { !$0.isWhitespace }
        return stride(from: 0, to: digits.count - 1, by: 2).compactMap { offset in
            UInt8(digits.dropFirst(offset).prefix(2), radix: 16)
        }
    }

    /// `count` bytes that count up from 0 and start again at 251.
    private func ramp(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8($0 % 251) }
    }

    // MARK: - AES in CBC mode

    func testCBCDecryptionAgainstThePublishedVector() throws {
        // NIST SP 800-38A, F.2.2 (CBC-AES128.Decrypt), blocks 1 and 2.
        let key = bytes("2b7e151628aed2a6abf7158809cf4f3c")
        let iv = bytes("000102030405060708090a0b0c0d0e0f")
        let encrypted = bytes("7649abac8119b246cee98e9b12e9197d 5086cb9b507219ee95db113a917678b2")
        let plain = bytes("6bc1bee22e409f96e93d7e117393172a ae2d8a571e03ac9c9eb76fac45af8e51")
        XCTAssertEqual(try RARCrypto.decryptCBC(encrypted[...], key: key, iv: iv), plain)
        // A stream decrypted in pieces: each piece's IV is the encrypted
        // block before it.
        let first = try RARCrypto.decryptCBC(encrypted.prefix(16), key: key, iv: iv)
        let second = try RARCrypto.decryptCBC(encrypted.suffix(16), key: key, iv: Array(encrypted.prefix(16)))
        XCTAssertEqual(first + second, plain)
        // An incomplete block waits for the next piece, even across a
        // volume boundary. The following block must use the first as IV.
        var chain = ArchiveCBC(key: key, iv: iv)
        XCTAssertEqual(try chain.decrypt(Array(encrypted.prefix(5))), [])
        XCTAssertEqual(try chain.decrypt(Array(encrypted.dropFirst(5).prefix(16))), first)
        XCTAssertEqual(try chain.decrypt(Array(encrypted.dropFirst(21))), second)
        // Bytes past the last whole block are dropped.
        XCTAssertEqual(try RARCrypto.decryptCBC(encrypted.prefix(21), key: key, iv: iv), Array(plain.prefix(16)))
        XCTAssertEqual(try RARCrypto.decryptCBC(encrypted.prefix(15), key: key, iv: iv), [])
    }

    func testAKeyOrIVOfAnotherSizeIsRefused() {
        let block = [UInt8](repeating: 0, count: 16)
        for (keySize, ivSize) in [(15, 16), (24, 16), (0, 16), (16, 15), (32, 0)] {
            let key = [UInt8](repeating: 1, count: keySize)
            let iv = [UInt8](repeating: 2, count: ivSize)
            XCTAssertThrowsError(try RARCrypto.decryptCBC(block[...], key: key, iv: iv), "\(keySize), \(ivSize)") {
                XCTAssertEqual($0 as? RARError, .damaged(.encryptionRecord))
            }
        }
    }

    // MARK: - Keys

    func testKeysPastTheArchivesRoundBudgetAreRefusedAndKnownOnesCostNothing() throws {
        // Three RAR 5 cipher keys of 32 rounds fit a budget of 100; a fourth
        // salt does not, while a salt already derived costs nothing again.
        let keys = RARKeys(password: "password", roundBudget: 100)
        for salt in 1...3 {
            XCTAssertNoThrow(try keys.rar5Key(.cipher, salt: [UInt8(salt)], exponent: 5))
        }
        XCTAssertNoThrow(try keys.rar5Key(.cipher, salt: [1], exponent: 5))
        XCTAssertThrowsError(try keys.rar5Key(.cipher, salt: [4], exponent: 5)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.keyDerivations))
        }
        // A RAR 3 key costs a quarter of its 262,144 rounds.
        let rar3 = RARKeys(password: "password", roundBudget: 0x10000)
        XCTAssertNoThrow(try rar3.rar3KeyAndIV(salt: [UInt8](repeating: 1, count: 8)))
        XCTAssertThrowsError(try rar3.rar3KeyAndIV(salt: [UInt8](repeating: 2, count: 8))) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.keyDerivations))
        }
        // The standard budget holds the three keys of a salt at the highest count.
        XCTAssertGreaterThanOrEqual(RARKeys.standardRoundBudget, 3 * (1 << RARKeys.maxRAR5IterationExponent + 32))
    }

    func testWipingOverwritesTheBytesInPlace() {
        var bytes: [UInt8] = [1, 2, 3, 4]
        RARKeys.wipe(&bytes)
        XCTAssertEqual(bytes, [0, 0, 0, 0])
        var empty: [UInt8] = []
        RARKeys.wipe(&empty)
        XCTAssertEqual(empty, [])
    }

    func testRAR5sCipherKeyIsPBKDF2AtAPowerOfTwoRounds() throws {
        // The widely published PBKDF2-HMAC-SHA256 vectors for "password"
        // and "salt", at 1 round and at 2.
        let keys = RARKeys(password: "password")
        let salt = Array("salt".utf8)
        XCTAssertEqual(
            try keys.rar5Key(.cipher, salt: salt, exponent: 0),
            bytes("120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"))
        XCTAssertEqual(
            try keys.rar5Key(.cipher, salt: salt, exponent: 1),
            bytes("ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"))
        // The other two keys are further rounds of the same chain.
        let checksumKey = try keys.rar5Key(.checksum, salt: salt, exponent: 1)
        XCTAssertNotEqual(checksumKey, try keys.rar5Key(.cipher, salt: salt, exponent: 1))
        XCTAssertNotEqual(checksumKey, try keys.rar5Key(.passwordCheck, salt: salt, exponent: 1))
        XCTAssertEqual(checksumKey, try RARKeys(password: "password").rar5Key(.checksum, salt: salt, exponent: 1))
    }

    func testKeysNeedAPasswordAndASaneRoundCount() {
        let none = RARKeys(password: nil)
        XCTAssertFalse(none.hasPassword)
        XCTAssertThrowsError(try none.rar5Key(.cipher, salt: [1], exponent: 1)) { XCTAssertEqual($0 as? RARError, .passwordRequired) }
        XCTAssertThrowsError(try none.rar3KeyAndIV(salt: [1])) { XCTAssertEqual($0 as? RARError, .passwordRequired) }
        let keys = RARKeys(password: "password")
        for exponent in [-1, 25, 64, Int.max] {
            XCTAssertThrowsError(try keys.rar5Key(.cipher, salt: [1], exponent: exponent), "\(exponent)") {
                XCTAssertEqual($0 as? RARError, .damaged(.encryptionRecord))
            }
        }
    }

    func testRAR3sKeyAndIVComeFromThePasswordAndTheSalt() throws {
        let salt: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let first = try RARKeys(password: "password").rar3KeyAndIV(salt: salt)
        XCTAssertEqual(first.key.count, 16)
        XCTAssertEqual(first.iv.count, 16)
        // The same again, from the cache and from a new store.
        let keys = RARKeys(password: "password")
        XCTAssertEqual(try keys.rar3KeyAndIV(salt: salt).key, first.key)
        XCTAssertEqual(try keys.rar3KeyAndIV(salt: salt).iv, first.iv)
        // Another salt or another password is another key.
        XCTAssertNotEqual(try keys.rar3KeyAndIV(salt: [8, 7, 6, 5, 4, 3, 2, 1]).key, first.key)
        XCTAssertNotEqual(try RARKeys(password: "Password").rar3KeyAndIV(salt: salt).key, first.key)
    }

    func testOnlyTheFirst128CharactersOfAPasswordCount() throws {
        let long = String(repeating: "é", count: 128)
        let salt = Array("salt".utf8)
        let key = try RARKeys(password: long).rar5Key(.cipher, salt: salt, exponent: 0)
        XCTAssertEqual(try RARKeys(password: long + "more").rar5Key(.cipher, salt: salt, exponent: 0), key)
        XCTAssertNotEqual(try RARKeys(password: String(long.dropLast())).rar5Key(.cipher, salt: salt, exponent: 0), key)
    }

    func testAPasswordCheckThatCanJudgeNothingIsPassedOver() {
        // Eight bytes and four of their SHA-256.
        let good = bytes("0102030405060708 66840dda")
        XCTAssertEqual(RARKeys.usablePasswordCheck(good[...]), Array(good.prefix(8)))
        // A damaged field, an all-zero one, and one of another length.
        XCTAssertNil(RARKeys.usablePasswordCheck(bytes("0102030405060708 66840ddb")[...]))
        XCTAssertNil(RARKeys.usablePasswordCheck(bytes("0000000000000000 af5570f5")[...]))
        XCTAssertNil(RARKeys.usablePasswordCheck(good.prefix(11)))
        XCTAssertNil(RARKeys.usablePasswordCheck([]))
    }

    // MARK: - Checksums

    func testCRC32AgainstThePublishedCheckValue() {
        XCTAssertEqual(ArchiveCRC32.checksum(Array("123456789".utf8)[...]), 0xCBF4_3926)
        XCTAssertEqual(ArchiveCRC32.checksum([]), 0)
        var pieces = ArchiveCRC32()
        pieces.update(Array("1234".utf8)[...])
        pieces.update([])
        pieces.update(Array("56789".utf8)[...])
        XCTAssertEqual(pieces.value, 0xCBF4_3926)
    }

    func testBLAKE2spAgainstAnotherImplementation() {
        // Digests of the bytes 0, 1, 2, … (starting again at 251), made
        // with Python's hashlib.blake2s in its tree mode: lengths around
        // one block (64), one round of the eight leaves (512), and beyond.
        let expected: [Int: String] = [
            0: "dd0e891776933f43c7d032b08a917e25741f8aa9a12c12e1cac8801500f2ca4f",
            64: "52603b6cbfad4966cb044cb267568385cf35f21e6c45cf30aed19832cb51e9f5",
            65: "fff24d3cc729d395daf978b0157306cb495797e6c8dca1731d2f6f81b849baae",
            511: "8e1e8ee1ffa0a01028fff3bff0ae9df2565a82e55a04e9541bb78b9c4778336f",
            512: "8d9e357863298dd8364b7caf4234317f8a49f180d788b7abffb521925f1e1ff1",
            513: "8a4bc3330497e681f15daf24fc496044a1c32bf0a837a210399e1ae4af7e92be",
            1000: "611f1af6610cdaf674ec2c9178f6376ebe234ef50998a3be3f1fa698fb779274",
            4097: "055d3f5f5440fe6c8dd0dcceb503b93caa03a533b71b1e47b4fdcb5577b8762a"
        ]
        for (length, digest) in expected {
            XCTAssertEqual(RARBlake2sp.digest(ramp(length)[...]), bytes(digest), "\(length) bytes")
        }
        XCTAssertEqual(
            RARBlake2sp.digest(Array("abc".utf8)[...]),
            bytes("70f75b58f1fecab821db43c88ad84edde5a52600616cd22517b7bb14d440a7d5"))
    }

    func testBLAKE2spInPiecesOfAnySizeIsTheSame() {
        let data = ramp(4_097)
        let whole = RARBlake2sp.digest(data[...])
        for pieceSize in [1, 7, 63, 64, 65, 500, 512, 4_096] {
            var hash = RARBlake2sp()
            var rest = data[...]
            while !rest.isEmpty {
                hash.update(rest.prefix(pieceSize))
                rest = rest.dropFirst(pieceSize)
            }
            XCTAssertEqual(hash.finalize(), whole, "pieces of \(pieceSize)")
        }
    }

    func testAChecksumCheckOfEachKind() {
        let data = Array("123456789".utf8)
        var none = RARChecksumCheck(expected: .none)
        none.update(data[...])
        XCTAssertTrue(none.matches())
        XCTAssertEqual(none.crc32, 0xCBF4_3926)
        let records: [(RARChecksum, Bool)] = [
            (.crc32(0xCBF4_3926), true), (.crc32(0xCBF4_3927), false),
            (.blake2sp(RARBlake2sp.digest(data[...])), true), (.blake2sp([UInt8](repeating: 0, count: 32)), false)
        ]
        for (record, verdict) in records {
            var check = RARChecksumCheck(expected: record)
            check.update(data.prefix(4))
            check.update(data.suffix(5))
            XCTAssertEqual(check.matches(), verdict, "\(record)")
        }
    }

    func testAChecksumUnderTheMACNeedsItsKey() {
        let data = Array("123456789".utf8)
        let key = [UInt8](repeating: 7, count: 32)
        // The CRC32 of the data, as its four little-endian bytes.
        let plain: [UInt8] = [0x26, 0x39, 0xF4, 0xCB]
        let masked = RARCrypto.maskedChecksum(plain, key: key)
        XCTAssertEqual(masked.count, 4)
        XCTAssertNotEqual(masked, plain)
        let record = RARChecksum.crc32(masked.reversed().reduce(0) { $0 << 8 | UInt32($1) })
        var right = RARChecksumCheck(expected: record, maskKey: key)
        right.update(data[...])
        XCTAssertTrue(right.matches())
        var keyless = RARChecksumCheck(expected: record)
        keyless.update(data[...])
        XCTAssertFalse(keyless.matches())
        // A BLAKE2sp digest keeps its length under the MAC.
        XCTAssertEqual(RARCrypto.maskedChecksum([UInt8](repeating: 1, count: 32), key: key).count, 32)
    }
}
