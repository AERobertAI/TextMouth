import Foundation
import TextMouthBase

// MARK: - Figures

/// How archive messages write their figures: sizes as Finder writes them,
/// in decimal units ("64 MB"), and counts with digit grouping ("12,345").
/// VoiceOver reads both as numbers with their units.
package enum ArchiveFigures {
    /// `bytes` as a size, such as "2 GB".
    package static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// `value` as a count, such as "12,345".
    package static func count(_ value: Int) -> String {
        value.interfaceFormatted()
    }
}
