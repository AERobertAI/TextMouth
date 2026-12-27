// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE). The cases gather
// rardecode's error values (archive.go, archive50.go, decode_reader.go,
// huffman.go, reader.go) into what a listener can be told.

import Foundation
import TextMouthBase

/// Why a RAR archive, or one member of it, could not be read. Every RAR file
/// is treated as hostile: each reader throws one of these and never traps.
package enum RARError: Error, Equatable, SelfDescribingCase {
    /// The file holds no RAR signature within the part that is searched.
    case notRAR
    /// The archive's bytes contradict the format; `Damage` says where, for
    /// the debug log and for tests.
    case damaged(Damage)
    /// The archive, or a member's packed data, ends before it should.
    case truncated
    /// The member's unpacked bytes do not match the archive's own CRC32 or
    /// BLAKE2sp record. Nothing of such a member is shown.
    case checksumMismatch
    /// A password is needed and none was given.
    case passwordRequired
    /// RAR 5's password check value says the password is wrong.
    case wrongPassword
    /// RAR 3 and 4 hold no check value, so a decrypted header or member that
    /// fails its checksum is a wrong password or damage, and the format
    /// cannot say which.
    case wrongPasswordOrDamaged
    /// The archive is sound as far as it was read, but uses something this
    /// reader does not read.
    case unsupported(Unsupported)
    /// The archive asks for more than this reader allows; nothing of that
    /// size was allocated.
    case tooLarge(Limit)
    /// A name cannot be written to the temporary ZIP.
    case unusableName
    /// A multi-volume archive whose next volume is not beside the others.
    case missingVolume
    /// The same, when the volume's name is known (`RARFileVolumes.missingName`).
    case missingVolumeNamed(String)
    /// The bit reader reached the end of its bytes, or of the bit limit a
    /// decoder set. Decoders throw it out of `RARDecoder.fill` to say the
    /// member's packed data is used up, as rardecode's return `io.EOF`; it
    /// never leaves `RARUnpacker`.
    case endOfInput

    /// Where an archive's bytes contradict the format.
    package enum Damage: String, Equatable, NamedCase {
        /// A block header's fields or sizes.
        case header
        /// A block header's own checksum.
        case headerChecksum
        /// A file header's fields.
        case fileHeader
        /// A member's blocks across volumes do not follow one another.
        case fileBlocks
        /// An encryption record's fields.
        case encryptionRecord
        /// A Huffman code-length table.
        case lengthTable
        /// A Huffman code no table entry answers.
        case huffmanCode
        /// A compressed block's header.
        case blockHeader
        /// A filter's position, length, or program.
        case filter
        /// A bit count or distance no valid stream asks for.
        case compressedData
        /// The decoder yields more bytes than the member declares.
        case memberTooLong
        /// A PPMd model's data (RAR 3 and 4).
        case ppmModel
        /// A RAR 3 filter program the virtual machine refuses.
        case vmProgram
    }

    /// What this reader does not read.
    package enum Unsupported: Equatable, SelfDescribingCase {
        /// The archive format before RAR 1.5 (signature `RE~^`).
        case oldFormat
        /// A compression version with no decoder here; the associated value
        /// is the version the header names (15, 20, 26, 29, or another).
        case compression(version: Int)
        /// A RAR 5 filter type other than delta, E8, E8E9, and ARM.
        case filter
        /// An encryption version other than the ones RAR 3, 4, and 5 define.
        case encryption
        /// The members of one solid run name different decoders.
        case mixedDecoders
    }

    /// A limit an archive may not pass.
    package enum Limit: String, Equatable, NamedCase {
        /// A block header longer than the format allows.
        case header
        /// A dictionary larger than this device's cap.
        case dictionary
        /// A member larger than a reader takes from one entry.
        case member
        /// More filters waiting than a valid stream queues.
        case filters
        /// More members or volumes than this reader lists.
        case count
        /// Names that hold more bytes together than this reader keeps
        /// (`ArchiveReaderLimits.largestNames`).
        case names
        /// More password hashing than a sound archive's keys cost: a new
        /// salt for each of many members, or the highest round counts.
        case keyDerivations
    }
}

// MARK: - Their Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses.
extension RARError {
    package var description: String {
        switch self {
        case .notRAR: return "notRAR"  // l10n: no (log text)
        case .damaged(let damage): return "damaged(\(String(reflecting: damage)))"  // l10n: no (log text)
        case .truncated: return "truncated"  // l10n: no (log text)
        case .checksumMismatch: return "checksumMismatch"  // l10n: no (log text)
        case .passwordRequired: return "passwordRequired"  // l10n: no (log text)
        case .wrongPassword: return "wrongPassword"  // l10n: no (log text)
        case .wrongPasswordOrDamaged: return "wrongPasswordOrDamaged"  // l10n: no (log text)
        case .unsupported(let what): return "unsupported(\(String(reflecting: what)))"  // l10n: no (log text)
        case .tooLarge(let limit): return "tooLarge(\(String(reflecting: limit)))"  // l10n: no (log text)
        case .unusableName: return "unusableName"  // l10n: no (log text)
        case .missingVolume, .missingVolumeNamed: return "missingVolume"  // l10n: no (log text), no file's name in the log
        case .endOfInput: return "endOfInput"  // l10n: no (log text)
        }
    }
}

extension RARError.Unsupported {
    package var description: String {
        switch self {
        case .oldFormat: return "oldFormat"  // l10n: no (log text)
        case .compression(let version): return "compression(version: \(version))"  // l10n: no (log text)
        case .filter: return "filter"  // l10n: no (log text)
        case .encryption: return "encryption"  // l10n: no (log text)
        case .mixedDecoders: return "mixedDecoders"  // l10n: no (log text)
        }
    }
}
