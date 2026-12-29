import Foundation
import TextMouthBase

/// One invocation. Tests supply their own streams and call run in the host,
/// without starting another app or changing the host's file descriptors.
struct TMouth {
    var output: (Data) throws -> Void = { try FileHandle.standardOutput.write(contentsOf: $0) }
    var diagnostic: (String) -> Void = { try? FileHandle.standardError.write(contentsOf: Data($0.utf8)) }

    /// Only a complete, checked request reaches a reader or writer.
    func run(_ arguments: [String]) -> Int32 {
        do {
            let request = try Request(arguments)
            switch request.command {
            case "help":
                try request.check(0)
                try line(TMouthWording.help)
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
        let failure = error as? Failure ?? .failed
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
    }

    /// Write UTF-8 with a final newline even when output goes to a pipe.
    func line(_ text: String) throws {
        try output(Data((text + "\n").utf8))
    }

    /// Embedded line breaks and terminal control sequences in an untrusted
    /// title or file name must never move the cursor or start another field.
    static func field(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.controlCharacters.union(.newlines)).joined(separator: " ")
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
}
