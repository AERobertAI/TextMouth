import Foundation

/// The fixed waits of the iPhone's screens that still time their own requests for VoiceOver's focus. The reader's
/// arrival on Play, which these once timed, and the sheets' returns wait for VoiceOver's landing instead
/// (`VoiceOverArrival`, B104); each place that follows them drops its use of these.
enum PhoneFocusPolicy {
    /// How long a screen waits before it asks for focus after a sheet or an alert has closed, in seconds.
    static let screenChangedDelay: TimeInterval = 0.35
    /// How long words wait that should follow the control VoiceOver lands on, in seconds.
    static let layoutChangedDelay: TimeInterval = 1.2
}
