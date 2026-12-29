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

    /// All three Office readers report the same failures to the password panel.
    package typealias Failure = OfficeCryptoDecryptor.Failure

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
    /// The optional stream in which encrypted Word can keep embedded objects.
    private static let dataStream = "Data"  // l10n: no (a stream name)

    // MARK: Looking

    /// What the encryption header says: how to make a block's cipher and
    /// check a password.
    private struct Scheme {
        /// Whether the property sets can stay in their original streams.
        let propertiesArePlain: Bool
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

    /// Reading the story needs less than safely rewriting the listener's
    /// document. An encryption stream, a signature, a macro or a storage
    /// we don't understand keeps the password in place. In particular an
    /// embedded OLE object in Data can need an ObjectPool in a plain file.
    package static func canRemovePassword(from data: Data) -> Bool {
        guard let parts = try? open(data), parts.scheme.propertiesArePlain else { return false }
        for entry in parts.file.rootEntries {
            guard entry.isStream else { return false }
            switch entry.name.uppercased() {
            case "WORDDOCUMENT", parts.tableName.uppercased(), "\u{1}COMPOBJ": continue
            case "\u{5}SUMMARYINFORMATION", "\u{5}DOCUMENTSUMMARYINFORMATION":
                // Plain property sets start with the little-endian byte order mark.
                guard let prefix = try? parts.file.streamBytes(named: entry.name, upTo: 2), prefix == [0xFE, 0xFF] else { return false }
            case dataStream.uppercased():
                guard let bytes = try? parts.file.streamBytes(named: entry.name), bytes.allSatisfy({ $0 == 0 }) else { return false }
            default: return false
            }
        }
        return true
    }

    /// Reads the FIB and the encryption header.
    /// - Throws: `Failure.unsupported` for a document that is not encrypted
    ///   by a scheme read here, `.damaged` for bytes that do not hold together.
    private static func open(_ data: Data) throws -> Parts {
        guard data.count <= DocumentByteLimit.current, let file = try? CompoundFile(data),
              let document = try? file.streamBytes(named: "WordDocument", upTo: plainMainBytes),
              document.count == plainMainBytes else { throw Failure.damaged }
        let main = OLEBytes(document)
        // Use the same identifier, version and nFibBack checks as the reader.
        // The legacy layout, XOR obfuscation and a plain FIB need no prompt.
        let flags = try main.u16(flagsOffset)
        guard DocumentSourceCheck.fibOffset(in: Data(document), from: 0) == 0, try main.u16(2) >= 0x00C1,
              flags & encryptedFlag != 0, flags & obfuscatedFlag == 0 else {
            throw Failure.unsupported
        }
        let tableName = flags & oneTableFlag != 0 ? "1Table" : "0Table"
        let headerLength = try main.u32(keyLengthOffset)
        // Only the provider name varies in length. Never read an entire
        // table on a library scan just because lKey claims it is a header.
        guard (52...4096).contains(headerLength),
              let header = try? file.streamBytes(named: tableName, upTo: headerLength),
              header.count == headerLength else { throw Failure.damaged }
        let scheme = try scheme(header: OLEBytes(header))
        return Parts(file: file, tableName: tableName, headerLength: headerLength, scheme: scheme)
    }

    /// Reads the encryption header: its version says which scheme it is.
    private static func scheme(header: OLEBytes) throws -> Scheme {
        do {
            let major = try header.u16(0)
            let minor = try header.u16(2)
            if (major, minor) == (1, 1) {
                guard header.count == 52 else { throw Failure.damaged }
                let salt = Array(try header.slice(offset: 4, length: 16))
                return Scheme(
                    propertiesArePlain: true,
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
        // The same flags occur twice. Require CryptoAPI without AES or
        // an external provider and room for exactly one SHA-1 verifier.
        let flags = try header.u32(4)
        guard flags == 4 || flags == 12, try header.u32(12) == flags, try header.u32(16) == 0,
              headerSize >= 32, headerSize.isMultiple(of: 2), 12 + headerSize + 60 == header.count else {
            throw Failure.damaged
        }
        // The header's own fields, past its flags and size: the algorithm, the
        // hash, and the key size.
        let algorithm = try header.u32(12 + 8)
        let hash = try header.u32(12 + 12)
        let declaredBits = try header.u32(12 + 16)
        // [MS-OFFCRYPTO] 2.3.5.1 defines zero as the 40-bit default for
        // this field alone. The cipher, hash and provider have fixed IDs.
        let bits = declaredBits == 0 ? 40 : declaredBits
        guard algorithm == 0x6801, hash == 0x8004, try header.u32(12 + 20) == 1,
              bits.isMultiple(of: 8), (40...128).contains(bits) else {
            throw Failure.unsupported
        }
        let verifier = 12 + headerSize
        guard try header.u32(verifier) == 16, try header.u32(verifier + 36) == 20 else { throw Failure.damaged }
        let salt = Array(try header.slice(offset: verifier + 4, length: 16))
        return Scheme(
            // [MS-OFFCRYPTO] 2.3.1 requires bit 3 clear for encrypted properties.
            propertiesArePlain: flags & 0x08 != 0,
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

    /// Verify the story before publishing or saving a plain file. A correct
    /// verifier alone says nothing about a damaged or mismatched stream.
    private static func plainDocument(_ data: Data, parts: Parts, cipher: (Int) -> RC4) throws -> Data {
        var output = [UInt8](data)
        try writeStory(parts, cipher: cipher, into: &output)
        // The optional Data stream can be large. Release the two story
        // buffers before allocating it, and never make a second full copy.
        // Word can allocate Data as entirely zero padding even when the
        // story has no objects. Leave that padding byte for byte as it was.
        if var extra = try parts.file.streamBytes(named: dataStream), !extra.allSatisfy({ $0 == 0 }) {
            transform(&extra, keeping: 0, cipher: cipher)
            try parts.file.overwrite(dataStream, with: extra, in: &output)
        }
        return Data(output)
    }

    /// The original table header is no longer needed. Clear its verifier
    /// without shifting any table offsets, along with fEncrypted and lKey.
    private static func writeStory(_ parts: Parts, cipher: (Int) -> RC4, into output: inout [UInt8]) throws {
        let mainName = "WordDocument"  // l10n: no (a stream's name)
        guard var main = try parts.file.streamBytes(named: mainName), main.count >= plainMainBytes else { throw Failure.damaged }
        transform(&main, keeping: plainMainBytes, cipher: cipher)
        main[flagsOffset + 1] &= ~UInt8(encryptedFlag >> 8)
        main.replaceSubrange(keyLengthOffset..<keyLengthOffset + 4, with: [0, 0, 0, 0])
        let document = OLEBytes(main)
        let fib = try WordFileInformationBlock.read(from: document, as: .modern)
        // Check all sector ownership before gathering the second stream:
        // two names cannot each claim the same large part of the file.
        try parts.file.overwrite(mainName, with: main, in: &output)
        guard var table = try parts.file.streamBytes(named: parts.tableName), table.count >= parts.headerLength else {
            throw Failure.damaged
        }
        transform(&table, keeping: parts.headerLength, cipher: cipher)
        table.replaceSubrange(0..<parts.headerLength, with: repeatElement(0, count: parts.headerLength))
        let values = OLEBytes(table)
        // A CLX entry expands to several in-memory indexes. Bound that
        // work separately while both streams and the original are held.
        guard let clx = try fib.range(of: .complexInformation, in: values),
              clx.lowerBound >= parts.headerLength, clx.count <= 1_048_576,
              fib.mainTextLength <= document.count else { throw Failure.damaged }
        let story = try WordPieceTable(clx: clx, table: values, document: document)
        guard story.characterCount >= fib.mainTextLength else { throw Failure.damaged }
        try parts.file.overwrite(parts.tableName, with: table, in: &output)
    }

    /// The bytes that stay plain still advance the block's cipher. Replace
    /// only the encrypted tail of the first block and each block after it.
    private static func transform(_ bytes: inout [UInt8], keeping prefix: Int, cipher: (Int) -> RC4) {
        for start in stride(from: 0, to: bytes.count, by: blockLength) {
            let end = min(start + blockLength, bytes.count)
            guard end > prefix else { continue }
            var key = cipher(start / blockLength)
            let block = key.process(Array(bytes[start..<end]))
            let first = max(start, prefix)
            bytes.replaceSubrange(first..<end, with: block.dropFirst(first - start))
        }
    }
}
