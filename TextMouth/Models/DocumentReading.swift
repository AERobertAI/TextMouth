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
    /// The number added to each slide heading. On as in every earlier reading.
    static let readsSlideNumbers = StoredPreference.flag("readsSlideNumbers", default: true)

    /// How far this device's library has followed the switches.
    static let progress: StoredPreference<ReadingProgress<MarginReading>> = .readingProgress(
        "documentReadingProgress", readingKey: "reading",
        read: { ($0 as? String).flatMap(MarginReading.init(rawValue:)) ?? .neither },
        write: { $0.rawValue }
    )

    /// What is read of a book of `format` added now, for its row
    /// (`Book.marginReading`): nil for the original reading of this format.
    static func marginReading(ofNew format: BookFormat, in store: UserDefaults) -> MarginReading? {
        let reading = MarginReading.chosen(in: store).intersection(format.margins)
        return reading == .neither ? nil : reading
    }
}

/// The library's documents follow the switches that apply to their format.
extension MarginReading: FollowedReading {
    static var switches: [StoredPreference<Bool>] {
        [DocumentPreferences.readsHeadersAndFooters, DocumentPreferences.readsComments, DocumentPreferences.readsSlideNumbers]
    }
    static var progress: StoredPreference<ReadingProgress<MarginReading>> { DocumentPreferences.progress }

    static func chosen(in preferences: UserDefaults) -> MarginReading {
        MarginReading(
            headersAndFooters: DocumentPreferences.readsHeadersAndFooters.read(from: preferences),
            comments: DocumentPreferences.readsComments.read(from: preferences),
            skipSlideNumbers: !DocumentPreferences.readsSlideNumbers.read(from: preferences)
        )
    }

    static func concerns(_ format: BookFormat) -> Bool { format.margins != .neither }

    func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        DocumentWording.outcome(changed: changed, kept: kept, waiting: waiting)
    }

    /// A document follows just the switches for what its format can read.
    static func present(in book: Book) -> MarginReading { book.marginReadingForReading() }

    /// Preserve a different choice synced from another device until the
    /// listener changes that particular switch here.
    func applyingChanges(since previous: MarginReading, to reading: MarginReading, of book: Book) -> MarginReading {
        MarginReading(
            headersAndFooters: previous.readsHeadersAndFooters == readsHeadersAndFooters ? reading.readsHeadersAndFooters : readsHeadersAndFooters,
            comments: previous.readsComments == readsComments ? reading.readsComments : readsComments,
            skipSlideNumbers: previous.skipsSlideNumbers == skipsSlideNumbers ? reading.skipsSlideNumbers : skipsSlideNumbers
        ).intersection(book.format.margins)
    }

    func record(in book: inout Book) { book.marginReading = intersection(book.format.margins) }

    func choice(for book: Book) -> TextRereadChoice { .marginReading(intersection(book.format.margins)) }
}

// MARK: - The Words

/// The words of the Documents settings, and of what changing them did.
enum DocumentWording {
    /// The title of the settings.
    static var settingsTitle: String {
        // Translators: Settings group title for Word, Pages, and presentation reading options.
        InterfaceText.line("documentSettings.title", "Documents")
    }

    /// The switch for headers and footers.
    static var readsHeadersAndFooters: String {
        // Translators: Settings switch label: read page/slide headers and footers aloud.
        InterfaceText.line("documentSettings.headersAndFooters", "Read headers and footers")
    }

    /// That switch's hint.
    static var readsHeadersAndFootersHint: String {
        // Translators: Hint of "Read headers and footers" switch. "Each one": a header or footer.
        InterfaceText.line("documentSettings.headersAndFootersHint", "Reads each one where it begins or changes, including dates and page numbers. When this changes, TextMouth reads your documents again and keeps your places.")
    }

    /// The switch for comments.
    static var readsComments: String {
        // Translators: Settings switch label: read document comments (remarks beside text) aloud.
        InterfaceText.line("documentSettings.comments", "Read comments")
    }

    /// That switch's hint.
    static var readsCommentsHint: String {
        // Translators: Hint of the switch "Read comments".
        InterfaceText.line("documentSettings.commentsHint", "Reads comments after the text, with the author's name when given. When this changes, TextMouth reads your documents again and keeps your places.")
    }

    /// The switch for the numbers in slide headings.
    static var readsSlideNumbers: String {
        // Translators: Settings switch label for presentations (read slide numbers).
        InterfaceText.line("documentSettings.slideNumbers", "Read slide numbers")
    }

    /// Page navigation stays available even with the numbers turned off.
    static var readsSlideNumbersHint: String {
        // Translators: Hint of "Read slide numbers" switch. "Places": reading position and bookmarks.
        InterfaceText.line("documentSettings.slideNumbersHint", "Adds the slide number to each heading. When this changes, TextMouth reads your presentations again and keeps your places.")
    }

    /// What a change of the switches did (`FollowedReading.outcome`).
    static func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        var sentences: [String] = []
        if changed > 0 {
            // Translators: Announced after toggling document reading switches (re-read documents). %lld: count.
            sentences.append(InterfaceText.line("documentSettings.readAgain", "TextMouth has read \(number: changed) documents again."))
        }
        if kept > 0 {
            // Translators: Announced after toggling document reading switches (unchanged documents). %lld: count.
            sentences.append(InterfaceText.line("documentSettings.kept", "\(number: kept) documents stay as they were, because you edited their text or they have a password."))
        }
        if waiting > 0 {
            // Translators: Announced after toggling document reading switches (deferred or cloud documents). %lld: count.
            sentences.append(InterfaceText.line("documentSettings.waiting", "\(number: waiting) documents couldn't be read now. The next time TextMouth opens, it will try again."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
