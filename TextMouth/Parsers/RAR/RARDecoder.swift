// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): the `decoder` interface of
// decode_reader.go, and the filters of filters.go that more than one RAR
// version uses (`filterDelta`, `filterE8`, `filterArm`).

import Foundation

/// The compression a member names in its header (rardecode's `decode…Ver`).
enum RARDecoderVersion: Equatable {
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
    var headerNumber: Int {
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
    func sharesDecoder(with other: RARDecoderVersion) -> Bool {
        let rar5: [RARDecoderVersion] = [.v50, .v70]
        return self == other || (rar5.contains(self) && rar5.contains(other))
    }
}

/// One RAR version's decompressor (rardecode's `decoder`).
///
/// A decoder is an object because it keeps its tables and history between
/// the members of a solid run. `RARUnpacker` owns it and the window, and
/// calls `begin` once for each member and then `fill` until the member ends.
protocol RARDecoder: AnyObject {
    /// Starts a member.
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

/// Makes the decoder for a version.
enum RARDecoders {
    /// A new decoder for `version`.
    ///
    /// - Throws: `unsupported(.compression)` for a version with no decoder.
    static func make(for version: RARDecoderVersion) throws -> any RARDecoder {
        switch version {
        case .v15: return RAR15Decoder()
        case .v20: return RAR20Decoder()
        case .v29: return RAR29Decoder()
        default: throw RARError.unsupported(.compression(version: version.headerNumber))
        }
    }
}

// MARK: - Filters shared by RAR 3, 4, and 5

/// The filters whose code RAR 3's standard programs and RAR 5's filter
/// types share. Each rewrites one stretch of unpacked bytes in place.
enum RARFilters {
    /// The size x86 call addresses wrap at (rardecode's `fileSize`).
    private static let callAddressSpace: Int32 = 0x100_0000

    /// Undoes the delta transform: the stretch holds `channels` interleaved
    /// byte streams, each stored as differences (rardecode's `filterDelta`).
    static func delta(channels: Int, _ bytes: inout [UInt8]) {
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
    static func x86(alsoJumps: Bool, wrapsPosition: Bool, _ bytes: inout [UInt8], position: Int64) {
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
            let address = Int32(truncatingIfNeeded: littleEndian32(bytes, at: index))
            if address < 0 {
                if address &+ current >= 0 { storeLittleEndian32(address &+ space, in: &bytes, at: index) }
            } else if address < space {
                storeLittleEndian32(address &- current, in: &bytes, at: index)
            }
            current &+= 4
            index += 4
        }
    }

    /// Undoes the ARM transform: the 24-bit offset of each BL instruction
    /// was stored as an absolute one (rardecode's `filterArm`).
    static func arm(_ bytes: inout [UInt8], position: Int64) {
        let start = UInt64(truncatingIfNeeded: position)
        var index = 0
        while bytes.count - index > 3 {
            if bytes[index + 3] == 0xEB {
                var offset = UInt64(bytes[index]) | UInt64(bytes[index + 1]) << 8 | UInt64(bytes[index + 2]) << 16
                offset &-= (start &+ UInt64(index)) / 4
                bytes[index] = UInt8(truncatingIfNeeded: offset)
                bytes[index + 1] = UInt8(truncatingIfNeeded: offset >> 8)
                bytes[index + 2] = UInt8(truncatingIfNeeded: offset >> 16)
            }
            index += 4
        }
    }

    /// The little-endian 32-bit number at `index`; the caller has checked
    /// that four bytes are there.
    private static func littleEndian32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
    }

    /// Stores `value` as four little-endian bytes at `index`.
    private static func storeLittleEndian32(_ value: Int32, in bytes: inout [UInt8], at index: Int) {
        let bits = UInt32(bitPattern: value)
        for byte in 0..<4 {
            bytes[index + byte] = UInt8(truncatingIfNeeded: bits >> UInt32(8 * byte))
        }
    }
}
