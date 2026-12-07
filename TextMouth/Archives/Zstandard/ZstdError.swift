// Zstandard reading, phase 1: the decoder's one error. Written for TextMouth
// from RFC 8878 and zstd's doc/zstd_compression_format.md (format 0.4.3,
// Meta Platforms, BSD), whose "considered corrupted" rules the `Damage` cases
// gather, and whose decoder may refuse a window it cannot hold (3.1.1.1.2).

import TextMouthBase

/// Why a Zstandard stream could not be decoded. Every stream is treated as
/// hostile: the decoder throws one of these and never traps. The cases are
/// what a listener can be told; `Damage` and `Limit` add the detail for the
/// debug log and for tests.
package enum ZstdError: Error, Equatable, SelfDescribingCase {
    /// The bytes begin with neither a Zstandard frame nor a skippable frame.
    case notZstandard
    /// The bytes contradict the format; `Damage` says where.
    case damaged(Damage)
    /// The input ends inside a frame, or holds no frame at all.
    case truncated
    /// A frame decodes, but not to its own content checksum (the low 32 bits
    /// of XXH64). The caller shows nothing of such a frame.
    case checksumMismatch
    /// A frame that names a dictionary, which TextMouth does not have.
    case needsDictionary
    /// A frame of a Zstandard before version 0.8 (2016), whose magic number
    /// is one of the old ones; this decoder reads only the format of RFC 8878.
    case oldFormat
    /// The stream asks for more than the caller allows; nothing of that size
    /// was allocated.
    case tooLarge(Limit)

    /// Where a stream's bytes contradict the format.
    package enum Damage: String, Equatable, NamedCase {
        /// A frame header's reserved bit is set.
        case frameHeader
        /// A block header names the reserved type, or a size over the frame's
        /// block maximum.
        case blockHeader
        /// A literals section's header, sizes, or jump table, or a treeless
        /// section with no earlier tree to reuse.
        case literals
        /// A Huffman tree description: its weights, or a code over 11 bits.
        case huffmanTable
        /// A Huffman-coded stream that is empty, has no end mark, or is not
        /// used exactly.
        case huffmanStream
        /// An FSE table description: its accuracy, its sum, or a symbol out
        /// of range.
        case fseTable
        /// A sequences section: its header, its modes, a repeated table that
        /// was never sent, a literal length past the literals, or a bitstream
        /// not used exactly.
        case sequences
        /// A match offset of 0, or one past the window or the bytes written.
        case offset
        /// A block that decodes to more than the frame's block maximum.
        case blockSize
        /// A frame that decodes to more or fewer bytes than its header says,
        /// or a stream that decodes past the size its caller knows
        /// (`ZstdDecoder.decodedSize`).
        case contentSize
        /// Bytes after a frame that begin no frame.
        case trailingData
    }

    /// A limit a stream may not pass.
    package enum Limit: String, Equatable, NamedCase {
        /// A frame's window, or a single-segment frame's content, larger than
        /// the window limit the caller set.
        case window
        /// More decoded bytes than a one-shot decode was allowed to return.
        case output
    }
}

// MARK: - Their Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses.
extension ZstdError {
    package var description: String {
        switch self {
        case .notZstandard: return "notZstandard"  // l10n: no (log text)
        case .damaged(let damage): return "damaged(\(String(reflecting: damage)))"  // l10n: no (log text)
        case .truncated: return "truncated"  // l10n: no (log text)
        case .checksumMismatch: return "checksumMismatch"  // l10n: no (log text)
        case .needsDictionary: return "needsDictionary"  // l10n: no (log text)
        case .oldFormat: return "oldFormat"  // l10n: no (log text)
        case .tooLarge(let limit): return "tooLarge(\(String(reflecting: limit)))"  // l10n: no (log text)
        }
    }
}
