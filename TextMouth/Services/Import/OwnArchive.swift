import Foundation

// MARK: - An Archive TextMouth Unpacks Itself

/// What an import needs of one member of an archive that TextMouth unpacks
/// with a reader of its own: a RAR archive (FMT58), a 7z one (FMT60), or a
/// tar archive or a compressed file (FMT61).
protocol OwnArchiveMember {
    /// The member's path, with "/" between its parts.
    var name: String { get }
    /// Whether it is a folder, which has no bytes.
    var isDirectory: Bool { get }
    /// Whether it is a link, which no import follows or unpacks.
    var isLink: Bool { get }
    /// The size its header declares for its bytes; nil when it declares none.
    var unpackedSize: Int64? { get }
    /// Whether its bytes are encrypted.
    var isEncrypted: Bool { get }
}

extension OwnArchiveMember {
    /// Whether it is a file with bytes to unpack.
    var isFile: Bool { !isDirectory && !isLink }
}

/// What a refusal of such an archive comes to, whatever its format: what
/// the import does next, and what a password panel says.
enum OwnArchiveRefusal: Equatable {
    /// The archive, or the member being read, does not hold together.
    case damaged
    /// A password is needed and none was given.
    case passwordRequired
    /// The archive's own check says the password is wrong.
    case wrongPassword
    /// The password is wrong or the bytes are damaged, and the format
    /// cannot say which.
    case wrongPasswordOrDamaged
    /// Sound, but packed in a way the reader does not read.
    case unsupported
    /// Past what the reader holds or unpacks.
    case tooLarge
    /// One of several files that make up the archive is missing.
    case missingVolume
}

/// The error of a reader of such archives: each format has its own, with
/// its own words, and tells an import what it comes to.
protocol OwnArchiveError: Error {
    /// What the refusal comes to.
    var refusal: OwnArchiveRefusal { get }
    /// The refusals of an archive's stand-in (`ArchiveStandIn`): more members
    /// than it lists, a member past its size, and a name it cannot hold.
    static var tooManyMembers: Self { get }
    static var memberTooLarge: Self { get }
    static var unusableName: Self { get }
}

/// An archive TextMouth unpacks with a reader of its own, listed when it is
/// opened. The stand-in, a collection's password and size questions, and
/// the extraction straight to disk are written once against this, so every
/// such format takes the same paths.
protocol OwnArchive: AnyObject {
    associatedtype Member: OwnArchiveMember
    associatedtype Failure: OwnArchiveError

    /// The members, in the archive's order.
    var members: [Member] { get }
    /// Whether the archive's headers are encrypted, so that reading them
    /// has already proven the password.
    var headersAreEncrypted: Bool { get }

    /// Unpacks the member at `index`, passing its bytes to `sink` a piece
    /// at a time, and checks them against the archive's own record once all
    /// are passed on. `limit` is the most bytes the member may hold.
    func unpack(memberAt index: Int, limit: Int64, sink: (ArraySlice<UInt8>) throws -> Void) throws

    /// The index of the encrypted file that unpacks with the fewest bytes,
    /// its own and those of the files packed before it that are unpacked on
    /// the way; nil when no encrypted file can be unpacked.
    var quickestProof: Int? { get }
}

extension OwnArchive {
    /// Whether any of its files is encrypted.
    var hasEncryptedFile: Bool { members.contains { $0.isFile && $0.isEncrypted } }

    /// The paths of its files.
    var filePaths: [String] { members.lazy.filter(\.isFile).map(\.name) }

    /// What its headers declare, for a budget (`ArchiveInspection`).
    var inspection: ArchiveInspection { ArchiveInspection(of: self) }

    /// Proves that the password it was opened with fits, by unpacking the
    /// encrypted file that is quickest to unpack (`quickestProof`), whose
    /// bytes go nowhere: RAR 5 says so by a check value before the first
    /// byte, and RAR 3, RAR 4, and 7z only by a file's checksum
    /// (`OwnArchiveRefusal.wrongPasswordOrDamaged`). An archive whose
    /// headers the password opened, with no encrypted file, is proven.
    /// - Throws: what `unpack` throws.
    func provePassword() throws {
        guard let quickest = quickestProof else { return }
        try unpack(memberAt: quickest, limit: .max) { _ in }
    }
}

// MARK: - Telling and Opening Them

/// The archives TextMouth unpacks with readers of its own.
enum OwnArchives {
    /// The formats.
    enum Kind: Equatable {
        case rar
        case sevenZip
        /// A tar archive, plain or compressed, or one file compressed alone
        /// by gzip, bzip2, xz, or Zstandard (FMT61): a compressed stream is
        /// told by its first bytes too, and its file's name says which it
        /// holds (`TarArchive.singleFileName(of:)`).
        case tar
    }

    /// The format of the file at `url`, told by its first bytes; nil for
    /// any other file, and for one that cannot be read. Only those bytes
    /// are read (a kilobyte at most), so asking this of every archive a
    /// reader opens costs nothing; a self-extracting RAR archive, whose
    /// signature lies behind a program, answers nil here and is found by
    /// `RARArchive.isRAR(fileAt:)`.
    static func kind(ofFileAt url: URL) -> Kind? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Two tar blocks: an empty tar archive's two zero blocks.
        let start = Array((try? handle.read(upToCount: 2 * TarHeader.blockSize)) ?? Data())
        if start.starts(with: RARArchive.signature) { return .rar }
        if start.starts(with: SevenZipArchive.signature) { return .sevenZip }
        if StreamCompression(start: Array(start.prefix(StreamCompression.signatureLength))) != nil
            || TarArchive.startsPlainArchive(start) {
            return .tar
        }
        return nil
    }

    /// Opens the archive at `url`, with `password` when it has one: a 7z or
    /// tar archive by its first bytes, and anything else as a RAR archive,
    /// whose reader also finds a signature behind a self-extracting program.
    /// - Throws: the reader's own error (`RARError`, `SevenZipError`, `TarError`).
    static func open(at url: URL, password: String? = nil) throws -> any OwnArchive {
        switch kind(ofFileAt: url) {
        case .sevenZip: return try SevenZipArchive(fileAt: url, password: password)
        case .tar: return try TarArchive(fileAt: url)
        case .rar, nil: return try RARArchive(volumes: RARFileVolumes(first: url), password: password)
        }
    }

    /// The refusal of the protected archive at `url` that no one can be
    /// asked the password of, in its own format's words. A tar archive
    /// keeps no password, so it is never asked here.
    static func passwordRequired(forFileAt url: URL) -> any Error {
        kind(ofFileAt: url) == .sevenZip ? SevenZipError.passwordRequired : RARError.passwordRequired
    }
}

// MARK: - RAR

extension RARMember: OwnArchiveMember {
    var isEncrypted: Bool { encryption != nil }
}

extension RARArchive: OwnArchive {
    typealias Failure = RARError

    var quickestProof: Int? { CollectionArchive.quickestProof(among: members) }
}

extension RARError: OwnArchiveError {
    var refusal: OwnArchiveRefusal {
        switch self {
        case .notRAR, .damaged, .truncated, .checksumMismatch, .endOfInput: return .damaged
        case .passwordRequired: return .passwordRequired
        case .wrongPassword: return .wrongPassword
        case .wrongPasswordOrDamaged: return .wrongPasswordOrDamaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        case .missingVolume: return .missingVolume
        }
    }

    static var tooManyMembers: RARError { .tooLarge(.count) }
    static var memberTooLarge: RARError { .tooLarge(.member) }
    static var unusableName: RARError { .damaged(.fileHeader) }
}

// MARK: - 7z

extension SevenZipMember: OwnArchiveMember {
    var unpackedSize: Int64? { size }
}

extension SevenZipArchive: OwnArchive {
    typealias Failure = SevenZipError

    /// A folder's files are packed as one stream, so a file costs the
    /// files before it in its folder and its own. One pass, linear.
    var quickestProof: Int? {
        var quickest: (index: Int, cost: Int64)?
        for (index, member) in members.enumerated() where member.isFile && member.isEncrypted && member.folder != nil {
            let cost = ArchiveInspection.saturatingSum(member.offsetInFolder, member.size)
            if quickest.map({ cost < $0.cost }) ?? true { quickest = (index, cost) }
        }
        return quickest?.index
    }
}

extension SevenZipError: OwnArchiveError {
    var refusal: OwnArchiveRefusal {
        switch self {
        case .notSevenZip, .damaged, .truncated, .checksumMismatch: return .damaged
        case .passwordRequired: return .passwordRequired
        case .wrongPasswordOrDamaged: return .wrongPasswordOrDamaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        }
    }

    static var tooManyMembers: SevenZipError { .tooLarge(.count) }
    static var memberTooLarge: SevenZipError { .tooLarge(.member) }
    static var unusableName: SevenZipError { .damaged(.header) }
}

// MARK: - tar

extension TarMember: OwnArchiveMember {
    var isDirectory: Bool { kind == .directory }
    var isLink: Bool { kind == .link }
    var unpackedSize: Int64? { kind == .file ? size : 0 }
    var isEncrypted: Bool { false }
}

extension TarArchive: OwnArchive {
    typealias Failure = TarError

    /// tar keeps no passwords, so nothing proves one.
    var quickestProof: Int? { nil }
}

extension TarError: OwnArchiveError {
    var refusal: OwnArchiveRefusal {
        switch self {
        case .damaged: return .damaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        }
    }

    static var tooManyMembers: TarError { .tooLarge(.count) }
    static var memberTooLarge: TarError { .tooLarge(.member) }
    static var unusableName: TarError { .damaged(.header) }
}

// MARK: - What a Listener Hears of a 7z Archive

/// `SevenZipError` in words (FMT60). Each kind of refusal has one sentence,
/// none of which names the file: an import's failure does (`ImportFailure`).
extension SevenZipError: LocalizedError, LogDescribing {
    var errorDescription: String? {
        switch self {
        case .notSevenZip, .damaged, .truncated, .checksumMismatch:
            return SevenZipWording.damaged
        case .passwordRequired:
            return SevenZipWording.passwordProtected
        case .wrongPasswordOrDamaged:
            return RARWording.wrongPasswordOrDamaged
        case .unsupported(.method(let name)):
            return SevenZipWording.unsupportedMethod(name)
        case .unsupported(.zstandard(let refusal)):
            return refusal.errorDescription
        case .unsupported:
            return SevenZipWording.unsupported
        case .tooLarge:
            return SevenZipWording.tooLarge
        }
    }

    /// The error in English for the debug log, with the detail a sentence
    /// leaves out; it holds no name from inside the archive.
    var logDescription: String {
        "7z archive: \(self)" // l10n: no (debug log)
    }
}

/// The sentences of a 7z archive's refusals.
enum SevenZipWording {
    /// A 7z archive that does not hold together.
    static var damaged: String {
        // Translators: Why a 7z archive (or a comic in one) could not be opened: its file is damaged or cut short. 7z is a format's name.
        InterfaceText.line("sevenZip.damaged", "The 7z archive is damaged or incomplete.")
    }
    /// A 7z archive that needs a password, with no one to ask.
    static var passwordProtected: String {
        // Translators: Why a 7z archive could not be imported: it is protected by a password.
        InterfaceText.line("sevenZip.passwordProtected", "The 7z archive is protected by a password.")
    }
    /// A 7z archive packed by a method this reader does not read, named.
    static func unsupportedMethod(_ name: String) -> String {
        // Translators: Why a 7z archive could not be opened. %@ is the technical name of the compression method it was packed with, such as Deflate64 or Zstandard.
        InterfaceText.line("sevenZip.unsupportedMethod", "The 7z archive is packed with \(name), which TextMouth can't read.")
    }
    /// A 7z archive laid out in a way this reader does not read.
    static var unsupported: String {
        // Translators: Why a 7z archive could not be opened: it was packed in a way TextMouth does not read.
        InterfaceText.line("sevenZip.unsupported", "The 7z archive is packed in a way TextMouth can't read.")
    }
    /// A 7z archive past what TextMouth holds or unpacks.
    static var tooLarge: String {
        // Translators: Why a 7z archive could not be opened: it is larger than TextMouth can open.
        InterfaceText.line("sevenZip.tooLarge", "The 7z archive is too large for TextMouth to open.")
    }
}

// MARK: - What a Listener Hears of Zstandard

/// `ZstdError` in words (FMT62). Damage and size have the sentences a
/// compressed file's refusals already have (`TarWording`); a frame that
/// needs a dictionary, and one of an early Zstandard, have their own, which
/// a tar archive's and a 7z archive's refusals speak too
/// (`TarError.Unsupported.zstandard`, `SevenZipError.Unsupported.zstandard`).
/// None names the file: an import's failure does (`ImportFailure`).
extension ZstdError: LocalizedError, LogDescribing {
    var errorDescription: String? {
        switch self {
        case .notZstandard, .damaged, .truncated, .checksumMismatch:
            return TarWording.compressedDamaged
        case .needsDictionary:
            return ZstdWording.needsDictionary
        case .oldFormat:
            return ZstdWording.oldFormat
        case .tooLarge:
            return TarWording.tooLarge
        }
    }

    /// The error in English for the debug log, with the detail a sentence
    /// leaves out; it holds nothing from inside the file.
    var logDescription: String {
        "Zstandard stream: \(self)" // l10n: no (debug log)
    }
}

/// The sentences of what only Zstandard refuses (FMT62).
enum ZstdWording {
    /// A frame packed with a dictionary, which no Zstandard file holds.
    static var needsDictionary: String {
        // Translators: Why a file compressed with Zstandard (a compression format's name) could not be opened: it was compressed against a separate dictionary file, which TextMouth does not have.
        InterfaceText.line("zstd.needsDictionary", "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
    }
    /// A frame of a Zstandard before version 0.8, whose format the standard
    /// (RFC 8878) does not describe.
    static var oldFormat: String {
        // Translators: Why a file compressed with Zstandard (a compression format's name) could not be opened: it was made by a version of Zstandard from before 2016, whose format TextMouth does not read.
        InterfaceText.line("zstd.oldFormat", "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
    }
}
