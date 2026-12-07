/// SplitMix64: a tiny deterministic generator, so randomized tests repeat
/// exactly from run to run. Both Mac test bundles and the iPhone's compile
/// this file, so a test that draws from it can be in either bundle.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    /// Advance the state and scramble it into the next output.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
