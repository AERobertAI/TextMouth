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

    /// Why a file could not be decrypted.
    package enum Failure: Error, Equatable, SelfDescribingCase {
        /// No encoding of the password opens it.
        case wrongPassword
        /// A scheme this reader does not open.
        case unsupported
        /// The file's bytes do not hold together.
        case damaged
    }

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
    /// The bytes of each entry its checksum covers.
    private static let checksummedBytes = 1024
    /// The most rounds of PBKDF2 an entry may ask for, and all of them
    /// together: LibreOffice asks for 100,000 each, so a file beyond these is
    /// hostile.
    private static let mostRounds = 1_000_000
    private static let mostRoundsInAll = 100_000_000

    // MARK: Looking

    /// How the file at `url` is protected, from its manifest, read from the
    /// file itself even while the book is unlocked for now. A file that is no
    /// ZIP, or has no readable manifest, is not protected.
    package static func protection(ofFileAt url: URL) -> Protection {
        guard let archive = try? Archive(url: url, accessMode: .read),
              let entry = archive.file(at: manifestPath),
              let manifest = try? ArchiveEntryReader.read(entry, in: archive, limit: DocumentByteLimit.current).data,
              let entries = try? entries(of: manifest) else { return .none }
        guard !entries.isEmpty else { return .none }
        if entries.values.contains(where: { $0.isArgon2 }) { return .newer }
        return entries.values.allSatisfy { $0.settings != nil } ? .openable : .unknown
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

    /// An encrypted entry of the manifest.
    private struct Encrypted {
        /// The key derivation is Argon2id.
        var isArgon2 = false
        /// How it opens, or nil for a scheme not read here.
        var settings: Settings?
    }

    /// The manifest's encrypted entries, by path.
    private static func entries(of manifest: Data) throws -> [String: Encrypted] {
        guard XMLInputGuard.problem(with: manifest) == nil else { return [:] }
        let collector = ManifestCollector()
        XMLParser.untrusted(manifest, delegate: collector, namespaces: true).parse()
        return collector.entries.mapValues { element in
            Encrypted(
                isArgon2: element["key-derivation-name"]?.contains("argon2") == true,
                settings: settings(from: element)
            )
        }
    }

    /// The settings the attributes of one entry's elements give, or nil when
    /// the scheme is not one read here.
    private static func settings(from attributes: [String: String]) -> Settings? {
        let algorithm = attributes["algorithm-name"] ?? ""
        let cipher: Cipher
        if algorithm.hasSuffix("#aes256-cbc") || algorithm.hasSuffix("#aes192-cbc") || algorithm.hasSuffix("#aes128-cbc") {
            cipher = .aesCBC
        } else if algorithm == "Blowfish CFB" || algorithm.hasSuffix("#blowfish-cfb") {  // l10n: no (the manifest's name)
            cipher = .blowfishCFB
        } else {
            return nil
        }
        // Without a name the start key is SHA-1, and a key is 16 bytes.
        let startKey = attributes["start-key-generation-name"] ?? "SHA1"
        let checksumType = (attributes["checksum-type"] ?? "").lowercased()
        let keyLength = attributes["derived-key-size"].flatMap(Int.init) ?? 16
        guard attributes["key-derivation-name"] == "PBKDF2",
              startKey == "SHA1" || startKey.hasSuffix("#sha1") || startKey.hasSuffix("#sha256"),
              checksumType.contains("sha1") || checksumType.contains("sha256"),
              let vector = attributes["initialisation-vector"].flatMap({ Data(base64Encoded: $0) }),
              let salt = attributes["salt"].flatMap({ Data(base64Encoded: $0) }),
              let checksum = attributes["checksum"].flatMap({ Data(base64Encoded: $0) }),
              let rounds = attributes["iteration-count"].flatMap(Int.init), (1...mostRounds).contains(rounds),
              (cipher == .aesCBC ? [16, 24, 32].contains(keyLength) : (4...56).contains(keyLength)),
              vector.count == (cipher == .aesCBC ? 16 : 8),
              let size = attributes["size"].flatMap(Int.init), size >= 0 else { return nil }
        return Settings(
            cipher: cipher, initialisationVector: [UInt8](vector), salt: [UInt8](salt), rounds: rounds, keyLength: keyLength,
            startKeyIsSHA256: startKey.hasSuffix("#sha256"), checksumIsSHA256: checksumType.contains("sha256"),
            checksum: [UInt8](checksum), size: size
        )
    }

    // MARK: Decrypting

    /// The plain package made from the encrypted one at `url`.
    /// - Throws: `Failure`, and `ZipDecryptor.Failure` for the archive's limits.
    package static func decrypt(archiveAt url: URL, password: Secret) throws -> Data {
        // A second window must verify its password against the original too.
        guard let archive = try? Archive(url: url, accessMode: .read),
              let entry = archive.file(at: manifestPath),
              let manifest = try? ArchiveEntryReader.read(entry, in: archive, limit: DocumentByteLimit.current).data
        else { throw Failure.damaged }
        let encrypted = try entries(of: manifest)
        guard !encrypted.isEmpty else { throw Failure.damaged }
        var rounds = 0
        var sizes = 0
        for one in encrypted.values {
            guard let settings = one.settings else { throw Failure.unsupported }
            rounds += settings.rounds
            sizes = sizes.addingReportingOverflow(settings.size).partialValue
            guard rounds <= mostRoundsInAll, settings.size <= ZipDecryptor.largestArchive,
                  sizes <= ZipDecryptor.largestArchive else { throw Failure.unsupported }
        }
        let plainManifest = try withoutEncryption(manifest)
        // The bytes of the password that open the first entry serve the rest.
        var chosen: [UInt8]?
        var opened = 0
        let data = try ZipDecryptor.rewrite(archiveAt: url) { record, stored in
            var record = record
            if record.name.caseInsensitiveCompare(manifestPath) == .orderedSame {
                record.uncompressedSize = UInt64(plainManifest.count)
                return ZipDecryptor.PlainEntry(record: record, method: 0, checksum: plainManifest.crc32(checksum: 0), data: plainManifest)
            }
            guard let settings = encrypted[record.name]?.settings else {
                return ZipDecryptor.PlainEntry(record: record, method: record.method, checksum: record.checksum, data: stored)
            }
            // An encrypted entry is stored: its compression is inside it.
            guard record.method == 0 else { throw Failure.damaged }
            let candidates = chosen.map { [$0] } ?? PasswordEncoding.candidates(for: password, scheme: .utf8)
            for candidate in candidates {
                guard let deflated = try open([UInt8](stored), settings: settings, password: candidate) else { continue }
                chosen = candidate
                opened += 1
                record.uncompressedSize = UInt64(settings.size)
                // An empty entry's deflate stream holds nothing to check.
                if settings.size == 0 {
                    return ZipDecryptor.PlainEntry(record: record, method: 0, checksum: 0, data: Data())
                }
                return ZipDecryptor.PlainEntry(
                    record: record, method: 8, checksum: try checksum(of: deflated, inflatingTo: settings.size), data: deflated
                )
            }
            // A wrong password fails the first entry; a later one is damaged.
            throw chosen == nil ? Failure.wrongPassword : Failure.damaged
        }
        guard opened == encrypted.count else { throw Failure.damaged }
        return data
    }

    /// The deflated bytes `stored` decrypts to with `password`, or nil when
    /// the checksum says the password is not this file's.
    private static func open(_ stored: [UInt8], settings: Settings, password: [UInt8]) throws -> Data? {
        let startKey = settings.startKeyIsSHA256 ? Array(SHA256.hash(data: password)) : Array(Insecure.SHA1.hash(data: password))
        let key = try derivedKey(startKey, salt: settings.salt, rounds: settings.rounds, length: settings.keyLength)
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

    /// PBKDF2-HMAC-SHA1 of the start key.
    package static func derivedKey(_ startKey: [UInt8], salt: [UInt8], rounds: Int, length: Int) throws -> [UInt8] {
        var key = [UInt8](repeating: 0, count: length)
        let status = key.withUnsafeMutableBufferPointer { out in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), startKey.map { Int8(bitPattern: $0) }, startKey.count,
                salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), UInt32(rounds), out.baseAddress, out.count
            )
        }
        guard status == kCCSuccess else { throw Failure.damaged }
        return key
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

    /// The CRC-32 of what `deflated` inflates to, which must be `size` bytes.
    private static func checksum(of deflated: Data, inflatingTo size: Int) throws -> UInt32 {
        var produced = 0
        do {
            let crc = try Data.decompress(
                size: Int64(deflated.count), bufferSize: 65_536, skipCRC32: false,
                provider: { position, count in
                    deflated.subdata(in: Int(position)..<min(Int(position) + count, deflated.count))
                },
                consumer: { chunk in
                    produced += chunk.count
                    guard produced <= size else { throw Failure.damaged }
                }
            )
            guard produced == size else { throw Failure.damaged }
            return crc
        } catch {
            throw Failure.damaged
        }
    }

    /// The manifest without its `encryption-data` elements.
    private static func withoutEncryption(_ manifest: Data) throws -> Data {
        guard let text = String(data: manifest, encoding: .utf8) else { throw Failure.unsupported }
        // Each part is bounded, so a hostile manifest of tags that never close
        // costs no more than its length times a few thousand.
        let pattern = "<((?:[\\w.-]{1,40}:)?encryption-data)\\b[^>]{0,4096}?(?:/>|>.{0,4096}?</\\1\\s{0,40}>)"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else {
            throw Failure.damaged
        }
        let range = NSRange(text.startIndex..., in: text)
        return Data(expression.stringByReplacingMatches(in: text, range: range, withTemplate: "").utf8)
    }
}

// MARK: - Reading the Manifest

/// Collects, for each file entry that has `encryption-data`, the attributes of
/// that element and of the ones inside it, by their local names, with the
/// entry's path and size.
private final class ManifestCollector: NSObject, XMLParserDelegate {
    /// The attributes of each encrypted entry, by its path.
    private(set) var entries: [String: [String: String]] = [:]
    /// The path and size of the file entry being read.
    private var path: String?
    private var size: String?

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = Self.local(elementName)
        let attributes = Dictionary(attributeDict.map { (Self.local($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        if name == "file-entry" {
            path = attributes["full-path"]
            size = attributes["size"]
            return
        }
        guard let path else { return }
        if name == "encryption-data" {
            entries[path] = attributes.merging(["size": size ?? ""]) { first, _ in first }
            return
        }
        guard entries[path] != nil, ["algorithm", "key-derivation", "start-key-generation"].contains(name) else { return }
        // The derived key's length and the start key's are both `key-size`.
        for (key, value) in attributes {
            let stored = key == "key-size" && name == "key-derivation" ? "derived-key-size" : key
            entries[path]?[stored] = value
        }
    }

    /// A name without its namespace prefix.
    private static func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case (`SelfDescribingCase`):
/// what a log line and a test's failure print, never what a reader is told.
extension OpenDocumentDecryptor.Failure {
    package var description: String {
        switch self {
        case .wrongPassword: return "wrongPassword"  // l10n: no (log text)
        case .unsupported: return "unsupported"  // l10n: no (log text)
        case .damaged: return "damaged"  // l10n: no (log text)
        }
    }
}
