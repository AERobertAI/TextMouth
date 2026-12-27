import Foundation

/// The arithmetic between one of TextMouth's own audio readers and the
/// encoder that writes its samples: floating-point samples made whole
/// numbers, more than two channels mixed to stereo, and samples packed
/// into the bytes the encoder takes. Pure functions of their numbers, with
/// nothing that can trap on any sample.
package enum OwnAudioSamples {
    /// The bits floating-point samples become: 24, the depth TextMouth
    /// writes for every floating-point source.
    package static let bitsForFloats = 24

    /// `block`, the bit patterns of 32-bit floats from -1 to 1, as signed
    /// 24-bit whole numbers: scaled, rounded, and held inside the range. A
    /// sample that is not a number becomes silence.
    package static func wholeNumbers(fromFloats block: [Int32]) -> [Int32] {
        let scale = Float(1 << (bitsForFloats - 1))
        return block.map { pattern in
            let value = Float(bitPattern: UInt32(bitPattern: pattern)) * scale
            guard value.isFinite else { return value.isNaN ? 0 : (value < 0 ? -(1 << 23) : (1 << 23) - 1) }
            return Int32(max(-scale, min(scale - 1, value.rounded())))
        }
    }

    /// How much of each channel goes to the left and to the right ear in a
    /// stereo mix, by the channel's bit in a WAVE channel mask: front left
    /// and right keep their sides, the centre and anything overhead go to
    /// both 3 dB down, the back and side pairs keep their sides 3 dB down,
    /// and the low-frequency channel is left out, as the ITU mix leaves it.
    package static func stereoGains(forSpeakerBit bit: Int) -> (left: Double, right: Double) {
        let down = 0.5.squareRoot()
        switch bit {
        case 0: return (1, 0)          // front left
        case 1: return (0, 1)          // front right
        case 2: return (down, down)    // front centre
        case 3: return (0, 0)          // low frequency
        case 4, 9: return (down, 0)    // back left, side left
        case 5, 10: return (0, down)   // back right, side right
        case 6: return (0.866, 0.5)    // front left of centre
        case 7: return (0.5, 0.866)    // front right of centre
        default: return (0.5, 0.5)     // back centre and the speakers overhead
        }
    }

    /// What the channels of a file are taken for when it has three to eight
    /// of them and does not say which is which, by their number: the
    /// loudspeakers as a WAVE channel mask, and Core Audio's name for the
    /// same ones in the same order, which afconvert is given, so that both
    /// apps mix alike. They are the orders films and WAVE files keep. The
    /// last of three is taken for the centre, where the speech would be; as
    /// the low-frequency channel, FFmpeg's guess, nobody would hear it.
    package static let assumedLayouts: [Int: (mask: UInt32, coreAudioName: String)] = [
        3: (0x007, "MPEG_3_0_A"), // left, right, centre
        4: (0x107, "MPEG_4_0_A"), // left, right, centre, back centre
        5: (0x037, "MPEG_5_0_A"), // left, right, centre, back left and right
        6: (0x03F, "MPEG_5_1_A"), // left, right, centre, low frequency, back left and right
        7: (0x70F, "WAVE_6_1"),   // left, right, centre, low frequency, back centre, side left and right
        8: (0x63F, "WAVE_7_1"),   // left, right, centre, low frequency, back left and right, side left and right
    ]

    /// The left and right gains of each of `channels` channels laid out as
    /// `mask` says (its set bits, lowest first, name the channels in
    /// order; a channel past the mask's bits goes to both ears), scaled so
    /// that neither ear can clip: each side's gains sum to at most 1. With
    /// no mask the channels are those of `assumedLayouts`, and past eight
    /// each goes to both ears.
    package static func stereoGains(channels: Int, mask: UInt32?) -> [(left: Double, right: Double)] {
        let mask = mask ?? assumedLayouts[channels]?.mask ?? 0
        let bits = (0..<32).filter { mask & (UInt32(1) << UInt32($0)) != 0 }
        var gains = (0..<max(channels, 0)).map { index in
            index < bits.count ? stereoGains(forSpeakerBit: bits[index]) : (left: 0.5, right: 0.5)
        }
        let loudest = max(gains.reduce(0) { $0 + $1.left }, gains.reduce(0) { $0 + $1.right }, 1)
        for index in gains.indices {
            gains[index].left /= loudest
            gains[index].right /= loudest
        }
        return gains
    }

    /// `block`, frames of `gains.count` channels, mixed to stereo by
    /// `gains` (`stereoGains(channels:mask:)`), each sum rounded to a whole
    /// number. A block that is not whole frames loses its last part frame.
    package static func stereo(_ block: [Int32], gains: [(left: Double, right: Double)]) -> [Int32] {
        let channels = gains.count
        guard channels > 0 else { return [] }
        let frames = block.count / channels
        var mixed = [Int32](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            var left = 0.0, right = 0.0
            for channel in 0..<channels {
                let sample = Double(block[frame * channels + channel])
                left += sample * gains[channel].left
                right += sample * gains[channel].right
            }
            mixed[frame * 2] = Int32(clamping: Int64(left.rounded()))
            mixed[frame * 2 + 1] = Int32(clamping: Int64(right.rounded()))
        }
        return mixed
    }

    /// The one channel that both channels of `block`, frames of two, hold;
    /// nil when they differ in any sample.
    package static func sharedChannel(of block: [Int32]) -> [Int32]? {
        var channel = [Int32]()
        channel.reserveCapacity(block.count / 2)
        for left in stride(from: 0, to: block.count - 1, by: 2) {
            guard block[left] == block[left + 1] else { return nil }
            channel.append(block[left])
        }
        return channel
    }

    /// `block`, samples of `bits` bits, as the little-endian bytes of
    /// whole numbers `container` bits wide (16 or 32), each sample moved up
    /// to the container's top bits, so a 20-bit sample in 32 bits keeps its
    /// value in the upper 20. A sample wider than its `bits` (only a
    /// damaged file gives one) loses its upper bits rather than trapping.
    package static func packed(_ block: [Int32], bits: Int, container: Int) -> [UInt8] {
        let shift = Int32(max(container - bits, 0))
        var bytes = [UInt8]()
        bytes.reserveCapacity(block.count * container / 8)
        for sample in block {
            let moved = sample << shift
            bytes.append(UInt8(truncatingIfNeeded: moved))
            bytes.append(UInt8(truncatingIfNeeded: moved >> 8))
            if container == 32 {
                bytes.append(UInt8(truncatingIfNeeded: moved >> 16))
                bytes.append(UInt8(truncatingIfNeeded: moved >> 24))
            }
        }
        return bytes
    }
}
