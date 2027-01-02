import Foundation

extension UUID {
    /// Eight characters identify a book or owner in the log without its name.
    package nonisolated var logTag: String { String(uuidString.prefix(8)) }
}

extension Optional where Wrapped == UUID {
    /// The same tag for an optional owner, including a handoff with none.
    package nonisolated var logTag: String { self?.logTag ?? "none" }
}

/// TextMouth's one policy for its diagnostic logs: what a line may say,
/// which lines are written, and how many (TODO Q07). Log lines go through
/// here, to the sink each app installs at launch (`DiagnosticLogSink`, FR76):
/// the apps' sink hands them to `TextMouthPaths.appendLog` and the log writer
/// beneath it (`LogWriter`), which writes them without ever blocking or
/// crashing the app and rotates each file at 2 MB into a single `.previous`
/// generation. Nothing else calls that writer, as `LogContentPolicyTests`
/// checks.
///
/// ## What a line may contain
///
/// The logs never leave the user's Mac, but they are still no place for what
/// the user reads:
/// - **Never book text.** No chapter text, excerpt, spoken chunk, heading,
///   bookmark note, search result, or accessibility label (a label can be any
///   of those). Log offsets, lengths, counts, and indexes instead.
/// - **Never the contents of substitution rules.** Their patterns and
///   replacements are the user's own words, often taken from a book. Log how
///   many rules there are, or which one by position.
/// - **File names and package-relative paths, never absolute paths.** Every
///   line is written with the data directory's location removed from the
///   paths in it (`Library/Fiction/Dune-…tmb/content.md`), and
///   `loggablePath(_:)` names anything outside the data directory by its name
///   alone.
/// - **Book titles only in `event` lines,** as `Book.diagnosticTitle` gives
///   them. A trace line names a book by the first eight characters of its ID.
/// - **Nothing that tells which temporary book was read** (FR131): neither
///   its title nor the name of a file of its own (`Book.opaqueLogTag`).
/// - **English in every language**, so one search finds a line in everyone's
///   log: counts and numbers are written plainly
///   (`CountWording.englishSeconds(_:)`), never as the interface writes them.
///   Only an error's own description is logged as it comes.
///
/// `LogContentPolicyTests` scans the source for log calls that break these
/// rules.
///
/// ## Which lines are written
///
/// - `event`: a one-off line worth having whenever it happens: a failure, a
///   fallback, a repair, a migration, a sleep timer starting or expiring.
///   Most begin with an upper-case tag (`IMPORT_FAILED:`, `FOLDER_REPAIR:`)
///   that tooling and the TODO search for, so a tag never changes. Event
///   lines are always written, exactly as given apart from the content rules,
///   and echoed to the console.
/// - `trace`: routine chatter, logged on every tick or playback event:
///   positions, skips, chapter changes, look-ahead renders, speech chunks,
///   VoiceOver focus attempts, media-route bookkeeping. Trace lines are
///   written only while tracing is on (see `TraceSwitch`), marked
///   `TRACE <category>:`, and at most `traceLinesPerSecond` a second in each
///   category; the lines over that limit are dropped and counted, and one
///   `TRACE_SUPPRESSED:` line in the debug log reports them, at most once a
///   minute for each category.
package enum DiagnosticLog {
    /// A parser or record writer can report a title, a path, or an error
    /// quoting a line of the book. During protected work keep only the
    /// category and book ID. Other tasks continue logging normally.
    @TaskLocal package static var protectedBookID: UUID? = nil

    // MARK: - Levels, Categories, and Files

    /// Whether a line is always written, or only while tracing.
    package enum Level: Sendable {
        /// A one-off line: always written.
        case event
        /// Routine chatter: written only while tracing is on, within the
        /// rate limit.
        case trace
    }

    /// The part of the app a line is about. Trace lines are rate-limited
    /// separately in each category and marked with its name.
    package enum Category: String, CaseIterable, Sendable {
        /// Speech, audiobook playback, chapters, the sleep timer, and media
        /// controls.
        case playback
        /// VoiceOver focus requests in windows and sheets.
        case focus
        /// Importing books and reading their files.
        case `import`
        /// The data directory: the library index, book packages, settings,
        /// and migrations.
        case storage
        /// Listening statistics.
        case statistics
        /// The app as a whole: its launch, and the app-wide actions it
        /// routes to its windows (`LibraryWindowRouter`).
        case app
        /// Podcast and article feeds (FR03): their records, refreshes, and
        /// downloads. Lines name a feed's host, never its whole address,
        /// which can carry a private feed's token.
        case feeds
    }

    /// The log files, all in one folder: the data directory's Logs folder,
    /// or this Mac's ~/Library/Logs/TextMouth, as Storage settings choose
    /// and the data directory allows (`TextMouthPaths.logDestination`). Each
    /// keeps at most two generations: itself and one `.previous`. Where a
    /// file is now (`url`) is the app's to say, beside its sink
    /// (`DiagnosticLogFileSink`).
    package enum File: String, CaseIterable, Sendable {
        /// The main log: every line that has no log of its own below.
        case debug = "textmouth_debug.log"
        /// The sleep timer's log: each timer from start to expiry, with the
        /// shortcuts and window routing that reached it.
        case sleepTimer = "textmouth_timer.log"
        /// Speech's log: the switches between direct speech and rendered
        /// audio, and how each chunk of direct speech started and finished.
        case speechTransitions = "textmouth_transition.log"
    }

    // MARK: - Limits

    /// How many trace lines of one category are written in a second, at
    /// most, and in one burst. A VoiceOver focus request writes about two
    /// dozen lines over its first second, so one passes whole; a flood, such
    /// as a held skip key, is cut to this rate.
    package static let traceLinesPerSecond = 20

    /// The shortest time between two reports of dropped trace lines in one
    /// category.
    package static let suppressionReportInterval: TimeInterval = 60

    /// The tag of the line that reports dropped trace lines.
    package static let suppressionTag = "TRACE_SUPPRESSED"

    /// The most lines held in memory before a sink is installed
    /// (`install(sink:)`). Both apps install theirs before they log anything,
    /// so none is held there; the limit only keeps a process that never
    /// installs one, such as a test bundle without the app, from holding
    /// lines without end. A line over it is not kept.
    package static let heldLineLimit = 10_000

    /// The root folder, standing for no data directory: it has no prefix to
    /// remove (`dataDirectoryPrefixes(of:)`), so every absolute path is named
    /// by its name alone, as one outside the data directory is.
    package static let noDataDirectory = URL(fileURLWithPath: "/", isDirectory: true)

    // MARK: - The Sink

    /// Sets where the app's lines go (FR76): each app's file sink, once,
    /// first thing at launch (`LaunchSeams.install()`). A line logged before
    /// then was held, and is written now, in the order it came.
    package static func install(sink: any DiagnosticLogSink) {
        Gate.shared.install(sink)
    }

    // MARK: - Writing Lines

    /// Writes `message` as an event: always, to `file`, and to the console.
    /// - Parameters:
    ///   - category: The part of the app the line is about.
    ///   - message: The line, normally beginning with its tag.
    ///   - file: The log to write it to: the debug log unless the line
    ///     belongs to the sleep timer's or speech's own log.
    package static func event(_ category: Category, _ message: String, in file: File = .debug) {
        Gate.shared.record(.event, category, message, in: file)
    }

    /// Writes `message` as a trace line, while tracing is on and the rate
    /// limit allows. The message is not even built otherwise.
    /// - Parameters:
    ///   - category: The part of the app the line is about.
    ///   - message: The line. It must hold no book title (see the policy).
    ///   - file: The log to write it to.
    package static func trace(_ category: Category, _ message: @autoclosure () -> String, in file: File = .debug) {
        Gate.shared.record(.trace, category, message(), in: file)
    }

    /// Writes `message` at `level`, for the helpers that log lines of both
    /// levels to one file.
    package static func log(_ level: Level, _ category: Category, _ message: @autoclosure () -> String, in file: File = .debug) {
        Gate.shared.record(level, category, message(), in: file)
    }

    // MARK: - Content

    /// The whole milliseconds since `uptime`, a moment in seconds of system
    /// uptime (`ProcessInfo.systemUptime`), as a line gives how long
    /// something took or waited.
    package static func milliseconds(sinceUptime uptime: TimeInterval) -> Int {
        Int(((ProcessInfo.processInfo.systemUptime - uptime) * 1_000).rounded())
    }

    /// How a log line names the file or folder at `path`: its path inside the
    /// data directory, or only its name when it lies anywhere else. A relative
    /// path is already loggable and is returned as it is. Before the app
    /// installs its sink no data directory is known, so an absolute path is
    /// named by its name alone. A file of a temporary book isn't named at all.
    package static func loggablePath(_ path: String) -> String {
        loggablePath(path, dataDirectory: Gate.shared.dataDirectory ?? noDataDirectory)
    }

    /// How a log line names the file or folder at `url` (see
    /// `loggablePath(_:)` for a path).
    package static func loggablePath(_ url: URL) -> String {
        loggablePath(url.path)
    }

    /// `loggablePath(_:)` with the data directory given, so tests can supply
    /// their own.
    package static func loggablePath(_ path: String, dataDirectory: URL) -> String {
        for prefix in dataDirectoryPrefixes(of: dataDirectory) where path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        guard !MachineLocalPaths.isTemporarySource(path) else { return temporaryBookFile }
        guard path.hasPrefix("/") else { return path }
        return (path as NSString).lastPathComponent
    }

    /// What a line calls any file of a temporary book (FR131).
    package static let temporaryBookFile = "a temporary book's file" // l10n: no (debug log)

    /// `message` as a log line may hold it: on one line, every line break
    /// made a space so each entry stays one line, and with the data
    /// directory's location removed from every path in it.
    package static func policed(_ message: String, dataDirectory: URL) -> String {
        let oneLine = message.components(separatedBy: .newlines).joined(separator: " ")
        return dataDirectoryPrefixes(of: dataDirectory).reduce(oneLine) { line, prefix in
            line.replacingOccurrences(of: prefix, with: "")
        }
    }

    /// The ways a path inside `dataDirectory` can begin, each ending in a
    /// slash, longest first so that no spelling is cut out of a longer one.
    ///
    /// The system reaches /var, /tmp, and /etc through /private, so a path
    /// there may be spelled either way: the app's own `/var/folders/…` and a
    /// resolved `/private/var/folders/…`. The root directory itself has no
    /// prefix to remove: stripping "/" would remove every slash.
    package static func dataDirectoryPrefixes(of dataDirectory: URL) -> [String] {
        var path = dataDirectory.path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        guard path.count > 1 else { return [] }
        var spellings = [path]
        if path.hasPrefix("/private/") {
            spellings.append(String(path.dropFirst("/private".count)))
        } else if ["/var/", "/tmp/", "/etc/"].contains(where: { path.hasPrefix($0) }) {
            spellings.append("/private" + path)
        }
        return spellings.map { $0 + "/" }.sortedStably { $0.count > $1.count }
    }

    /// The line reporting that `dropped` trace lines of `category` were
    /// dropped, at most `limit` a second being kept, the first of them at
    /// `firstDropped`.
    package static func suppressionNote(
        _ dropped: TraceRateLimiter.DroppedLines,
        category: Category,
        limit: Int,
        firstDropped: Date
    ) -> String {
        let lines = dropped.count == 1 ? "line" : "lines"
        return "\(suppressionTag): dropped \(dropped.count) \(category.rawValue) trace \(lines) "
            + "since \(firstDropped), over the limit of \(limit) a second"
    }
}

// MARK: - The Trace Switch

extension DiagnosticLog {

    /// Whether trace lines are written. Tracing is off unless the developer
    /// turns it on, in either of two ways:
    /// - the environment variable `TEXTMOUTH_TRACE_LOG`, set to anything but
    ///   an empty value, `0`, `false`, `no`, or `off`, for one launch;
    /// - the hidden preference `diagnosticTraceLogging`, which has no control
    ///   in Settings: `defaults write com.textmouth.TextMouth
    ///   diagnosticTraceLogging -bool YES`, and `-bool NO` to turn it off.
    ///   It is read from the runtime's preferences store for every trace
    ///   line, so a change applies at once, and hosted tests use their own
    ///   sandboxed store.
    package enum TraceSwitch {
        /// The environment variable that turns tracing on for one launch.
        package static let environmentVariable = "TEXTMOUTH_TRACE_LOG"

        /// The hidden preference that turns tracing on until turned off.
        /// Read leniently, so `-bool YES`, `-int 1`, and `-string true` all
        /// count.
        package static let preference = StoredPreference<Bool>(
            key: "diagnosticTraceLogging",
            read: { store, key in store.bool(forKey: key) },
            write: { value, store, key in store.set(value, forKey: key) }
        )

        /// Values of the environment variable that leave tracing off.
        private static let offValues: Set<String> = ["", "0", "false", "no", "off"]

        /// Whether a process with `environment` traces from launch.
        package static func environmentTurnsTracingOn(_ environment: [String: String]) -> Bool {
            guard let value = environment[environmentVariable] else { return false }
            return !offValues.contains(value.trimmingCharacters(in: .whitespaces).lowercased())
        }

        /// Whether tracing is on, given what the environment says and the
        /// preferences store that may hold the hidden preference.
        package static func isOn(environmentTurnsTracingOn: Bool, preferences: UserDefaults) -> Bool {
            environmentTurnsTracingOn || preference.read(from: preferences)
        }

        /// Whether this process traces now. The environment cannot change
        /// while the app runs, so it is read once.
        package static var isOnInThisProcess: Bool {
            isOn(
                environmentTurnsTracingOn: processEnvironmentTurnsTracingOn,
                preferences: TextMouthRuntime.current.preferences
            )
        }

        /// What this process's environment says, read at first use.
        private static let processEnvironmentTurnsTracingOn =
            environmentTurnsTracingOn(ProcessInfo.processInfo.environment)
    }
}

// MARK: - The Rate Limit

extension DiagnosticLog {

    /// The rate limit of one category's trace lines: a token bucket holding
    /// up to `linesPerSecond` tokens and refilled at that rate, one token per
    /// line written. It also counts the lines it drops, for one report at
    /// most every `reportInterval`.
    ///
    /// A pure value with no clock of its own: every call says when it is, in
    /// seconds of a monotonic clock, so tests can step through time.
    package struct TraceRateLimiter: Sendable {
        /// What becomes of one trace line.
        package struct Admission: Equatable, Sendable {
            /// Whether the line is written.
            package let writesLine: Bool
            /// Lines dropped since the last report, to report before this
            /// line; nil when there is nothing to report yet.
            package let droppedLines: DroppedLines?
        }

        /// Trace lines dropped since the last report.
        package struct DroppedLines: Equatable, Sendable {
            /// How many were dropped.
            package let count: Int
            /// How long ago, in seconds, the first of them was dropped.
            package let secondsSinceFirst: TimeInterval
        }

        /// Lines written per second at most, and in one burst.
        package let linesPerSecond: Int
        /// The shortest time between two reports of dropped lines.
        package let reportInterval: TimeInterval

        /// Lines that may be written now, fractions included.
        private var tokens: Double
        /// When the tokens were last brought up to date.
        private var lastRefill: TimeInterval?
        /// Lines dropped since the last report.
        private var droppedCount = 0
        /// When the first of those lines was dropped.
        private var firstDrop: TimeInterval?
        /// When dropped lines were last reported.
        private var lastReport: TimeInterval?

        /// A limiter with a full bucket.
        package init(
            linesPerSecond: Int = DiagnosticLog.traceLinesPerSecond,
            reportInterval: TimeInterval = DiagnosticLog.suppressionReportInterval
        ) {
            self.linesPerSecond = max(1, linesPerSecond)
            self.reportInterval = reportInterval
            tokens = Double(self.linesPerSecond)
        }

        /// Decide one line arriving at `now`: written while a token is left,
        /// dropped and counted otherwise. A line that is written carries the
        /// report of the lines dropped before it once the last report is at
        /// least `reportInterval` old, so a burst is reported as soon as the
        /// limit lets a line through again, and a lasting flood once a
        /// `reportInterval`.
        package mutating func admit(at now: TimeInterval) -> Admission {
            refill(at: now)
            // A token's worth less a rounding error still pays for a line.
            guard tokens >= 1 - 1e-9 else {
                droppedCount += 1
                if firstDrop == nil { firstDrop = now }
                return Admission(writesLine: false, droppedLines: nil)
            }
            tokens = max(0, tokens - 1)
            return Admission(writesLine: true, droppedLines: takeReport(at: now))
        }

        /// Add the tokens earned since the last refill, never more than a
        /// full bucket. A time earlier than the last refill adds nothing.
        private mutating func refill(at now: TimeInterval) {
            guard let lastRefill else {
                self.lastRefill = now
                return
            }
            guard now > lastRefill else { return }
            let earned = (now - lastRefill) * Double(linesPerSecond)
            tokens = min(Double(linesPerSecond), tokens + earned)
            self.lastRefill = now
        }

        /// The lines dropped since the last report, when there are any and
        /// that report is at least `reportInterval` old at `now`; reporting
        /// them starts a new count.
        private mutating func takeReport(at now: TimeInterval) -> DroppedLines? {
            guard droppedCount > 0, let firstDrop else { return nil }
            if let lastReport, now - lastReport < reportInterval { return nil }
            let report = DroppedLines(count: droppedCount, secondsSinceFirst: max(0, now - firstDrop))
            droppedCount = 0
            self.firstDrop = nil
            lastReport = now
            return report
        }
    }
}

// MARK: - The Gate

extension DiagnosticLog {

    /// Applies the policy to each line and hands what passes to the sink:
    /// events always, trace lines while tracing is on and their category's
    /// rate limit allows. The app uses `shared`, whose sink each app installs
    /// at launch; tests make their own, with their own switch, clock, data
    /// directory, and writer.
    ///
    /// Until a gate has a sink it holds the lines that pass, at most
    /// `heldLineLimit` of them, and writes them through the sink once it is
    /// installed (`install(_:)`), in the order they came. The content rules
    /// are applied as a line is written, against the sink's data directory,
    /// so a held line leaves out the same location a line written at once
    /// does.
    ///
    /// `@unchecked Sendable`: the closures are `@Sendable` constants, and
    /// the mutable properties (the limiters, the sink, and the held lines)
    /// are only read or changed while holding `lock`.
    package final class Gate: @unchecked Sendable {
        /// The gate the app's log lines pass.
        package static let shared = Gate()

        /// Whether trace lines are written now.
        private let isTracing: @Sendable () -> Bool
        /// The current time, in seconds of a monotonic clock.
        private let now: @Sendable () -> TimeInterval
        /// Shows one event line in the console.
        private let echo: @Sendable (_ line: String) -> Void
        /// How many trace lines of a category are written a second.
        package let traceLinesPerSecond: Int
        /// The shortest time between two reports of dropped lines.
        package let reportInterval: TimeInterval

        /// Guards `limiters`, `sink`, and `held`: lines arrive from every
        /// thread. Never held while a sink is called, which may log itself.
        private let lock = NSLock()
        /// Each category's rate limit, made at its first trace line.
        private var limiters: [Category: TraceRateLimiter] = [:]
        /// Where finished lines go; nil until one is installed.
        private var sink: (any DiagnosticLogSink)?
        /// The lines that passed before there was a sink, oldest first.
        private var held: [PendingLine] = []

        /// A gate. The defaults are the app's: the trace switch, the system's
        /// uptime, no sink until the app installs its own (`install(_:)`), and
        /// standard output. A test gives a writer, and the data directory to
        /// write against (none when nil), and its gate writes at once.
        package init(
            isTracing: @escaping @Sendable () -> Bool = { TraceSwitch.isOnInThisProcess },
            now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
            dataDirectory: (@Sendable () -> URL)? = nil,
            traceLinesPerSecond: Int = DiagnosticLog.traceLinesPerSecond,
            reportInterval: TimeInterval = DiagnosticLog.suppressionReportInterval,
            write: (@Sendable (_ line: String, _ file: File) -> Void)? = nil,
            echo: @escaping @Sendable (_ line: String) -> Void = { print($0) }
        ) {
            self.isTracing = isTracing
            self.now = now
            self.traceLinesPerSecond = traceLinesPerSecond
            self.reportInterval = reportInterval
            self.echo = echo
            if let write {
                sink = ClosureSink(directory: dataDirectory ?? { DiagnosticLog.noDataDirectory }, write: write)
            }
        }

        /// Write `message` at `level` to `file`, if the policy lets it
        /// through. A trace line's message is built only when it will be
        /// written.
        package func record(_ level: Level, _ category: Category, _ message: @autoclosure () -> String, in file: File) {
            // Decide before evaluating the caller's autoclosure. Building
            // the message alone can ask a parser for the book's words.
            if let id = DiagnosticLog.protectedBookID {
                guard case .event = level else { return }
                let summary = "PROTECTED_BOOK: book \(id.logTag) \(category.rawValue)" // l10n: no (diagnostic, no text)
                deliver(PendingLine(mark: "", text: summary, file: file, echoes: false))
                return
            }
            switch level {
            case .event:
                deliver(PendingLine(mark: "", text: message(), file: file, echoes: true))
            case .trace:
                guard isTracing() else { return }
                let admission = admit(category)
                if let dropped = admission.droppedLines {
                    let firstDropped = Date().addingTimeInterval(-dropped.secondsSinceFirst)
                    let note = DiagnosticLog.suppressionNote(
                        dropped,
                        category: category,
                        limit: traceLinesPerSecond,
                        firstDropped: firstDropped
                    )
                    deliver(PendingLine(mark: "", text: note, file: .debug, echoes: false))
                }
                guard admission.writesLine else { return }
                let mark = "TRACE \(category.rawValue): " // l10n: no (debug log line)
                deliver(PendingLine(mark: mark, text: message(), file: file, echoes: false))
            }
        }

        // MARK: Sink

        /// The data directory of the installed sink, or nil before one is
        /// installed.
        package var dataDirectory: URL? {
            installedSink?.dataDirectory
        }

        /// The sink lines go to now, or nil before one is installed.
        package var installedSink: (any DiagnosticLogSink)? {
            lock.withLock { sink }
        }

        /// Makes `sink` where this gate's lines go, after writing through it,
        /// in the order they came, every line held so far. A line that passes
        /// meanwhile is held too and written in its turn; the sink takes the
        /// lines directly once none is left waiting, so the order holds.
        package func install(_ sink: any DiagnosticLogSink) {
            while true {
                let waiting = lock.withLock {
                    let waiting = held
                    held = []
                    if waiting.isEmpty { self.sink = sink }
                    return waiting
                }
                guard !waiting.isEmpty else { return }
                for line in waiting {
                    write(line, through: sink)
                }
            }
        }

        /// A line that passed the policy, on its way to the sink.
        package struct PendingLine: Sendable {
            /// Written before the text, untouched: a trace line's mark.
            package let mark: String
            /// The line itself, to which the content rules apply.
            package let text: String
            /// The log it goes to.
            package let file: File
            /// Whether it is shown in the console too: events are.
            package let echoes: Bool
        }

        /// A sink made of a test's closures.
        private struct ClosureSink: DiagnosticLogSink {
            /// The data directory to write against.
            let directory: @Sendable () -> URL
            /// The writer.
            let write: @Sendable (_ line: String, _ file: File) -> Void

            var dataDirectory: URL {
                directory()
            }

            func append(_ line: String, to file: File) {
                write(line, file)
            }
        }

        /// Writes `line` through the sink, or holds it until one is installed.
        private func deliver(_ line: PendingLine) {
            guard let sink = sinkOrHold(line) else { return }
            write(line, through: sink)
        }

        /// The installed sink; or nil, having held `line` for the sink to come
        /// while fewer than `heldLineLimit` lines wait.
        private func sinkOrHold(_ line: PendingLine) -> (any DiagnosticLogSink)? {
            lock.withLock {
                if let sink { return sink }
                if held.count < DiagnosticLog.heldLineLimit { held.append(line) }
                return nil
            }
        }

        /// Applies the content rules to `line` against `sink`'s data
        /// directory, writes it, and shows it in the console when it is an
        /// event. Called without `lock` held.
        private func write(_ line: PendingLine, through sink: any DiagnosticLogSink) {
            let finished = line.mark + DiagnosticLog.policed(line.text, dataDirectory: sink.dataDirectory)
            sink.append(finished, to: line.file)
            if line.echoes {
                echo(finished)
            }
        }

        // MARK: Rate Limit

        /// Ask `category`'s rate limit about one trace line arriving now.
        private func admit(_ category: Category) -> TraceRateLimiter.Admission {
            lock.withLock {
                let fresh = TraceRateLimiter(linesPerSecond: traceLinesPerSecond, reportInterval: reportInterval)
                return limiters[category, default: fresh].admit(at: now())
            }
        }
    }
}
