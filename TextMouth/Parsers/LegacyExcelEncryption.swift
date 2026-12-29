import CryptoKit
import Foundation

// MARK: - RC4

/// The RC4 stream cipher, which Excel 97-2003 encrypts a workbook with. It
/// is long broken as a cipher and is here only to read old files: the same
/// steps encrypt and decrypt.
package struct RC4 {
    /// The cipher's 256 bytes of state and its two counters.
    private var state: [UInt8]
    private var first = 0
    private var second = 0

    /// A cipher keyed with `key`, which must hold at least one byte.
    package init(key: [UInt8]) {
        state = (0...255).map { UInt8($0) }
        guard !key.isEmpty else { return }
        var swap = 0
        for index in 0..<256 {
            swap = (swap + Int(state[index]) + Int(key[index % key.count])) & 0xFF
            state.swapAt(index, swap)
        }
    }

    /// The next `count` bytes of the key stream, which a text is XORed with.
    package mutating func keyStream(_ count: Int) -> [UInt8] {
        var stream: [UInt8] = []
        stream.reserveCapacity(max(count, 0))
        for _ in 0..<max(count, 0) {
            first = (first + 1) & 0xFF
            second = (second + Int(state[first])) & 0xFF
            state.swapAt(first, second)
            stream.append(state[(Int(state[first]) + Int(state[second])) & 0xFF])
        }
        return stream
    }

    /// `bytes` encrypted, or decrypted, with the next bytes of the key stream.
    package mutating func process(_ bytes: [UInt8]) -> [UInt8] {
        zip(bytes, keyStream(bytes.count)).map { $0 ^ $1 }
    }
}

// MARK: - A Workbook Excel Encrypted with Its Own Password

/// Reads a legacy Excel workbook that is encrypted with the password Excel
/// itself supplies. When a workbook's structure is protected (Protect
/// Workbook), Excel 97-2003 encrypts the file with the fixed password
/// "VelvetSweatshop" and opens it again without asking for one; to a
/// listener it is an ordinary workbook, so it is read as one. A workbook
/// with a password of its owner's is not read: the verifier fails, and the
/// reader refuses the file in the password's own words.
///
/// The scheme is the RC4 encryption of [MS-OFFCRYPTO] 2.3.6 as [MS-XLS]
/// 2.2.10 applies it to the Workbook stream:
/// - the FILEPASS record holds a 16-byte salt, and a verifier and its MD5
///   hash, both encrypted;
/// - the key of each 1,024-byte block of the stream is the MD5 hash of five
///   bytes derived from the password and the salt, followed by the block's
///   number;
/// - a record's header is never encrypted, and neither is the data of a
///   few records (the BOF and FILEPASS records among them) nor the first
///   four bytes of a BOUNDSHEET record, the offset of its sheet; but the
///   key stream runs on under all of them, so a byte's place in the stream
///   alone says which byte of the key stream it meets.
///
/// Only this scheme and this password are tried. The older XOR obfuscation
/// and the CryptoAPI form of RC4 are refused as password protected.
package enum LegacyExcelEncryption {
    /// The password Excel encrypts a protected workbook with.
    package static let defaultPassword = "VelvetSweatshop"

    /// The length of a block that has a key of its own.
    private static let blockLength = 1024
    /// The length of the FILEPASS record's data for this scheme: the kind of
    /// encryption, its version, the salt, the verifier, and the verifier's hash.
    private static let filePassLength = 54
    /// The records whose data is not encrypted ([MS-XLS] 2.2.10): BOF,
    /// FILEPASS, INTERFACEHDR, RRDHEAD, USREXCL, FILELOCK, and RRDINFO.
    private static let plainRecords: Set<Int> = [
        BIFFRecordType.beginningOfSubstream, BIFFRecordType.filePass, 0x00E1, 0x0138, 0x0194, 0x0195, 0x0196,
    ]

    /// The MD5 hash of `bytes`.
    package static func md5(_ bytes: [UInt8]) -> [UInt8] {
        Array(Insecure.MD5.hash(data: Data(bytes)))
    }

    /// The five bytes every block's key is derived from: the first five of
    /// the MD5 hash of the first five bytes of the password's hash and the
    /// salt, sixteen times over.
    package static func baseKey(password: String, salt: [UInt8]) -> [UInt8] {
        baseKey(utf16Password: password.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }, salt: salt)
    }

    /// `baseKey(password:salt:)` from the password's UTF-16LE bytes, which
    /// Word 97-2003 derives the same way (`LegacyWordEncryption`).
    package static func baseKey(utf16Password: [UInt8], salt: [UInt8]) -> [UInt8] {
        let passwordHash = md5(utf16Password)
        let unit = Array(passwordHash.prefix(5)) + salt
        return Array(md5((0..<16).flatMap { _ in unit }).prefix(5))
    }

    /// The cipher for block `block` of the stream.
    package static func blockCipher(_ block: Int, baseKey: [UInt8]) -> RC4 {
        RC4(key: md5(baseKey + (0..<4).map { UInt8((block >> (8 * $0)) & 0xFF) }))
    }

    /// Whether `password` is the one the FILEPASS record's `salt`,
    /// `encryptedVerifier`, and `encryptedVerifierHash` were made with: the
    /// two are decrypted one after the other with block 0's key, and the
    /// verifier's MD5 hash must be the hash.
    package static func verifies(password: String, salt: [UInt8], encryptedVerifier: [UInt8], encryptedVerifierHash: [UInt8]) -> Bool {
        var cipher = blockCipher(0, baseKey: baseKey(password: password, salt: salt))
        let verifier = cipher.process(encryptedVerifier)
        return md5(verifier) == cipher.process(encryptedVerifierHash)
    }

    /// `bytes`, a whole Workbook stream, with the data of its records
    /// encrypted or decrypted (the steps are the same) by the keys derived
    /// from `baseKey`. The records are walked from the stream's start; one
    /// that runs past the stream's end ends the walk.
    package static func transformed(_ bytes: [UInt8], baseKey: [UInt8]) -> [UInt8] {
        var result = bytes
        // The key stream of the block being worked on.
        var blockNumber = -1
        var keyStream: [UInt8] = []
        var offset = 0
        while bytes.count - offset >= 4 {
            let type = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
            let length = Int(bytes[offset + 2]) | Int(bytes[offset + 3]) << 8
            let dataStart = offset + 4
            guard length <= bytes.count - dataStart else { break }
            // A BOUNDSHEET record's first four bytes, its sheet's offset, stay plain.
            let firstEncrypted = type == BIFFRecordType.boundSheet ? min(dataStart + 4, dataStart + length) : dataStart
            if !plainRecords.contains(type) {
                for position in firstEncrypted..<dataStart + length {
                    if position / blockLength != blockNumber {
                        blockNumber = position / blockLength
                        var cipher = blockCipher(blockNumber, baseKey: baseKey)
                        keyStream = cipher.keyStream(blockLength)
                    }
                    result[position] ^= keyStream[position % blockLength]
                }
            }
            offset = dataStart + length
        }
        return result
    }

    /// The Workbook stream `stream` decrypted, when its FILEPASS record
    /// `filePass` says it is encrypted with RC4 and the default password
    /// verifies; nil for any other scheme or password.
    package static func decrypted(_ stream: BIFFRecordStream, filePass: BIFFRecord) -> BIFFRecordStream? {
        let bytes = stream.bytes
        // The kind of encryption (1 is RC4), then the version (1.1 is this scheme).
        guard filePass.length >= filePassLength,
              (try? bytes.u16(filePass.dataOffset)) == 1,
              (try? bytes.u16(filePass.dataOffset + 2)) == 1,
              (try? bytes.u16(filePass.dataOffset + 4)) == 1,
              let salt = try? bytes.slice(offset: filePass.dataOffset + 6, length: 16),
              let verifier = try? bytes.slice(offset: filePass.dataOffset + 22, length: 16),
              let verifierHash = try? bytes.slice(offset: filePass.dataOffset + 38, length: 16),
              verifies(
                  password: defaultPassword, salt: Array(salt), encryptedVerifier: Array(verifier), encryptedVerifierHash: Array(verifierHash)
              )
        else { return nil }
        let key = baseKey(password: defaultPassword, salt: Array(salt))
        return BIFFRecordStream(bytes: OLEBytes(transformed(bytes.bytes, baseKey: key)))
    }
}
