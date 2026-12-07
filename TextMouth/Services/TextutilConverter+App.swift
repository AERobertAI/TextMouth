import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The App's Run

/// The app's half of `TextutilConverter` (FR76): the tool, its limits, and
/// the run of textutil in a child process under the watchdog
/// (`WatchedProcess`), which only the app can start. The parsers keep the
/// formats, the failures, what textutil writes, its arguments, and a
/// document's size, and reach this run through their seam,
/// `TextutilConversion`, whose converter (`ForParsers`)
/// `LaunchSeams.install()` installs at launch.
extension TextutilConverter {
    // MARK: The Tool

    /// What runs a conversion, and what watches it: textutil under the
    /// watchdog's rules in the app, replaced in tests by a stand-in child
    /// (a `sleep`, or a script) and tight limits.
    struct Tool: Sendable {
        /// The executable and arguments that write `input`, read as
        /// `format`, to `output`: HTML, or plain text when `output`'s name
        /// ends in `plainTextTemporarySuffix` (`Output(outputName:)`).
        var command: @Sendable (_ input: URL, _ format: TextutilInputFormat, _ output: URL)
            -> (executable: URL, arguments: [String])
        /// What the watchdog allows a conversion of a document of the given
        /// size in bytes.
        var limits: @Sendable (_ bytes: Int64) -> WatchedProcess.Limits
        /// How the watchdog reads the child's resident memory.
        var residentMemory: @Sendable (pid_t) -> Int64?

        /// Apple's own converter.
        static let textutil = Tool(
            command: { input, format, output in
                (URL(fileURLWithPath: "/usr/bin/textutil"), TextutilConverter.arguments(input: input, format: format, output: output))
            },
            limits: { TextutilConverter.limits(forBytes: $0) },
            residentMemory: { WatchedProcess.residentMemory(of: $0) }
        )
    }

    /// The tool conversions use: Apple's textutil, unless a test binds a
    /// stand-in with `TextutilConverter.$tool.withValue(_:operation:)`, which
    /// reaches every conversion that operation makes on its own thread,
    /// however deep in an import or a reader's load it is made (a count of
    /// runs, a child that hangs). It is read on the caller's thread, as
    /// `DocumentByteLimit.current` is: a detached task does not inherit it.
    @TaskLocal static var tool: Tool = .textutil

    /// What the watchdog allows for a document of `bytes` bytes: 30 seconds
    /// and one more for each million bytes, 1 GiB of memory (as afconvert's),
    /// and a stall allowance as long as the time allowance. textutil writes
    /// its output only at the end, so a shorter one would kill every
    /// conversion while it was still reading. The CPU allowance stays at its
    /// default, four times the wall clock.
    static func limits(forBytes bytes: Int64) -> WatchedProcess.Limits {
        let seconds = 30 + Double(bytes) / 1_000_000
        return WatchedProcess.Limits(
            maximumSeconds: seconds,
            maximumResidentBytes: 1_073_741_824,
            maximumStalledSeconds: seconds
        )
    }

    // MARK: Converting

    /// The HTML textutil writes from the document at `source`, read as
    /// `format`. Synchronous, for the import and the Markdown cache, which
    /// run off the main thread. `folder` holds the hidden file textutil
    /// writes, which is removed however this ends.
    /// - Throws: `FileImportError.noTextToRead` for an empty document,
    ///   `DocumentTooLargeError` for one, or an output, past the limit
    ///   (`DocumentByteLimit`), `Failure`, and `CancellationError`.
    static func html(
        of source: URL,
        as format: TextutilInputFormat,
        workingIn folder: URL,
        using tool: Tool = TextutilConverter.tool
    ) throws -> String {
        try run(of: source, as: format, kind: .html, workingIn: folder, using: tool)
    }

    /// The plain text textutil writes from the document at `source`, read
    /// as `format` (PG11): every page break kept as a form feed (U+000C),
    /// which the HTML loses. The same run as `html(of:as:workingIn:using:)`
    /// in every other way: the same options, watchdog, limits, cancellation,
    /// working folder, and throws.
    static func plainText(
        of source: URL,
        as format: TextutilInputFormat,
        workingIn folder: URL,
        using tool: Tool = TextutilConverter.tool
    ) throws -> String {
        try run(of: source, as: format, kind: .plainText, workingIn: folder, using: tool)
    }

    /// One watched run of textutil writing `kind`, shared by `html` and
    /// `plainText`.
    private static func run(
        of source: URL,
        as format: TextutilInputFormat,
        kind: Output,
        workingIn folder: URL,
        using tool: Tool
    ) throws -> String {
        // Size the source before anything runs. The limit is read here, on
        // the caller's thread: the detached task below does not inherit a
        // task-local, and the output is held to the same limit.
        let size = try documentSize(of: source)
        guard size > 0 else { throw FileImportError.noTextToRead }
        let limit = DocumentByteLimit.current
        try DocumentByteLimit.check(byteCount: size)

        let name = source.lastPathComponent
        let output = folder.appendingPathComponent(".\(UUID().uuidString)\(kind.temporarySuffix)")
        defer { try? FileManager.default.removeItem(at: output) }

        let command = tool.command(source, format, output)
        let limits = tool.limits(size)
        // An import's Cancel kills the child (`ImportCancellation`). Like the
        // limit, the cancellation is read here, on the caller's thread: the
        // detached task below does not inherit task-locals.
        let cancellation = ImportCancellation.current
        let outcome: WatchedProcess.Outcome
        do {
            outcome = try AsyncBridge.waitForResult(cancelledBy: cancellation) {
                try await WatchedProcess.run(
                    command.executable,
                    arguments: command.arguments,
                    watching: output,
                    limits: limits,
                    residentMemory: tool.residentMemory
                )
            }
        } catch is CancellationError where cancellation?.isCancelled == true {
            // The reader cancelled the import: the child is gone, and the
            // import ends as a cancelled one does.
            throw ImportCancelled()
        }

        switch outcome {
        case .exited(status: 0):
            // textutil exits 0 when it cannot read a file, writing no output
            // file: a missing one means the file could not be read.
            guard FileManager.default.fileExists(atPath: output.path) else {
                throw unreadable(format, name: name, because: "wrote nothing") // l10n: no (debug log text)
            }
        case let .exited(status):
            throw unreadable(format, name: name, because: "exited with status \(status)") // l10n: no (debug log text)
        case .couldNotStart:
            throw unreadable(format, name: name, because: "could not start") // l10n: no (debug log text)
        case let .killed(reason):
            DiagnosticLog.event(.import, "TEXTUTIL_KILLED: \(name): \(reason.words)")
            throw Failure.stopped(reason: reason.words)
        }

        // The HTML is held to the same limit before it is read. Invalid
        // bytes become the replacement character rather than failing the read.
        let written = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard Int64(written) <= limit else { throw DocumentTooLargeError(limit: limit) }
        return String(decoding: try Data(contentsOf: output), as: UTF8.self)
    }

    /// The `unreadable` failure for `format`, logged as one import event
    /// naming the file `name` and what happened.
    private static func unreadable(_ format: TextutilInputFormat, name: String, because what: String) -> Failure {
        DiagnosticLog.event(.import, "TEXTUTIL_FAILED: \(name): \(what)")
        return .unreadable(format)
    }

    // MARK: The Parsers' Converter

    /// The converter the document reader reaches through its seam
    /// (`TextutilConversion`, FR76): each conversion runs here as the app's
    /// own do, with the tool bound on the caller's thread
    /// (`TextutilConverter.tool`). `LaunchSeams.install()` installs it at
    /// launch.
    struct ForParsers: TextutilConverting {
        func convert(
            _ source: URL,
            as format: TextutilInputFormat,
            to kind: Output,
            workingIn folder: URL
        ) throws -> String {
            try TextutilConverter.run(of: source, as: format, kind: kind, workingIn: folder, using: TextutilConverter.tool)
        }
    }
}
