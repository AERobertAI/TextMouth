// 7z reading (FMT60), written from the 7z format's description in 7-Zip's
// LZMA SDK (DOC/7zFormat.txt; Igor Pavlov, public domain). The cases gather
// what the SDK's readers report (C/7zArcIn.c, C/7zDec.c) into what a
// listener can be told.

import Foundation
import TextMouthBase

/// Why a 7z archive, or one member of it, could not be read. Every 7z file
/// is treated as hostile: each reader throws one of these and never traps.
package enum SevenZipError: Error, Equatable, SelfDescribingCase {
    /// The file does not start with the 7z signature.
    case notSevenZip
    /// The archive could not be opened or read from its storage.
    case readFailed(NSError)
    /// The archive's bytes contradict the format; `Damage` says where, for
    /// the debug log and for tests.
    case damaged(Damage)
    /// The archive, or a member's packed data, ends before it should.
    case truncated
    /// The member's unpacked bytes do not match the archive's own CRC32
    /// record. Nothing of such a member is shown.
    case checksumMismatch
    /// A password is needed and none was given.
    case passwordRequired
    /// 7z holds no check of its password, so encrypted headers or an
    /// encrypted member that do not read soundly are a wrong password or
    /// damage, and the format cannot say which.
    case wrongPasswordOrDamaged
    /// The archive is sound as far as it was read, but uses something this
    /// reader does not read.
    case unsupported(Unsupported)
    /// The archive asks for more than this reader allows; nothing of that
    /// size was allocated or hashed.
    case tooLarge(Limit)
    /// A name cannot be written to the temporary ZIP.
    case unusableName

    /// Where an archive's bytes contradict the format.
    package enum Damage: String, Equatable, NamedCase {
        /// The 32 bytes every archive starts with, or their checksum.
        case signatureHeader
        /// The header that lists the archive: its fields, sizes, or checksum.
        case header
        /// A folder's coders, or how its streams are bound together.
        case folder
        /// A coder's properties.
        case coderProperties
        /// An LZMA stream.
        case lzma
        /// An LZMA2 stream's chunks.
        case lzma2
        /// A PPMd stream.
        case ppmd
        /// A Deflate stream.
        case deflate
        /// A BZip2 stream.
        case bzip2
        /// A Zstandard stream (FMT62): a frame, a block, a frame's checksum,
        /// or a stream that decodes to more than its coder declares.
        case zstandard
    }

    /// What this reader does not read.
    package enum Unsupported: Equatable, SelfDescribingCase {
        /// A compression method or filter with no decoder here; the
        /// associated value names it for the listener ("Deflate64").
        case method(String)
        /// Coders bound together in a way this reader does not follow, or
        /// header data kept outside the header.
        case coderLayout
        /// An archive format version after 0.
        case formatVersion
        /// A Zstandard frame the decoder refuses as no damage (FMT62): one
        /// that needs a dictionary, or one of a Zstandard before 0.8.
        case zstandard(ZstdError)
    }

    /// A limit an archive may not pass.
    package enum Limit: String, Equatable, NamedCase {
        /// A header larger than this reader holds.
        case header
        /// A dictionary or model memory larger than this device's cap.
        case dictionary
        /// A member larger than a reader takes from one entry.
        case member
        /// More members, folders, or streams than this reader lists.
        case count
        /// More password hashing than a sound archive's keys cost.
        case keyDerivations
    }
}

// MARK: - Zstandard's Refusals

extension SevenZipError {
    /// What the Zstandard decoder's refusal of a coder's stream comes to in
    /// a 7z archive (FMT62): damage as a coder's damage, which an encrypted
    /// member's password is judged by; a stream cut short as packed data
    /// cut short; a window past the cap as a dictionary's; and what only
    /// Zstandard refuses in its own words. A frame's checksum is a coder's,
    /// so a failed one is damage that ends the folder's stream, unlike the
    /// archive's own CRC32 (`checksumMismatch`).
    package init(zstandard refusal: ZstdError) {
        switch refusal {
        case .notZstandard, .damaged, .checksumMismatch:
            self = .damaged(.zstandard)
        case .truncated:
            self = .truncated
        case .needsDictionary, .oldFormat:
            self = .unsupported(.zstandard(refusal))
        case .tooLarge(.window):
            self = .tooLarge(.dictionary)
        case .tooLarge(.output):
            self = .tooLarge(.member)
        }
    }
}

// MARK: - Their Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses.
extension SevenZipError {
    package var description: String {
        switch self {
        case .notSevenZip: return "notSevenZip"  // l10n: no (log text)
        case .damaged(let damage): return "damaged(\(String(reflecting: damage)))"  // l10n: no (log text)
        case .truncated: return "truncated"  // l10n: no (log text)
        case .checksumMismatch: return "checksumMismatch"  // l10n: no (log text)
        case .passwordRequired: return "passwordRequired"  // l10n: no (log text)
        case .wrongPasswordOrDamaged: return "wrongPasswordOrDamaged"  // l10n: no (log text)
        case .unsupported(let what): return "unsupported(\(String(reflecting: what)))"  // l10n: no (log text)
        case .tooLarge(let limit): return "tooLarge(\(String(reflecting: limit)))"  // l10n: no (log text)
        case .unusableName: return "unusableName"  // l10n: no (log text)
        case .readFailed(let error): return "readFailed(\(error.logSummary))"  // l10n: no (log text)
        }
    }
}

extension SevenZipError.Unsupported {
    package var description: String {
        switch self {
        case .method(let name): return "method(\(String(reflecting: name)))"  // l10n: no (log text)
        case .coderLayout: return "coderLayout"  // l10n: no (log text)
        case .formatVersion: return "formatVersion"  // l10n: no (log text)
        case .zstandard(let refusal): return "zstandard(\(String(reflecting: refusal)))"  // l10n: no (log text)
        }
    }
}
