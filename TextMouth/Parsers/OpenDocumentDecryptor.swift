import CommonCrypto
import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Opening an OpenDocument File With a Password

/// Decrypts the OpenDocument files (.odt, .ods, .odp) that LibreOffice and
/// OpenOffice save with a password (FR41). Such a file is a ZIP archive whose
/// entries are each compressed and then encrypted, and whose
/// `META-INF/manifest.xml` says how, entry by entry (OpenDocument 1.2 part 3,
/// section 3.4): a start key hashed from the password (SHA-1 or SHA-256), a
/// key from PBKDF2-HMAC-SHA1, AES-CBC (or, in old files, Blowfish-CFB), and a
/// checksum of the first 1,024 bytes by which a wrong password is known.
///
/// Decrypting leaves the deflated bytes, so the plain package keeps each
/// entry's compressed data and loses only the manifest's `encryption-data`.
/// Every reader of OpenDocument files then reads it as it is.
///
/// Not read: the newer form LibreOffice 24.2 writes, one encrypted package
/// with AES-GCM and a key from Argon2id, which nothing of the system's makes.
package enum OpenDocumentDecryptor {

    /// All three Office readers report the same failures to the password panel.
    package typealias Failure = OfficeCryptoDecryptor.Failure

    /// How a package is protected.
    package enum Protection: Equatable, Sendable {
        /// No entry is encrypted.
        case none
        /// Encrypted by schemes this reader opens.
        case openable
        /// Encrypted with a key from Argon2id, which this reader can't make.
        case newer
        /// Encrypted by schemes it does not know.
        case unknown
    }

    /// The path of the manifest, found without regard to case.
    private static let manifestPath = "META-INF/manifest.xml"
    /// ODF 1.3, part 2, §4.16 also uses this namespace in the long
    /// spellings of its algorithms. A matching suffix alone is ambiguous.
    private static let namespace = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"
    /// The bytes of each entry its checksum covers.
    private static let checksummedBytes = 1024
    /// A manifest is a list of parts, not the text of the book. Bound
    /// both that list and the total work of its key derivations before
    /// opening even one part. A SHA-1 derivation produces 20 bytes per block.
    private static let manifestLimit: Int64 = 4_000_000
    private static let mostRoundsInAll = 20_000_000

    // MARK: Looking

    /// Discovery never asks for a password when the manifest cannot be
    /// checked. The reader also calls the throwing form to refuse bad data.
    package static func protection(ofFileAt url: URL) -> Protection {
        (try? checkedProtection(ofFileAt: url)) ?? .none
    }

    /// Distinguish a package with no manifest from an unreadable manifest.
    static func checkedProtection(ofFileAt url: URL) throws -> Protection {
        try manifest(at: url)?.protection ?? .none
    }

    /// Signatures can cover the encrypted bytes themselves. Keeping the
    /// signature file in a plain package would leave an invalid signature.
    /// Leave any other package metadata we cannot account for alone too.
    package static func canRemovePassword(fromFileAt url: URL) -> Bool {
        guard let records = ZipCentralDirectory.records(ofFileAt: url) else { return false }
        return records.allSatisfy { record in
            record.isFolder || !record.name.lowercased().hasPrefix("meta-inf/") || record.name == manifestPath
        }
    }

    /// Always read the original, including when another window already
    /// holds a plain copy. Enforce the limit on both declared and actual bytes.
    private static func manifest(at url: URL) throws -> Manifest? {
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil),
              let entry = archive.file(at: manifestPath) else { return nil }
        let part = try ArchiveEntryReader.read(
            entry, in: archive, limit: min(DocumentByteLimit.current, manifestLimit), holdingToDeclaredSize: true
        )
        guard part.data.count == entry.uncompressedSize, part.checksum == entry.checksum else { throw Failure.damaged }
        return try Manifest.read(part.data)
    }

    // MARK: The Manifest

    /// The cipher an entry is encrypted with.
    private enum Cipher {
        case aesCBC
        case blowfishCFB
    }

    /// What opens one entry.
    private struct Settings {
        var cipher: Cipher
        var initialisationVector: [UInt8]
        var salt: [UInt8]
        var rounds: Int
        var keyLength: Int
        /// The start key's digest: SHA-256 rather than SHA-1.
        var startKeyIsSHA256: Bool
        /// The checksum's digest: SHA-256 rather than SHA-1.
        var checksumIsSHA256: Bool
        var checksum: [UInt8]
        /// The entry's size once inflated.
        var size: Int
    }

    /// Decode only the names and lengths defined by the declared algorithms.
    /// An absent optional size has a default. An invalid one has none.
    private static func settings(from fields: [String: String]) -> Settings? {
        let algorithm = fields["algorithm-name"] ?? ""
        let cipher: Cipher
        guard let length = Int(fields["derived-key-size"] ?? "16") else { return nil }
        if algorithm == "Blowfish CFB" || algorithm == namespace + "#blowfish" {  // l10n: no (a cipher name)
            guard (4...56).contains(length) else { return nil }
            cipher = .blowfishCFB
        } else {
            guard [16, 24, 32].contains(length),
                  algorithm == "http://www.w3.org/2001/04/xmlenc#aes\(length * 8)-cbc" else { return nil }
            cipher = .aesCBC
        }
        let start = fields["start-key-generation-name"] ?? "SHA1"
        // LibreOffice has used both the XML Signature and XML Encryption
        // identifiers for SHA-256. Both occur in the public samples.
        let signature = "http://www.w3.org/2000/09/xmldsig#"
        let sha256 = start == signature + "sha256" || start == "http://www.w3.org/2001/04/xmlenc#sha256"
        let digest = (fields["checksum-type"] ?? "").lowercased()
        let checksum256 = digest == namespace + "#sha256-1k"
        let derivation = fields["key-derivation-name"]
        guard derivation == "PBKDF2" || derivation == namespace + "#pbkdf2",
              start == "SHA1" || start == signature + "sha1" || sha256,
              Int(fields["start-key-size"] ?? (sha256 ? "32" : "20")) == (sha256 ? 32 : 20),
              digest == "sha1/1k" || digest == namespace + "#sha1-1k" || checksum256,
              let rounds = fields["iteration-count"].flatMap(Int.init), (1...1_000_000).contains(rounds),
              let size = fields["size"].flatMap(Int.init), size >= 0, size <= DocumentByteLimit.current,
              let encoded = fields["salt"], encoded.utf8.count <= 1368,
              let salt = Data(base64Encoded: encoded), (1...1024).contains(salt.count),
              let vector = fields["initialisation-vector"].flatMap({ Data(base64Encoded: $0) }),
              vector.count == (cipher == .aesCBC ? 16 : 8),
              let checksum = fields["checksum"].flatMap({ Data(base64Encoded: $0) }),
              checksum.count == (checksum256 ? 32 : 20) else { return nil }
        return Settings(
            cipher: cipher, initialisationVector: [UInt8](vector), salt: [UInt8](salt), rounds: rounds, keyLength: length,
            startKeyIsSHA256: sha256, checksumIsSHA256: checksum256, checksum: [UInt8](checksum), size: size
        )
    }

    // MARK: Decrypting

    /// The plain package made from the encrypted one at `url`.
    /// - Throws: `Failure`, and `ZipDecryptor.Failure` for the archive's limits.
    package static func decrypt(archiveAt url: URL, password: Secret) throws -> Data {
        guard let manifest = try manifest(at: url), manifest.protection != .none else { throw Failure.damaged }
        guard manifest.protection == .openable else { throw Failure.unsupported }
        // The root and virtual folders need no ZIP entries. Every actual
        // file outside META-INF other than mimetype needs one declaration.
        guard let type = manifest.mediaType, type.hasPrefix("application/vnd.oasis.opendocument."),
              manifest.files.contains("content.xml") else { throw Failure.damaged }
        var remaining = manifest.files.filter { !$0.hasSuffix("/") }
        let plainManifest = try manifest.withoutEncryption()
        // The bytes of the password that open the first entry serve the rest.
        var chosen: [UInt8]?
        var wroteManifest = false
        let data = try ZipDecryptor.rewrite(archiveAt: url, limit: DocumentByteLimit.current, first: "mimetype") { record, stored in
            var record = record
            if record.name == manifestPath {
                wroteManifest = true
                record.uncompressedSize = UInt64(plainManifest.count)
                return ZipDecryptor.PlainEntry(record: record, method: 0, checksum: plainManifest.crc32(checksum: 0), data: plainManifest)
            }
            if record.name == "mimetype" {
                guard record.method == 0, stored.elementsEqual(type.utf8) else { throw Failure.damaged }
            } else if record.isFolder {
                guard record.uncompressedSize == 0 else { throw Failure.damaged }
            } else if remaining.remove(record.name) == nil, !record.name.hasPrefix("META-INF/") {
                throw Failure.damaged
            }
            guard let settings = manifest.encrypted[record.name] else {
                return ZipDecryptor.PlainEntry(record: record, method: record.method, checksum: record.checksum, data: stored)
            }
            // An encrypted entry is stored: its compression is inside it.
            guard record.method == 0 else { throw Failure.damaged }
            // Allow for the input, cipher and output buffers while the
            // archive and its earlier parts are still in memory.
            guard stored.count <= DocumentByteLimit.standard / 2 else { throw ZipDecryptor.Failure.tooLarge }
            let candidates = chosen.map { [$0] } ?? PasswordEncoding.candidates(for: password, scheme: .utf8)
            for candidate in candidates {
                guard let deflated = try open([UInt8](stored), settings: settings, password: candidate) else { continue }
                chosen = candidate
                record.uncompressedSize = UInt64(settings.size)
                // Even a declared size of zero must match the bytes. An
                // incorrect zero would silently erase the part on removal.
                let crc = try ZipDecryptor.checkedChecksum(of: deflated, method: 8, size: record.uncompressedSize)
                return ZipDecryptor.PlainEntry(record: record, method: 8, checksum: crc, data: deflated)
            }
            // A wrong password fails the first entry; a later one is damaged.
            throw chosen == nil ? Failure.wrongPassword : Failure.damaged
        }
        guard wroteManifest, chosen != nil, remaining.isEmpty else { throw Failure.damaged }
        return data
    }

    /// The deflated bytes `stored` decrypts to with `password`, or nil when
    /// the checksum says the password is not this file's.
    private static func open(_ stored: [UInt8], settings: Settings, password: [UInt8]) throws -> Data? {
        let startKey = settings.startKeyIsSHA256 ? Array(SHA256.hash(data: password)) : Array(Insecure.SHA1.hash(data: password))
        let key = try ZipDecryptor.derivedKey(startKey, salt: settings.salt, rounds: settings.rounds, length: settings.keyLength)
        var plain: [UInt8]
        switch settings.cipher {
        case .aesCBC:
            guard !stored.isEmpty, stored.count % 16 == 0 else { throw Failure.damaged }
            plain = try OfficeCryptoDecryptor.aesDecrypt(stored, key: key, iv: settings.initialisationVector, ecb: false)
            // The last byte counts the padding (W3C's, as LibreOffice writes it).
            guard let padding = plain.last.map(Int.init), (1...16).contains(padding), padding <= plain.count else { return nil }
            plain.removeLast(padding)
        case .blowfishCFB:
            plain = try blowfishDecrypt(stored, key: key, iv: settings.initialisationVector)
        }
        let head = Array(plain.prefix(checksummedBytes))
        let digest = settings.checksumIsSHA256 ? Array(SHA256.hash(data: head)) : Array(Insecure.SHA1.hash(data: head))
        return digest == settings.checksum ? Data(plain) : nil
    }

    /// `bytes` decrypted with Blowfish in 8-byte cipher feedback, which
    /// `CCCrypt` has no option for.
    private static func blowfishDecrypt(_ bytes: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        var cryptor: CCCryptorRef?
        guard CCCryptorCreateWithMode(
            CCOperation(kCCDecrypt), CCMode(kCCModeCFB), CCAlgorithm(kCCAlgorithmBlowfish), CCPadding(ccNoPadding),
            iv, key, key.count, nil, 0, 0, 0, &cryptor
        ) == kCCSuccess, let cryptor else { throw Failure.damaged }
        defer { CCCryptorRelease(cryptor) }
        var output = [UInt8](repeating: 0, count: bytes.count)
        var produced = 0
        guard CCCryptorUpdate(cryptor, bytes, bytes.count, &output, output.count, &produced) == kCCSuccess,
              produced == bytes.count else { throw Failure.damaged }
        return output
    }

    // MARK: Reading and Updating the Manifest

    /// Record one file at a time. A child's attributes can only describe
    /// its own parent, and no second entry can silently replace the first.
    private final class Manifest: NSObject, XMLParserDelegate {
        private let source: Data
        private(set) var files: Set<String> = []
        private(set) var mediaType: String?
        private(set) var encrypted: [String: Settings] = [:]
        private(set) var protection: Protection = .none
        private var depth = 0
        private var path: String?
        private var fields: [String: String] = [:]
        /// XMLParser reports the namespace of each element but passes
        /// attributes with prefixes. A nested declaration can rebind one.
        private var prefixes: [String: [Bool]] = [:]
        private var children: Set<String> = []
        private var inEncryption = false
        private var invalid = false
        private var work = 0
        private var size = 0

        /// Retain the original XML so unrelated attributes and comments
        /// survive removal exactly as their writer spelled them.
        private init(_ data: Data) { source = data }

        /// A partial parse is never a list of the parts to decrypt.
        static func read(_ data: Data) throws -> Manifest {
            guard XMLInputGuard.problem(with: data) == nil else { throw Failure.damaged }
            let result = Manifest(data)
            let parser = XMLParser.untrusted(data, delegate: result, namespaces: true)
            parser.shouldReportNamespacePrefixes = true
            guard parser.parse(), parser.parserError == nil, result.depth == 0 else { throw Failure.damaged }
            if result.protection == .openable, result.invalid || result.encrypted.isEmpty {
                result.protection = .unknown
            }
            return result
        }

        /// Remember which attribute prefixes currently belong to the manifest.
        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            prefixes[prefix, default: []].append(namespaceURI == namespace)
        }

        /// Restore the enclosing declaration when leaving a nested element.
        func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
            _ = prefixes[prefix]?.popLast()
        }

        /// Keep the start key's length separate from the derived key's.
        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes attributesByName: [String: String]
        ) {
            depth += 1
            if depth == 1 {
                invalid = name != "manifest" || namespaceURI != namespace
                return
            }
            if namespaceURI != namespace { invalid = true }
            var attributes: [String: String] = [:]
            for (key, value) in attributesByName {
                guard let colon = key.firstIndex(of: ":"), prefixes[String(key[..<colon])]?.last == true else { continue }
                let field = String(key[key.index(after: colon)...])
                if attributes.updateValue(value, forKey: field) != nil { invalid = true }
            }
            switch name {
            case "file-entry":
                guard depth == 2, attributes["media-type"] != nil, let value = attributes["full-path"], !value.isEmpty,
                      files.insert(value).inserted else { invalid = true; return }
                guard files.count <= ZipDecryptor.largestEntryCount + 1 else { parser.abortParsing(); return }
                path = value
                if value == "/" { mediaType = attributes["media-type"] }
                fields["size"] = attributes["size"]
            case "encryption-data":
                if protection == .none { protection = .openable }
                guard depth == 3, let path, !path.hasSuffix("/"), encrypted[path] == nil else { invalid = true; return }
                inEncryption = true
                fields["checksum"] = attributes["checksum"]
                fields["checksum-type"] = attributes["checksum-type"]
            default:
                guard inEncryption else { return }
                guard depth == 4, children.insert(name).inserted else { invalid = true; return }
                switch name {
                case "algorithm":
                    fields["algorithm-name"] = attributes["algorithm-name"]
                    fields["initialisation-vector"] = attributes["initialisation-vector"]
                case "key-derivation":
                    fields["key-derivation-name"] = attributes["key-derivation-name"]
                    fields["derived-key-size"] = attributes["key-size"]
                    fields["iteration-count"] = attributes["iteration-count"]
                    fields["salt"] = attributes["salt"]
                case "start-key-generation":
                    fields["start-key-generation-name"] = attributes["start-key-generation-name"]
                    fields["start-key-size"] = attributes["key-size"]
                default: invalid = true
                }
            }
        }

        /// Charge work in blocks and lengths before addition, even on a
        /// manifest requesting the largest integer for every entry.
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { depth -= 1 }
            if name == "file-entry", depth == 2 {
                path = nil
                fields.removeAll()
                children.removeAll()
            }
            guard name == "encryption-data", depth == 3, inEncryption else { return }
            inEncryption = false
            if fields["key-derivation-name"]?.lowercased().hasSuffix("argon2id") == true {
                protection = .newer
                return
            }
            guard let path, let entry = settings(from: fields) else { invalid = true; return }
            let rounds = entry.rounds * ((entry.keyLength + 19) / 20)
            guard rounds <= mostRoundsInAll - work, entry.size <= DocumentByteLimit.current - Int64(size) else {
                invalid = true
                return
            }
            work += rounds
            size += entry.size
            encrypted[path] = entry
        }

        /// Remove only complete elements seen in the validated XML. The
        /// scanner skips comments, CDATA and quoted angle brackets. Parse
        /// the result again before writing it into the plain package.
        func withoutEncryption() throws -> Data {
            var scanner = XMLTagScanner(bytes: Array(source))
            var output = Data()
            var copied = 0
            var removed = 0
            while let tag = scanner.next() {
                guard tag.name.split(separator: ":").last == "encryption-data" else { continue }
                switch tag.kind {
                case .opening: output.append(source[copied..<tag.bytes.lowerBound])
                case .closing:
                    copied = tag.bytes.upperBound
                    removed += 1
                case .empty: throw Failure.damaged
                }
            }
            guard !scanner.isUnclear, removed == encrypted.count else { throw Failure.damaged }
            output.append(source[copied...])
            let plain = try Self.read(output)
            guard plain.protection == .none, plain.files == files, plain.mediaType == mediaType else { throw Failure.damaged }
            return output
        }
    }
}
