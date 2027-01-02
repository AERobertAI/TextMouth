import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Imports for commands in Terminal in random orders, among deletions and
/// files that change (FR132). Now and then a write fails, the import is
/// cancelled, the app quits or the library is moved.
///
/// After each event the library, the disk and the files given are compared
/// with a small model of what should be there: no file is lost, no book is
/// there twice or by half, and each command heard what became of its file.
@MainActor
final class TerminalImportOrderTests: XCTestCase, TerminalImportTesting {
    private(set) var model = LibraryViewModel(initializeServices: false)
    let shelf = BookFolder(name: "Cellar")
    private(set) var sources = FileManager.default.temporaryDirectory
    private(set) var channel = FileManager.default.temporaryDirectory
    private var listener: AppChannelListener?

    /// One book, as a file given holds it or as the library should have it.
    private struct Copy {
        /// The name of the file it comes from.
        let name: String
        var words: String
        /// The file by which the app knows the book again.
        var file: URL?
        /// The book's ID, which only a TextMouth package brings along.
        var id: UUID?

        var title: String { (name as NSString).deletingPathExtension }
    }

    /// A file that commands give, with the books in it.
    private struct Item {
        let file: URL
        var copies: [Copy]
    }

    /// What goes wrong in an import, or comes in between.
    private enum Trouble: CaseIterable {
        // These come at one of its steps.
        case failedWrite, controlC, closedWindow, cancelInTheApp, quit, move
        /// The library's list can't be written.
        case unsavedList
        /// The app quits when the book is in its folder and not yet in the list.
        case quitBeforeListing
    }

    /// An import, with the option typed and the answer to a question.
    private struct Import {
        var item: Int
        var option: ImportChoice?
        var reply: ImportReply
        var trouble: Trouble?
        let step: Int
    }

    private enum Event {
        /// Each asked for by a command of its own, right after the other.
        case imports([Import])
        case deletion(Int)
        case change(Int)
    }

    /// Three text files, a package, and an archive with two books. The package
    /// and the archive each have a book in common with a text file.
    private var items: [Item] = []
    /// A copy of the files given, to compare them with.
    private var witness = FileManager.default.temporaryDirectory
    /// The books that the library should have, in its order.
    private var held: [Copy] = []
    private var changes = 0
    /// Whether the command at work has its answer, and whether the trouble has
    /// come. The import's thread looks and tells.
    private let isUnderWay = OSAllocatedUnfairLock(initialState: false)
    private let hasCome = OSAllocatedUnfairLock(initialState: false)
    private var move: Task<OperationOutcome, Never>?

    override func setUp() async throws {
        _ = cleanSharedFailureCenter()
        // What the user may have chosen for the app's own imports.
        useAfterImportingBehavior(.deleteAfterImport)
        keepDeletionsOutOfTheTrash()
        channel = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
        listener = AppChannelListener(in: channel) { [weak self] request, command in self?.model.answer(request, of: command) }
    }

    override func tearDown() async throws {
        listener?.stop()
        let areOver = await eventually { ImportTalk.count.withLock { $0 } == 0 }
        XCTAssertTrue(areOver)
    }

    func testNoOrderLosesABookOrHasItTwice() async throws {
        for seed in UInt64(1)...6 {
            try await prepare()
            let staged = try stagedImportPackages()
            var generator = SeededGenerator(state: seed)
            var past: [Event] = []
            for event in events(using: &generator) {
                past.append(event)
                let wrong: [String]
                do { wrong = try await carryOut(event) + differences() } catch { wrong = ["\(error)"] }
                guard wrong.isEmpty else { return XCTFail("Order \(seed): \(wrong.joined(separator: " ")) After \(past)") }
            }
            try launch()
            XCTAssertEqual(differences(), [], "Order \(seed), at the next launch")
            XCTAssertEqual(try stagedImportPackages().subtracting(staged), [], "Order \(seed)")
        }
    }

    // MARK: - The Events

    /// Makes a library in a data folder of its own, with the book that the
    /// package is a copy of, and the files to give.
    private func prepare() async throws {
        LibraryPersistenceService.flushPendingSave()
        _ = try makeCurrentDataDirectory("terminal-order")
        sources = try makeSandboxDirectory("terminal-given")
        model = LibraryViewModel(initializeServices: false)
        model.library = Library(folders: [shelf])

        /// The text file called `title`.
        func item(_ title: String) throws -> Item {
            let file = try text(title)
            return Item(file: file, copies: [
                Copy(name: file.lastPathComponent, words: try String(contentsOf: file, encoding: .utf8), file: file)
            ])
        }
        let (book, copy) = try await package("Kegs")
        let (crates, barrels, kegs, pails) = try (item("Crates"), item("Barrels"), item("Kegs"), item("Pails"))
        held = kegs.copies.map { Copy(name: copy.lastPathComponent, words: $0.words, file: $0.file, id: book.id) }
        let archive = Item(
            file: try archive("Orders.zip", of: [crates.file, pails.file]),
            copies: (crates.copies + pails.copies).map { Copy(name: $0.name, words: $0.words) }
        )
        items = [crates, barrels, kegs, Item(file: copy, copies: held), archive]
        witness = try makeSandboxDirectory("terminal-witness").appendingPathComponent("Given", isDirectory: true)
        try FileManager.default.copyItem(at: sources, to: witness)
    }

    /// Each trouble once and everything else three times, shuffled.
    private func events(using generator: inout SeededGenerator) -> [Event] {
        func number(below end: Int) -> Int { Int.random(in: 0..<end, using: &generator) }
        /// An import of anything. With a trouble at a step it is of a single
        /// file, which has four steps or more, and goes ahead if it can.
        func anImport(with trouble: Trouble? = nil) -> Import {
            let options: [ImportChoice?] = [nil, nil, .keepBoth, .replace]
            let replies = [ImportReply.choose(.keepBoth), .choose(.replace)] + (trouble == nil ? [.decline, .cancel] : [])
            // Without the list, a launch finds only the books that are new.
            let isNew = trouble == .quitBeforeListing
            return Import(
                item: number(below: trouble == nil || isNew ? items.count : items.count - 1),
                option: isNew ? nil : options.randomElement(using: &generator) ?? nil,
                reply: isNew ? .decline : replies.randomElement(using: &generator) ?? .decline,
                trouble: trouble, step: number(below: 4)
            )
        }
        var events = Trouble.allCases.map { Event.imports([anImport(with: $0)]) }
        for trouble in [nil, Trouble.controlC, .closedWindow] {
            // A cancel ends the import of its own command, and no other.
            let first = Import(
                item: number(below: 3), option: .keepBoth, reply: .decline, trouble: trouble, step: number(below: 4)
            )
            events += [.imports([anImport()]), .imports([first, anImport()])]
            events += [.deletion(number(below: 100)), .change(number(below: 3))]
        }
        return events.shuffled(using: &generator)
    }

    /// - Returns: What a command heard and shouldn't have.
    private func carryOut(_ event: Event) async throws -> [String] {
        switch event {
        case .imports(let imports):
            return try await carryOut(imports)
        case .deletion(let number):
            guard !held.isEmpty else { return [] }
            let id = held.remove(at: number % held.count).id
            guard let book = id.flatMap({ model.bookByID($0) }),
                  case .offered(let offer) = try await answer(to: .offerRemoval(of: FoundBook(book), .deletePermanently)),
                  case .removed = try await answer(to: .removeBook(offer)) else { return ["A book wasn't deleted."] }
            return []
        case .change(let number):
            changes += 1
            let file = items[number].file
            let words = "These words are number \(changes)."
            for folder in [sources, witness] {
                try Data(words.utf8).write(to: folder.appendingPathComponent(file.lastPathComponent))
            }
            items[number].copies = [Copy(name: file.lastPathComponent, words: words, file: file)]
            return []
        }
    }

    /// Has a command ask for each of `imports`, and hears them to the end.
    private func carryOut(_ imports: [Import]) async throws -> [String] {
        let trouble = imports.first?.trouble
        // No save of an earlier event may come while the list can't be written.
        LibraryPersistenceService.flushPendingSave()
        let list = TextMouthPaths.libraryIndexFile, before = try Data(contentsOf: list)
        let disk = try makeSandboxDirectory("terminal-disk")
        let destination = trouble == .move ? try makeDataDirectoryMoveDestination("terminal-moved") : disk
        let obstruction = trouble == .unsavedList ? try WriteObstruction.place(at: list) : nil
        for flag in [isUnderWay, hasCome] { flag.withLock { $0 = false } }

        var commands: [(one: Import, command: AppConnection)] = []
        for one in imports {
            let command = try connect()
            if let trouble = one.trouble { arrange(trouble, at: one.step, for: command, copyingTo: disk, movingTo: destination) }
            let choices = Set([one.option].compactMap { $0 })
            try await begin(ImportOrder(file: items[one.item].file, folder: shelf.fullPath, choices: choices), on: command)
            isUnderWay.withLock { $0 = true }
            commands.append((one, command))
        }
        var wrong: [String] = []
        for (one, command) in commands {
            var heard: [ImportNews]?
            do {
                heard = try await allNews(on: command) { _ in one.reply }
            } catch AppChannel.Problem.lost where one.trouble == .closedWindow {
                // Nobody is there to hear the rest.
            }
            let expected = settle(one, hearing: heard ?? []).sorted()
            let lines = heard?.map(told).sorted() ?? expected
            if lines != expected { wrong.append("The command heard \(lines), not \(expected).") }
        }
        await waitForQueuedImports(in: model)
        model.importOperationQueue.stepObserver = nil

        obstruction?.clear()
        if trouble == .unsavedList {
            model.save()
            LibraryPersistenceService.flushPendingSave()
        }
        if trouble == .quitBeforeListing { try launch { try before.write(to: list) } }
        if trouble == .quit, hasCome.withLock({ $0 }) { try launch { try copyLibrary(from: disk, to: TextMouthPaths.root) } }
        if let outcome = await move?.value, !outcome.succeeded { wrong.append("The library wasn't moved: \(outcome)") }
        move = nil
        return wrong
    }

    /// Has `trouble` come when the import that `command` asks for is at `step`.
    /// - Parameters:
    ///   - disk: Where a quit leaves a copy of the library as it was then.
    ///   - destination: Where the library moves.
    private func arrange(
        _ trouble: Trouble, at step: Int, for command: AppConnection, copyingTo disk: URL, movingTo destination: URL
    ) {
        let steps = OSAllocatedUnfairLock(initialState: 0)
        let root = TextMouthPaths.root
        let beginMove: @MainActor () -> Void = { [self] in
            move = Task { [model] in await model.moveDataDirectoryReturningOutcome(to: destination) }
        }
        model.importOperationQueue.stepObserver = { [model, isUnderWay, hasCome] _, _ in
            let isItsStep = steps.withLock { steps in
                defer { steps += 1 }
                return steps == step
            }
            guard isItsStep else { return }
            waitOnThisThread { isUnderWay.withLock { $0 } }
            hasCome.withLock { $0 = true }
            switch trouble {
            case .failedWrite:
                throw WriteRefused()
            case .controlC:
                try command.send(AppChannel.encode(ImportReply.cancel))
                waitUntilImportIsCancelled()
            case .closedWindow:
                command.end()
                waitUntilImportIsCancelled()
            case .cancelInTheApp:
                DispatchQueue.main.async { model.cancelImports() }
                waitUntilImportIsCancelled()
            case .quit:
                // The next launch has what is on the disk now. What this app
                // still does is undone.
                try copyLibrary(from: root, to: disk)
                throw WriteRefused()
            case .move:
                // It waits for this import, which has to get to its end.
                DispatchQueue.main.async { beginMove() }
                waitOnThisThread { StorageBoundary.shared.heldFor != nil }
            case .unsavedList, .quitBeforeListing:
                break
            }
        }
    }

    /// Starts the app again, with what `change` has put on the disk meanwhile.
    private func launch(_ change: () throws -> Void = {}) throws {
        LibraryPersistenceService.flushPendingSave()
        try change()
        model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()
    }

    // MARK: - What Should Be There

    /// Carries `one` out in the model.
    /// - Parameter heard: What its command heard, for the IDs of new books.
    /// - Returns: What it should have heard.
    private func settle(_ one: Import, hearing heard: [ImportNews]) -> [String] {
        let trouble = one.trouble
        let copies = items[one.item].copies
        return copies.flatMap { copy -> [String] in
            // The app knows a package by its ID, everything by its words, and a
            // file by itself by its path.
            let isPackage = copy.id != nil
            let known = held.firstIndex { isPackage && $0.id == copy.id } ?? held.firstIndex { $0.words == copy.words }
                ?? held.firstIndex { !isPackage && copy.file != nil && $0.file == copy.file }
            var lines: [String] = []
            var reply: ImportReply = isPackage ? .decline : one.option.map(ImportReply.choose) ?? .decline
            if let known {
                let earlier = held[known], id = earlier.id?.uuidString ?? ""
                if !isPackage, one.option == nil, copies.count == 1 {
                    let same = earlier.words == copy.words ? ", the same file" : ""
                    lines.append("asks about \(copy.title)\(same): --keep-both, --replace \(id)")
                    reply = one.reply
                }
                if reply == .cancel { return lines + ["\(copy.name), cancelled"] }
                if reply == .decline {
                    return lines + ["\(copy.name), in-library, \(copy.title)\(isPackage ? "" : ", --keep-both, --replace") \(id)"]
                }
            }
            if hasCome.withLock({ $0 }) {
                switch trouble {
                case .failedWrite, .quit: return lines + ["\(copy.name), failed"]
                case .controlC, .closedWindow, .cancelInTheApp: return lines + ["\(copy.name), cancelled"]
                case .move, .unsavedList, .quitBeforeListing, nil: break
                }
            }
            guard let known, reply == .choose(.replace) else {
                if trouble == .unsavedList { return lines + ["\(copy.name), not-saved"] }
                let id = copy.id ?? heard.firstResult { news in
                    guard case .added(let book, isInPlace: false) = news, book.title == copy.title else { return nil }
                    return book.id
                }
                held.append(Copy(name: copy.name, words: copy.words, file: copy.file, id: id))
                return lines + ["added \(copy.title)"]
            }
            if trouble == .unsavedList { return lines + ["\(copy.name), failed"] }
            let id = held[known].id
            // No book is replaced any more once the library is to be moved.
            if trouble == .move, hasCome.withLock({ $0 }) {
                return lines + ["\(copy.name), unavailable, \(copy.title) \(id?.uuidString ?? "")"]
            }
            held[known] = Copy(name: copy.name, words: copy.words, file: copy.file, id: id)
            return lines + ["replaced \(copy.title) \(id?.uuidString ?? "")"]
        }
    }

    /// `news` in short, with the ID of a book that the library had before.
    private func told(_ news: ImportNews) -> String {
        let known: FoundBook? = switch news {
        case .added(let book, isInPlace: true): book
        case .leftOut(_, _, let book, _): book
        case .question(.choice(_, _, let book, _)): book
        default: nil
        }
        return line(for: news) + (known.map { " " + $0.id.uuidString } ?? "")
    }

    /// What is otherwise than in the model: in the library, on the disk, among
    /// the files given or in the app's window.
    private func differences() -> [String] {
        let books = model.library.books, ids = books.map(\.id)
        var wrong: [String] = []
        /// Notes `problem` unless all is well.
        func check(_ isWell: Bool, _ problem: String) { if !isWell { wrong.append(problem) } }
        check(
            ids.count == held.count && Set(ids) == Set(held.compactMap(\.id)),
            "The library has \(books.map(\.title)), not \(held.map(\.title))."
        )
        check((try? savedIDs()) == ids, "The list on the disk is another.")
        let folders = try? FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path)
        check(packages() == listedPackages() && folders == [shelf.name], "The disk has \(packages()) in \(folders ?? []).")
        for book in books {
            let words = held.first { $0.id == book.id }?.words ?? ""
            let text = try? String(contentsOf: TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory), encoding: .utf8)
            check(
                (try? String(contentsOf: book.bookFileURL, encoding: .utf8)) == words && text?.contains(words) == true
                    && book.ownStoredRecord() != nil && !DuplicateQuestionMarker.isHeld(by: book.tmbDirectory),
                "“\(book.title)” isn't whole."
            )
        }
        check(FileManager.default.contentsEqual(atPath: sources.path, andPath: witness.path), "A file given isn't as it was.")
        check(
            model.importDecisions.isEmpty && !model.showError && !model.waitsForTerminal
                && model.importProgress.state == ImportProgressState(),
            "Something is left in the app's window."
        )
        // The app takes the first book that fits, so the order counts.
        held = ids.compactMap { id in held.first { $0.id == id } }
        return wrong
    }
}

/// Copies the packages and the list from one data folder to another, in the
/// place of those there.
private func copyLibrary(from folder: URL, to other: URL) throws {
    for file in [TextMouthPaths.libraryDir, TextMouthPaths.libraryIndexFile] {
        let copy = other.appendingPathComponent(file.lastPathComponent)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: folder.appendingPathComponent(file.lastPathComponent), to: copy)
    }
}
