import Foundation
import TextMouthBase

/// `tmouth import` (FR132): has the TextMouth that runs import the files and
/// folders named, one after another, and says what came in and what didn't.
/// `tmouth open` brings a file in with it.
///
/// What the app would ask is answered here, by an option or by the listener.
/// Without an answer the book stays out of the library.
@MainActor
final class TMouthImport {
    private let command: TMouth
    let app: AppCaller
    let results: TMouth.Results
    /// Whether the book of the file is to be opened, so that one the library
    /// has already is as good as a new one.
    private let opens: Bool
    /// Whether the output is JSON, which has no room for sentences.
    private let printsJSON: Bool
    /// The library folder for the books.
    private let folder: String
    /// What the options answer.
    private let choices: Set<ImportChoice>

    /// The IDs of the books that came in.
    private(set) var added = Set<UUID>()
    /// The books to open: those that came in, and those that the library had
    /// of the same files.
    private(set) var found: [FoundBook] = []
    /// Whether the app has asked about a file that isn't the one it has.
    private var isOtherFile = false
    /// The answers that would have let more in.
    private var offered = Set<ImportChoice>()
    /// Whether the listener has just declined what the app asked.
    private var hasDeclined = false
    /// Whether the app isn't asked for anything more.
    private var isOver = false
    /// Whether Control-C was pressed.
    private(set) var isInterrupted = false

    /// How many seconds without news pass before the app is asked how far the
    /// import is. Once it has said so, it is left alone three times as long.
    private static let silence: TimeInterval = 10

    /// Takes the options of `request`. Two that contradict each other are an
    /// error.
    init(_ command: TMouth, _ request: TMouth.Request) throws {
        let choices = Set(ImportChoice.allCases.filter { request.options[$0.option] != nil })
        guard !ImportChoice.pairs.contains(where: { choices.isSuperset(of: $0) }) else { throw TMouth.Failure.usage }
        self.command = command
        self.choices = choices
        opens = request.command == "open"
        app = command.caller()
        printsJSON = request.json
        results = TMouth.Results(of: command, json: request.json)
        // "Work/" is the folder "Work", as it is for tmouth list.
        let parts = ((request.options["--folder"] ?? "") as NSString).pathComponents
        folder = parts.filter { $0 != "/" }.joined(separator: "/")
    }

    /// Imports what `names` stand for.
    /// - Returns: The command's status, 0 only if the library has all of it.
    func run(_ names: [String]) throws -> Int32 {
        guard !names.isEmpty, !names.contains("") else { throw TMouth.Failure.usage }
        try take(names)
        return try end()
    }

    /// Ends the output, and returns the command's status.
    func end() throws -> Int32 {
        let status = try results.end()
        return isInterrupted ? TMouth.interrupted : status
    }

    /// Imports what `names` stand for. One that fails doesn't stop the others.
    func take(_ names: [String]) throws {
        // A link stands for what it leads to, as in an open panel, and a file
        // named twice comes in once.
        var seen = Set<URL>()
        let items = names.enumerated()
            .map { (index: $0.offset, file: URL(fileURLWithPath: $0.element).resolvingSymlinksInPath()) }
            .filter { seen.insert($0.file).inserted }
        let missing = items.reduce(into: [URL: String]()) { $0[$1.file] = Self.absence(of: $1.file) }
        // The app sorts what its listener chooses together in the same way.
        let sources = LibraryViewModel.bookSources(items.map(\.file).filter { missing[$0] == nil })

        var left: [String] = []
        for (index, file) in items {
            let name = file.lastPathComponent
            if let words = missing[file] {
                try leaveOut(index, name, "not-found", words)
            } else if sources.unmatched.contains(file) {
                try leaveOut(index, name, AppRefusal.Code.failed.rawValue, TranscriptPairing.unmatchedNotice([name]) ?? name)
            } else if sources.books.contains(file) {
                guard !isOver else {
                    left.append(name)
                    try results.add(index, nil, ["error": "not-tried", "file": name])
                    continue
                }
                try importItem(ImportOrder(
                    file: file, laterVolumes: sources.laterVolumes[file] ?? [], pageFile: sources.pageFiles[file],
                    folder: folder, choices: choices
                ), index)
            }
            // Any other file comes in with the one it belongs to.
        }

        if !left.isEmpty { command.say(TMouthWording.notImported(left)) }
        for (pair, words) in zip(ImportChoice.pairs, TMouthWording.importOptions) where !offered.isDisjoint(with: pair) {
            command.say(words)
        }
    }

    /// Why there is nothing at `file`. Nil if there is, and if Terminal can't
    /// tell: the app may look where Terminal may not.
    private static func absence(of file: URL) -> String? {
        do {
            _ = try file.checkResourceIsReachable()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return error.localizedDescription
        } catch {}
        return nil
    }

    // MARK: - One Import

    /// Has the app import `order`, which came from the name at `index`.
    private func importItem(_ order: ImportOrder, _ index: Int) throws {
        let name = order.file.lastPathComponent
        do {
            let (answer, connection) = try app.call(.importItem(order), say: command.say)
            switch answer {
            case .importing: try hearOut(connection, index)
            case .refused(let refusal):
                // It is about the library, whichever file is to go there.
                isOver = true
                try leaveOut(index, name, refusal.code.rawValue, refusal.words)
            default: throw TMouth.Failure.failed
            }
        } catch let failure as TMouth.Failure {
            // Without the app, or its answer, nothing more is asked of it.
            isOver = true
            try leaveOut(index, name, "no-answer", failure.message)
        }
        isInterrupted = isInterrupted || app.isInterrupted()
        isOver = isOver || isInterrupted
    }

    /// Hears from the app what becomes of an import that it has begun, and
    /// answers its questions, until there is nothing more to hear.
    private func hearOut(_ connection: AppConnection, _ index: Int) throws {
        var hasNews = false
        var lastProgress = ""
        var silence = Self.silence
        while true {
            let news = try hear(connection, lookingAfter: silence)
            silence = Self.silence
            switch news {
            case .progress(let words):
                silence = 3 * Self.silence
                guard !words.isEmpty, words != lastProgress else { continue }
                command.say(words)
                lastProgress = words
            case .question(let question):
                tell(reply(to: question), connection)
            case .note(let words):
                command.say(words)
            case .added(let book, let isInPlace):
                hasNews = true
                added.insert(book.id)
                note(book)
                if !printsJSON {
                    let words = isInPlace ? DuplicateReplacement.replaced(title: book.title) : TMouthWording.added(book.title)
                    try command.line(TMouth.shown(words))
                    try command.line(book.id.uuidString)
                }
                try results.add(index, book, ["action": isInPlace ? "replaced" : "added"])
            case .leftOut(let refusal, let file, let book, let options):
                hasNews = true
                if opens, refusal.code == .inLibrary, !isOtherFile, let book {
                    note(book)
                    continue
                }
                isOver = isOver || refusal.code == .cancelled
                // The listener knows of what they have just declined.
                if !hasDeclined { offered.formUnion(options) }
                try leaveOut(index, file, refusal.code.rawValue, refusal.words, book: book, isKnown: hasDeclined)
                hasDeclined = false
            case .over:
                // An import that tells of nothing has gone wrong.
                guard hasNews else { throw TMouth.Failure.failed }
                return
            }
        }
    }

    /// Notes `book` as one to open. An archive can hold a file twice.
    private func note(_ book: FoundBook) {
        if !found.contains(where: { $0.id == book.id }) { found.append(book) }
    }

    /// The app's next news, however long it takes. An app that has gone ends
    /// the wait. Meanwhile the app hears of Control-C, and after `silence`
    /// seconds it is asked how far it is, if somebody reads that.
    private func hear(_ connection: AppConnection, lookingAfter silence: TimeInterval) throws -> ImportNews {
        var look = command.isWatched ? app.clock() + silence : .infinity
        while !app.hasAnswer(connection) {
            if !isInterrupted, app.isInterrupted() {
                isInterrupted = true
                // The terminal shows ^C and ends no line.
                if command.isWatched { command.diagnostic("\n") }
                tell(.cancel, connection)
            }
            if app.clock() >= look {
                look = .infinity
                tell(.howFar, connection)
            }
        }
        do {
            return try AppChannel.decode(ImportNews.self, from: connection.receive())
        } catch {
            throw TMouth.Failure(message: TMouthWording.noAnswer)
        }
    }

    /// Sends `reply` to the app. If it has gone, the next wait for news tells.
    private func tell(_ reply: ImportReply, _ connection: AppConnection) {
        try? connection.send(AppChannel.encode(reply))
    }

    /// Says why `file` didn't come in, or not as it was asked for, and adds a
    /// row for it.
    /// - Parameters:
    ///   - book: The one that the library has of it.
    ///   - isKnown: Whether the listener knows already.
    private func leaveOut(
        _ index: Int, _ file: String, _ error: String, _ words: String, book: FoundBook? = nil, isKnown: Bool = false
    ) throws {
        if !isKnown {
            command.say(words.contains(file) ? words : TMouth.labelled(file, words))
            // The ID of a book that has just come in is printed already.
            if let book, !added.contains(book.id) { command.say(book.id.uuidString) }
        }
        try results.add(index, book, ["error": error, "file": file, "message": TMouth.shown(words)])
    }

    // MARK: - The App's Questions

    /// The listener's answer to `question`. Where nobody can answer, it is
    /// declined, and the way to answer it is named.
    private func reply(to question: ImportQuestion) -> ImportReply {
        switch question {
        case .password(let words):
            command.say(words)
            if command.ask == nil {
                command.say(TMouthWording.password)
            } else if let secret = command.password() {
                return .password(secret.bytes)
            }
        case .choice(let answers, let words, let book, let isSameFile):
            // What is to be opened is in the library.
            if opens, isSameFile { return .decline }
            isOtherFile = book != nil
            if let ask = command.ask {
                command.say(words)
                if let book { command.say(book.id.uuidString) }
                if let choice = Self.choose(among: answers, ask) { return .choose(choice) }
            } else if book == nil {
                // Of a book that the library has, the app's next news says all
                // of this.
                command.say(words)
                offered.formUnion(answers)
            }
        }
        // Control-C ends the wait for a typed line as well.
        isInterrupted = app.isInterrupted()
        guard !isInterrupted else { return .cancel }
        hasDeclined = command.ask != nil
        return .decline
    }

    /// The one of `answers` that is typed: its letter, or more of its option.
    /// Anything else is asked again. Return alone, or the end of the input,
    /// is none of them.
    private static func choose(among answers: [ImportChoice], _ ask: (String) -> String?) -> ImportChoice? {
        guard let first = answers.first, let last = answers.last else { return nil }
        let prompt = TMouth.shown(TMouthWording.choose(first, last)) + " "
        while let line = ask(prompt) {
            let typed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().drop { $0 == "-" }
            guard !typed.isEmpty else { return nil }
            if let choice = answers.first(where: { $0.rawValue.hasPrefix(typed) }) { return choice }
        }
        return nil
    }
}

extension ImportChoice {
    /// The letter to type for it.
    var letter: String { String(rawValue.prefix(1)) }

    /// What the app calls it in its own question.
    var title: String {
        switch self {
        case .keepBoth: ImportDecisionChoiceWording.keepBoth.title
        case .replace: DuplicateReplacement.replaceExistingName
        case .separateBooks: CollectionWording.separateBooks
        case .oneAudiobook: CollectionWording.oneAudiobook
        case .unpackedBooks: CollectionWording.onlyUnpackedBooks
        case .everything: CollectionWording.importEverything
        }
    }
}

extension TMouthWording {
    static var open: String {
        // Translators: Terminal help for open.
        InterfaceText.line("tmouth.open", "Open a book in TextMouth. A file is added to the library first.")
    }

    static var importFiles: String {
        // Translators: Terminal help for import.
        InterfaceText.line("tmouth.import", "Add files and folders to the library. The originals stay as they are.")
    }

    /// Which options answer the app's questions beforehand, in the order of
    /// `ImportChoice.pairs`.
    static var importOptions: [String] {
        [
            // Translators: Terminal help for import, and advice after a refusal. Keep --keep-both and --replace.
            InterfaceText.line("tmouth.sameBook", "For a book that is in the library already, add --keep-both or --replace."),
            // Translators: Terminal help for import, and advice after a refusal. Keep --separate-books and --one-audiobook.
            InterfaceText.line("tmouth.largeArchive", "For a large archive, add --separate-books or --one-audiobook."),
            // Translators: Terminal help for import, and advice after a refusal. Keep --unpacked-books and --everything.
            InterfaceText.line("tmouth.mixedFolder", "For a folder with unpacked books and single files, add --unpacked-books or --everything."),
        ]
    }

    /// Asks for one of two answers, each by its letter.
    static func choose(_ first: ImportChoice, _ second: ImportChoice) -> String {
        // Translators: Terminal question. %1$@, %3$@: letter to type. %2$@, %4$@: button name, such as Keep Both.
        InterfaceText.line("tmouth.choose", "Type \(first.letter) for “\(first.title)”, \(second.letter) for “\(second.title)”, or Return to skip it.")
    }

    static func added(_ title: String) -> String {
        // Translators: Terminal line after an import. %@: book title. The book's ID follows on the next line.
        InterfaceText.line("tmouth.added", "Added “\(title)”.")
    }

    /// The files that weren't tried after something ended the command.
    static func notImported(_ names: [String]) -> String {
        // Translators: Terminal line after an import that was stopped. %@: quoted file names.
        InterfaceText.line("tmouth.notImported", "Not imported: \(CountWording.quotedNames(names)).")
    }
}
