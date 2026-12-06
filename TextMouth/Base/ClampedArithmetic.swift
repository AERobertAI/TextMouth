// MARK: - Arithmetic That Cannot Trap

// In Base, below everything that calls it: the app's transcript code and
// speech export, Export's caption writers (TimedTextWriters), a module of its
// own (R109), and the archives' size budget. The one saturating add of the
// app and its libraries: for every fixed-width integer, so `Int` times and
// `Int64` sizes share it.
extension FixedWidthInteger {
    /// This number plus `other`, held at the type's largest or smallest value
    /// rather than trapping: the times, lengths and sizes read from a book's
    /// files are untrusted, and a damaged one must not crash TextMouth.
    /// - The transcript text builder uses it, and so do a transcript's
    ///   captions (FMT23): their times on the book's timeline
    ///   (`Transcript.bookTimelineCues`) and their timing lines; and a
    ///   transcript from outside, laying a book's files one after another on
    ///   its timeline (`OutsideTranscript`).
    /// - An archive's declared and written sizes (`ArchiveInspection`,
    ///   `ArchiveBudget`) are never negative, so their sum past 64 bits is
    ///   `Int64.max`, the largest size, which no limit allows.
    /// - A speech export adds the room its two folders need on one disk
    ///   (`SpeechExportSpace`).
    package func clampedPlus(_ other: Self) -> Self {
        let (sum, overflowed) = addingReportingOverflow(other)
        // An overflow runs in the direction the added number points.
        return overflowed ? (other < 0 ? Self.min : Self.max) : sum
    }

    /// This number minus `other`, held at the type's largest or smallest
    /// value rather than trapping.
    package func clampedMinus(_ other: Self) -> Self {
        let (difference, overflowed) = subtractingReportingOverflow(other)
        // An overflow runs the opposite way to the subtracted number.
        return overflowed ? (other < 0 ? Self.max : Self.min) : difference
    }
}
