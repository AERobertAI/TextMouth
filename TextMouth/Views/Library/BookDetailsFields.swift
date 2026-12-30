import SwiftUI
import TextMouthBase
import TextMouthParsers

/// The lines of the details a book of any kind may have, for every sheet
/// that edits a book's information in either app: Series, Number in Series,
/// and Narrator (FR110, FR114). One part, so that all sheets offer the same
/// lines in the same order and the lines can move together, as to Book
/// Settings (FR112).
///
/// A sheet gives the text field it draws its other lines with. The sheet's
/// save compares what was typed with what the sheet opened with
/// (`Book.MetadataEdit`), as it does for the title and the author.
struct BookDetailsFields<Line: View>: View {
    /// The details as typed.
    @Binding private var details: NamedDetails
    /// Whether the Narrator line is there.
    let showsNarrator: Bool
    /// One line: its name, which VoiceOver reads as its label too, the field
    /// it is, for "edited by hand", and its text.
    private let line: (_ name: String, _ field: Book.MetadataField, _ text: Binding<String>) -> Line

    /// The lines of `details`. Every audiobook has a Narrator line. A book of
    /// text has one only when its file names a narrator or the person typed
    /// one (or cleared it), so that VoiceOver passes no line that a text book
    /// has no use for.
    /// - Parameters:
    ///   - details: The details as typed.
    ///   - opened: The values the sheet opened with, which decide on the
    ///     Narrator line, so that no line goes away while someone types.
    ///   - isAudiobook: Whether the book is a recording.
    ///   - editedByHand: The fields of the book the person typed before.
    ///   - line: Draws one line as the sheet draws its others.
    init(
        _ details: Binding<NamedDetails>,
        openedWith opened: Book.MetadataValues,
        isAudiobook: Bool,
        editedByHand: Set<Book.MetadataField>,
        @ViewBuilder line: @escaping (_ name: String, _ field: Book.MetadataField, _ text: Binding<String>) -> Line
    ) {
        _details = details
        showsNarrator = isAudiobook || opened[.narrator]?.isEmpty == false || editedByHand.contains(.narrator)
        self.line = line
    }

    var body: some View {
        line(BookDetailsWording.seriesField, .series, $details.series)
        line(BookDetailsWording.seriesNumberField, .seriesNumber, $details.seriesNumber)
        if showsNarrator {
            line(BookDetailsWording.narratorField, .narrator, $details.narrator)
        }
    }
}

/// The names of the lines, which VoiceOver reads as their labels.
enum BookDetailsWording {
    /// The line for the name of the book's series.
    static var seriesField: String {
        // Translators: Edit Details field label for book series (spoken by VoiceOver).
        InterfaceText.line("bookDetails.series", "Series")
    }

    /// The line for the book's number in its series.
    static var seriesNumberField: String {
        // Translators: Edit Details field label for book's number in series (such as 2).
        InterfaceText.line("bookDetails.seriesNumber", "Number in Series")
    }

    /// The line for who reads the book aloud.
    static var narratorField: String {
        // Translators: Edit Details field label for audiobook narrator (spoken by VoiceOver).
        InterfaceText.line("bookDetails.narrator", "Narrator")
    }

    // MARK: Spoken

    /// What a spoken summary says of a book in `series`, with its `number`
    /// there when it has one: "Series: Harbour Tales, number 2".
    static func seriesPart(_ series: String, number: String?) -> String {
        guard let number else {
            // Translators: Speak Full Info summary part. %@: series name.
            return InterfaceText.line("bookDetails.seriesPart", "Series: \(series)")
        }
        // Translators: Speak Full Info summary part. %1$@: series name. %2$@: series number ("2", "1.5").
        return InterfaceText.line("bookDetails.seriesPart.numbered", "Series: \(series), number \(number)")
    }

    /// Who reads a book aloud, as a summary and an audiobook's row say it:
    /// "Narrated by Ines Vale".
    static func narratedBy(_ narrator: String) -> String {
        // Translators: Audiobook narrator in summary and Library row. %@: narrator name.
        InterfaceText.line("bookDetails.narratedBy", "Narrated by \(narrator)")
    }

    /// The Library setting that adds the narrator to audiobooks' rows
    /// (FR121).
    static var showsNarratorTitle: String {
        // Translators: Library settings switch: show audiobook narrator in Library list.
        InterfaceText.line("bookDetails.showsNarratorTitle", "Show the narrator of audiobooks")
    }

    /// What the switch does.
    static var showsNarratorHint: String {
        // Translators: Hint of "Show the narrator of audiobooks" switch in Library settings.
        InterfaceText.line("bookDetails.showsNarratorHint", "An audiobook's row in the Library names its narrator, right after the author.")
    }
}
