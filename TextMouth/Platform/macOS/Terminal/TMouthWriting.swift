import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

extension TMouth.Request {
    /// Follow the app's choice, including a moved volume, without recording
    /// a relocation, creating a storage generation or loading the library.
    private static var configuredRoot: URL {
        let runtime = TextMouthRuntime.current
        guard let path = TextMouthPaths.customRootPath(for: runtime) else { return TextMouthPaths.defaultRoot }
        let named = URL(fileURLWithPath: path, isDirectory: true)
        let check = DataDirectoryCheck.of(root: named, preferences: runtime.preferences, runtime: runtime)
        return check.relocatedLibrary()?.folder ?? named
    }

    /// An explicit root is also off limits to every output command.
    var libraryRoot: URL {
        options["--data-dir"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.configuredRoot
    }

    /// Resolve the parent even if the leaf does not exist. Never write
    /// through a link into a library or a standalone book package.
    func destination(default name: URL, protecting source: URL? = nil) throws -> URL {
        let named = options["--out"].map { URL(fileURLWithPath: $0) } ?? name
        let parent = named.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = parent.appendingPathComponent(named.lastPathComponent, isDirectory: false)
        var roots = [libraryRoot, Self.configuredRoot, TextMouthPaths.defaultRoot]
        if let source, source.isFolder { roots.append(source) }
        guard parent.isFolder, !["", ".", "..", "/"].contains(named.lastPathComponent),
              roots.allSatisfy({
                  target.path.lowercased() != $0.resolvingSymlinksInPath().path.lowercased()
                      && FileImportService.reasonToKeepOriginal(at: target, dataDirectory: $0) == nil
              })
        else { throw TMouth.Failure(message: TMouthWording.destination) }
        return target
    }
}

extension TMouth {
    /// Write the complete file or directory in the exporter's private
    /// scratch folder. Even with --force, a new name is taken exclusively.
    /// Replacing is only for the same regular file seen at the outset.
    func publish(_ target: URL, replacing: Bool = false, source: URL,
                 write: (URL, BookExportCancellation) throws -> Void) throws {
        typealias Item = BookExportService.ItemIdentity
        let directory = target.deletingLastPathComponent()
        let old = Item(ofItemAt: target)
        let blocked = Failure(message: TMouthWording.destination)
        guard let parent = FileIdentity(of: directory) else { throw blocked }
        if let old {
            guard replacing, old.kind == S_IFREG, old.file != FileIdentity(of: source),
                  FileManager.default.isWritableFile(atPath: target.path) else { throw blocked }
        }
        let delivery = BookExportDelivery(makeScratchFolder: BookExportDelivery.moving.makeScratchFolder) { scratch, target, _ in
            guard parent == FileIdentity(of: directory), old == Item(ofItemAt: target) else { throw blocked }
            if old == nil {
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

    /// Convert the same in-memory book as read, never adding it to the
    /// library. Binary output belongs in a file, never on the braille display.
    @MainActor func convert(_ request: Request) throws {
        let file = try request.single(["--to", "--out", "--force"])
        guard let format = request.options["--to"] else { throw Failure.usage }
        let writer = try Self.conversion(format.lowercased())
        let source = URL(fileURLWithPath: file)
        let sibling = source.deletingPathExtension().appendingPathExtension(writer?.fileExtension ?? "txt")
        let target = try request.destination(default: sibling, protecting: source)
        let reading = try book(at: source)
        guard let markdown = reading.markdown else { throw FileImportError.noTextToRead }
        try publish(target, replacing: request.options["--force"] != nil, source: source) { scratch, token in
            guard let writer else {
                let text = BookExportService.plainText(of: reading.chapters)
                try Data(text.utf8).write(to: scratch, options: .withoutOverwriting)
                return
            }
            let info = reading.info
            var details = ExportBookDetails(title: info.title, author: Book.isUnknownAuthor(info.author) ? nil : info.author,
                                            language: info.language.flatMap(ExportBookDetails.languageTag))
            details.isMadeFromBraille = info.format == .braille
            let document = try ExportDocumentWalker.document(fromContentBytes: Data(markdown.utf8), at: source,
                                                             book: details, options: writer.walkOptions, cancellation: token)
            try writer.write(document, to: scratch, cancellation: token)
        }
    }
}

extension TMouthWording {
    static var convert: String {
        // Translators: Terminal help for convert. Keep --force.
        InterfaceText.line("tmouth.convert", "Convert a file, replacing an existing output only with --force.")
    }

    static var destination: String {
        // Translators: Unsafe or occupied Terminal output path.
        InterfaceText.line("tmouth.destination", "Choose a new name outside the library and book packages.")
    }
}
