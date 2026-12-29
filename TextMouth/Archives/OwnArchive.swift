import Foundation
import os
import TextMouthBase

/// Automatic password attempts for one book reopen its archive. Share
/// only the work allowance across those opens, never passwords or keys.
package struct ArchiveKeyBudget: Sendable {
    /// The existing per-archive limit of both readers.
    package static let standardRounds: Int64 = 1 << 26
    @TaskLocal private static var current: ArchiveKeyBudget?
    private let state: OSAllocatedUnfairLock<(left: Int64, refused: Bool)>

    /// Tests can reduce the allowance to a few rounds.
    package init(rounds: Int64 = standardRounds) {
        state = OSAllocatedUnfairLock(initialState: (min(rounds, Self.standardRounds), false))
    }

    /// Join an existing attempt without replenishing it or exceeding a
    /// stricter reader limit. A stand-alone reader starts its own counter.
    package static func forAttempt(rounds: Int64 = standardRounds) -> Self {
        guard let current else { return Self(rounds: rounds) }
        current.state.withLock { $0.left = min($0.left, rounds) }
        return current
    }

    /// Readers opened for this attempt keep the same counter through
    /// extraction, even after the password prompt has closed.
    package func sharing<Value>(_ attempt: () throws -> Value) rethrows -> Value {
        try Self.$current.withValue(self, operation: attempt)
    }

    /// Whether automatic attempts should give way to a typed password.
    package var refused: Bool { state.withLock { $0.refused } }

    /// Reserve the work before starting it. Cache hits spend nothing.
    func spend(_ rounds: Int64) -> Bool {
        state.withLock { remaining in
            guard rounds >= 0, rounds <= remaining.left else {
                remaining.refused = true
                return false
            }
            remaining.left -= rounds
            return true
        }
    }
}

// MARK: - An Archive TextMouth Unpacks Itself

/// What an import needs of one member of an archive that TextMouth unpacks
/// with a reader of its own: a RAR archive (FMT58), a 7z one (FMT60), or a
/// tar archive or a compressed file (FMT61).
package protocol OwnArchiveMember {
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
    package var isFile: Bool { !isDirectory && !isLink }
}

/// What a refusal of such an archive comes to, whatever its format: what
/// the import does next, and what a password panel says.
package enum OwnArchiveRefusal: Equatable {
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
    /// The temporary ZIP cannot store a member's name.
    case unusableName
    /// The file system could not supply the archive's bytes.
    case readFailed
}

/// The error of a reader of such archives: each format has its own, with
/// its own words, and tells an import what it comes to.
package protocol OwnArchiveError: Error {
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
package protocol OwnArchive: AnyObject {
    associatedtype Member: OwnArchiveMember
    associatedtype Failure: OwnArchiveError

    /// The members, in the archive's order.
    var members: [Member] { get }
    /// Whether the archive's headers are encrypted, so that reading them
    /// has already proven the password.
    var headersAreEncrypted: Bool { get }
    /// The files it goes on in after the one it was opened from, in order:
    /// a RAR archive's later volumes. Whoever lets go of a file of it asks
    /// here, since a name alone never shows that a file was read (B281).
    var laterFiles: [URL] { get }
    /// The stamp of each of `laterFiles` from before it was read, by which a
    /// file is told from another at its path later (B265). One that couldn't
    /// be examined has none.
    var laterFileStamps: [URL: OriginalFileStamp] { get }

    /// Unpacks the member at `index`, passing its bytes to `sink` a piece
    /// at a time, and checks them against the archive's own record once all
    /// are passed on. `limit` is the most bytes the member may hold.
    func unpack(memberAt index: Int, limit: Int64, sink: (ArraySlice<UInt8>) throws -> Void) throws

    /// The encrypted file that unpacks with the fewest bytes, its own and
    /// those of the files packed before it that are unpacked on the way,
    /// with what it costs; nil when no encrypted file can be unpacked.
    var cheapestProof: OwnArchiveProof? { get }
}

/// The file a password is proven by, and what unpacking it costs, by the
/// sizes the archive's headers declare.
package struct OwnArchiveProof: Equatable {
    /// The file's index among the archive's members.
    package let index: Int
    /// The bytes decoded on the way to it: the files before it in its solid
    /// run (RAR) or folder (7z). `Int64.max` when one of them declares no
    /// size.
    package let bytesBefore: Int64
    /// The file's own size; nil when it declares none, and what `unpack` is
    /// given as its limit holds it.
    package let size: Int64?

    /// What unpacking the file costs in all; a file of no declared size
    /// counts as the largest.
    package var cost: Int64 { bytesBefore.clampedPlus(size ?? .max) }

    /// Whichever of `current` and `candidate` costs less, the earlier of two
    /// that cost the same: the one step of every archive's search for its
    /// cheapest proof.
    package static func cheaper(_ current: OwnArchiveProof?, _ candidate: OwnArchiveProof) -> OwnArchiveProof {
        guard let current, current.cost <= candidate.cost else { return candidate }
        return current
    }
}

extension OwnArchive {
    /// None: only a RAR archive's volumes are files that follow a first.
    package var laterFiles: [URL] { [] }
    package var laterFileStamps: [URL: OriginalFileStamp] { [:] }

    /// The index of the file a password is proven by (`cheapestProof`).
    package var quickestProof: Int? { cheapestProof?.index }

    /// Whether any of its files is encrypted.
    package var hasEncryptedFile: Bool { members.contains { $0.isFile && $0.isEncrypted } }

    /// The paths of its files.
    package var filePaths: [String] { members.lazy.filter(\.isFile).map(\.name) }

    /// What its headers declare, for a budget (`ArchiveInspection`).
    package var inspection: ArchiveInspection { ArchiveInspection(of: self) }

    /// Proves that the password it was opened with fits, by unpacking the
    /// encrypted file that is quickest to unpack (`cheapestProof`), whose
    /// bytes go nowhere: RAR 5 says so by a check value before the first
    /// byte, and RAR 3, RAR 4, and 7z only by a file's checksum
    /// (`OwnArchiveRefusal.wrongPasswordOrDamaged`). An archive whose
    /// headers the password opened, with no encrypted file, is proven.
    ///
    /// The proof runs before any budget has seen the archive, on sizes a
    /// hostile archive declares as it likes, so it is held to the most any
    /// import may unpack (`OwnArchives.largestProof`): the bytes before the
    /// file, the file's own, and, for a file that declares no size, the
    /// bytes it really unpacks to. The cancellation of the import running
    /// here is asked at every piece.
    /// - Throws: the archive's `memberTooLarge` for a proof past that size;
    ///   `ImportCancelled`; and what `unpack` throws.
    package func provePassword() throws {
        guard let proof = cheapestProof else { return }
        let largest = OwnArchives.largestProof
        guard proof.bytesBefore <= largest, proof.size ?? 0 <= largest else { throw Failure.memberTooLarge }
        var unpacked: Int64 = 0
        try unpack(memberAt: proof.index, limit: largest) { piece in
            try ImportCancellation.throwIfCancelled()
            unpacked += Int64(piece.count)
            guard unpacked <= largest else { throw Failure.memberTooLarge }
        }
    }
}

// MARK: - Telling and Opening Them

/// The archives TextMouth unpacks with readers of its own.
package enum OwnArchives {
    /// The most bytes a password's proof may unpack on the way to its file,
    /// and again in that file (`OwnArchive.provePassword`): the most any
    /// import may extract, the largest of the budget's limits.
    package static var largestProof: Int64 { ArchiveLimits.current.audioArchiveExpansion }

    /// The formats.
    package enum Kind: Equatable {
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
    package static func kind(ofFileAt url: URL) -> Kind? {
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
    package static func open(
        at url: URL, password: String? = nil, limits: ArchiveReaderLimits = .standard
    ) throws -> any OwnArchive {
        switch kind(ofFileAt: url) {
        case .sevenZip: return try SevenZipArchive(fileAt: url, password: password, limits: limits)
        case .tar: return try TarArchive(fileAt: url, limits: limits)
        case .rar, nil:
            let volumes = RARFileVolumes(first: url)
            do {
                return try RARArchive(volumes: volumes, password: password, limits: limits)
            } catch RARError.missingVolume {
                // Say which one, where the names tell.
                throw volumes.missingName.map(RARError.missingVolumeNamed) ?? RARError.missingVolume
            }
        }
    }

    /// Whether the file at `url` is an archive by itself, whatever its name
    /// says: "Tales.part2.rar" may be the second of two archives, and not a
    /// later volume of "Tales.part1.rar". False too for one whose encrypted
    /// headers don't tell. Only its headers are read.
    package static func standsAlone(at url: URL) -> Bool {
        (try? open(at: url)) != nil
    }

    /// The refusal of the protected archive at `url` that no one can be
    /// asked the password of, in its own format's words. A tar archive
    /// keeps no password, so it is never asked here.
    package static func passwordRequired(forFileAt url: URL) -> any Error {
        kind(ofFileAt: url) == .sevenZip ? SevenZipError.passwordRequired : RARError.passwordRequired
    }
}

// MARK: - RAR

extension RARMember: OwnArchiveMember {
    package var isEncrypted: Bool { encryption != nil }
}

extension RARArchive: OwnArchive {
    package typealias Failure = RARError

    package var cheapestProof: OwnArchiveProof? { Self.cheapestProof(among: members) }

    /// The encrypted file among `members` that unpacks with the fewest
    /// bytes, with what it costs, or nil when none can be unpacked. In a
    /// solid run a compressed file is unpacked only after every compressed
    /// file before it, back to the one that starts the run (`RARArchive`'s
    /// `unpacker(for:inRunFrom:version:)`), so its cost is their sizes and
    /// its own: the smallest file at the end of a solid archive of gigabytes
    /// would make the password panel wait while all of them unpack. One
    /// pass, linear. A file of no declared size counts as the largest; one
    /// refused or of an unknown compression cannot prove anything and is
    /// passed over.
    package static func cheapestProof(among members: [RARMember]) -> OwnArchiveProof? {
        var cheapest: OwnArchiveProof?
        // The sizes of the compressed files of the current run so far.
        var run: Int64 = 0
        for (index, member) in members.enumerated() where member.isFile {
            let bytesBefore: Int64
            switch member.compression {
            case .packed:
                // A file that is not solid starts a run of its own.
                if !member.isSolid { run = 0 }
                bytesBefore = run
                run = run.clampedPlus(member.unpackedSize ?? .max)
            case .stored:
                // A stored file is copied out alone, whatever the run.
                bytesBefore = 0
            case .unknown:
                continue
            }
            guard member.encryption != nil, member.refusal == nil else { continue }
            cheapest = .cheaper(cheapest, OwnArchiveProof(index: index, bytesBefore: bytesBefore, size: member.unpackedSize))
        }
        return cheapest
    }
}

extension RARError: OwnArchiveError {
    package var refusal: OwnArchiveRefusal {
        switch self {
        case .notRAR, .damaged, .truncated, .checksumMismatch, .endOfInput: return .damaged
        case .passwordRequired: return .passwordRequired
        case .wrongPassword: return .wrongPassword
        case .wrongPasswordOrDamaged: return .wrongPasswordOrDamaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        case .unusableName: return .unusableName
        case .missingVolume, .missingVolumeNamed: return .missingVolume
        }
    }

    package static var tooManyMembers: RARError { .tooLarge(.count) }
    package static var memberTooLarge: RARError { .tooLarge(.member) }
}

// MARK: - 7z

extension SevenZipMember: OwnArchiveMember {
    package var unpackedSize: Int64? { size }
}

extension SevenZipArchive: OwnArchive {
    package typealias Failure = SevenZipError

    /// A folder's files are packed as one stream, so a file costs the
    /// files before it in its folder and its own. One pass, linear.
    package var cheapestProof: OwnArchiveProof? {
        var cheapest: OwnArchiveProof?
        for (index, member) in members.enumerated() where member.isFile && member.isEncrypted && member.folder != nil {
            cheapest = .cheaper(cheapest, OwnArchiveProof(index: index, bytesBefore: member.offsetInFolder, size: member.size))
        }
        return cheapest
    }
}

extension SevenZipError: OwnArchiveError {
    package var refusal: OwnArchiveRefusal {
        switch self {
        case .notSevenZip, .damaged, .truncated, .checksumMismatch: return .damaged
        case .readFailed: return .readFailed
        case .passwordRequired: return .passwordRequired
        case .wrongPasswordOrDamaged: return .wrongPasswordOrDamaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        case .unusableName: return .unusableName
        }
    }

    package static var tooManyMembers: SevenZipError { .tooLarge(.count) }
    package static var memberTooLarge: SevenZipError { .tooLarge(.member) }
}

// MARK: - tar

extension TarMember: OwnArchiveMember {
    package var isDirectory: Bool { kind == .directory }
    package var isLink: Bool { kind == .link }
    package var unpackedSize: Int64? { kind == .file ? size : 0 }
    package var isEncrypted: Bool { false }
}

extension TarArchive: OwnArchive {
    package typealias Failure = TarError

    /// tar keeps no passwords, so nothing proves one.
    package var cheapestProof: OwnArchiveProof? { nil }
}

extension TarError: OwnArchiveError {
    package var refusal: OwnArchiveRefusal {
        switch self {
        case .damaged: return .damaged
        case .unsupported: return .unsupported
        case .tooLarge: return .tooLarge
        case .unusableName: return .unusableName
        }
    }

    package static var tooManyMembers: TarError { .tooLarge(.count) }
    package static var memberTooLarge: TarError { .tooLarge(.member) }
}

// MARK: - What a Listener Hears of a 7z Archive

/// `SevenZipError` in words (FMT60). Each kind of refusal has one sentence,
/// none of which names the file: an import's failure does (`ImportFailure`).
extension SevenZipError: LocalizedError, LogDescribing {
    package var errorDescription: String? {
        switch self {
        case .notSevenZip, .damaged, .truncated, .checksumMismatch:
            return SevenZipWording.damaged
        case .readFailed(let error):
            return SentenceWording.joined([SevenZipWording.readFailed, error.localizedDescription])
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
        case .unusableName:
            return ArchiveStandInWording.unusableName
        }
    }

    /// The error in English for the debug log, with the detail a sentence
    /// leaves out; it holds no name from inside the archive.
    package var logDescription: String {
        "7z archive: \(self)" // l10n: no (debug log)
    }
}

/// The sentences of a 7z archive's refusals.
package enum SevenZipWording {
    /// A failure to read the file can pass without a new copy.
    package static var readFailed: String {
        // Translators: TextMouth could not open or read a 7z archive. The file system's explanation may follow.
        InterfaceText.line("sevenZip.readFailed", "TextMouth couldn't read the 7z archive.")
    }

    /// A 7z archive that does not hold together.
    package static var damaged: String {
        // Translators: Why a 7z archive (or a comic in one) could not be opened: its file is damaged or cut short. 7z is a format's name.
        InterfaceText.line("sevenZip.damaged", "The 7z archive is damaged or incomplete.")
    }
    /// A 7z archive that needs a password, with no one to ask.
    package static var passwordProtected: String {
        // Translators: Why a 7z archive could not be imported: it is protected by a password.
        InterfaceText.line("sevenZip.passwordProtected", "The 7z archive is protected by a password.")
    }
    /// A 7z archive packed by a method this reader does not read, named.
    package static func unsupportedMethod(_ name: String) -> String {
        // Translators: Why a 7z archive could not be opened. %@ is the technical name of the compression method it was packed with, such as Deflate64 or Zstandard.
        InterfaceText.line("sevenZip.unsupportedMethod", "The 7z archive is packed with \(name), which TextMouth can't read.")
    }
    /// A 7z archive laid out in a way this reader does not read.
    package static var unsupported: String {
        // Translators: Why a 7z archive could not be opened: it was packed in a way TextMouth does not read.
        InterfaceText.line("sevenZip.unsupported", "The 7z archive is packed in a way TextMouth can't read.")
    }
    /// A 7z archive past what TextMouth holds or unpacks.
    package static var tooLarge: String {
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
    package var errorDescription: String? {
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
    package var logDescription: String {
        "Zstandard stream: \(self)" // l10n: no (debug log)
    }
}

/// The sentences of what only Zstandard refuses (FMT62).
package enum ZstdWording {
    /// A frame packed with a dictionary, which no Zstandard file holds.
    package static var needsDictionary: String {
        // Translators: Why a file compressed with Zstandard (a compression format's name) could not be opened: it was compressed against a separate dictionary file, which TextMouth does not have.
        InterfaceText.line("zstd.needsDictionary", "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
    }
    /// A frame of a Zstandard before version 0.8, whose format the standard
    /// (RFC 8878) does not describe.
    package static var oldFormat: String {
        // Translators: Why a file compressed with Zstandard (a compression format's name) could not be opened: it was made by a version of Zstandard from before 2016, whose format TextMouth does not read.
        InterfaceText.line("zstd.oldFormat", "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
    }
}
