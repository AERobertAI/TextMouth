import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// One invocation. Tests supply their own streams and call run in the host,
/// without starting another app or changing the host's file descriptors.
struct TMouth {
    var output: (Data) throws -> Void = { try FileHandle.standardOutput.write(contentsOf: $0) }
    var diagnostic: (String) -> Void = { try? FileHandle.standardError.write(contentsOf: Data($0.utf8)) }
    var password: () -> Secret? = { terminalPassword() }
    var input: FileHandle? = .standardInput
    var jsonInArray = false
    /// Asks a question and returns the line typed. Nil: nobody can answer.
    var ask: ((String) -> String?)? = TMouth.terminalQuestion()
    /// Whether somebody reads the diagnostics as they come.
    var isWatched = isatty(STDERR_FILENO) == 1
    /// What reaches the TextMouth that runs.
    var caller: @MainActor () -> AppCaller = { AppCaller() }

    /// The status of a command that Control-C ended.
    static let interrupted: Int32 = 128 + SIGINT
    /// The commands that add files to the library.
    private static let importing: Set = ["import", "open"]

    /// Keep every command read-only towards preferences, the saved
    /// library and import caches, including calls made by file readers.
    /// Only the app changes the library, when a command asks it to.
    @MainActor func run(_ arguments: [String]) -> Int32 {
        TextMouthRuntime.$isTerminalCommand.withValue(true) { dispatch(arguments) }
    }

    /// Only a complete, checked request reaches a reader or writer.
    @MainActor private func dispatch(_ arguments: [String]) -> Int32 {
        do {
            let request = try Request(arguments)
            if request.options["--version"] != nil {
                try line("TextMouth " + BuildIdentity.current.version) // l10n: no (product name and version)
                return 0
            }
            if request.help {
                try help(request)
                return 0
            }
            if request.command == "list" || request.command == "search" {
                try library(request)
                return 0
            }
            if request.command == "delete" { return try delete(request) }
            if request.command == "import" { return try TMouthImport(self, request).run(request.words) }
            let files = try request.files()
            if request.command == "open" { return try open(request, files) }
            let run: (TMouth, Input) throws -> Void
            switch request.command {
            case "read": run = { try $0.read(request, $1) }
            case "info": run = { try $0.info(request, $1) }
            case "convert": return try convert(request, files)
            case "archive": run = { try $0.archive(request, at: $1.url) }
            case "feed": run = { try $0.feed(request, $1) }
            default: throw Failure.usage
            }
            return try each(files, json: request.json, name: \.diagnosticName, run: run)
        } catch {
            return report(error)
        }
    }

    /// Only a single argument can stand for a library title or ID.
    private func info(_ request: Request, _ file: Input) throws {
        if request.words.count > 1 || file.pipedAs != nil || file.isPath {
            try show(try book(at: file.url, pipedAs: file.pipedAs).details(), json: request.json)
        } else {
            try library(request, name: file.name)
        }
    }

    /// Only batches name failed files. Write each complete JSON value as
    /// it becomes available, keeping at most one book's results in memory.
    @MainActor func each<Job>(_ files: [Job], json: Bool = false, name: (Job) -> String,
                              run: (TMouth, Job) throws -> Void) throws -> Int32 {
        guard let first = files.first else { throw Failure.usage }
        if files.count == 1 {
            try run(self, first)
            return 0
        }
        // A broken stream affects every file. In particular, stop before
        // --force can replace a result we could not tell the listener about.
        var command = self
        command.jsonInArray = json
        if json { try output(Data("[".utf8)) }
        var started = false
        command.output = { bytes in
            do {
                if json && started { try output(Data(",".utf8)) }
                try output(bytes)
                started = true
            } catch { throw OutputFailure() }
        }
        var status: Int32 = 0
        for file in files {
            do { try autoreleasepool { try run(command, file) } }
            catch is OutputFailure { throw Failure.failed }
            catch {
                _ = report(error, file: name(file))
                status = 1
            }
        }
        if json { try line("]") }
        return status
    }

    /// Keep the original overview for scripts. The shorter, per-command
    /// answer includes aliases and only the requested archive operation.
    @MainActor private func help(_ request: Request) throws {
        let all = request.command == "help"
        if all {
            try request.check(0)
            try line(TMouthWording.help)
        }

        /// Use the same translated description in both forms of help.
        func entry(_ command: String, _ description: @autoclosure () -> String, _ syntax: String) throws {
            guard all || request.command == command else { return }
            try line(description())
            try line("tmouth " + command + " " + syntax) // l10n: no (shell syntax)
        }
        let file = all ? "FILE" : "FILE|- ..." // l10n: no (shell syntax)
        try entry("read", TMouthWording.read, "\(file) [--chapter N] [--headings]") // l10n: no (shell syntax)
        let book = all ? "FILE|BOOK" : "FILE|- ... | BOOK" // l10n: no (shell syntax)
        try entry("info", TMouthWording.info, "\(book) [--json] [--data-dir DIR]") // l10n: no (shell syntax)
        let out = all ? "--to FORMAT [--out FILE]" : "(-t FORMAT [-o FILE|DIR] | -o FILE.FORMAT)" // l10n: no (shell syntax)
        try entry("convert", TMouthWording.convert, "\(file) \(out) [--force]") // l10n: no (shell syntax)
        if all || request.command == "convert" { try line(Self.formats.joined(separator: ", ")) }
        let filters = all ? "" : "[--folder NAME] [--limit N] " // l10n: no (shell syntax)
        try entry("list", TMouthWording.list, "\(filters)[--json] [--data-dir DIR]") // l10n: no (shell syntax)
        try entry("search", TMouthWording.search, "WORDS \(filters)[--json] [--data-dir DIR]") // l10n: no (shell syntax)
        if all || request.command == "archive" {
            try line(TMouthWording.archive)
            let paths = all ? "FILE" : "FILE ..." // l10n: no (shell syntax)
            if request.words.first != "extract" { try line("tmouth archive list \(paths) [--json]") } // l10n: no (shell syntax)
            if request.words.first != "list" { try line("tmouth archive extract FILE [--out DIR]") } // l10n: no (shell syntax)
        }
        try entry("feed", TMouthWording.feed, "\(file) [--json]") // l10n: no (shell syntax)
        try entry("delete", TMouthWording.delete, "BOOK ... [--force | --keep-files] [--yes] [--json]") // l10n: no (shell syntax)
        let answers = all ? "" : ImportChoice.pairs.map { "[" + $0.map(\.option).joined(separator: " | ") + "] " }.joined()
        try entry("import", TMouthWording.importFiles, "FILE ... [--folder NAME] \(answers)[--json]") // l10n: no (shell syntax)
        let options = all ? "" : "[--folder NAME] \(answers)" // l10n: no (shell syntax)
        try entry("open", TMouthWording.open, "FILE|BOOK \(options)[--json]") // l10n: no (shell syntax)
        if Self.importing.contains(request.command) { try TMouthWording.importOptions.forEach(line) }
        if ["read", "info", "convert"].contains(request.command) { try line("- [--from txt|md|html]") } // l10n: no (shell syntax)
        if !all { try line(request.flagNames) }
    }

    /// Keep errors to one line. Only a checked batch gets a file label.
    /// Never echo an option value, a password or raw system diagnostics.
    func report(_ error: Error, file: String? = nil) -> Int32 {
        let failure: Failure
        switch error {
        case let known as Failure: failure = known
        case let large as DocumentTooLargeError: failure = Failure(message: large.localizedDescription)
        case ArchiveBudgetError.tooManyEntries, ArchiveBudgetError.expandsPastLimit:
            failure = Failure(message: error.localizedDescription)
        case UnlockFailure.wrongPassword: failure = Failure(message: TMouthWording.wrong)
        case UnlockFailure.wrongPasswordOrDamaged: failure = Failure(message: RARWording.wrongPasswordOrDamaged)
        case UnlockFailure.damaged: failure = Failure(message: ProtectionWording.damaged)
        case UnlockFailure.unsupported: failure = Failure(message: ProtectionWording.unsupported)
        case FileImportError.noTextToRead: failure = Failure(message: error.localizedDescription)
        default: failure = .failed
        }
        let message = file.map { Self.labelled($0, failure.message) } ?? failure.message
        diagnostic(Self.field(message) + "\n")
        return failure.status
    }

    /// A command error, or a request for the command's syntax (status 2).
    struct Failure: Error {
        let message: String
        var status: Int32 = 1
        static var usage: Self { Self(message: TMouthWording.usage, status: 2) }
        static var failed: Self { Self(message: TMouthWording.failed) }
    }

    /// A stream error ends the batch even when more files are readable.
    private struct OutputFailure: Error {}

    /// The path the listener gave, with a synthetic name for stdin so
    /// conversion has a suggested file name even without a source file.
    struct Input {
        let name: String
        let url: URL
        let pipedAs: BookFormat?

        /// Whether this is a file or folder, and no title or ID of a book. An
        /// explicit path still means a file after it disappears.
        var isPath: Bool {
            ["/", "./", "../"].contains(where: name.hasPrefix) || FileIdentity(itemAt: url) != nil
        }

        /// A failed input needs only its last name, never a private path.
        var diagnosticName: String { pipedAs == nil ? url.lastPathComponent : "-" }
    }

    /// A positional argument after -- may start with a hyphen. Reject
    /// unknown and repeated switches, even ones with an empty value.
    struct Request {
        let command: String
        let words: [String]
        let options: [String: String]
        let help: Bool
        private(set) var pipeIndex: Int?
        private(set) var chapterIndex: Int?
        var json: Bool { options["--json"] != nil }

        // A dash after -- is an ordinary file name, including when a
        // single request also has a dash that stands for standard input.
        private static let textFormats: [String: BookFormat] = ["txt": .txt, "md": .markdown, "html": .html]
        var pipedFormat: BookFormat? {
            pipeIndex == nil ? nil : Self.textFormats[options["--from"]?.lowercased() ?? "txt"]
        }

        // Parsing a group is independent of dispatch: delete checks
        // --force, --keep-files and --yes separately.
        private static let short: [Unicode.Scalar: String] = [
            "h": "--help", "j": "--json", "o": "--out", "t": "--to", "f": "--force", "c": "--chapter", "y": "--yes", "k": "--keep-files"
        ]
        private static let takesValue: Set<String> = ["--chapter", "--to", "--out", "--data-dir", "--from", "--folder", "--limit"]
        private static let libraryFlags = ["--json", "--folder", "--limit"]
        private static let importFlags = ["--folder"] + ImportChoice.allCases.map(\.option) + ["--json"]

        /// The same spellings drive validation, help and diagnostics.
        private static let commands = [
            "read": ["--chapter", "--headings", "--from"], "info": ["--json", "--from"], "feed": ["--json"],
            "list": libraryFlags, "search": libraryFlags, "convert": ["--to", "--out", "--force", "--from"],
            "archive": ["--json", "--out"], "archive list": ["--json"], "archive extract": ["--out"], // l10n: no (shell syntax)
            "delete": ["--force", "--keep-files", "--yes", "--json"],
            "import": importFlags, "open": importFlags
        ]
        /// The running app does these, in its own library alone.
        private static let ofTheApp = importing.union(["delete"])
        private let allowed: [String]

        /// Keep each short form beside its long form in a stable order.
        var flagNames: String {
            allowed.map { name in
                guard let alias = Self.short.first(where: { $0.value == name }) else { return name }
                return "-\(alias.key) \(name)"
            }.joined(separator: ", ")
        }

        typealias Flag = (name: String, typed: String, attached: String?)

        /// A short option taking a value ends its group. Keep the spelling
        /// apart from the value even for an unrecognized --name=value.
        static func flags(in word: String) -> [Flag] {
            // A leading combining mark in a value can join either '='
            // or a short flag's letter. Only the ASCII scalar is syntax.
            let scalars = word.unicodeScalars
            if word.hasPrefix("--") {
                guard let equal = scalars.firstIndex(of: "=") else { return [(word, word, nil)] }
                let name = String(scalars[..<equal])
                return [(name, name, String(scalars[scalars.index(after: equal)...]))]
            }
            var group = scalars.dropFirst()
            var result: [Flag] = []
            while let letter = group.popFirst() {
                let typed = "-" + String(letter)
                guard let name = short[letter] else { result.append((typed, typed, nil)); break }
                let endsGroup = takesValue.contains(name)
                result.append((name, typed, endsGroup && !group.isEmpty ? String(group) : nil))
                if endsGroup { break }
            }
            return result
        }

        /// Options go on either side of a command. Check names before
        /// arity, even if an unknown option was given an apparent value.
        init(_ arguments: [String]) throws {
            var words: [String] = []
            var options: [String: String] = [:]
            var flags: [Flag] = []
            var rest = arguments[...]
            var malformed = false
            var overview = false
            while let word = rest.popFirst() {
                if word == "--" { words.append(contentsOf: rest); break }
                guard word.hasPrefix("-") else { words.append(word); continue }
                if word == "-" {
                    guard pipeIndex == nil, !words.isEmpty else { throw Failure.usage }
                    pipeIndex = words.count - 1
                    words.append(word)
                    continue
                }
                for flag in Self.flags(in: word) {
                    flags.append(flag)
                    // Keep the old overview for --help before the verb.
                    if flag.name == "--help", words.isEmpty { overview = true }
                    var value = flag.attached
                    if Self.takesValue.contains(flag.name) {
                        // Only an attached value may start with a hyphen.
                        if value == nil, rest.first?.hasPrefix("-") == false { value = rest.popFirst() }
                        if value?.isEmpty != false { malformed = true }
                    } else if value != nil { malformed = true }
                    if options.updateValue(value ?? "", forKey: flag.name) != nil { malformed = true }
                }
            }
            let verb = words.first ?? "help"
            command = overview || (options["--help"] != nil && Self.commands[verb] == nil) ? "help" : verb
            help = command == "help" || options["--help"] != nil
            self.words = Array(words.dropFirst())
            self.options = options
            let topic = command == "archive" ? "archive " + (self.words.first ?? "") : command // l10n: no (shell syntax)
            let local = Self.commands[topic] ?? Self.commands[command] ?? []
            allowed = local + (Self.ofTheApp.contains(command) ? [] : ["--data-dir"]) + ["--help"] + (words.isEmpty ? ["--version"] : [])
            if let bad = flags.first(where: { !allowed.contains($0.name) }) {
                let flag = String(TMouth.field(bad.typed).prefix { !$0.isWhitespace })
                throw Failure(message: TMouthWording.unknownOption(flag, choices: flagNames), status: 2)
            }
            if pipeIndex != nil, command != "feed", !allowed.contains("--from") { throw Failure.usage }
            if options["--from"] != nil, pipedFormat == nil { throw Failure.usage }
            guard !malformed else { throw Failure.usage }
            // Reject an invalid number once, without echoing any words.
            // Only the upper bound depends on the individual book.
            chapterIndex = try options["--chapter"].map { value in
                guard let number = Int(value), number > 0 else { throw Failure(message: TMouthWording.chapter) }
                return number - 1
            }
        }

        /// Check arity before opening anything.
        func check(_ count: Int) throws {
            guard words.count == count, words.allSatisfy({ !$0.isEmpty }) else { throw Failure.usage }
        }

        /// Validate every operand before the first output, especially for
        /// archive extract which still accepts exactly one archive.
        func files() throws -> [Input] {
            guard Self.commands[command] != nil else { throw Failure.usage }
            let archive = command == "archive"
            if archive {
                guard words.first == "list" || words.first == "extract" else { throw Failure.usage }
                if words.first == "extract" { try check(2) }
            }
            let names = words.dropFirst(archive ? 1 : 0)
            guard !names.isEmpty, !names.contains("") else { throw Failure.usage }
            return names.enumerated().map { index, name in
                let pipe = index == pipeIndex
                let url = pipe ? URL(fileURLWithPath: "stdin", isDirectory: false) : URL(fileURLWithPath: name)
                return Input(name: name, url: url, pipedAs: pipe ? pipedFormat : nil)
            }
        }
    }

    /// Never wait for typing. Conversion checks this before considering
    /// whether an existing output may be replaced.
    var pipedInput: FileHandle? {
        guard let input, isatty(input.fileDescriptor) == 0 else { return nil }
        return input
    }

    /// Read through short writes to EOF without waiting for typing.
    /// When two formats share a pipe, inspect the prefix once at the
    /// smaller limit and continue only if that limit does not apply.
    func pipedData(smallerLimit: Int = .max, applies: (Data) -> Bool = { _ in false }) throws -> Data {
        let missing = Failure(message: TMouthWording.noInput)
        guard let input = pipedInput else { throw missing }
        var data = Data()
        var limit = max(0, min(DocumentByteLimit.current, Int64(smallerLimit)))
        while true {
            // One extra byte distinguishes an exact fit from an overflow.
            let remaining = limit - Int64(data.count)
            let count = Int(min(remaining, 65_535)) + 1
            guard let chunk = try input.read(upToCount: count), !chunk.isEmpty else { break }
            try DocumentByteLimit.check(byteCount: Int64(data.count + chunk.count))
            data.append(chunk)
            if Int64(data.count) > limit {
                if applies(data) { throw DocumentTooLargeError(limit: limit) }
                limit = DocumentByteLimit.current
            }
        }
        guard !data.isEmpty else { throw missing }
        return data
    }

    /// Write UTF-8 with a final newline even when output goes to a pipe.
    func line(_ text: String) throws {
        try output(Data((text + "\n").utf8))
    }

    /// Embedded line breaks and terminal control sequences in an untrusted
    /// title or file name must never move the cursor or start another field.
    static func field(_ text: String, lines: Bool = false) -> String {
        // Keep script joiners and combining marks, including in braille
        // transcriptions. Only C0, DEL, C1 and line separators need handling.
        var clean = ""
        clean.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 10 where lines: clean.append("\n")
            case 0...31, 127...159, 0x2028, 0x2029: clean.append(" ")
            default: clean.unicodeScalars.append(scalar)
            }
        }
        return clean
    }

    /// `label` and `value` on one line, with the colon as the interface's
    /// language writes it. The invisible marks that keep text of both
    /// directions in order stay out: one would come along with an address
    /// copied from Terminal, which then leads nowhere.
    static func labelled(_ label: String, _ value: String) -> String {
        InterfaceLanguagePickerWording.withoutIsolates(SentenceWording.labelled(label, field(value)))
    }

    /// One well-formed UTF-8 document per invocation, even for many rows.
    func json(_ object: Any) throws {
        var bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        if !jsonInArray { bytes.append(10) }
        try output(bytes)
    }

    /// readpassphrase uses the controlling terminal with echo disabled.
    static let passwordFlags = RPP_REQUIRE_TTY | RPP_ECHO_OFF

    /// Ask once per protected input. No Keychain lookup or remembered
    /// password, even when a command runs inside a test of the app.
    func withPassword<Result>(_ body: (Secret) throws -> Result) throws -> Result {
        guard var secret = password() else { throw Failure(message: TMouthWording.password) }
        defer { secret.wipe() }
        return try body(secret)
    }

    /// Never read a secret from arguments, a pipe, or a redirected prompt.
    /// readpassphrase also restores echo if interrupted by a signal.
    static func terminalPassword(input: Int32 = STDIN_FILENO, errors: Int32 = STDERR_FILENO) -> Secret? {
        guard isatty(input) == 1, isatty(errors) == 1 else { return nil }
        let count = 4096
        var buffer = [CChar](repeating: 0, count: count)
        defer { _ = memset_s(&buffer, count, 0, count) }
        guard readpassphrase(labelled(ProtectionWording.passwordLabel, ""), &buffer, count, passwordFlags) != nil,
              let end = buffer.firstIndex(of: 0), end > 0, end < count - 1 else { return nil }
        return Secret(bytes: buffer.prefix(end).map(UInt8.init(bitPattern:)))
    }
}

/// The command's spoken lines. Spellings a shell must recognize stay literal.
enum TMouthWording {
    static var noInput: String {
        // Translators: Terminal with no pipe or an empty one. Keep tmouth.
        InterfaceText.line("tmouth.noInput", "Nothing was piped to tmouth.")
    }

    /// Only flag names come from the command line.
    static func unknownOption(_ flag: String, choices: String) -> String {
        // Translators: Terminal syntax error. %@: flag. %@: valid flags.
        InterfaceText.line("tmouth.unknownOption", "Unknown option \(flag). Choose from \(choices).")
    }

    static var usage: String {
        // Translators: Terminal syntax error. Keep tmouth --help.
        InterfaceText.line("tmouth.usage", "Check the command with tmouth --help.")
    }

    static var failed: String {
        // Translators: Terminal failure without a more specific cause.
        InterfaceText.line("tmouth.failed", "TextMouth could not complete the command.")
    }

    static var help: String {
        // Translators: Introduction to Terminal help.
        InterfaceText.line("tmouth.help", "TextMouth commands for Terminal")
    }

    static var read: String {
        // Translators: Terminal help for read and --headings.
        InterfaceText.line("tmouth.read", "Read a file or list its headings.")
    }

    static var info: String {
        // Translators: Terminal help for info.
        InterfaceText.line("tmouth.info", "Show book details.")
    }

    static var unreadable: String {
        // Translators: Terminal file error.
        InterfaceText.line("tmouth.unreadable", "TextMouth could not read this file.")
    }

    static var password: String {
        // Translators: No terminal for a password prompt.
        InterfaceText.line("tmouth.password", "Run this command in Terminal to enter the password.")
    }

    static var wrong: String {
        // Translators: Terminal password error.
        InterfaceText.line("tmouth.wrong", "The password did not open this file.")
    }

    static var chapter: String {
        // Translators: Chapter number outside this book.
        InterfaceText.line("tmouth.chapter", "Choose a chapter number in this book, starting at 1.")
    }
}
