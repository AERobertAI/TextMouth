import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Preferences

/// What is read of a document besides its text: the headers and footers of
/// its pages or slides (DR16), and the comments on it (DR15).
enum DocumentPreferences {
    /// The switch for headers and footers. Off until the listener turns it
    /// on, in Settings or in config.json, which mirrors it under the same
    /// name. It decides how a document added from then on is read, and
    /// changing it has the library's read again
    /// (`LibraryViewModel.followDocumentSwitches`).
    static let readsHeadersAndFooters = StoredPreference.flag("readsHeadersAndFooters", default: false)
    /// The switch for comments, kept and followed the same way.
    static let readsComments = StoredPreference.flag("readsDocumentComments", default: false)

    /// How far this device's library has followed the two.
    static let progress: StoredPreference<ReadingProgress<MarginReading>> = .readingProgress(
        "documentReadingProgress", readingKey: "reading",
        read: { ($0 as? String).flatMap(MarginReading.init(rawValue:)) ?? .neither },
        write: { $0.rawValue }
    )

    /// What is read of a book of `format` added now, for its row
    /// (`Book.marginReading`): nil, as always, unless a switch in `store` is
    /// on for something the format has.
    static func marginReading(ofNew format: BookFormat, in store: UserDefaults) -> MarginReading? {
        let reading = MarginReading.chosen(in: store).intersection(format.margins)
        return reading == .neither ? nil : reading
    }
}

/// The library's documents follow the two switches.
extension MarginReading: FollowedReading {
    static var switches: [StoredPreference<Bool>] { [DocumentPreferences.readsHeadersAndFooters, DocumentPreferences.readsComments] }
    static var progress: StoredPreference<ReadingProgress<MarginReading>> { DocumentPreferences.progress }

    static func chosen(in preferences: UserDefaults) -> MarginReading {
        MarginReading(
            headersAndFooters: DocumentPreferences.readsHeadersAndFooters.read(from: preferences),
            comments: DocumentPreferences.readsComments.read(from: preferences)
        )
    }

    static func concerns(_ format: BookFormat) -> Bool { format.margins != .neither }

    func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        DocumentWording.outcome(changed: changed, kept: kept, waiting: waiting)
    }

    /// A book is read so when it has all of this that its format has: slides
    /// have no comments to read, whatever that switch says.
    func isReading(of book: Book) -> Bool { book.marginReadingForReading() == intersection(book.format.margins) }

    func record(in book: inout Book) { book.marginReading = intersection(book.format.margins) }

    func choice(for book: Book) -> TextRereadChoice { .marginReading(intersection(book.format.margins)) }
}

// MARK: - The Words

/// The words of the Documents settings, and of what changing them did.
enum DocumentWording {
    /// The title of the settings.
    static var settingsTitle: String {
        // Translators: Title of the group in Settings about what is read aloud from documents such as Word files, Pages files, and presentations.
        InterfaceText.line("documentSettings.title", "Documents")
    }

    /// The switch for headers and footers.
    static var readsHeadersAndFooters: String {
        // Translators: Label of the switch in Settings that has the headers and footers printed on a document's pages, or on a presentation's slides, read aloud with its text.
        InterfaceText.line("documentSettings.headersAndFooters", "Read headers and footers")
    }

    /// That switch's hint.
    static var readsHeadersAndFootersHint: String {
        // Translators: Hint of the switch "Read headers and footers". "Each one" is a header or a footer.
        InterfaceText.line("documentSettings.headersAndFootersHint", "Reads each one once, where it begins or changes. Changing the switch reads your documents again and keeps your places in them.")
    }

    /// The switch for comments.
    static var readsComments: String {
        // Translators: Label of the switch in Settings that has the comments people put on a document (remarks beside the text) read aloud.
        InterfaceText.line("documentSettings.comments", "Read comments")
    }

    /// That switch's hint.
    static var readsCommentsHint: String {
        // Translators: Hint of the switch "Read comments".
        InterfaceText.line("documentSettings.commentsHint", "Reads them after the text, each with the name of who wrote it. Changing the switch reads your documents again and keeps your places in them.")
    }

    /// What a change of the switches did (`FollowedReading.outcome`).
    static func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        var sentences: [String] = []
        if changed > 0 {
            // Translators: Said after the switch "Read headers and footers" or "Read comments" was turned on or off, and TextMouth has read the library's documents again. %lld is how many.
            sentences.append(InterfaceText.line("documentSettings.readAgain", "TextMouth has read \(number: changed) documents again."))
        }
        if kept > 0 {
            // Translators: Said after the switch "Read headers and footers" or "Read comments" changed: documents that are still read as before. %lld is how many.
            sentences.append(InterfaceText.line("documentSettings.kept", "\(number: kept) documents stay as they were, because you edited their text or they have a password."))
        }
        if waiting > 0 {
            // Translators: Said after the switch "Read headers and footers" or "Read comments" changed: documents that couldn't be read now, such as those only in the cloud. %lld is how many.
            sentences.append(InterfaceText.line("documentSettings.waiting", "\(number: waiting) documents couldn't be read now. TextMouth tries them again the next time it opens."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
