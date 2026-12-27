// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): archive15.go's
// `calcAes30Params`, archive50.go's `calcKeys50` and `getKeys`,
// decrypt_reader.go, and the checksum MAC of reader.go's `checksumReader`.
// The ciphers and hashes themselves are Apple's (CommonCrypto, CryptoKit).

import CommonCrypto
import CryptoKit
import Foundation

/// The keys of one archive, derived from its password and kept by salt, so a
/// derivation that costs a quarter of a million hash rounds runs once for
/// each salt and not once for each member (rardecode's `keyCache`).
package final class RARKeys {
    /// The most characters of a password that count (rardecode's
    /// `maxPassword`).
    package static let maxPasswordLength = 128
    /// The highest RAR 5 iteration exponent accepted: 2^24 rounds
    /// (rardecode's `maxKdfCount`).
    package static let maxRAR5IterationExponent = 24
    /// How many derived keys are kept: a hostile archive may name a new salt
    /// for every member.
    private static let cacheLimit = 64
    /// The most hash rounds one archive's keys may cost in all, in RAR 5's
    /// rounds of HMAC-SHA256: the three keys of one salt at RAR 5's highest
    /// count, or about 680 salts at WinRAR's usual 2^15, or 1,024 RAR 3
    /// salts (`rar3RoundCost`). Real archives name one salt, or a few; a
    /// hostile one that names a new salt for each of 100,000 members is
    /// refused here instead of hashing for hours.
    package static let standardRoundBudget = ArchiveKeyBudget.standardRounds
    /// What one RAR 3 key costs of the budget: its 262,144 rounds each hash
    /// a few dozen bytes with SHA-1, about a quarter of an HMAC-SHA256 round.
    private static let rar3RoundCost: Int64 = 0x40000 / 4

    /// The password, cut to `maxPasswordLength` characters; nil when none
    /// was given.
    private let password: String?
    /// RAR 3 and 4 keys by salt.
    private var rar3: [[UInt8]: (key: [UInt8], iv: [UInt8])] = [:]
    /// RAR 5 keys by salt, iteration exponent, and which of the three.
    private var rar5: [[UInt8]: [UInt8]] = [:]
    /// The rounds this archive's keys may still cost.
    private let budget: ArchiveKeyBudget

    /// The keys for `password`, which may cost `roundBudget` hash rounds in
    /// all (tests give a small one).
    package init(password: String?, roundBudget: Int64 = RARKeys.standardRoundBudget) {
        self.password = password.map { String(String.UnicodeScalarView($0.unicodeScalars.prefix(Self.maxPasswordLength))) }
        budget = ArchiveKeyBudget.forAttempt(rounds: roundBudget)
    }

    /// Overwrites every derived key before the keys are freed. Swift may
    /// hold other copies of a key (a cipher's, a header reader's), so this
    /// is a courtesy that shortens a key's life in memory, not a guarantee.
    deinit {
        // Each key is taken out of its cache first, so that the copy wiped
        // is the cache's own and not a fresh one.
        while var (_, (key, iv)) = rar3.popFirst() {
            Self.wipe(&key)
            Self.wipe(&iv)
        }
        while var (_, key) = rar5.popFirst() {
            Self.wipe(&key)
        }
    }

    /// Overwrites `bytes` with zeros in a way the compiler keeps.
    package static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            _ = memset_s(base, buffer.count, 0, buffer.count)
        }
    }

    /// Takes `rounds` from the budget before they are spent.
    /// - Throws: `tooLarge(.keyDerivations)` when too few are left.
    private func spend(_ rounds: Int64) throws {
        guard budget.spend(rounds) else { throw RARError.tooLarge(.keyDerivations) }
    }

    /// Whether a password was given.
    package var hasPassword: Bool { password != nil }

    /// The password, or `RARError.passwordRequired`.
    private func requirePassword() throws -> String {
        guard let password else { throw RARError.passwordRequired }
        return password
    }

    /// Makes room in a cache that has reached its limit, by emptying it.
    private static func trim<Value>(_ cache: inout [[UInt8]: Value]) {
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
    }

    // MARK: RAR 3 and 4

    /// The AES-128 key and the IV for the 8-byte `salt` (rardecode's
    /// `calcAes30Params`): one SHA-1 over the password in UTF-16, the salt,
    /// and a three-byte counter, 262,144 times. The IV takes the last byte of
    /// the running digest every 16,384 rounds, and the key is the first 16
    /// bytes of the final digest with each four-byte word reversed.
    package func rar3KeyAndIV(salt: [UInt8]) throws -> (key: [UInt8], iv: [UInt8]) {
        if let known = rar3[salt] { return known }
        let password = try requirePassword()
        try spend(Self.rar3RoundCost)
        var seed: [UInt8] = []
        // The seed holds the password: zeroed once the key is made.
        defer { Self.wipe(&seed) }
        for unit in password.utf16 {
            seed.append(UInt8(truncatingIfNeeded: unit))
            seed.append(UInt8(truncatingIfNeeded: unit >> 8))
        }
        seed += salt
        // Each round hashes the seed and its own number, in three bytes.
        let counterIndex = seed.count
        seed += [0, 0, 0]

        let rounds = 0x40000
        let roundsPerIVByte = rounds / 16
        var hasher = Insecure.SHA1()
        var iv: [UInt8] = []
        for round in 0..<rounds {
            for byte in 0..<3 {
                seed[counterIndex + byte] = UInt8(truncatingIfNeeded: round >> (8 * byte))
            }
            seed.withUnsafeBytes { hasher.update(bufferPointer: $0) }
            if round % roundsPerIVByte == 0 {
                // A copy is finished, so the running hash carries on.
                iv.append(Array(hasher.finalize()).last ?? 0)
            }
        }
        var digest = Array(hasher.finalize())
        defer { Self.wipe(&digest) }
        var key: [UInt8] = []
        for word in 0..<4 {
            key += digest[(4 * word)..<(4 * word + 4)].reversed()
        }
        Self.trim(&rar3)
        rar3[salt] = (key, iv)
        return (key, iv)
    }

    // MARK: RAR 5

    /// Which of the three keys RAR 5 derives from one password and salt.
    package enum RAR5Key: UInt8 {
        /// The AES-256 key for data or headers.
        case cipher = 0
        /// The key of the MAC that hides a member's checksum.
        case checksum = 1
        /// The key the password check value is made from.
        case passwordCheck = 2
    }

    /// One of RAR 5's keys (rardecode's `calcKeys50`): PBKDF2 with
    /// HMAC-SHA256 for 2^`exponent` rounds gives the cipher key, 16 rounds
    /// more the checksum key, and 16 more the password check key. PBKDF2's
    /// output after n rounds is the running XOR of n values, so the later
    /// keys are PBKDF2 at 16 and 32 rounds more, and no loop is written here.
    ///
    /// - Throws: `damaged(.encryptionRecord)` for an exponent past the limit;
    ///   `passwordRequired` with no password.
    package func rar5Key(_ which: RAR5Key, salt: [UInt8], exponent: Int) throws -> [UInt8] {
        guard exponent >= 0, exponent <= Self.maxRAR5IterationExponent else {
            throw RARError.damaged(.encryptionRecord)
        }
        let cacheKey = salt + [UInt8(exponent), which.rawValue]
        if let known = rar5[cacheKey] { return known }
        var password = Array(try requirePassword().utf8)
        defer { Self.wipe(&password) }
        let rounds = UInt32(1 << exponent) + 16 * UInt32(which.rawValue)
        try spend(Int64(rounds))
        var key = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        let status = key.withUnsafeMutableBufferPointer { out in
            password.withUnsafeBytes { typed in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), typed.bindMemory(to: CChar.self).baseAddress, typed.count,
                    salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, out.baseAddress, out.count
                )
            }
        }
        // CommonCrypto refuses only what no password of RAR's can be (an
        // empty one), which therefore opens nothing.
        guard status == kCCSuccess else { throw RARError.wrongPassword }
        Self.trim(&rar5)
        rar5[cacheKey] = key
        return key
    }

    /// The size of a RAR 5 password check value: 8 bytes made from the
    /// password, and 4 bytes of those 8's SHA-256.
    package static let checkValueSize = 12

    /// The 8 password bytes of a RAR 5 check value, or nil for one that can
    /// judge nothing: its own 4-byte checksum disagrees, so the field is
    /// damaged, or its 8 bytes are all zero, as WinRAR up to 5.21 wrote
    /// them. Such an archive's password is judged by what it opens.
    package static func usablePasswordCheck(_ check: ArraySlice<UInt8>) -> [UInt8]? {
        let passwordBytes = Array(check.prefix(8))
        guard check.count == checkValueSize, passwordBytes.contains(where: { $0 != 0 }),
              check.suffix(4).elementsEqual(SHA256.hash(data: passwordBytes).prefix(4)) else { return nil }
        return passwordBytes
    }

    /// Checks the password against the 8 password bytes of a RAR 5 check
    /// value (rardecode's `getKeys`): the password check key folded to 8
    /// bytes by XOR.
    ///
    /// - Throws: `wrongPassword` when it disagrees.
    package func checkRAR5Password(against check: [UInt8], salt: [UInt8], exponent: Int) throws {
        let key = try rar5Key(.passwordCheck, salt: salt, exponent: exponent)
        var folded = [UInt8](repeating: 0, count: 8)
        for (index, byte) in key.enumerated() { folded[index & 7] ^= byte }
        guard check == folded else { throw RARError.wrongPassword }
    }
}

// MARK: - Cipher and MAC

/// CBC state for one encrypted RAR header, member or 7z stream.
/// Pieces can end anywhere, including partway through a block.
struct ArchiveCBC {
    private let key: [UInt8]
    private var iv: [UInt8]
    private var carried: [UInt8] = []

    /// Start a new chain at this header's or stream's IV.
    init(key: [UInt8], iv: [UInt8]) {
        self.key = key
        self.iv = iv
    }

    /// Decrypt complete blocks, keeping the last encrypted block as the
    /// next IV and any trailing bytes for the following piece.
    mutating func decrypt(_ piece: [UInt8]) throws -> [UInt8] {
        if carried.isEmpty { carried = piece } else { carried += piece }
        guard carried.count >= RARCrypto.blockSize else { return [] }
        let plain = try RARCrypto.decryptCBC(carried[...], key: key, iv: iv)
        iv = Array(carried.prefix(plain.count).suffix(RARCrypto.blockSize))
        carried = Array(carried.dropFirst(plain.count))
        return plain
    }
}

/// The cipher and MAC steps of RAR's encryption.
package enum RARCrypto {
    /// AES's block size, which encrypted data comes in whole numbers of.
    package static let blockSize = kCCBlockSizeAES128

    /// `bytes` decrypted with AES in CBC mode, with no padding: AES-128 for
    /// a 16-byte key (RAR 3 and 4), AES-256 for a 32-byte one (RAR 5). Bytes
    /// past the last whole block are dropped, as rardecode's
    /// `cipherBlockReader` drops them.
    ///
    /// To decrypt a stream in pieces, give each piece the last 16 encrypted
    /// bytes of the piece before as its IV.
    ///
    /// - Throws: `damaged(.encryptionRecord)` for a key or IV of another size.
    package static func decryptCBC(_ bytes: ArraySlice<UInt8>, key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256, iv.count == blockSize else {
            throw RARError.damaged(.encryptionRecord)
        }
        let length = bytes.count - bytes.count % blockSize
        guard length > 0 else { return [] }
        var output = [UInt8](repeating: 0, count: length)
        var produced = 0
        let status = bytes.withUnsafeBytes { input in
            CCCrypt(
                CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0,
                key, key.count, iv, input.baseAddress, length, &output, length, &produced
            )
        }
        guard status == kCCSuccess, produced == length else { throw RARError.damaged(.encryptionRecord) }
        return output
    }

    /// A member's checksum as RAR 5 stores it under encryption with the MAC
    /// flag (reader.go's `eofError`): the HMAC-SHA256 of the plain checksum
    /// under the checksum key, which a 4-byte CRC32 then folds to 4 bytes by
    /// XOR and a BLAKE2sp digest keeps whole.
    package static func maskedChecksum(_ checksum: [UInt8], key: [UInt8]) -> [UInt8] {
        let mac = Array(HMAC<SHA256>.authenticationCode(for: checksum, using: SymmetricKey(data: key)))
        guard checksum.count == 4 else { return mac }
        var folded = [UInt8](repeating: 0, count: 4)
        for (index, byte) in mac.enumerated() { folded[index & 3] ^= byte }
        return folded
    }
}
