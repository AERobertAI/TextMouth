import Foundation

/// Measuring a tone from its samples: its pitch, by counting how often the
/// signal crosses zero, its peak, and how loud it is among others. It names
/// no audio framework, so the iPhone's unit tests share this file with the
/// Mac's (AudioTestFixtures imports AVFoundation, which no iPhone unit test
/// may name).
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

    /// How loud the tone of `hertz` is in `samples`, as its amplitude,
    /// whatever else sounds there: one term of their Fourier transform. A
    /// tone that turns a whole number of times in them adds nothing to
    /// another's.
    static func amplitude<Samples: Collection>(of hertz: Double, in samples: Samples, sampleRate: Double) -> Double where Samples.Element == Float {
        guard !samples.isEmpty else { return 0 }
        let turn = 2 * Double.pi * hertz / sampleRate
        var real = 0.0, imaginary = 0.0
        for (index, sample) in samples.enumerated() {
            real += Double(sample) * cos(turn * Double(index))
            imaginary += Double(sample) * sin(turn * Double(index))
        }
        return 2 * hypot(real, imaginary) / Double(samples.count)
    }

    /// Where the middle of the sound lies in `samples` within `reach` seconds
    /// of `time`, in seconds, weighed by its energy, and that energy, the sum
    /// of the squared samples: 0 where nothing sounds.
    static func middle(of samples: [Float], near time: Double, within reach: Double, sampleRate: Double) -> (middle: Double, energy: Double) {
        let window = Int((time - reach) * sampleRate)..<Int((time + reach) * sampleRate)
        var energy = 0.0, moment = 0.0
        for index in window.clamped(to: samples.indices) {
            let square = Double(samples[index] * samples[index])
            energy += square
            moment += square * Double(index)
        }
        return (energy > 0 ? moment / energy / sampleRate : time, energy)
    }

    /// The longest stretch of `samples` in which nothing is louder than `level`, in seconds.
    static func longestQuiet(in samples: [Float], below level: Float, sampleRate: Double) -> TimeInterval {
        var longest = 0, quiet = 0
        for sample in samples {
            quiet = abs(sample) > level ? 0 : quiet + 1
            longest = max(longest, quiet)
        }
        return Double(longest) / sampleRate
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
