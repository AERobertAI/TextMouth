import Foundation

/// Where `DiagnosticLog` writes the lines its policy lets through: a seam (FR76),
/// so that the policy lives in TextMouthBase while the log files, their folder,
/// and the data directory belong to the app. Each app installs its sink once,
/// first thing at launch (`DiagnosticLog.install(sink:)`, from
/// `LaunchSeams.install()`); a line logged before then is held in memory and
/// written when the sink is installed, so none is lost.
package protocol DiagnosticLogSink: Sendable {
    /// The data directory in use now, whose location every line leaves out of
    /// the paths in it.
    var dataDirectory: URL { get }

    /// Appends one finished line to `file`. Called from any thread; it must
    /// never block, throw, or trap.
    func append(_ line: String, to file: DiagnosticLog.File)
}
