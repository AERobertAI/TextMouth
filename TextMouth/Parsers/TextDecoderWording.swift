import Foundation
import TextMouthBase

/// The words the text decoder says of an encoding (FMT16, encodingchoice):
/// the name a listener hears for one, and why a file chosen to be read in
/// one was not read. `TextFileDecoder` and its errors say them from here,
/// below the app (FR76); `TextEncodingWording`, with Book Settings'
/// other words of a book's encoding, keeps the names the app calls.
package enum TextDecoderWording {
    /// The name a listener hears for `encoding`: the catalog's for one of its
    /// own, "UTF-8", the Unicode encodings with their byte order in words
    /// ("UTF-16 (little-endian)"), and any other by its IANA name
    /// (`TextFileDecoder.name(of:)`), such as an encoding an HTML file
    /// declares that the catalog does not hold.
    package static func name(of encoding: String.Encoding) -> String {
        switch encoding {
        // Translators: Spoken encoding name in Speak Info and Book Settings.
        case .utf8: return InterfaceText.line("textEncoding.name.utf8", "UTF-8")
        // Translators: Spoken encoding name in Speak Info and Book Settings; byte order in words.
        case .utf16LittleEndian: return InterfaceText.line("textEncoding.name.utf16LittleEndian", "UTF-16 (little-endian)")
        // Translators: Spoken encoding name in Speak Info and Book Settings; byte order in words.
        case .utf16BigEndian: return InterfaceText.line("textEncoding.name.utf16BigEndian", "UTF-16 (big-endian)")
        // Translators: Spoken encoding name in Speak Info and Book Settings; byte order in words.
        case .utf32LittleEndian: return InterfaceText.line("textEncoding.name.utf32LittleEndian", "UTF-32 (little-endian)")
        // Translators: Spoken encoding name in Speak Info and Book Settings; byte order in words.
        case .utf32BigEndian: return InterfaceText.line("textEncoding.name.utf32BigEndian", "UTF-32 (big-endian)")
        default: return TextEncodingCatalog.entry(for: encoding)?.name ?? TextFileDecoder.name(of: encoding)
        }
    }

    /// Why a file chosen to be read in the encoding named `encoding` was not
    /// read: some of its bytes are not valid in it. `subject` names the file
    /// or the book, as the sentence begins: "“Ledger” can't be read as Shift
    /// JIS (Japanese): it holds bytes that are not valid in that encoding."
    /// The decoder's error (`TextEncodingError.invalidForChosenEncoding`) and
    /// Book Settings' refusal both say it from here.
    package static func notValid(in encoding: String, subject: String) -> String {
        // Translators: Decoder error and Book Settings refusal. %1$@: file or book, such as “Ledger”. %2$@: encoding, such as Shift JIS (Japanese).
        InterfaceText.line("textEncoding.notValid", "\(subject) can't be read as \(encoding): it holds bytes that are not valid in that encoding.")
    }

    /// Why a file chosen to be read in an encoding this TextMouth does not
    /// know, recorded as `identifier`, was not read: "The file “Ledger.txt”
    /// is set to be read as “x-cp1999”, a text encoding this version of
    /// TextMouth can't read. Choose another in Book Settings."
    package static func unknownChoice(_ identifier: String, subject: String) -> String {
        SentenceWording.joined([
            // Translators: First sentence of unknown-encoding error. %1$@: book, such as “Ledger”. %2$@: stored encoding identifier.
            InterfaceText.line("textEncoding.unknownChoice.version", "\(subject) is set to be read as “\(identifier)”, a text encoding this version of TextMouth can't read."),
            // Translators: Last sentence of unknown-encoding error. Book Settings is a sheet name.
            InterfaceText.line("textEncoding.unknownChoice.settings", "Choose another in Book Settings."),
        ])
    }
}
