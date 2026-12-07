import Foundation

// MARK: - A Writer's Options

/// The options a text writer takes (FMT18), which its view in the Export
/// dialog sets under the Convert to picker. A value, so an export takes a
/// copy of them off the main thread while the dialog keeps its own.
package protocol TextExportOptions: Sendable, Hashable {}

/// The options of a writer that takes none, as HTML, RTF, and Word's do.
package struct NoTextExportOptions: TextExportOptions {
    /// Makes one, as the initializer Swift writes does; written out so that code outside
    /// this module can call it (FR76).
    package init() {}
}

extension TextExportOptions {
    /// Whether `other` is options of this type with the same values.
    package func isEqual(to other: any TextExportOptions) -> Bool {
        (other as? Self) == self
    }
}

// MARK: - A Writer

/// One way to write a text book to a file (FMT18): HTML, RTF, and Word
/// 97-2003, and braille's BRF and PEF from team braille.
///
/// Every writer reads an `ExportDocument`, the one walk of the book's
/// content.md (`ExportDocumentWalker`); Markdown stays the base, and no
/// writer parses it itself. Adding a writer is one new file, holding a type
/// that conforms to this protocol, and, in the app, its conformance to
/// `TextExportWriter` and one line in `TextExportWriters.all`.
///
/// A writer that takes options names their type as `Options`, and the
/// options each dialog starts with in `defaultOptions()`. A writer without
/// options leaves both out. The Export dialog shows a writer through the
/// app's `TextExportWriter`, which adds the view of its options, so the
/// writing of the file needs nothing of SwiftUI.
package protocol TextExportFileWriter: Sendable {
    /// The options the writer takes: none unless it names its own.
    associatedtype Options: TextExportOptions = NoTextExportOptions

    /// The writer's name in code, never shown: unique among the writers,
    /// never `TextExportWriters.markdownID`, the picker's tag for the writer,
    /// and what tests and logs call it, such as "html".
    var id: String { get }
    /// The writer's name as the Convert to picker lists it and VoiceOver
    /// speaks it, such as "HTML".
    var name: String { get }
    /// What the picker's hint says while this writer is chosen: a sentence
    /// or two on what the file is, and anything it leaves out.
    var hint: String { get }
    /// The extension of the files the writer makes, without its dot, such
    /// as "html".
    var fileExtension: String { get }

    /// What the walk of the book's content.md keeps for this writer besides
    /// the words (`ExportWalkOptions`): nothing unless the writer has a place
    /// for chapters and pages, as an e-book has.
    var walkOptions: ExportWalkOptions { get }

    /// The options each Export dialog starts with.
    @MainActor func defaultOptions() -> Options

    /// Writes `document` with `options` as a new file at `url`, where nothing
    /// is yet. The export calls it off the main thread, one book at a time,
    /// and moves the file to its place in the folder chosen once it is done.
    ///
    /// A writer checks `cancellation` between blocks with `checkCancelled()`,
    /// which throws `CancellationError` once Stop is pressed: the export then
    /// removes whatever was written.
    /// - Throws: a `TextExportError`, whose sentence the export names with the
    ///   file, for a book the writer cannot write; `CancellationError` when
    ///   stopped; and whatever writing the file throws.
    func write(
        _ document: ExportDocument,
        options: Options,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws
}

/// What a writer gets without saying so.
extension TextExportFileWriter {
    /// A writer of the words alone asks the walk for nothing more.
    package var walkOptions: ExportWalkOptions { .plain }
}

extension TextExportFileWriter where Options == NoTextExportOptions {
    /// A writer without options starts with none.
    @MainActor package func defaultOptions() -> NoTextExportOptions {
        NoTextExportOptions()
    }
}

/// Why a text writer could not write a book: a sentence of its own, ending
/// with its period, which the export's failure names after the file's name,
/// as in "Couldn't export Moby-Dick - Text.html: <sentence>"
/// (`BookExportWording.failureSentence(_:)`).
package struct TextExportError: LocalizedError, Equatable, Sendable {
    /// The sentence.
    package let sentence: String

    /// The error saying `sentence`.
    package init(_ sentence: String) {
        self.sentence = sentence
    }

    package var errorDescription: String? {
        sentence
    }
}

// MARK: - A Writer Chosen

/// A writer with the options chosen for it, as one value of one type: what
/// the dialog's model hands the export's job runner, which writes with it
/// off the main thread without knowing the options' own type.
package struct TextExportConversion: Sendable, Equatable {
    /// The writer's `id`.
    package let writerID: String
    /// The writer's `name`.
    package let name: String
    /// The writer's `fileExtension`.
    package let fileExtension: String
    /// The writer's `walkOptions`: what the walk of the book keeps for it.
    package let walkOptions: ExportWalkOptions
    /// The options chosen, which `==` compares.
    private let options: any TextExportOptions
    /// The writer's `write`, with the options chosen.
    private let writeDocument: @Sendable (ExportDocument, URL, BookExportCancellation) throws -> Void

    /// `writer` with `options`.
    package init<Writer: TextExportFileWriter>(_ writer: Writer, options: Writer.Options) {
        writerID = writer.id
        name = writer.name
        fileExtension = writer.fileExtension
        walkOptions = writer.walkOptions
        self.options = options
        writeDocument = { document, url, cancellation in
            try writer.write(document, options: options, to: url, cancellation: cancellation)
        }
    }

    /// Writes `document` as a new file at `url`, as the writer does with the
    /// options chosen (`TextExportFileWriter.write(_:options:to:cancellation:)`).
    package func write(_ document: ExportDocument, to url: URL, cancellation: BookExportCancellation) throws {
        try writeDocument(document, url, cancellation)
    }

    /// Two conversions are the same when they name the same writer with the
    /// same options.
    package static func == (lhs: TextExportConversion, rhs: TextExportConversion) -> Bool {
        lhs.writerID == rhs.writerID && lhs.options.isEqual(to: rhs.options)
    }
}
