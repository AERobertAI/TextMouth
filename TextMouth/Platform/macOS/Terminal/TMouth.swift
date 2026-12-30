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

    /// Keep every command read-only towards preferences, the saved
    /// library and import caches, including calls made by file readers.
    @MainActor func run(_ arguments: [String]) -> Int32 {
        TextMouthRuntime.$isTerminalCommand.withValue(true) { dispatch(arguments) }
    }

    /// Only a complete, checked request reaches a reader or writer.
    @MainActor private func dispatch(_ arguments: [String]) -> Int32 {
        do {
            let request = try Request(arguments)
            switch request.command {
            case "help":
                try request.check(0)
                try line(TMouthWording.help)
                try line(TMouthWording.read)
                try line("tmouth read FILE [--chapter N] [--headings]") // l10n: no (shell syntax)
                try line(TMouthWording.info)
                try line("tmouth info FILE|BOOK [--json] [--data-dir DIR]") // l10n: no (shell syntax)
                try line(TMouthWording.convert)
                try line("tmouth convert FILE --to FORMAT [--out FILE] [--force]") // l10n: no (shell syntax)
                try line(Self.formats.joined(separator: ", "))
                try line(TMouthWording.list)
                try line("tmouth list [--json] [--data-dir DIR]") // l10n: no (shell syntax)
                try line(TMouthWording.search)
                try line("tmouth search WORDS [--json] [--data-dir DIR]") // l10n: no (shell syntax)
                try line(TMouthWording.archive)
                try line("tmouth archive list FILE [--json]") // l10n: no (shell syntax)
                try line("tmouth archive extract FILE [--out DIR]") // l10n: no (shell syntax)
                try line(TMouthWording.feed)
                try line("tmouth feed FILE [--json]") // l10n: no (shell syntax)
            case "read":
                try read(request)
            case "info":
                let name = try request.single(["--json"])
                let file = URL(fileURLWithPath: name)
                // An explicit path still means a file after it disappears.
                // Bare names may be titles, including titles with a slash.
                if name.hasPrefix("/") || name.hasPrefix("./") || name.hasPrefix("../") || FileIdentity(itemAt: file) != nil {
                    try show(try book(at: file).details(), json: request.json)
                } else {
                    try library(request, name: name)
                }
            case "convert":
                try convert(request)
            case "list", "search":
                try library(request)
            case "archive":
                try archive(request)
            case "feed":
                try feed(request)
            default: throw Failure.usage
            }
            return 0
        } catch {
            return report(error)
        }
    }

    /// Keep errors to one sentence. Never echo arbitrary arguments (which
    /// might include a password), parser diagnostics or system error details.
    func report(_ error: Error) -> Int32 {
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
        diagnostic(Self.field(failure.message) + "\n")
        return failure.status
    }

    /// A command error, or a request for the command's syntax (status 2).
    struct Failure: Error {
        let message: String
        var status: Int32 = 1
        static var usage: Self { Self(message: TMouthWording.usage, status: 2) }
        static var failed: Self { Self(message: TMouthWording.failed) }
    }

    /// A positional argument after -- may start with a hyphen. Reject
    /// unknown and repeated switches, even ones with an empty value.
    struct Request {
        let command: String
        let words: [String]
        let options: [String: String]
        var json: Bool { options["--json"] != nil }

        /// Options go on either side of a command. Nothing consumes stdin.
        init(_ arguments: [String]) throws {
            var words: [String] = []
            var options: [String: String] = [:]
            var rest = arguments[...]
            while let word = rest.popFirst() {
                if word == "--" { words.append(contentsOf: rest); break }
                guard word.hasPrefix("-") else { words.append(word); continue }
                guard options[word] == nil else { throw Failure.usage }
                switch word {
                case "--help", "--headings", "--force", "--json":
                    options[word] = ""
                case "--chapter", "--to", "--out", "--data-dir":
                    guard let value = rest.popFirst(), !value.isEmpty, !value.hasPrefix("-") else { throw Failure.usage }
                    options[word] = value
                default: throw Failure.usage
                }
            }
            command = options.removeValue(forKey: "--help") == nil ? (words.first ?? "help") : "help"
            self.words = Array(words.dropFirst())
            self.options = options
        }

        /// Check arity and the switches this particular command understands.
        func check(_ count: Int, _ allowed: Set<String> = []) throws {
            guard words.count == count, words.allSatisfy({ !$0.isEmpty }),
                  options.keys.allSatisfy({ $0 == "--data-dir" || allowed.contains($0) }) else { throw Failure.usage }
        }

        /// Most commands need exactly one file name or book identifier.
        func single(_ allowed: Set<String>) throws -> String {
            try check(1, allowed)
            guard let name = words.first else { throw Failure.usage }
            return name
        }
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
        bytes.append(10)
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
