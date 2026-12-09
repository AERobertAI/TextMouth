import Foundation

/// Measuring the pitch of a pure tone from its samples, by counting how often
/// the signal crosses zero. It names no audio framework, so the iPhone's unit
/// tests share this file with the Mac's (AudioTestFixtures imports
/// AVFoundation, which no iPhone unit test may name).
enum ToneMeasurement {
    /// The times a signal crosses zero in `samples`: the sign changes, which a
    /// pure tone has twice for each cycle, so they tell its pitch.
    static func zeroCrossings<Samples: Collection>(_ samples: Samples) -> Int where Samples.Element == Float {
        var count = 0
        var previous: Float?
        for sample in samples where sample != 0 {
            if let previous, (previous < 0) != (sample < 0) { count += 1 }
            previous = sample
        }
        return count
    }

    /// The frequency of the pure tone `samples` holds, in hertz, from its
    /// zero crossings: two for each cycle, over the samples' length at
    /// `sampleRate`.
    static func toneFrequency<Samples: Collection>(_ samples: Samples, sampleRate: Double) -> Double where Samples.Element == Float {
        guard !samples.isEmpty else { return 0 }
        return Double(zeroCrossings(samples)) / 2 / (Double(samples.count) / sampleRate)
    }
}
