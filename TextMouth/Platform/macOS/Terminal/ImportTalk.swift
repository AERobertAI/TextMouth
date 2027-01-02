import Foundation
import os
import TextMouthBase

// What a command and the app say to each other about one import (FR132), on
// the connection on which the command asked for it. `AppChannel.version` goes
// up when any of it changes.

/// A file or folder that a command has the app import. The app only reads it.
struct ImportOrder: Codable, Equatable, Sendable {
    let file: URL
    /// The volumes of a RAR archive that follow `file`, its first.
    var laterVolumes: [URL] = []
    /// The page file named together with `file`, its Kindle book.
    var pageFile: URL?
    /// The library folder for the books; empty for the top level.
    var folder = ""
    /// What the command's options answer beforehand.
    var choices: Set<ImportChoice> = []
}

/// An answer to one of an import's questions. Its name is the option that
/// gives it, without the two hyphens.
enum ImportChoice: String, Codable, CaseIterable, Sendable {
    /// Of a book that the library has already, the new copy joins it or takes
    /// its place.
    case keepBoth = "keep-both", replace
    /// A very large archive becomes the books in it, or one audiobook.
    case separateBooks = "separate-books", oneAudiobook = "one-audiobook"
    /// Of a folder, only the books kept as folders come in, or its single
    /// files too.
    case unpackedBooks = "unpacked-books", everything

    /// The answers to each question, two and two.
    static let pairs = [[keepBoth, replace], [separateBooks, oneAudiobook], [unpackedBooks, everything]]
}

/// What only the listener can answer, in the app's own words.
enum ImportQuestion: Codable, Equatable, Sendable {
    /// The password of an archive. The words say of which, or why the last
    /// one didn't open it.
    case password(String)
    /// One of these answers. When the library has the book already, `book` is
    /// that one, and `isSameFile` tells whether it was made from the same file.
    case choice([ImportChoice], words: String, book: FoundBook?, isSameFile: Bool)
}

/// What the app tells of an import, as it happens.
enum ImportNews: Codable, Equatable, Sendable {
    /// How far the import is, when the command asked (`ImportReply.howFar`).
    case progress(String)
    /// The import waits for an answer.
    case question(ImportQuestion)
    /// The library has this new book, and its list with it is saved. `isInPlace`:
    /// it took the place of the one it is a copy of, and kept its ID.
    case added(FoundBook, isInPlace: Bool)
    /// Something didn't come in: what it is called, and why. With
    /// `AppRefusal.Code.inLibrary`, `book` is the one that the library has.
    case leftOut(AppRefusal, file: String, book: FoundBook?)
    /// What the listener should know besides. Nothing is missing.
    case note(String)
    /// The import has ended, and there is nothing more to tell.
    case over
}

/// What the command says while the app imports.
enum ImportReply: Codable, Equatable, Sendable {
    case choose(ImportChoice)
    /// The password typed, as UTF-8.
    case password([UInt8])
    /// Nobody answers the question, or the listener wouldn't.
    case decline
    /// Asks for `ImportNews.progress`.
    case howFar
    /// Control-C.
    case cancel
}

/// The app's side of the talk about one import.
///
/// The import runs on a thread of its own and waits there for each answer.
/// What it tells goes out on another, in order, so that a Terminal which is
/// stopped never holds it up.
final class ImportTalk: Sendable {
    /// Stops this import and no other, as soon as the command asks for it or
    /// has gone.
    let cancellation = ImportCancellation()

    private let command: AppConnection
    private let sending = DispatchQueue(label: "com.textmouth.import-talk", qos: .userInitiated)
    /// The question that waits for its answer.
    private let question = OSAllocatedUnfairLock<CollectionAnswer<ImportReply>?>(initialState: nil)
    /// How many imports for commands are under way, or wait.
    static let count = OSAllocatedUnfairLock(initialState: 0)

    /// Whether there are as many as the app takes at once. Each keeps a
    /// connection open.
    static var isFull: Bool { count.withLock { $0 >= AppChannelListener.mostAtOnce } }

    /// Answers `command`, which asked for an import, that it begins.
    /// - Parameter howFar: Says how far the import is.
    init(with command: AppConnection, howFar: @escaping @MainActor @Sendable () -> String) {
        self.command = command
        Self.count.withLock { $0 += 1 }
        send(AppAnswer.importing)
        command.listen { [weak self] data in
            if data == nil { Self.count.withLock { $0 -= 1 } }
            guard let self else { return }
            switch data.flatMap({ try? AppChannel.decode(ImportReply.self, from: $0) }) {
            case .howFar: Task { @MainActor in self.tell(.progress(howFar())) }
            case .cancel, nil: cancellation.cancel()
            case let reply?: question.withLock { $0 }?.give(reply)
            }
        }
    }

    /// Tells the command `news`, after all that it was told before.
    func tell(_ news: ImportNews) {
        send(news)
    }

    /// Tells the command that there is no more to come, and lets it go.
    func finish() {
        tell(.over)
        sending.async { [command] in command.end() }
    }

    /// Asks `question` and waits for the answer, on the import's thread. Nil
    /// once the import is cancelled.
    func ask(_ question: ImportQuestion) -> ImportReply? {
        let answer = CollectionAnswer<ImportReply>()
        self.question.withLock { $0 = answer }
        defer { self.question.withLock { $0 = nil } }
        tell(.question(question))
        return answer.wait(for: cancellation)
    }

    /// Sends `message`, however long the command takes to have room for it.
    /// Where one can't be sent, the command may not wait for the rest.
    private func send(_ message: some Codable & Sendable) {
        sending.async { [command] in
            do { try command.send(AppChannel.encode(message), patience: .infinity) } catch { command.end() }
        }
    }
}
