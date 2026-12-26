import Combine
import Foundation
import SwiftUI
import TextMouthExport
import TextMouthParsers

// MARK: - A Writer in the Dialog

/// A text writer as the Export dialog shows it (FMT18): the writer of the
/// file (`TextExportFileWriter`), with the view of its options, which the
/// dialog shows under the Convert to picker while the writer is chosen. A
/// writer without options leaves the view out, and shows nothing there.
protocol TextExportWriter: TextExportFileWriter {
    /// The view of the options: nothing unless the writer has options.
    associatedtype OptionsView: View = EmptyView

    /// The view that sets `options`, shown under the Convert to picker while
    /// this writer is chosen. Each of its controls has a label, a hint, and a
    /// spoken value, and is reached by the keyboard.
    @MainActor func optionsView(_ options: Binding<Options>) -> OptionsView
}

extension TextExportWriter where OptionsView == EmptyView {
    /// A writer without options shows nothing under the picker.
    @MainActor func optionsView(_ options: Binding<Options>) -> EmptyView {
        EmptyView()
    }
}

// MARK: - A Writer's Options in the Dialog

/// The options of one writer while an Export dialog is open, whichever the
/// writer: what the dialog's model keeps for each writer chosen, so that
/// choosing another writer and coming back finds them as they were.
@MainActor
protocol TextExportOptionsEditing: AnyObject {
    /// The writer's `id`.
    var writerID: String { get }
    /// Whether the writer takes options, so the dialog shows their view.
    var hasOptions: Bool { get }
    /// The writer's options view, bound to the options kept here.
    func makeView() -> AnyView
    /// The writer with its options as they are now, for an export.
    func conversion() -> TextExportConversion
    /// The writer's options as braille's, for a braille writer (BRF or PEF),
    /// which the iPhone's rows read and set where the Mac's view binds them
    /// (FR31); nil for any other writer, and setting it changes nothing there.
    var brailleOptions: BrailleExportOptions? { get set }
    /// Says, once for each change, that the options changed, for a view that reads them through
    /// `brailleOptions` and must be drawn again (the iPhone's rows).
    var changes: AnyPublisher<Void, Never> { get }
}

/// The options of a `Writer` while an Export dialog is open: what its view
/// sets, and what an export takes a copy of.
@MainActor
final class TextExportOptionsState<Writer: TextExportWriter>: ObservableObject, TextExportOptionsEditing {
    /// The writer.
    let writer: Writer
    /// Its options, as the view last set them.
    @Published var options: Writer.Options

    /// The options of `writer`, as each dialog starts them.
    init(_ writer: Writer) {
        self.writer = writer
        options = writer.defaultOptions()
    }

    var writerID: String {
        writer.id
    }

    var hasOptions: Bool {
        Writer.Options.self != NoTextExportOptions.self
    }

    func makeView() -> AnyView {
        AnyView(TextExportOptionsHost(state: self))
    }

    func conversion() -> TextExportConversion {
        TextExportConversion(writer, options: options)
    }

    var changes: AnyPublisher<Void, Never> {
        // `$options` also says the value it starts with, which is no change.
        $options.dropFirst().map { _ in () }.eraseToAnyPublisher()
    }

    var brailleOptions: BrailleExportOptions? {
        get { options as? BrailleExportOptions }
        set {
            // Only a braille writer's own options type takes braille options.
            guard let typed = newValue as? Writer.Options else { return }
            options = typed
        }
    }
}

/// A writer's options view, drawn again as its options change.
private struct TextExportOptionsHost<Writer: TextExportWriter>: View {
    /// The options the view sets.
    @ObservedObject var state: TextExportOptionsState<Writer>

    var body: some View {
        state.writer.optionsView($state.options)
    }
}

// MARK: - Every Writer

/// The text writers the Convert to picker offers after Markdown, in the
/// picker's order. Adding a writer: write its file, and add one line here.
enum TextExportWriters {
    /// Every writer, in the picker's order.
    #if os(macOS)
    static let all: [any TextExportWriter] = [
        HTMLExportWriter(),
        RTFExportWriter(),
        DOCXExportWriter(),
        WordDocExportWriter(),
        ODTExportWriter(),
        EPUBExportWriter(),
        PDFExportWriter(),
        BRFExportWriter(),
        PEFExportWriter(),
    ]
    #else
    // The Word 97-2003 writer needs AppKit's .docFormat, so iOS never offers it.
    static let all: [any TextExportWriter] = [
        HTMLExportWriter(),
        RTFExportWriter(),
        DOCXExportWriter(),
        ODTExportWriter(),
        EPUBExportWriter(),
        PDFExportWriter(),
        BRFExportWriter(),
        PEFExportWriter(),
    ]
    #endif

    /// The picker's tag for Markdown, the book's text written by
    /// `MarkdownExportWriter` (the picker's default and the export without a
    /// conversion), which no writer's `id` in `all` may be.
    static let markdownID = "markdown"

    /// The writer whose `id` is `id`, if there is one.
    static func writer(id: String) -> (any TextExportWriter)? {
        all.first { $0.id == id }
    }

    /// The options of `writer`, as each dialog starts them, kept in a state
    /// of the writer's own options type.
    @MainActor
    static func optionsState(for writer: any TextExportWriter) -> any TextExportOptionsEditing {
        makeOptionsState(writer)
    }

    /// `optionsState(for:)` with the writer's type known, which Swift opens
    /// from the `any TextExportWriter` it is given.
    @MainActor
    private static func makeOptionsState<Writer: TextExportWriter>(_ writer: Writer) -> any TextExportOptionsEditing {
        TextExportOptionsState(writer)
    }
}

/// The writers of TextMouth/Export as the dialog shows them: none takes
/// options, so each shows nothing under the picker.
extension HTMLExportWriter: TextExportWriter {}
extension RTFExportWriter: TextExportWriter {}
extension DOCXExportWriter: TextExportWriter {}
extension ODTExportWriter: TextExportWriter {}
extension EPUBExportWriter: TextExportWriter {}
extension PDFExportWriter: TextExportWriter {}
extension MarkdownExportWriter: TextExportWriter {}

/// Choices specific to a transcript. Markdown without times remains part
/// of the original JSON and Markdown choice. Nothing here affects an
/// ordinary text book or the options for its writers.
enum TranscriptTextWriter: String, CaseIterable, TextExportWriter {
    case timedMarkdown = "transcript-md-times"
    case plain = "transcript-txt"
    case timedPlain = "transcript-txt-times"

    var id: String { rawValue }
    var fileExtension: String { self == .timedMarkdown ? "md" : "txt" }
    var name: String {
        switch self {
        case .plain: return BookFormat.txt.displayName
        case .timedMarkdown: return BookExportWording.timedMarkdown
        case .timedPlain: return BookExportWording.timedPlainText
        }
    }
    var hint: String {
        self == .plain ? BookExportWording.hint(for: .plainText) : BookExportWording.paragraphTimeHint
    }
    var walkOptions: ExportWalkOptions {
        var options = ExportWalkOptions.plain
        options.showsTranscriptTimes = self != .plain
        return options
    }

    /// Both writers receive the same text, with any requested times already
    /// in the runs. Keep the usual Markdown escaping and cancellation rules.
    func write(
        _ document: ExportDocument, options: NoTextExportOptions, to url: URL, cancellation: BookExportCancellation
    ) throws {
        if self == .timedMarkdown {
            return try MarkdownExportWriter().write(document, options: options, to: url, cancellation: cancellation)
        }
        try cancellation.checkCancelled()
        var text = ""
        for block in document.blocks {
            try cancellation.checkCancelled()
            let words = block.plainText
            guard !words.isEmpty else { continue }
            if !text.isEmpty { text += "\n\n" }
            text += words
        }
        if !text.isEmpty { text += "\n" }
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
    }
}
