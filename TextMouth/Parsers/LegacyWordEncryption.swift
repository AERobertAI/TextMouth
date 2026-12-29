import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase

// MARK: - Opening a Word 97-2003 Document With a Password

/// Decrypts a Word 97-2003 document (.doc, .dot) that Word saved with a
/// password (FR41). Both of Word's own schemes are read ([MS-DOC] 2.2.6):
/// - **Office 97's RC4** ([MS-OFFCRYPTO] 2.3.6): keys made with MD5, 40 bits,
///   the same derivation as Excel's (`LegacyExcelEncryption`);
/// - **RC4 CryptoAPI** ([MS-OFFCRYPTO] 2.3.5): keys made with SHA-1, 40 to 128
///   bits.
///
/// The `WordDocument`, table, and `Data` streams are encrypted in 512-byte
/// blocks, each with a key of its own; the first 68 bytes of `WordDocument`
/// and the encryption header at the start of the table stream stay plain. A
/// stream keeps its length, so the plain document is the same file with those
/// streams written over and the encryption flags cleared, and every reader
/// reads it as it is.
///
/// The old XOR obfuscation is not read, and Word 6's and Word 95's protection
/// is older still: both are refused with the other password words.
package enum LegacyWordEncryption {

    /// Why a document could not be decrypted.
    package enum Failure: Error, Equatable, SelfDescribingCase {
        /// No encoding of the password opens it.
        case wrongPassword
        /// A scheme this reader does not open.
        case unsupported
        /// The file's bytes do not hold together.
        case damaged
    }

    /// The bytes at the start of `WordDocument` that are never encrypted.
    private static let plainMainBytes = 68
    /// The length of a block that has a key of its own.
    private static let blockLength = 512
    /// Where the FIB keeps its flags and the length of the encryption header
    /// (`lKey`), and the flags that matter.
    private static let flagsOffset = 10
    private static let keyLengthOffset = 14
    private static let encryptedFlag = 0x0100
    private static let oneTableFlag = 0x0200
    private static let obfuscatedFlag = 0x8000
    /// The stream CryptoAPI keeps the title and author in when they are
    /// encrypted too ([MS-OFFCRYPTO] 2.3.5.4).
    private static let lockedPropertiesStream = "encryption"

    // MARK: Looking

    /// What the encryption header says: how to make a block's cipher and
    /// check a password.
    private struct Scheme {
        /// The verifier and its hash, encrypted.
        let verifier: [UInt8]
        let verifierHash: [UInt8]
        /// The password's UTF-16LE bytes to a maker of the block's cipher.
        let ciphers: ([UInt8]) -> (Int) -> RC4
        /// The hash the verifier is checked with.
        let digest: ([UInt8]) -> [UInt8]
    }

    /// What `open(_:)` gathers from the compound file.
    private struct Parts {
        let file: CompoundFile
        let flags: Int
        let tableName: String
        let headerLength: Int
        let scheme: Scheme
    }

    /// Whether the document in `data` has a password this reader can ask for.
    /// False for a file that is not encrypted, not a Word 97-2003 compound
    /// file, or protected by a scheme not read here.
    package static func isOpenable(_ data: Data) -> Bool {
        (try? open(data)) != nil
    }

    /// Whether the title and author of the document in `data` are encrypted
    /// too, which the plain document could not carry (`ProtectionRemoval`).
    package static func locksProperties(_ data: Data) -> Bool {
        guard let file = try? CompoundFile(data) else { return false }
        return file.entry(named: lockedPropertiesStream) != nil
    }

    /// Reads the FIB and the encryption header.
    /// - Throws: `Failure.unsupported` for a document that is not encrypted
    ///   by a scheme read here, `.damaged` for bytes that do not hold together.
    private static func open(_ data: Data) throws -> Parts {
        guard CompoundFile.hasSignature(data), let file = try? CompoundFile(data),
              let document = (try? file.stream(named: "WordDocument")) ?? nil else { throw Failure.damaged }
        let main = OLEBytes(document)
        guard let identifier = try? main.u16(0), let version = try? main.u16(2), let flags = try? main.u16(flagsOffset),
              let headerLength = try? main.u32(keyLengthOffset) else { throw Failure.damaged }
        // Only Word 97 and later (0xA5EC, or a version of theirs) is read.
        guard identifier == 0xA5EC || version >= 0x00C1, flags & encryptedFlag != 0, flags & obfuscatedFlag == 0 else {
            throw Failure.unsupported
        }
        let tableName = flags & oneTableFlag != 0 ? "1Table" : "0Table"
        guard let table = (try? file.stream(named: tableName)) ?? nil, headerLength <= table.count else { throw Failure.damaged }
        let scheme = try scheme(header: OLEBytes(table.prefix(headerLength)))
        return Parts(file: file, flags: flags, tableName: tableName, headerLength: headerLength, scheme: scheme)
    }

    /// Reads the encryption header: its version says which scheme it is.
    private static func scheme(header: OLEBytes) throws -> Scheme {
        do {
            let major = try header.u16(0)
            let minor = try header.u16(2)
            if (major, minor) == (1, 1) {
                let salt = Array(try header.slice(offset: 4, length: 16))
                return Scheme(
                    verifier: Array(try header.slice(offset: 20, length: 16)),
                    verifierHash: Array(try header.slice(offset: 36, length: 16)),
                    ciphers: { password in
                        let base = LegacyExcelEncryption.baseKey(utf16Password: password, salt: salt)
                        return { LegacyExcelEncryption.blockCipher($0, baseKey: base) }
                    },
                    digest: LegacyExcelEncryption.md5
                )
            }
            guard minor == 2, (2...4).contains(major) else { throw Failure.unsupported }
            return try cryptoAPIScheme(header)
        } catch is OLEDamage {
            throw Failure.damaged
        }
    }

    /// The CryptoAPI header ([MS-OFFCRYPTO] 2.3.5.1): flags, the size of the
    /// `EncryptionHeader`, the header, and the verifier.
    private static func cryptoAPIScheme(_ header: OLEBytes) throws -> Scheme {
        let headerSize = try header.u32(8)
        // The header's own fields, past its flags and size: the algorithm, the
        // hash, and the key size.
        let algorithm = try header.u32(12 + 8)
        let hash = try header.u32(12 + 12)
        let declaredBits = try header.u32(12 + 16)
        // RC4 with SHA-1; a key size of 0 means 40 bits.
        let bits = declaredBits == 0 ? 40 : declaredBits
        guard algorithm == 0x6801 || algorithm == 0, hash == 0x8004 || hash == 0, bits % 8 == 0, (40...128).contains(bits) else {
            throw Failure.unsupported
        }
        guard headerSize >= 32, headerSize <= header.count else { throw Failure.damaged }
        let verifier = 12 + headerSize
        guard try header.u32(verifier) == 16, try header.u32(verifier + 36) == 20 else { throw Failure.damaged }
        let salt = Array(try header.slice(offset: verifier + 4, length: 16))
        return Scheme(
            verifier: Array(try header.slice(offset: verifier + 20, length: 16)),
            verifierHash: Array(try header.slice(offset: verifier + 40, length: 20)),
            ciphers: { password in
                let base = sha1(salt + password)
                return { block in
                    var key = Array(sha1(base + (0..<4).map { UInt8(truncatingIfNeeded: block >> (8 * $0)) }).prefix(bits / 8))
                    // A 40-bit key is used as 128 bits, its last 88 zero.
                    if bits == 40 { key += [UInt8](repeating: 0, count: 11) }
                    return RC4(key: key)
                }
            },
            digest: sha1
        )
    }

    /// The SHA-1 hash of `bytes`.
    private static func sha1(_ bytes: [UInt8]) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: bytes))
    }

    // MARK: Decrypting

    /// The plain document made from the encrypted one in `data`: the same
    /// bytes, with the three streams decrypted and the FIB saying nothing is
    /// encrypted.
    /// - Throws: `Failure`.
    package static func decrypt(_ data: Data, password: Secret) throws -> Data {
        let parts = try open(data)
        for candidate in PasswordEncoding.candidates(for: password, scheme: .utf16LittleEndian) {
            let cipher = parts.scheme.ciphers(candidate)
            // The verifier and its hash run on in block 0's key stream.
            var first = cipher(0)
            let verifier = first.process(parts.scheme.verifier)
            guard first.process(parts.scheme.verifierHash) == parts.scheme.digest(verifier) else { continue }
            do {
                return try plainDocument(data, parts: parts, cipher: cipher)
            } catch is OLEDamage {
                throw Failure.damaged
            }
        }
        throw Failure.wrongPassword
    }

    /// Writes the decrypted streams over the encrypted ones.
    private static func plainDocument(_ data: Data, parts: Parts, cipher: (Int) -> RC4) throws -> Data {
        var output = [UInt8](data)
        // Each stream, and the bytes at its start that stay as they are.
        let dataStream = "Data"  // l10n: no (a stream's name in the file)
        for (name, plainBytes) in [("WordDocument", plainMainBytes), (parts.tableName, parts.headerLength), (dataStream, 0)] {
            guard let stream = try parts.file.stream(named: name) else {
                if name == dataStream { continue }
                throw OLEDamage(reason: "the file has no \(name) stream")
            }
            var decrypted = transform([UInt8](stream), cipher: cipher)
            let kept = min(plainBytes, stream.count)
            decrypted.replaceSubrange(0..<kept, with: stream.prefix(kept))
            if name == "WordDocument" {
                guard decrypted.count >= plainMainBytes else { throw OLEDamage(reason: "the WordDocument stream is too short") }
                let flags = parts.flags & ~(encryptedFlag | obfuscatedFlag)
                decrypted[flagsOffset] = UInt8(flags & 0xFF)
                decrypted[flagsOffset + 1] = UInt8(flags >> 8)
                decrypted.replaceSubrange(keyLengthOffset..<keyLengthOffset + 4, with: [0, 0, 0, 0])
            }
            try parts.file.overwrite(name, with: decrypted, in: &output)
        }
        return Data(output)
    }

    /// `bytes` decrypted, block by block.
    private static func transform(_ bytes: [UInt8], cipher: (Int) -> RC4) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var block = 0
        while output.count < bytes.count {
            var key = cipher(block)
            let start = output.count
            output += key.process(Array(bytes[start..<min(start + blockLength, bytes.count)]))
            block += 1
        }
        return output
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case (`SelfDescribingCase`):
/// what a log line and a test's failure print, never what a reader is told.
extension LegacyWordEncryption.Failure {
    package var description: String {
        switch self {
        case .wrongPassword: return "wrongPassword"  // l10n: no (log text)
        case .unsupported: return "unsupported"  // l10n: no (log text)
        case .damaged: return "damaged"  // l10n: no (log text)
        }
    }
}
