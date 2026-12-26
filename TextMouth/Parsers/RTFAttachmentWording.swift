import Foundation
import TextMouthBase

/// The words a rich text package's attachment is read as (DR17).
package enum RTFAttachmentWording {
    /// The line at the place of an attached file that is no picture, naming
    /// it: "Attached file: report.pdf."
    package static func named(_ name: String) -> String {
        // Translators: A line in a book's text where its document has a file attached that TextMouth does not read, such as a PDF. %@ is the file's name.
        InterfaceText.line("rtfd.attachedFile", "Attached file: \(name).")
    }
}
