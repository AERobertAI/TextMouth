import Foundation

/// Measuring a tone from its samples: its pitch, by counting how often the
/// signal crosses zero, and its peak. It names no audio framework, so the
/// iPhone's unit tests share this file with the Mac's (AudioTestFixtures
/// imports AVFoundation, which no iPhone unit test may name).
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

    /// The largest magnitude among `samples`.
    static func peak<Samples: Collection>(_ samples: Samples) -> Float where Samples.Element == Float {
        samples.reduce(0) { max($0, abs($1)) }
    }
}

extension Array {
    /// The element at `index`, or nil when there is none, so a test reading
    /// a sample its audio turned out not to have fails instead of stopping
    /// the test host.
    subscript(checked index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }

    /// The elements within `range`, or nil when the array does not hold them
    /// all, for the same reason.
    subscript(checked range: Range<Int>) -> ArraySlice<Element>? {
        range.lowerBound >= 0 && range.upperBound <= count ? self[range] : nil
    }
}
