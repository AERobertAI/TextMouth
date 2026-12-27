import Foundation

/// Why work done for a file was stopped before its end: by the watchdog over
/// a helper program (`WatchedProcess`, B09), by the kernel's limits on one,
/// or by the iPhone's own limits on the same work inside the app (DR34,
/// FMT54). Both platforms' watchdogs give one of these.
///
/// A reason can be said in the interface's language (`clause`) and in
/// English for the debug log (`words`) (B150). The audio editor gives the
/// listener the clause where it would give ffmpeg's own words. This type
/// lives below the parsers because two failures there hold a reason
/// (`TextutilConverter.Failure` and `BrailleTranslation.Failure`).
package enum StopReason: Equatable, Sendable, SelfDescribingCase {
    /// The work ran longer than `seconds`.
    case tookTooLong(seconds: TimeInterval)
    /// The helper's resident memory passed `bytes`.
    case usedTooMuchMemory(bytes: Int64)
    /// The file the work writes did not grow for `seconds`.
    case madeNoProgress(seconds: TimeInterval)
    /// The kernel (SIGXCPU) or the watchdog stopped the work after it used
    /// more than `seconds` of processor time.
    case usedTooMuchProcessorTime(seconds: TimeInterval)
    /// The file the work writes grew past `bytes`.
    case wroteTooMuch(bytes: Int64)
    /// The work asked for more memory at once than it may use, as FFmpeg does
    /// for a damaged file.
    case neededTooMuchMemory
    /// The iPhone's: the app's memory grew by more than `bytes` while an
    /// FFmpeg run, or one of TextMouth's own readers, worked in it (FMT54).
    case memoryGrew(bytes: Int64)
    /// The iPhone's: the work began with only `freeBytes` of memory free,
    /// under 1 GB, and the app's memory grew by more than half of that, the
    /// half TextMouth keeps free.
    case beganShortOfMemory(freeBytes: Int64)

    /// The reason as the listener reads it: the end of a sentence that says
    /// what was stopped, after its "because", as in "Converting a.wma was
    /// stopped because it ran longer than 62 seconds." Each language words it
    /// to follow the "because" of every such sentence.
    package var clause: String {
        switch self {
        case let .tookTooLong(seconds):
            // Translators: Why TextMouth stopped work on a file, after "because": the work ran too long. "It" is that work: the conversion of an audio file, the reading of a document, a braille translation, or a helper program. %lld is a whole number of seconds. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.tookTooLong", "it ran longer than \(number: Self.whole(seconds)) seconds")
        case let .usedTooMuchMemory(bytes):
            // Translators: Why TextMouth stopped work on a file, after "because": it used too much memory. %@ is a number of megabytes. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.usedTooMuchMemory", "it held more than \(Self.megabytes(bytes)) MB of memory")
        case let .madeNoProgress(seconds):
            // Translators: Why TextMouth stopped work on a file, after "because": the file it writes stopped growing. %lld is a whole number of seconds. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.madeNoProgress", "its output did not grow for \(number: Self.whole(seconds)) seconds")
        case let .usedTooMuchProcessorTime(seconds):
            // Translators: Why TextMouth stopped work on a file, after "because": it kept the processor busy too long. %lld is a whole number of seconds. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.usedTooMuchProcessorTime", "it used more than \(number: Self.whole(seconds)) seconds of processor time")
        case let .wroteTooMuch(bytes):
            // Translators: Why TextMouth stopped work on a file, after "because": the file it writes grew too large. %@ is a number of megabytes. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.wroteTooMuch", "its output passed \(Self.megabytes(bytes)) MB")
        case .neededTooMuchMemory:
            // Translators: Why TextMouth stopped converting an audio file, after "because": the conversion asked for more memory than it is allowed. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.neededTooMuchMemory", "it needed more memory than it may use")
        case let .memoryGrew(bytes):
            // Translators: Why TextMouth stopped converting an audio file on the iPhone, after "because": the app's memory grew too much during the conversion. %@ is a number of megabytes. Starts with a lowercase letter and has no full stop.
            return InterfaceText.line("stopReason.memoryGrew", "the app's memory grew by more than \(Self.megabytes(bytes)) MB while it ran")
        case let .beganShortOfMemory(freeBytes):
            // Translators: Why TextMouth stopped converting an audio file on the iPhone, after "because": little memory was free when the conversion began, and half of it must stay free. %@ is the number of megabytes that were free. Starts with a lowercase letter, unless the language writes "iPhone" first, and has no full stop.
            return InterfaceText.line("stopReason.beganShortOfMemory", "the iPhone had only \(Self.megabytes(freeBytes)) MB of memory free when it began, and TextMouth keeps half of that free")
        }
    }

    /// The reason in English, for the debug log, which stays English whatever
    /// language the interface speaks (FR34): "it ran longer than 62 seconds".
    /// A listener is told `clause`.
    package var words: String {
        switch self {
        case let .tookTooLong(seconds):
            return "it ran longer than \(CountWording.englishSeconds(Self.whole(seconds)))" // l10n: no (debug log text, which stays English)
        case let .usedTooMuchMemory(bytes):
            return "it held more than \(bytes / Self.megabyte) MB of memory" // l10n: no (debug log text, which stays English)
        case let .madeNoProgress(seconds):
            return "its output did not grow for \(CountWording.englishSeconds(Self.whole(seconds)))" // l10n: no (debug log text, which stays English)
        case let .usedTooMuchProcessorTime(seconds):
            return "it used more than \(CountWording.englishSeconds(Self.whole(seconds))) of processor time" // l10n: no (debug log text, which stays English)
        case let .wroteTooMuch(bytes):
            return "its output passed \(bytes / Self.megabyte) MB" // l10n: no (debug log text, which stays English)
        case .neededTooMuchMemory:
            return "it needed more memory than it may use" // l10n: no (debug log text, which stays English)
        case let .memoryGrew(bytes):
            return "the app's memory grew by more than \(bytes / Self.megabyte) MB while it ran" // l10n: no (debug log text, which stays English)
        case let .beganShortOfMemory(freeBytes):
            return "the iPhone had only \(freeBytes / Self.megabyte) MB of memory free when it began, and TextMouth keeps half of that free" // l10n: no (debug log text, which stays English)
        }
    }

    /// The bytes in a megabyte, as the limits count them.
    private static let megabyte: Int64 = 1_048_576

    /// `seconds` as a whole number, rounded up, so that a limit of a part of
    /// a second reads as one second and never as none.
    private static func whole(_ seconds: TimeInterval) -> Int {
        Int(seconds.rounded(.up))
    }

    /// `bytes` in whole megabytes, in the digits of the interface's region
    /// and with no grouping, as these reasons have always written a size:
    /// "1024".
    private static func megabytes(_ bytes: Int64) -> String {
        Double(bytes / megabyte).interfaceClockPart(digits: 1)
    }
}

// MARK: - Its Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses. A failure that holds a reason
/// prints it this way, as a failed test's message does; without this every reason printed alike, as its type's name.
extension StopReason {
    package var description: String {
        switch self {
        case .tookTooLong(let seconds): return "tookTooLong(seconds: \(seconds))"  // l10n: no (log text)
        case .usedTooMuchMemory(let bytes): return "usedTooMuchMemory(bytes: \(bytes))"  // l10n: no (log text)
        case .madeNoProgress(let seconds): return "madeNoProgress(seconds: \(seconds))"  // l10n: no (log text)
        case .usedTooMuchProcessorTime(let seconds): return "usedTooMuchProcessorTime(seconds: \(seconds))"  // l10n: no (log text)
        case .wroteTooMuch(let bytes): return "wroteTooMuch(bytes: \(bytes))"  // l10n: no (log text)
        case .neededTooMuchMemory: return "neededTooMuchMemory"  // l10n: no (log text)
        case .memoryGrew(let bytes): return "memoryGrew(bytes: \(bytes))"  // l10n: no (log text)
        case .beganShortOfMemory(let freeBytes): return "beganShortOfMemory(freeBytes: \(freeBytes))"  // l10n: no (log text)
        }
    }
}
