import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

extension TMouth.Request {
    /// Use a single folder path, even for a library that is offline.
    private var selectedRoot: URL? {
        options["--data-dir"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Follow the app's choice, including a moved volume, without
    /// creating a storage generation or updating the preference.
    var libraryRoot: URL {
        selectedRoot ?? TextMouthPaths.root(for: .current)
    }

    /// Resolve the parent separately so a missing input under a folder
    /// link still reserves its name. Lowercase alone misses e.g. Σ and ς.
    static func reservedPath(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let item = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        return CompanionFiles.caseFolded(item.resolvingSymlinksInPath().path)
    }

    /// Resolve the configured folder and its bookmark once per writing
    /// command. A selected copy adds to the locations we must leave alone,
    /// and so do the books that are open without being in a library.
    func protectedLibraries(in runtime: TextMouthRuntime = .current) -> Set<URL> {
        var roots: Set<URL> = [
            TextMouthPaths.root(for: runtime), TextMouthPaths.defaultRoot(in: runtime.homeDirectory), MachineLocalPaths.temporaryBooks,
        ]
        if let selectedRoot { roots.insert(selectedRoot) }
        return roots
    }

    /// Resolve the parent even if the leaf does not exist. Never write
    /// through a link into a library or a standalone book package.
    func destination(default name: URL, in folder: URL? = nil, outside libraries: Set<URL>,
                     protecting source: URL? = nil) throws -> TMouth.Destination {
        let named = folder?.appendingPathComponent(name.lastPathComponent, isDirectory: false)
            ?? options["--out"].map { URL(fileURLWithPath: $0) } ?? name
        let parent = named.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = parent.appendingPathComponent(named.lastPathComponent, isDirectory: false)
        var roots = libraries
        if let source, source.isFolder { roots.insert(source) }
        // Compare components even when a combining mark joins a slash.
        let path = target.pathComponents.map(CompanionFiles.caseFolded)
        guard parent.isFolder, !["", ".", "..", "/"].contains(named.lastPathComponent),
              roots.allSatisfy({
                  !path.starts(with: (Self.reservedPath($0) as NSString).pathComponents)
                      && FileImportService.reasonToKeepOriginal(at: target, dataDirectory: $0) == nil
              })
        else { throw TMouth.Failure(message: TMouthWording.destination) }
        return TMouth.Destination(target)
    }
}

extension TMouth {
    /// What the listener agreed to replace. Capture even an unused name
    /// before the first password prompt, including for later books.
    struct Destination: Equatable, Sendable {
        let url: URL
        let old: BookExportService.ItemIdentity?
        private let parent: FileIdentity?

        /// Keep the directory's identity too, in case it is moved aside.
        init(_ url: URL) {
            self.url = url
            parent = FileIdentity(of: url.deletingLastPathComponent())
            old = BookExportService.ItemIdentity(ofItemAt: url)
        }

        /// Refuse a change during a previous book or this book's own read.
        func verify() throws {
            guard parent != nil, self == Self(url) else { throw Failure(message: TMouthWording.destination) }
        }
    }

    /// Write the complete file or directory in the exporter's private
    /// scratch folder. Even with --force, a new name is taken exclusively.
    /// Replacing is only for the same regular file seen at the outset.
    func publish(_ destination: Destination, replacing: Bool = false, source: URL, alsoProtecting inputs: Set<FileIdentity> = [],
                 write: (URL, BookExportCancellation) throws -> Void) throws {
        try destination.verify()
        let target = destination.url
        if let old = destination.old {
            guard replacing, old.kind == S_IFREG, old.file != FileIdentity(of: source), !inputs.contains(old.file),
                  FileManager.default.isWritableFile(atPath: target.path) else { throw Failure(message: TMouthWording.destination) }
        }
        let delivery = BookExportDelivery(makeScratchFolder: BookExportDelivery.moving.makeScratchFolder) { scratch, target, _ in
            try destination.verify()
            if destination.old == nil {
                try BookExportService.moveExclusively(scratch, to: target)
            } else {
                try SavedFile.renameReplacing(scratch, target)
            }
        }
        let token = BookExportCancellation()
        try BookExportService.writeThroughScratchFile(to: target, cancellation: token, delivery: delivery) { scratch in
            try write(scratch, token)
        }
        try line(Self.field(target.path))
    }

    /// Keep the advertised formats in step with the app's text writers.
    @MainActor static var formats: [String] {
        ["txt", "md"] + TextExportWriters.all.map(\.fileExtension)
    }

    /// Open the writer's options type without constructing a dialog.
    @MainActor private static func defaults<W: TextExportFileWriter>(_ writer: W) -> TextExportConversion {
        TextExportConversion(writer, options: writer.defaultOptions())
    }

    /// A missing conversion means plain text, the app's other direct export.
    @MainActor private static func conversion(_ format: String) throws -> TextExportConversion? {
        switch format {
        case "txt", "text": return nil
        case "md", "markdown": return defaults(MarkdownExportWriter())
        default:
            guard let writer = TextExportWriters.all.first(where: { $0.fileExtension == format || $0.id == format })
            else { throw Failure.usage }
            return defaults(writer)
        }
    }

    /// Choose a writer and check the destination folder before opening
    /// any book. A batch must never turn a missing folder into a file.
    @MainActor func convert(_ request: Request, _ files: [Input]) throws -> Int32 {
        // An existing folder takes the new files under their originals'
        // names, as cp has it, so that a wildcard may also match one book.
        let out = request.options["--out"]
        let folder = out.map { URL(fileURLWithPath: $0, isDirectory: true) }.flatMap { $0.isFolder ? $0 : nil }
        // An explicit format still wins over any filename. A folder's
        // extension can never choose a format.
        let format: String
        if let chosen = request.options["--to"] { format = chosen }
        else if files.count == 1, folder == nil, let out { format = (out as NSString).pathExtension }
        else { throw Failure.usage }
        let writer = try Self.conversion(format.lowercased())
        // A slash at its end names a folder too, even one that is missing.
        if folder == nil, let out, files.count > 1 || out.hasSuffix("/") {
            throw Failure(message: files.count > 1 ? TMouthWording.outputFolder : TMouthWording.destination)
        }
        var reserved = Set<String>()
        var inputs = Set<FileIdentity>()
        if files.count > 1 {
            // Protect every input, including hard links, the inside of
            // unpacked books and names that are missing at the outset.
            for file in files where file.pipedAs == nil {
                reserved.insert(Request.reservedPath(file.url))
                if let id = FileIdentity(of: file.url) { inputs.insert(id) }
            }
        }
        // Resolve every destination before any read can pause for a
        // password. Keep a refusal with its file so the others still run.
        let libraries = request.protectedLibraries()
        let plans = files.map { file in
            let sibling = file.url.deletingPathExtension().appendingPathExtension(writer?.fileExtension ?? "txt")
            let target = Result {
                // Protect a redirect from every writer, even when the
                // shell supplied only a dash and an open descriptor.
                if file.pipedAs != nil {
                    guard let input = pipedInput, let id = BookExportService.ItemIdentity(ofDescriptor: input.fileDescriptor)
                    else { throw Failure(message: TMouthWording.noInput) }
                    inputs.insert(id.file)
                }
                return try request.destination(default: sibling, in: folder, outside: libraries,
                                               protecting: file.pipedAs == nil ? file.url : nil)
            }
            return (file: file, target: target)
        }
        return try each(plans, name: { $0.file.diagnosticName }) { command, plan in
            let target = try plan.target.get()
            if files.count > 1 {
                // Walk ancestors once per output instead of comparing
                // every destination with every book in a large batch.
                var path = ""
                for component in target.url.pathComponents.dropFirst() {
                    path += "/" + CompanionFiles.caseFolded(component)
                    guard !reserved.contains(path) else { throw Failure(message: TMouthWording.destination) }
                }
            }
            try command.write(plan.file, to: target, writer: writer, force: request.options["--force"] != nil, inputs: inputs)
            // Two originals can have the same stem. Even --force must
            // not discard a result just written by this command.
            if files.count > 1 { reserved.insert(CompanionFiles.caseFolded(target.url.path)) }
        }
    }

    /// Convert the same in-memory book as read, never adding it to the
    /// library. Binary output belongs in a file, never on the braille display.
    /// A picture the file is written without is named with the errors.
    @MainActor private func write(_ file: Input, to target: Destination, writer: TextExportConversion?,
                                  force: Bool, inputs: Set<FileIdentity>) throws {
        var losses: [BookExportPictureLoss] = []
        try publish(target, replacing: force, source: file.url, alsoProtecting: inputs) { scratch, token in
            let convert = {
                try book(at: file.url, pipedAs: file.pipedAs) { reading, source in
                    Result { try write(reading, from: source, to: scratch, writer: writer, cancellation: token) }
                }
            }
            // The text names its pictures only for a writer that keeps them.
            let keepsPictures = writer?.walkOptions.keepsPictures == true
            let pictures = try (keepsPictures ? PictureMarkdown.withExportNames(convert) : convert()).get()
            losses = pictures?.loss(in: target.url).map { [$0] } ?? []
        }
        for sentence in BookExportWording.picturesLeftOut(losses) { diagnostic(Self.field(sentence) + "\n") }
    }

    /// Writes `reading` to `scratch`. Answers the pictures it looked for in
    /// `source`, the file that was read (FU141); nil without any to keep.
    @MainActor private func write(_ reading: Reading, from source: URL, to scratch: URL, writer: TextExportConversion?,
                                  cancellation: BookExportCancellation) throws -> BookExportPictures? {
        guard let markdown = reading.markdown else { throw FileImportError.noTextToRead }
        guard let writer else {
            let text = BookExportService.plainText(of: reading.chapters)
            try Data(text.utf8).write(to: scratch, options: .withoutOverwriting)
            return nil
        }
        let info = reading.info
        var details = ExportBookDetails(title: info.title, language: info.language.flatMap(ExportBookDetails.languageTag))
        // EPUB writes one creator per name. Single-field writers use
        // the joined credit provided by ExportBookDetails (B403).
        details.authors = info.authorNames
        details.isMadeFromBraille = info.format == .braille
        let pictures = writer.walkOptions.keepsPictures
            ? BookExportPictures(of: BookExportPictureSource(openedFile: source, as: info.format), cancellation: cancellation) : nil
        let document = try ExportDocumentWalker.document(
            fromContentBytes: Data(markdown.utf8), at: source, book: details, options: writer.walkOptions,
            pictures: pictures?.picture(at:), cancellation: cancellation
        )
        try writer.write(document, to: scratch, cancellation: cancellation)
        return pictures
    }
}

extension TMouthWording {
    static var outputFolder: String {
        // Translators: Terminal batch conversion error. Keep --out.
        InterfaceText.line("tmouth.outputFolder", "For several files, give --out an existing folder.")
    }

    static var convert: String {
        // Translators: Terminal help for convert. Keep --force.
        InterfaceText.line("tmouth.convert", "Convert a file, replacing an existing output only with --force.")
    }

    static var destination: String {
        // Translators: Unsafe or occupied Terminal output path.
        InterfaceText.line("tmouth.destination", "Choose a new name outside the library and book packages.")
    }
}
