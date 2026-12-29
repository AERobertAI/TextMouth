import CommonCrypto
import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Opening an OpenDocument File With a Password

/// Decrypts the OpenDocument files (.odt, .ods, .odp) that LibreOffice and
/// OpenOffice save with a password (FR41, FU138). Both forms defined by
/// OpenDocument and LibreOffice are read:
/// - **Per-entry encryption** (OpenDocument 1.2/1.3 part 3, §3.4): each entry
///   is compressed and encrypted separately with AES-CBC or Blowfish-CFB and a
///   PBKDF2-HMAC-SHA1 key derived from a SHA-1 or SHA-256 start key, verified
///   by a 1 KiB checksum. Decrypting leaves the deflated bytes, so the plain
///   package keeps each entry's compressed data and loses only the manifest's
///   `encryption-data`.
/// - **Wholesome encryption** (LibreOffice 24.2+ / OASIS OFFICE-4153): the
///   outer package holds one stored `encrypted-package` entry containing the
///   raw-deflated inner ZIP package encrypted with AES-GCM (12-byte nonce
///   prepended to ciphertext and 16-byte tag) using a key derived by Argon2id
///   (or PBKDF2) from the start key. A wrong password fails GCM authentication,
///   and Remove Password writes the validated inner package verbatim.
package enum OpenDocumentDecryptor {

    /// All three Office readers report the same failures to the password panel.
    package typealias Failure = OfficeCryptoDecryptor.Failure

    /// How a package is protected.
    package enum Protection: Equatable, Sendable {
        /// No entry is encrypted.
        case none
        /// Encrypted by schemes this reader opens.
        case openable
        /// Encrypted by schemes it does not know or parameters past its limits.
        case unknown
    }

    /// The path of the manifest, found without regard to case.
    private static let manifestPath = "META-INF/manifest.xml"
    /// The single encrypted entry of a wholesome-encrypted package (OFFICE-4153).
    private static let encryptedPackagePath = "encrypted-package"
    /// ODF 1.3, part 2, §4.16 also uses this namespace in the long
    /// spellings of its algorithms. A matching suffix alone is ambiguous.
    private static let namespace = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"
    /// LibreOffice's extension namespace used for `loext:argon2-*` attributes.
    private static let loextNamespace = "urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0"
    /// Argon2id KDF identifiers accepted by LibreOffice (`ManifestDefines.hxx`).
    private static let argon2idLibreOfficeName = "urn:org:documentfoundation:names:experimental:office:manifest:argon2id"
    private static let argon2idODF15Name = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.5#argon2id"
    /// AES-GCM nonce and authentication tag lengths (W3C xmlenc-core1 / NSS).
    private static let gcmNonceSize = 12
    private static let gcmTagSize = 16
    /// The bytes of each entry its checksum covers.
    private static let checksummedBytes = 1024
    /// A manifest is a list of parts, not the text of the book. Bound
    /// both that list and the total work of its key derivations before
    /// opening even one part. A SHA-1 derivation produces 20 bytes per block.
    private static let manifestLimit: Int64 = 4_000_000
    private static let mostRoundsInAll = 20_000_000
    /// Total Argon2id memory*passes work allowed across a single manifest.
    private static let maxTotalArgon2Work = Argon2id.maxMemoryKiB * Argon2id.maxIterations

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
        ZipCentralDirectory.canRewritePlain(url) { record in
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
    private enum Cipher: Equatable {
        case aesCBC
        case aesGCM
        case blowfishCFB
    }

    /// The key derivation function an entry declares.
    private enum KeyDerivation: Equatable {
        case pbkdf2(rounds: Int)
        case argon2id(iterations: Int, memoryKiB: Int, lanes: Int)
    }

    /// What opens one entry.
    private struct Settings {
        var cipher: Cipher
        var derivation: KeyDerivation
        var initialisationVector: [UInt8]
        var salt: [UInt8]
        var keyLength: Int
        /// The start key's digest: SHA-256 rather than SHA-1.
        var startKeyIsSHA256: Bool
        /// The checksum's digest: SHA-256 rather than SHA-1 (unused for AES-GCM).
        var checksumIsSHA256: Bool
        /// The 1 KiB checksum for non-AEAD ciphers, or nil for AES-GCM.
        var checksum: [UInt8]?
        /// The entry's size once inflated.
        var size: Int
    }

    /// Decode only the names and lengths defined by the declared algorithms.
    /// An absent optional size has a default. An invalid one has none.
    private static func settings(from fields: [String: String]) -> Settings? {
        let algorithm = fields["algorithm-name"] ?? ""
        let cipher: Cipher
        let ivLength: Int
        guard let length = Int(fields["derived-key-size"] ?? "16") else { return nil }
        if algorithm == "Blowfish CFB" || algorithm == namespace + "#blowfish" {  // l10n: no (a cipher name)
            guard (4...56).contains(length) else { return nil }
            cipher = .blowfishCFB
            ivLength = 8
        } else if [16, 24, 32].contains(length),
                  algorithm == "http://www.w3.org/2001/04/xmlenc#aes\(length * 8)-cbc" {
            cipher = .aesCBC
            ivLength = 16
        } else if [16, 24, 32].contains(length),
                  algorithm == "http://www.w3.org/2009/xmlenc11#aes\(length * 8)-gcm" {
            cipher = .aesGCM
            ivLength = gcmNonceSize
        } else {
            return nil
        }

        let start = fields["start-key-generation-name"] ?? "SHA1"
        // LibreOffice has used both the XML Signature and XML Encryption
        // identifiers for SHA-256. Both occur in the public samples.
        let signature = "http://www.w3.org/2000/09/xmldsig#"
        let sha256 = start == signature + "sha256" || start == "http://www.w3.org/2001/04/xmlenc#sha256"
        guard start == "SHA1" || start == signature + "sha1" || sha256,
              Int(fields["start-key-size"] ?? (sha256 ? "32" : "20")) == (sha256 ? 32 : 20) else { return nil }

        let checksumIsSHA256: Bool
        let checksumBytes: [UInt8]?
        if cipher == .aesGCM {
            // AEAD authenticates the stream with its GCM tag; no 1 KiB checksum is used.
            guard fields["checksum"] == nil, fields["checksum-type"] == nil else { return nil }
            checksumIsSHA256 = false
            checksumBytes = nil
        } else {
            let digest = (fields["checksum-type"] ?? "").lowercased()
            let checksum256 = digest == namespace + "#sha256-1k"
            guard digest == "sha1/1k" || digest == namespace + "#sha1-1k" || checksum256,
                  let checksum = fields["checksum"].flatMap({ Data(base64Encoded: $0) }),
                  checksum.count == (checksum256 ? 32 : 20) else { return nil }
            checksumIsSHA256 = checksum256
            checksumBytes = [UInt8](checksum)
        }

        let derivation: KeyDerivation
        let derivationName = fields["key-derivation-name"]
        if derivationName == "PBKDF2" || derivationName == namespace + "#pbkdf2" {
            guard fields["argon2-iterations"] == nil, fields["argon2-memory"] == nil, fields["argon2-lanes"] == nil,
                  let rounds = fields["iteration-count"].flatMap(Int.init), (1...1_000_000).contains(rounds) else { return nil }
            derivation = .pbkdf2(rounds: rounds)
        } else if derivationName == argon2idLibreOfficeName || derivationName == argon2idODF15Name {
            guard fields["iteration-count"] == nil,
                  let iterations = fields["argon2-iterations"].flatMap(Int.init),
                  let memoryKiB = fields["argon2-memory"].flatMap(Int.init),
                  let lanes = fields["argon2-lanes"].flatMap(Int.init),
                  Argon2id.accepts(iterations: iterations, memoryKiB: memoryKiB, lanes: lanes, outputLength: length) else {
                return nil
            }
            derivation = .argon2id(iterations: iterations, memoryKiB: memoryKiB, lanes: lanes)
        } else {
            return nil
        }

        guard let size = fields["size"].flatMap(Int.init), size >= 0, size <= DocumentByteLimit.current,
              let encoded = fields["salt"], encoded.utf8.count <= 1368,
              let salt = Data(base64Encoded: encoded), (1...Argon2id.maxSaltLength).contains(salt.count),
              let vector = fields["initialisation-vector"].flatMap({ Data(base64Encoded: $0) }),
              vector.count == ivLength else { return nil }
        return Settings(
            cipher: cipher, derivation: derivation, initialisationVector: [UInt8](vector), salt: [UInt8](salt),
            keyLength: length, startKeyIsSHA256: sha256, checksumIsSHA256: checksumIsSHA256,
            checksum: checksumBytes, size: size
        )
    }

    // MARK: Decrypting

    /// The plain package made from the encrypted one at `url`.
    /// - Throws: `Failure`, `ZipDecryptor.Failure` for archive limits,
    ///   `ImportCancelled`, or `CancellationError`.
    package static func decrypt(archiveAt url: URL, password: Secret) throws -> Data {
        guard let manifest = try manifest(at: url), manifest.protection != .none else { throw Failure.damaged }
        guard manifest.protection == .openable else { throw Failure.unsupported }
        if let settings = manifest.encrypted[encryptedPackagePath] {
            return try decryptWholesome(archiveAt: url, manifest: manifest, settings: settings, password: password)
        }
        return try decryptEntries(archiveAt: url, manifest: manifest, password: password)
    }

    /// Decrypts a wholesome-encrypted package (LibreOffice 24.2+ / OFFICE-4153):
    /// reads and verifies the outer wrapper, decrypts and inflates
    /// `encrypted-package`, and validates the inner ZIP package.
    private static func decryptWholesome(
        archiveAt url: URL, manifest: Manifest, settings: Settings, password: Secret
    ) throws -> Data {
        guard manifest.encrypted.count == 1,
              let type = manifest.encryptedPackageMediaType, type.hasPrefix("application/vnd.oasis.opendocument."),
              manifest.mediaType == nil || manifest.mediaType == type else { throw Failure.damaged }
        for path in manifest.files where path != "/" && path != encryptedPackagePath && !path.hasSuffix("/") {
            guard path.hasPrefix("META-INF/") else { throw Failure.damaged }
        }

        var sawMimetype = false
        var sawManifest = false
        var encryptedBytes: Data?
        try ZipDecryptor.inspectPlainEntries(archiveAt: url, limit: DocumentByteLimit.current) { record, stored in
            if record.name == manifestPath {
                sawManifest = true
            } else if record.name == "mimetype" {
                guard record.method == 0, stored.elementsEqual(type.utf8) else { throw Failure.damaged }
                sawMimetype = true
            } else if record.name == encryptedPackagePath {
                // An encrypted entry is stored: its compression is inside it.
                guard record.method == 0 else { throw Failure.damaged }
                guard stored.count <= DocumentByteLimit.standard / 2 else { throw ZipDecryptor.Failure.tooLarge }
                encryptedBytes = stored
            } else if record.isFolder {
                guard record.uncompressedSize == 0 else { throw Failure.damaged }
            } else if !record.name.hasPrefix("META-INF/") {
                throw Failure.damaged
            }
        }
        guard sawMimetype, sawManifest, let stored = encryptedBytes else { throw Failure.damaged }

        let storedBytes = [UInt8](stored)
        // Verify GCM framing before running an expensive key derivation.
        if settings.cipher == .aesGCM {
            guard storedBytes.count > gcmNonceSize + gcmTagSize,
                  storedBytes.prefix(gcmNonceSize).elementsEqual(settings.initialisationVector) else {
                throw Failure.damaged
            }
        }

        var deflated: Data?
        for candidate in PasswordEncoding.candidates(for: password, scheme: .utf8) {
            if let plain = try open(storedBytes, settings: settings, password: candidate) {
                deflated = plain
                break
            }
        }
        guard let deflated else { throw Failure.wrongPassword }

        let inner = try inflate(deflated, expectedSize: settings.size)
        try validateInnerPackage(inner, expectedMediaType: type)
        return inner
    }

    /// Decrypts a classic per-entry encrypted OpenDocument package by rewriting
    /// its ZIP with decrypted deflated entries and a stripped manifest.
    private static func decryptEntries(archiveAt url: URL, manifest: Manifest, password: Secret) throws -> Data {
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

    /// Inflates a raw DEFLATE stream (`deflated`) into exactly `expectedSize`
    /// bytes, bounding output so a lying stream cannot expand past the limit.
    private static func inflate(_ deflated: Data, expectedSize: Int) throws -> Data {
        guard !deflated.isEmpty, expectedSize > 0, expectedSize <= DocumentByteLimit.current else {
            throw Failure.damaged
        }
        var output = Data()
        output.reserveCapacity(expectedSize)
        do {
            _ = try Data.decompress(
                size: Int64(deflated.count), bufferSize: 65_536, skipCRC32: true,
                provider: { position, count in
                    let start = deflated.startIndex + Int(position)
                    return deflated[start..<min(start + count, deflated.endIndex)]
                },
                consumer: { chunk in
                    try ImportCancellation.throwIfCancelled()
                    guard output.count + chunk.count <= expectedSize else { throw Failure.damaged }
                    output.append(chunk)
                }
            )
        } catch where error is ImportCancelled || error is CancellationError || error is Failure {
            throw error
        } catch {
            throw Failure.damaged
        }
        guard output.count == expectedSize else { throw Failure.damaged }
        return output
    }

    /// Verifies that the decrypted inner package is a well-formed plain ZIP
    /// archive within archive limits, whose `mimetype` matches the outer
    /// package's claim and which is not itself protected.
    private static func validateInnerPackage(_ inner: Data, expectedMediaType: String) throws {
        var sawMimetype = false
        var manifestEntry: (record: ZipDirectoryRecord, stored: Data)?
        try ZipDecryptor.validatePlainArchive(inner, limit: DocumentByteLimit.current) { record, stored in
            if record.name.lowercased() == encryptedPackagePath {
                throw Failure.unsupported
            }
            if record.name == "mimetype" {
                guard record.method == 0, stored.elementsEqual(expectedMediaType.utf8) else { throw Failure.damaged }
                sawMimetype = true
            } else if record.name.lowercased() == manifestPath.lowercased() {
                manifestEntry = (record, stored)
            }
        }
        guard sawMimetype else { throw Failure.damaged }
        if let (record, stored) = manifestEntry {
            let maxManifest = UInt64(min(DocumentByteLimit.current, manifestLimit))
            guard record.uncompressedSize <= maxManifest else { throw Failure.damaged }
            let manifestData: Data
            if record.method == 0 {
                manifestData = stored
            } else if record.method == 8 {
                manifestData = try inflate(stored, expectedSize: Int(record.uncompressedSize))
            } else {
                throw Failure.damaged
            }
            let innerManifest = try Manifest.read(manifestData)
            guard innerManifest.protection == .none else { throw Failure.unsupported }
            guard innerManifest.mediaType == nil || innerManifest.mediaType == expectedMediaType else { throw Failure.damaged }
        }
        guard (try? Archive(data: inner, accessMode: .read, pathEncoding: nil)) != nil else { throw Failure.damaged }
    }

    /// The deflated bytes `stored` decrypts to with `password`, or nil when
    /// authentication or the checksum says the password is not this file's.
    private static func open(_ stored: [UInt8], settings: Settings, password: [UInt8]) throws -> Data? {
        if settings.cipher == .aesGCM {
            guard stored.count > gcmNonceSize + gcmTagSize,
                  stored.prefix(gcmNonceSize).elementsEqual(settings.initialisationVector) else {
                throw Failure.damaged
            }
        }
        let startKey = settings.startKeyIsSHA256 ? Array(SHA256.hash(data: password)) : Array(Insecure.SHA1.hash(data: password))
        let key: [UInt8]
        switch settings.derivation {
        case .pbkdf2(let rounds):
            key = try ZipDecryptor.derivedKey(startKey, salt: settings.salt, rounds: rounds, length: settings.keyLength)
        case .argon2id(let iterations, let memoryKiB, let lanes):
            do {
                key = try Argon2id.derive(
                    password: startKey, salt: settings.salt,
                    iterations: iterations, memoryKiB: memoryKiB, lanes: lanes,
                    outputLength: settings.keyLength
                )
            } catch Argon2id.Failure.unsupported {
                throw Failure.unsupported
            }
        }

        switch settings.cipher {
        case .aesGCM:
            let box: AES.GCM.SealedBox
            do {
                let nonce = try AES.GCM.Nonce(data: settings.initialisationVector)
                box = try AES.GCM.SealedBox(
                    nonce: nonce,
                    ciphertext: stored[gcmNonceSize..<(stored.count - gcmTagSize)],
                    tag: stored[(stored.count - gcmTagSize)..<stored.count]
                )
            } catch {
                throw Failure.damaged
            }
            do {
                return try AES.GCM.open(box, using: SymmetricKey(data: key))
            } catch CryptoKitError.authenticationFailure {
                return nil
            } catch {
                throw Failure.damaged
            }
        case .aesCBC:
            guard !stored.isEmpty, stored.count % 16 == 0 else { throw Failure.damaged }
            var plain = try OfficeCryptoDecryptor.aesDecrypt(stored, key: key, iv: settings.initialisationVector, ecb: false)
            // The last byte counts the padding (W3C's, as LibreOffice writes it).
            guard let padding = plain.last.map(Int.init), (1...16).contains(padding), padding <= plain.count else { return nil }
            plain.removeLast(padding)
            return verifyChecksum(plain, settings: settings)
        case .blowfishCFB:
            let plain = try blowfishDecrypt(stored, key: key, iv: settings.initialisationVector)
            return verifyChecksum(plain, settings: settings)
        }
    }

    /// Checks the 1 KiB checksum of `plain` against `settings` for non-AEAD ciphers.
    private static func verifyChecksum(_ plain: [UInt8], settings: Settings) -> Data? {
        guard let expected = settings.checksum else { return nil }
        let head = Array(plain.prefix(checksummedBytes))
        let digest = settings.checksumIsSHA256 ? Array(SHA256.hash(data: head)) : Array(Insecure.SHA1.hash(data: head))
        return digest == expected ? Data(plain) : nil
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
        /// Which recognized namespace an XML prefix currently binds to.
        private enum PrefixNamespace {
            case manifest
            case loext
            case other
        }

        private let source: Data
        private(set) var files: Set<String> = []
        private(set) var mediaType: String?
        private(set) var encryptedPackageMediaType: String?
        private(set) var encrypted: [String: Settings] = [:]
        private(set) var protection: Protection = .none
        private var depth = 0
        private var path: String?
        private var fields: [String: String] = [:]
        /// XMLParser reports the namespace of each element but passes
        /// attributes with prefixes. A nested declaration can rebind one.
        private var prefixes: [String: [PrefixNamespace]] = [:]
        private var children: Set<String> = []
        private var inEncryption = false
        private var invalid = false
        private var work = 0
        private var argon2Work = 0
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

        /// Remember which attribute prefixes currently belong to the manifest or `loext`.
        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            let mapped: PrefixNamespace
            if namespaceURI == namespace {
                mapped = .manifest
            } else if namespaceURI == loextNamespace {
                mapped = .loext
            } else {
                mapped = .other
            }
            prefixes[prefix, default: []].append(mapped)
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
            var loextAttributes: [String: String] = [:]
            for (key, value) in attributesByName {
                guard let colon = key.firstIndex(of: ":"),
                      let bound = prefixes[String(key[..<colon])]?.last else { continue }
                let field = String(key[key.index(after: colon)...])
                switch bound {
                case .manifest:
                    if attributes.updateValue(value, forKey: field) != nil { invalid = true }
                case .loext:
                    if loextAttributes.updateValue(value, forKey: field) != nil { invalid = true }
                case .other:
                    continue
                }
            }
            switch name {
            case "file-entry":
                guard depth == 2, let media = attributes["media-type"], let value = attributes["full-path"], !value.isEmpty,
                      files.insert(value).inserted else { invalid = true; return }
                guard files.count <= ZipDecryptor.largestEntryCount + 1 else { parser.abortParsing(); return }
                path = value
                if value == "/" { mediaType = media }
                if value == encryptedPackagePath { encryptedPackageMediaType = media }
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
                    for argon2Field in ["argon2-iterations", "argon2-memory", "argon2-lanes"] {
                        let fromManifest = attributes[argon2Field]
                        let fromLoext = loextAttributes[argon2Field]
                        if fromManifest != nil && fromLoext != nil {
                            invalid = true
                        } else if let value = fromManifest ?? fromLoext {
                            fields[argon2Field] = value
                        }
                    }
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
            guard let path, let entry = settings(from: fields) else { invalid = true; return }
            switch entry.derivation {
            case .pbkdf2(let rounds):
                let cost = rounds * ((entry.keyLength + 19) / 20)
                guard cost <= mostRoundsInAll - work else { invalid = true; return }
                work += cost
            case .argon2id(let iterations, let memoryKiB, _):
                let cost = memoryKiB * iterations
                guard cost <= maxTotalArgon2Work - argon2Work else { invalid = true; return }
                argon2Work += cost
            }
            guard entry.size <= DocumentByteLimit.current - Int64(size) else {
                invalid = true
                return
            }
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
