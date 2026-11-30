import Foundation

/// Inputs and expected outputs for RAR 3's Itanium, picture, and sound
/// filters. The outputs come from a second implementation, written in
/// Python straight from rardecode's `filters.go`, not from TextMouth's own
/// code, so a slip in the Swift port shows as a difference.
enum RAR3FilterVectors {
    /// Two Itanium bundles and a 22-byte tail: the first's template marks its
    /// third slot, the second's all three, and every marked slot holds a
    /// branch.
    static let itaniumInput: [UInt8] = [
        48, 233, 156, 237, 12, 215, 92, 13, 17, 251, 169, 136, 115, 140, 154, 87, 214, 107,
        121, 218, 92, 87, 23, 191, 213, 91, 45, 251, 31, 116, 116, 91, 29, 159, 197, 21,
        155, 237, 68, 151, 90, 80, 131, 182, 79, 40, 223, 160, 97, 255, 124, 45, 64, 235
    ]

    /// `itaniumInput` after the Itanium filter at position 0x1230, so the
    /// bundles are numbers 0x123 and 0x124.
    static let itaniumOutput: [UInt8] = [
        48, 233, 156, 237, 12, 215, 92, 13, 17, 251, 169, 136, 67, 122, 154, 87, 214, 107,
        233, 213, 92, 87, 23, 159, 204, 91, 45, 251, 223, 97, 116, 91, 29, 159, 197, 21,
        155, 237, 68, 151, 90, 80, 131, 182, 79, 40, 223, 160, 97, 255, 124, 45, 64, 235
    ]

    /// 36 bytes of noise, read as three planes of a picture three pixels wide.
    static let rgbInput: [UInt8] = [
        61, 70, 89, 19, 183, 216, 21, 183, 26, 54, 201, 69, 91, 90, 132, 164, 100, 122,
        171, 102, 32, 187, 197, 9, 77, 32, 147, 12, 92, 236, 206, 186, 247, 12, 92, 198
    ]

    /// `rgbInput` after the picture filter with a row of 12 bytes and red at
    /// byte 0.
    static let rgbOutput: [UInt8] = [
        104, 165, 88, 200, 75, 222, 235, 199, 199, 52, 35, 23, 25, 191, 87, 83, 209, 120,
        53, 38, 88, 21, 189, 247, 223, 159, 226, 40, 4, 59, 133, 63, 21, 199, 180, 196
    ]

    /// The same with red first at byte 3, which leaves the first pixel's red
    /// and blue as they were predicted.
    static let rgbOutputRedAt3: [UInt8] = [
        195, 165, 179, 200, 75, 222, 235, 199, 199, 52, 35, 23, 25, 191, 87, 83, 209, 120,
        53, 38, 88, 21, 189, 247, 223, 159, 226, 40, 4, 59, 133, 63, 21, 199, 180, 196
    ]

    /// 150 bytes of noise (seed 5) after the sound filter with one channel:
    /// long enough for the weights to adapt four times.
    static let audioOutputMono: [UInt8] = [
        196, 9, 203, 241, 58, 222, 95, 39, 26, 60, 44, 3, 132, 224, 187, 227, 106, 7,
        39, 19, 25, 190, 254, 99, 202, 81, 87, 229, 101, 45, 230, 26, 235, 146, 139, 72,
        110, 30, 179, 88, 113, 235, 149, 8, 212, 197, 156, 124, 176, 104, 89, 212, 180, 106,
        86, 165, 109, 43, 137, 209, 128, 217, 160, 122, 80, 199, 205, 238, 196, 80, 46, 182,
        187, 15, 73, 139, 57, 179, 162, 174, 236, 3, 252, 103, 90, 21, 17, 194, 160, 160,
        113, 93, 160, 254, 107, 146, 97, 59, 98, 4, 176, 82, 185, 123, 102, 207, 64, 16,
        223, 130, 223, 122, 244, 174, 136, 53, 244, 17, 245, 96, 249, 183, 121, 151, 252, 238,
        206, 151, 23, 133, 15, 207, 4, 200, 156, 145, 191, 205, 66, 202, 118, 26, 73, 29,
        135, 94, 101, 139, 147, 214
    ]

    /// The same input with three channels.
    static let audioOutputThree: [UInt8] = [
        196, 231, 168, 9, 114, 79, 203, 75, 171, 241, 240, 99, 58, 240, 67, 222, 69, 185,
        95, 7, 35, 39, 185, 241, 26, 40, 206, 60, 114, 128, 44, 13, 215, 3, 105, 108,
        132, 68, 219, 224, 9, 161, 187, 242, 111, 227, 98, 44, 106, 120, 227, 7, 134, 252,
        39, 111, 214, 19, 243, 57, 25, 204, 214, 190, 89, 145, 254, 69, 97, 99, 165, 115,
        202, 218, 208, 81, 26, 187, 87, 212, 159, 229, 67, 117, 101, 84, 244, 45, 69, 78,
        230, 150, 223, 26, 178, 129, 235, 168, 188, 146, 18, 139, 139, 37, 66, 72, 198, 54,
        110, 186, 99, 30, 124, 121, 179, 65, 236, 88, 71, 148, 113, 27, 25, 235, 246, 189,
        149, 61, 213, 8, 173, 179, 212, 32, 4, 197, 82, 253, 156, 27, 239, 124, 245, 35,
        176, 35, 51, 104, 201, 115
    ]
}
