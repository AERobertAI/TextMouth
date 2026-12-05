import Foundation

// MARK: - A Legacy Office File's Title and Author

/// The title and author of a legacy Excel workbook or PowerPoint
/// presentation: like a Word 97-2003 document, each keeps them in its
/// compound file's SummaryInformation stream ([MS-OLEPS]), which
/// `WordSummaryInformation` reads.
package enum LegacyOfficeNames {
    /// The name of the stream that holds a compound file's title and author.
    private static let summaryStream = "\u{05}SummaryInformation"

    /// The title and author the compound file `data` names, each empty when
    /// it names none or cannot be read.
    package static func names(in data: Data) -> (title: String, author: String) {
        let summary = (try? CompoundFile(data)).flatMap { try? $0.stream(named: summaryStream) }
        return WordSummaryInformation.names(in: summary)
    }
}
