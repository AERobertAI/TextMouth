import Foundation
import TextMouthBase

// What the commands that work through the running app say on the terminal, ask
// there and print (FR132).

extension TMouth {
    /// What became of each thing that a command was given, as soon as it is
    /// known: with `--json` a row of one list, and in the status whether all
    /// of it went as it was asked for.
    final class Results {
        private var command: TMouth
        private let prints: Bool
        private var rows = 0
        /// 0 as long as nothing failed.
        private var status: Int32 = 0

        /// Prints to the output of `command`, and only for `json`.
        init(of command: TMouth, json: Bool) {
            self.command = command
            self.command.jsonInArray = true
            prints = json
        }

        /// Adds what became of the thing at `index`, which is or was `book`.
        /// Without an `error` it went well. Output that can't be written ends
        /// the command here, before it goes on to the next.
        func add(_ index: Int, _ book: FoundBook?, _ values: [String: Any]) throws {
            let isDone = values["error"] == nil
            if !isDone { status = 1 }
            guard prints else { return }
            var row = values
            row["input"] = index + 1
            row["success"] = isDone
            row["title"] = book?.title
            row["id"] = book?.id.uuidString
            try command.output(Data((rows == 0 ? "[" : ",").utf8))
            rows += 1
            try command.json(row)
        }

        /// Adds that `name`, at `index`, can't be used, and says which books it
        /// fits, each as `tmouth list` prints it.
        /// - Parameter printed: The books that the listener has just read of.
        func add(_ index: Int, unclear name: String, fits: [FoundBook], printed: Set<UUID> = []) throws {
            command.say(TMouth.labelled(name, TMouthWording.whichBook))
            for book in fits where !printed.contains(book.id) {
                command.say(book.titleAndAuthor)
                command.say(book.id.uuidString)
            }
            try add(index, nil, fits.isEmpty
                ? ["error": "not-found"] : ["error": "several-books", "candidates": fits.map(\.id.uuidString)])
        }

        /// Ends the list, and returns the command's status.
        func end() throws -> Int32 {
            if prints { try command.line(rows == 0 ? "[]" : "]") }
            return status
        }
    }

    /// The books that each of `names` stands for in the library that is open:
    /// a title, or an ID.
    @MainActor func find(_ names: [String], through app: AppCaller) throws -> [[FoundBook]] {
        let books: [[FoundBook]]
        switch try app.ask(.findBooks(names), say: say) {
        case .found(let found): books = found
        case .refused(let refusal): throw Failure(message: refusal.words)
        default: throw Failure.failed
        }
        // The app's word alone isn't enough: every book must fit its name.
        guard books.count == names.count, zip(names, books).allSatisfy({ name, fits in
            fits.allSatisfy { Self.matcher(for: name)($0.title, $0.id) }
        }) else { throw Failure.failed }
        return books
    }

    /// Prints a line for the listener beside the command's results.
    func say(_ words: String) {
        diagnostic(Self.shown(words) + "\n")
    }

    /// The app's words as one line of a terminal.
    static func shown(_ words: String) -> String {
        field(InterfaceLanguagePickerWording.withoutIsolates(words))
    }

    /// Asks a question on the terminal and returns the line typed, or nil at
    /// the end of its input. What was typed before the question could be
    /// heard doesn't answer it. Nil when there is no terminal to ask on.
    static func terminalQuestion(input: Int32 = STDIN_FILENO, errors: Int32 = STDERR_FILENO) -> ((String) -> String?)? {
        guard isatty(input) == 1, isatty(errors) == 1 else { return nil }
        let terminal = FileHandle(fileDescriptor: errors)
        return { question in
            tcflush(input, TCIFLUSH)
            try? terminal.write(contentsOf: Data(question.utf8))
            // A terminal hands over one line at a time.
            var typed = [UInt8](repeating: 0, count: 1024)
            let count = Darwin.read(input, &typed, typed.count)
            guard count > 0 else {
                // Ctrl-D ends no line, and what comes next needs one of its own.
                try? terminal.write(contentsOf: Data("\n".utf8))
                return nil
            }
            return String(decoding: typed.prefix(count), as: UTF8.self)
        }
    }
}

/// Control-C, for a command that first has the app end what it does for it.
/// Only the first press is caught. The next ends the command at once.
enum TerminalInterrupt {
    /// Whether it was pressed since this was first asked.
    static var hasCome: Bool {
        guard isCaught else { return false }
        var entry = pollfd(fd: bell.read, events: Int16(POLLIN), revents: 0)
        return poll(&entry, 1, 0) > 0
    }

    /// The handler of a signal may do little more than write a byte, and it
    /// writes it here.
    private static let bell: (read: Int32, write: Int32) = {
        var ends: [Int32] = [-1, -1]
        return pipe(&ends) == 0 ? (ends[0], ends[1]) : (-1, -1)
    }()

    /// Sets the handler. `SA_RESTART` is missing, so that a wait for a typed
    /// line ends too.
    private static let isCaught: Bool = {
        // The handler finds the pipe made.
        guard bell.write >= 0 else { return false }
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { _ in
            let error = errno
            var byte: UInt8 = 0
            _ = write(bell.write, &byte, 1)
            errno = error
        }
        action.sa_flags = SA_RESETHAND
        return sigaction(SIGINT, &action, nil) == 0
    }()
}
