import Foundation
import TextMouthBase

extension TMouth {
    /// Removes the books named, one after another, through the TextMouth
    /// that runs, and asks on the terminal before each.
    ///
    /// A name that fits no book, or several, removes none of them: a title
    /// typed without quotes is several names, and one of its words can be
    /// the title of another book. Once every name is clear, a book that
    /// can't go doesn't keep the others.
    /// - Returns: The status, 0 only if every book named has gone.
    @MainActor func delete(_ request: Request) throws -> Int32 {
        let names = request.words
        let flags = request.options
        guard !names.isEmpty, !names.contains(""), flags["--force"] == nil || flags["--keep-files"] == nil else {
            throw Failure.usage
        }
        let way: RemovalMode = flags["--force"] != nil ? .deletePermanently : flags["--keep-files"] != nil ? .keepFiles : .moveToTrash
        let asks = flags["--yes"] == nil
        guard !asks || ask != nil else { throw Failure(message: TMouthWording.addYes) }

        let app = caller()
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

        let results = Results(of: self, json: request.json)
        let isClear = books.allSatisfy { $0.count == 1 }
        var isOver = !isClear
        var seen = Set<UUID>()
        for (index, fits) in books.enumerated() {
            guard fits.count == 1, let book = fits.first else {
                explain(names[index], fits: fits)
                try results.add(index, nil, fits.isEmpty ? ["error": "not-found"] : ["error": "several-books", "candidates": fits.map(\.id.uuidString)])
                continue
            }
            // A book named twice goes once.
            guard seen.insert(book.id).inserted else { continue }
            guard !isOver else {
                try results.add(index, book, ["error": "not-tried"])
                continue
            }
            do {
                switch try remove(book, way, through: app, asks: asks) {
                case .removed(let way, let report):
                    if !request.json { try line(Self.shown(report)) }
                    try results.add(index, book, ["action": way.rawValue])
                case .refused(let refusal):
                    say(refusal.words)
                    try results.add(index, book, ["error": refusal.code.rawValue])
                    // The library itself can't be changed, whichever book it is.
                    isOver = refusal.code == .unavailable
                case nil: try results.add(index, book, ["error": "declined"])
                default: throw Failure.failed
                }
            } catch let failure as Failure {
                // Without the app, or its answer, nothing more is asked of it.
                say(failure.message)
                try results.add(index, book, ["error": "no-answer"])
                isOver = true
            }
        }
        if !isClear { say(TMouthWording.noneRemoved) }
        return try results.end()
    }

    /// Has the app say what the removal of `book` would do, asks the listener
    /// if that is wanted, and has the app do it.
    /// - Returns: The app's answer, or nil when the listener kept the book.
    @MainActor private func remove(_ book: FoundBook, _ way: RemovalMode, through app: AppCaller, asks: Bool) throws -> AppAnswer? {
        let answer = try app.ask(.offerRemoval(of: book, way), say: say)
        guard case .offered(let offer) = answer else { return answer }
        // The app answers for this book and this way, or not at all.
        guard offer.book == book, offer.way == way else { throw Failure.failed }
        if asks {
            let typed = ask?(Self.shown(offer.question) + " [y/N] ")
            guard let typed, ["y", "yes"].contains(typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else { return nil }
        }
        return try app.ask(.removeBook(offer), say: say)
    }
}

extension TMouthWording {
    static var delete: String {
        // Translators: Terminal help for delete. Keep --force, --keep-files and --yes.
        InterfaceText.line("tmouth.delete", "Move books to the Trash, asking about each. --force deletes them permanently, --keep-files only removes them from the library, --yes asks nothing.")
    }

    static var addYes: String {
        // Translators: Terminal refusal when no one can answer a question. Keep --yes.
        InterfaceText.line("tmouth.addYes", "Run this command in Terminal to answer its question, or add --yes.")
    }

    static var waiting: String {
        // Translators: Terminal line while the TextMouth app opens.
        InterfaceText.line("tmouth.waiting", "Waiting for TextMouth.")
    }

    static var openNow: String {
        // Translators: Terminal line. The command opened the app and leaves it open.
        InterfaceText.line("tmouth.openNow", "TextMouth is open now.")
    }

    static var noAnswer: String {
        // Translators: Terminal failure. A book may be gone or not. Keep tmouth list.
        InterfaceText.line("tmouth.noAnswer", "TextMouth did not answer. Check the library with tmouth list before you try again.")
    }

    static var noneRemoved: String {
        // Translators: Terminal line after a name fitted no book or several.
        InterfaceText.line("tmouth.noneRemoved", "No book was removed.")
    }
}
