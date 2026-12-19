import SwiftUI
import UniformTypeIdentifiers

/// The file Export Rules… hands to the system's file exporter on the iPhone
/// (DR32): a pronunciation lexicon's XML, which the person saves where they
/// choose. A type of its own beside `InterfaceTextExportDocument`, since a
/// `FileDocument` names its content types on the type, not the value.
struct PhoneTextLexiconDocument: FileDocument {
    /// The type the exporter writes: a lexicon's own (.pls), or XML where
    /// the system knows no such extension.
    static var contentType: UTType { LexiconFileActions.fileTypes.first ?? .xml }

    /// The exporter reads nothing back: the document only writes.
    static var readableContentTypes: [UTType] { [contentType] }

    /// The lexicon's bytes.
    let data: Data

    init(data: Data) {
        self.data = data
    }

    /// A document read from a file: its bytes as they are.
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    /// The file the exporter writes: the bytes as they are.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
