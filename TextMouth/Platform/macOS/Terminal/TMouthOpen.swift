import Foundation

extension TMouth {
    /// `tmouth open` (FR132): opens one book in the TextMouth that runs, and
    /// brings TextMouth to the front. A file comes into the library first, as
    /// with a double click in the Finder, unless the library has it.
    ///
    /// Everything that may be asked or told stands in Terminal, so TextMouth
    /// comes to the front only once the book opens.
    /// - Returns: The status, 0 only if the book opened and the library has all
    ///   of the file.
    @MainActor func open(_ request: Request, _ items: [Input]) throws -> Int32 {
        guard let item = items.first, items.count == 1 else { throw Failure.usage }
        let importer = try TMouthImport(self, request)
        let (app, results) = (importer.app, importer.results)
        let isFile = item.isPath
        let books: [FoundBook]
        if isFile {
            try importer.take([item.name])
            books = importer.found
            // Why nothing came in has been said.
            guard !books.isEmpty, !importer.isInterrupted else { return try importer.end() }
        } else {
            // All other options are about a file.
            guard request.options.keys.allSatisfy({ $0 == "--json" }) else { throw Failure.usage }
            books = try find([item.name], through: app).first ?? []
        }
        guard books.count == 1, let book = books.first else {
            try results.add(0, unclear: isFile ? item.diagnosticName : item.name, fits: books, printed: importer.added)
            return try importer.end()
        }
        do {
            switch try app.ask(.openBook(book.id), say: say) {
            case .opened:
                try app.bringToFront()
                try results.add(0, book, ["action": "opened"])
            case .refused(let refusal): throw refusal
            default: throw Failure.failed
            }
        } catch let refusal as AppRefusal {
            say(refusal.words)
            try results.add(0, book, ["error": refusal.code.rawValue])
        } catch let failure as Failure {
            say(failure.message)
            try results.add(0, book, ["error": "no-answer"])
        }
        return try importer.end()
    }
}
