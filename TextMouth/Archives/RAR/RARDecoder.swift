// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): the `decoder` interface of
// decode_reader.go, and the filters of filters.go that more than one RAR
// version uses (`filterDelta`, `filterE8`, `filterArm`).

import Foundation

/// The compression a member names in its header (rardecode's `decode…Ver`).
package enum RARDecoderVersion: Equatable {
    /// RAR 1.5 (unpack version 15).
    case v15
    /// RAR 2.0 and 2.6 (unpack versions 20 and 26).
    case v20
    /// RAR 2.9 to 4 (unpack version 29).
    case v29
    /// RAR 5.
    case v50
    /// RAR 7: RAR 5's compression with larger dictionaries.
    case v70

    /// The unpack version the headers write, for a refusal's message.
    package var headerNumber: Int {
        switch self {
        case .v15: return 15
        case .v20: return 20
        case .v29: return 29
        case .v50: return 50
        case .v70: return 70
        }
    }

    /// Whether one decoder object reads both versions, as it must for the
    /// members of one solid run.
    package func sharesDecoder(with other: RARDecoderVersion) -> Bool {
        let rar5: [RARDecoderVersion] = [.v50, .v70]
        return self == other || (rar5.contains(self) && rar5.contains(other))
    }
}

/// One RAR version's decompressor (rardecode's `decoder`).
///
/// A decoder is an object because it keeps its tables and history between
/// the members of a solid run. `RARUnpacker` owns it and the window, and
/// calls `begin(input:…)` once for each member and then `fill` until the
/// member ends.
package protocol RARDecoder: AnyObject {
    /// Starts a member whose packed bytes are given whole.
    ///
    /// - Parameters:
    ///   - packed: the member's packed bytes, whole and already decrypted.
    ///   - reset: false for a member that continues a solid run, which
    ///     keeps the tables and history of the member before; true
    ///     otherwise.
    ///   - unpackedSize: the size the header declares, or -1 when it
    ///     declares none. RAR 1.5 and 2 end by this size alone.
    ///   - version: the member's own version, of those the decoder reads.
    func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws

    /// Starts a member whose packed bytes `input` gives a piece at a time,
    /// already decrypted; the other parameters are `begin(packed:…)`'s.
    /// The default gathers them whole, within the archive's memory limit,
    /// and calls `begin(packed:…)`; a decoder that reads through
    /// `RARBitReader(input:)` streams them instead, as RAR 5's does.
    /// - Throws: `tooLarge(.member)` from the default past the limit.
    func begin(input: RARPackedInput, reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws

    /// Decodes into `window` until it is full or the member ends.
    ///
    /// Returning normally means the window is full, or at least that bytes
    /// were written. The member's end is `throw RARError.endOfInput`, as
    /// rardecode's decoders return `io.EOF`: thrown by the decoder at its
    /// end marker, or by the bit reader when the packed bytes run out. The
    /// bytes written before the throw are kept. Any other error refuses the
    /// member.
    func fill(_ window: inout RARWindow) throws
}

extension RARDecoder {
    package func begin(input: RARPackedInput, reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        try begin(packed: try input.whole(), reset: reset, unpackedSize: unpackedSize, version: version)
    }
}

/// Makes the decoder for a version.
package enum RARDecoders {
    /// A new decoder for `version`.
    ///
    /// - Parameter budget: the machine commands RAR 2.9's filter programs
    ///   may run, which an archive shares among its decoders.
    /// - Throws: `unsupported(.compression)` for a version with no decoder.
    package static func make(for version: RARDecoderVersion, budget: RARVMBudget = RARVMBudget()) throws -> any RARDecoder {
        switch version {
        case .v15: return RAR15Decoder()
        case .v20: return RAR20Decoder()
        case .v29: return RAR29Decoder(budget: budget)
        case .v50, .v70: return RAR5Decoder()
        }
    }
}

// MARK: - Filters shared by RAR 3, 4, and 5

/// The filters whose code RAR 3's standard programs and RAR 5's filter
/// types share. Each rewrites one stretch of unpacked bytes in place.
package enum RARFilters {
    /// The size x86 call addresses wrap at (rardecode's `fileSize`).
    private static let callAddressSpace: Int32 = 0x100_0000

    /// Undoes the delta transform: the stretch holds `channels` interleaved
    /// byte streams, each stored as differences (rardecode's `filterDelta`).
    package static func delta(channels: Int, _ bytes: inout [UInt8]) {
        var result = [UInt8](repeating: 0, count: bytes.count)
        var source = 0
        // A channel past the stretch's length would hold no bytes.
        for channel in 0..<max(0, min(channels, bytes.count)) {
            var value: UInt8 = 0
            for index in stride(from: channel, to: bytes.count, by: channels) {
                value &-= bytes[source]
                source += 1
                result[index] = value
            }
        }
        bytes = result
    }

    /// Undoes the x86 transform: the relative address after each call
    /// opcode (0xE8, and 0xE9 jumps too with `alsoJumps`) was stored as an
    /// absolute one (rardecode's `filterE8`).
    ///
    /// - Parameters:
    ///   - wrapsPosition: RAR 5's form, in which the position counts modulo
    ///     16 MB; RAR 3's does not wrap.
    ///   - position: where the stretch starts in the member.
    package static func x86(alsoJumps: Bool, wrapsPosition: Bool, _ bytes: inout [UInt8], position: Int64) {
        let space = callAddressSpace
        var current = Int32(truncatingIfNeeded: position)
        var index = 0
        // An opcode counts only with four address bytes after it.
        while bytes.count - index >= 5 {
            let opcode = bytes[index]
            index += 1
            current &+= 1
            guard opcode == 0xE8 || (alsoJumps && opcode == 0xE9) else { continue }
            if wrapsPosition { current %= space }
            let address = Int32(bitPattern: bytes.littleEndianWord32(at: index))
            if address < 0 {
                if address &+ current >= 0 { bytes.setLittleEndianWord32(UInt32(bitPattern: address &+ space), at: index) }
            } else if address < space {
                bytes.setLittleEndianWord32(UInt32(bitPattern: address &- current), at: index)
            }
            current &+= 4
            index += 4
        }
    }

    /// Undoes the ARM transform: the 24-bit offset of each BL instruction
    /// was stored as an absolute one (rardecode's `filterArm`).
    package static func arm(_ bytes: inout [UInt8], position: Int64) {
        let start = UInt64(truncatingIfNeeded: position)
        var index = 0
        while bytes.count - index > 3 {
            if bytes[index + 3] == 0xEB {
                // The low 24 bits are the offset; the subtraction borrows
                // only upwards, so the opcode byte is put back as it was.
                let instruction = UInt32(truncatingIfNeeded: (start &+ UInt64(index)) / 4)
                let offset = (bytes.littleEndianWord32(at: index) &- instruction) & 0xFF_FFFF
                bytes.setLittleEndianWord32(offset | 0xEB00_0000, at: index)
            }
            index += 4
        }
    }
}
