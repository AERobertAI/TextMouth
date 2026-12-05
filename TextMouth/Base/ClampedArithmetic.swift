// MARK: - Arithmetic That Cannot Trap

// In Base, below everything that calls it: the app's transcript code and
// Export's caption writers (TimedTextWriters), a module of its own (R109).
extension Int {
    /// This number plus `other`, held at `Int.max` or `Int.min` rather than
    /// trapping: the times and lengths read from a book's files are untrusted,
    /// and a damaged one must not crash TextMouth. The transcript text
    /// builder uses it, and so do a transcript's captions (FMT23): their
    /// times on the book's timeline (`Transcript.bookTimelineCues`) and
    /// their timing lines; and a transcript from outside, laying a book's
    /// files one after another on its timeline (`OutsideTranscript`).
    package func clampedPlus(_ other: Int) -> Int {
        let (sum, overflowed) = addingReportingOverflow(other)
        // An overflow runs in the direction the added number points.
        return overflowed ? (other < 0 ? Int.min : Int.max) : sum
    }

    /// This number minus `other`, held at `Int.max` or `Int.min` rather than
    /// trapping.
    package func clampedMinus(_ other: Int) -> Int {
        let (difference, overflowed) = subtractingReportingOverflow(other)
        // An overflow runs the opposite way to the subtracted number.
        return overflowed ? (other < 0 ? Int.max : Int.min) : difference
    }
}
