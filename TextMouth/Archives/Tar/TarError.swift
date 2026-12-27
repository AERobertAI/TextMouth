// tar archives and compressed files (FMT61): what a refusal says. The cases
// gather what the formats' own descriptions name (POSIX ustar and pax, the
// GNU tar manual's "Basic Tar Format", RFC 1952, the xz file format, and
// RFC 8878 for Zstandard, FMT62) into what a listener can be told.

import Foundation
import TextMouthBase

/// Why a tar archive, a compressed file, or one member of either could not
/// be read (FMT61). Every such file is treated as hostile: each reader
/// throws one of these and never traps.
package enum TarError: Error, Equatable, SelfDescribingCase {
    /// The bytes contradict the format; `Damage` says where, for the debug
    /// log and for tests, and whether the tar archive or the compression
    /// around it is at fault, which decides the sentence a listener hears.
    case damaged(Damage)
    /// Sound as far as it was read, but compressed with something this
    /// reader does not read.
    case unsupported(Unsupported)
    /// Past what this reader allows; nothing of that size was allocated.
    case tooLarge(Limit)
    /// A name cannot be written to the temporary ZIP.
    case unusableName

    /// Where the bytes contradict the format.
    package enum Damage: String, Equatable, NamedCase {
        /// A tar header: its checksum, a number field, or a name.
        case header
        /// A pax extended header's records, or a GNU long name.
        case extendedHeader
        /// The archive ends inside a header or a member's bytes.
        case truncated
        /// A member's bytes are not the ones the archive was listed with:
        /// its file changed since it was opened.
        case changedMember
        /// A gzip member: its header, its Deflate data, its CRC32, or its
        /// size (zlib checks all four).
        case gzip
        /// A bzip2 stream, which checks each of its blocks and itself.
        case bzip2
        /// An xz stream's header, a block's header, padding, or sizes, the
        /// index, or the footer.
        case xz
        /// An xz block's LZMA2 data.
        case lzma2
        /// An xz block's check: its CRC32, CRC64, or SHA-256.
        case xzCheck
        /// A Zstandard stream (FMT62): a frame's header, a block, its
        /// literals or sequences, or bytes after a frame that begin no frame,
        /// which zstd itself refuses too; the decoder's `ZstdError.Damage`
        /// tells them apart.
        case zstandard
        /// A Zstandard frame's checksum: the frame decodes, but not to it.
        case zstandardChecksum
        /// A compressed stream that ends before its own end.
        case truncatedStream

        /// Whether the damage lies in the compression around the archive or
        /// file rather than in a tar archive's own records.
        package var isInCompression: Bool {
            switch self {
            case .header, .extendedHeader, .truncated, .changedMember: return false
            case .gzip, .bzip2, .xz, .lzma2, .xzCheck, .zstandard, .zstandardChecksum, .truncatedStream: return true
            }
        }
    }

    /// What this reader does not read.
    package enum Unsupported: Equatable, SelfDescribingCase {
        /// An xz filter with no decoder here, named for the listener
        /// ("SPARC", "PowerPC").
        case method(String)
        /// A Zstandard frame the decoder refuses as no damage (FMT62): one
        /// that needs a dictionary, or one of a Zstandard before 0.8.
        case zstandard(ZstdError)
    }

    /// A limit a file may not pass.
    package enum Limit: String, Equatable, NamedCase {
        /// A pax extended header or a GNU long name larger than this reader
        /// holds (`TarArchive.largestExtendedHeader`).
        case header
        /// A member larger than a reader takes from one entry.
        case member
        /// More members than this reader lists.
        case count
        /// Names that hold more bytes together than this reader keeps
        /// (`TarArchive.largestNames`).
        case names
        /// An xz dictionary, or a Zstandard frame's window, larger than this
        /// device's cap.
        case dictionary
        /// A compressed stream that unpacks to more than any import takes
        /// (`TarArchive.largestStream`).
        case stream
    }
}

// MARK: - What a Listener Hears

/// `TarError` in words (FMT61). Each kind of refusal has one sentence, none
/// of which names the file: an import's failure does (`ImportFailure`).
extension TarError: LocalizedError, LogDescribing {
    package var errorDescription: String? {
        switch self {
        case .damaged(let damage):
            return damage.isInCompression ? TarWording.compressedDamaged : TarWording.damaged
        case .unsupported(.method(let name)):
            return TarWording.unsupportedMethod(name)
        case .unsupported(.zstandard(let refusal)):
            return refusal.errorDescription
        case .tooLarge:
            return TarWording.tooLarge
        case .unusableName:
            return ArchiveStandInWording.unusableName
        }
    }

    /// The error in English for the debug log, with the detail a sentence
    /// leaves out; it holds no name from inside the file.
    package var logDescription: String {
        "tar or compressed file: \(self)" // l10n: no (debug log)
    }
}

// MARK: - Zstandard's Refusals

extension TarError {
    /// What the Zstandard decoder's refusal of a stream comes to in a tar
    /// archive or a file compressed alone (FMT62), as the xz reader takes
    /// the 7z stages' errors: damage and a stream cut short as a compressed
    /// file's, a window past the cap as a dictionary's, and what only
    /// Zstandard refuses in its own words.
    package init(zstandard refusal: ZstdError) {
        switch refusal {
        case .notZstandard, .damaged:
            self = .damaged(.zstandard)
        case .checksumMismatch:
            self = .damaged(.zstandardChecksum)
        case .truncated:
            self = .damaged(.truncatedStream)
        case .needsDictionary, .oldFormat:
            self = .unsupported(.zstandard(refusal))
        case .tooLarge(.window):
            self = .tooLarge(.dictionary)
        case .tooLarge(.output):
            self = .tooLarge(.stream)
        }
    }
}

/// The sentences of a tar archive's, or a compressed file's, refusals.
package enum TarWording {
    /// A tar archive whose own records do not hold together.
    package static var damaged: String {
        // Translators: Why a tar archive (or a comic in one) could not be opened: its file is damaged or cut short. Tar is a format's name.
        InterfaceText.line("tar.damaged", "The tar archive is damaged or incomplete.")
    }
    /// A compressed file (gzip, bzip2, or xz) that does not decompress.
    package static var compressedDamaged: String {
        // Translators: Why a compressed file (gzip, bzip2, or xz, or a tar archive compressed with one) could not be opened: it is damaged or cut short.
        InterfaceText.line("tar.compressedDamaged", "The compressed file is damaged or incomplete.")
    }
    /// A compressed file that uses a filter this reader does not read, named.
    package static func unsupportedMethod(_ name: String) -> String {
        // Translators: Why a compressed file could not be opened. %@ is the technical name of what it was compressed with, such as SPARC or PowerPC.
        InterfaceText.line("tar.unsupportedMethod", "The file is compressed with \(name), which TextMouth can't read.")
    }
    /// A tar archive or compressed file past what TextMouth holds or unpacks.
    package static var tooLarge: String {
        // Translators: Why a tar archive or a compressed file could not be opened: it is larger than TextMouth can open.
        InterfaceText.line("tar.tooLarge", "The file is too large for TextMouth to open.")
    }
}

// MARK: - Their Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses.
extension TarError {
    package var description: String {
        switch self {
        case .damaged(let damage): return "damaged(\(String(reflecting: damage)))"  // l10n: no (log text)
        case .unsupported(let what): return "unsupported(\(String(reflecting: what)))"  // l10n: no (log text)
        case .tooLarge(let limit): return "tooLarge(\(String(reflecting: limit)))"  // l10n: no (log text)
        case .unusableName: return "unusableName"  // l10n: no (log text)
        }
    }
}

extension TarError.Unsupported {
    package var description: String {
        switch self {
        case .method(let name): return "method(\(String(reflecting: name)))"  // l10n: no (log text)
        case .zstandard(let refusal): return "zstandard(\(String(reflecting: refusal)))"  // l10n: no (log text)
        }
    }
}
