import Foundation
import TextMouthBase

/// The words a rich text package's attachment is read as (DR17).
package enum RTFAttachmentWording {
    /// The line at the place of an attached file that is no picture, naming
    /// it: "Attached file: report.pdf."
    package static func named(_ name: String) -> String {
        // Translators: Line in book text for an unsupported attached file (such as a PDF). %@: file name.
        InterfaceText.line("rtfd.attachedFile", "Attached file: \(name).")
    }
}
