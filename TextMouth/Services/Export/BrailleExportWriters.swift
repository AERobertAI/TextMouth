import Foundation
import SwiftUI
import TextMouthBase
import TextMouthExport

// MARK: - The Writers

/// What the BRF and PEF writers share (FMT22, Phase B): the blocks of the
/// document, the cancellation checks, the translation errors in the
/// dialog's words, and the file's single write. Only the bytes differ.
private enum BrailleExportWriting {
    /// Writes `document` as a new file at `url`: the bytes `makeData` makes
    /// of its print blocks, with their emphasis and the pages that begin
    /// with them, given the folder the translator may make its hidden files
    /// in (the export's scratch folder, which holds `url`).
    ///
    /// The pages are left out when `options` say so, and for a book made
    /// from a braille file: its pages are mostly those of that file, whose
    /// numbers are no print page numbers.
    /// - Throws: `CancellationError` when stopped before, during, or after
    ///   the translation; a `TextExportError` saying why the translator
    ///   failed; and whatever writing the file throws (a file already at
    ///   `url` is an error, and is left as it was).
    static func write(
        _ document: ExportDocument,
        options: BrailleExportOptions,
        to url: URL,
        cancellation: BookExportCancellation,
        makeData: ([BraillePrintBlock], _ folder: URL) throws -> Data
    ) throws {
        // A book already stopped writes nothing, even one with no blocks.
        try cancellation.checkCancelled()
        let includesPages = options.showsPrintPages && !document.book.isMadeFromBraille
        let data: Data
        do {
            // The braille helper listens to the export's Stop as it listens
            // to an import's Cancel (TODO 3985): Stop kills a translation
            // under way at once, rather than waiting up to its time limit.
            data = try ImportCancellation.$current.withValue(cancellation.childProcesses) {
                try makeData(
                    BrailleExportBlocks.printBlocks(of: document, includesPages: includesPages), url.deletingLastPathComponent()
                )
            }
        } catch is ImportCancelled {
            // Stop killed the helper: the book ends as one stopped between
            // its steps does, and nothing is written.
            throw CancellationError()
        } catch let failure as BrailleTranslator.Failure {
            // The dialog names the file before this sentence.
            throw TextExportError(failure.localizedDescription)
        } catch let cell as BrailleFileWriter.EightDotCell {
            // A cell TextMouth's six-dot files cannot hold, never masked
            // (review R1): the sentence names the character.
            throw TextExportError(cell.localizedDescription)
        }
        // The translation may have taken a while; Stop may have been pressed.
        try cancellation.checkCancelled()
        try data.write(to: url, options: .withoutOverwriting)
    }
}

/// Writes a text book as a BRF file (FMT22): pages of braille, each cell a
/// character of the braille file characters the options choose (North
/// American Braille ASCII unless another is chosen, braillecodes), for
/// braille displays and embossers. The text is translated with the options'
/// table, its emphasis written as the table's indicators where liblouis
/// reads them back exactly, and laid out as BANA's Braille Formats says
/// (`BrailleDocumentWriter`).
struct BRFExportWriter: TextExportWriter {
    let id = "brf"
    let name = "BRF"
    /// The picker's hint. It says "braille", not "braille ASCII": the options
    /// may write a BRF in Eurobraille or in Unicode braille patterns.
    var hint: String {
        // Translators: Hint of Export Convert to picker for BRF. Braille Ready Format: file format name.
        InterfaceText.line("brfExportWriter.hint", "Braille Ready Format: pages of braille, for braille displays and embossers.")
    }
    let fileExtension = "brf"

    /// The words and the pages.
    var walkOptions: ExportWalkOptions { .pages }

    /// The user's defaults: 40 cells by 25 lines, page numbers on, CR LF,
    /// and the Braille setting's table and braille file characters
    /// (`BrailleExportOptions.standard()`).
    @MainActor func defaultOptions() -> BrailleExportOptions {
        BrailleExportOptions.standard()
    }

    /// The options under the Convert to picker, with the line ends a BRF has.
    @MainActor func optionsView(_ options: Binding<BrailleExportOptions>) -> BrailleExportOptionsView {
        BrailleExportOptionsView(options: options, choosesLineEnds: true)
    }

    func write(
        _ document: ExportDocument,
        options: BrailleExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try BrailleExportWriting.write(document, options: options, to: url, cancellation: cancellation) { blocks, folder in
            try BrailleDocumentWriter.brf(of: blocks, options: options, workingIn: folder)
        }
    }
}

/// Writes a text book as a PEF file (FMT22): pages of Unicode braille in
/// XML, for embossers. The book's title, author, and language go in the
/// file's metadata. A PEF always ends its rows with a line feed, so its
/// options view has no line ends.
struct PEFExportWriter: TextExportWriter {
    let id = "pef"
    let name = "PEF"
    var hint: String {
        // Translators: Hint of Export's Convert to picker (PEF). Portable Embosser Format is a format name.
        InterfaceText.line("pefExportWriter.hint", "Portable Embosser Format: pages of Unicode braille in XML, for embossers.")
    }
    let fileExtension = "pef"

    /// The words and the pages, as the BRF writer's.
    var walkOptions: ExportWalkOptions { .pages }

    /// The user's defaults, as the BRF writer's.
    @MainActor func defaultOptions() -> BrailleExportOptions {
        BrailleExportOptions.standard()
    }

    /// The options under the Convert to picker, without line ends.
    @MainActor func optionsView(_ options: Binding<BrailleExportOptions>) -> BrailleExportOptionsView {
        BrailleExportOptionsView(options: options, choosesLineEnds: false)
    }

    func write(
        _ document: ExportDocument,
        options: BrailleExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        let metadata = Self.metadata(of: document.book)
        try BrailleExportWriting.write(document, options: options, to: url, cancellation: cancellation) { blocks, folder in
            try BrailleDocumentWriter.pef(of: blocks, metadata: metadata, options: options, workingIn: folder)
        }
    }

    /// The PEF's metadata for `book`: its title, its author or nothing when
    /// unknown, its language when known, an identifier made of `id`, and
    /// its publication date or the day `date` falls on.
    static func metadata(of book: ExportBookDetails, id: UUID = UUID(), date: Date = Date()) -> PEFMetadata {
        var metadata = PEFMetadata(
            title: book.title,
            author: "",
            language: book.knownLanguage ?? "",
            identifier: "urn:uuid:\(id.uuidString.lowercased())",
            date: book.publicationDate ?? dayString(of: date)
        )
        metadata.authors = book.authors
        metadata.publisher = book.publisher
        metadata.contributors = book.contributorNames
        metadata.subjects = book.named.subjects ?? []
        metadata.bookDescription = book.bookDescription
        metadata.sourceISBN = book.sourceISBN
        return metadata
    }

    /// `date` as yyyy-MM-dd in the Gregorian calendar and the POSIX locale,
    /// the form a PEF's date takes, whatever the Mac's own calendar.
    static func dayString(of date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
