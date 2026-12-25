import Foundation
import TextMouthBase

/// The apps' log sink (FR76): `DiagnosticLog`'s policy lives in TextMouthBase,
/// and its files here, in the folder `TextMouthPaths.logDestination` resolves
/// for every line (the data directory's Logs folder, or this Mac's
/// ~/Library/Logs/TextMouth). Both apps install it first thing at launch
/// (`LaunchSeams.install()`).
struct DiagnosticLogFileSink: DiagnosticLogSink {
    /// The active data directory, whose location every line leaves out.
    var dataDirectory: URL {
        TextMouthPaths.root
    }

    /// Hands `line` to the writer beneath `TextMouthPaths`, which writes it
    /// on a queue of its own and never blocks.
    func append(_ line: String, to file: DiagnosticLog.File) {
        TextMouthPaths.appendLog(to: file, message: line)
        #if os(iOS)
        #if DEBUG && targetEnvironment(simulator)
        PhoneLaunchRequest.copyLogLine(line)
        #endif
        #endif
    }
}

extension DiagnosticLog.File {
    /// Where the file is now: in the folder lines go to now.
    var url: URL {
        TextMouthPaths.logsDir.appendingPathComponent(rawValue)
    }
}
