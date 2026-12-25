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
        // Translators: Name of the book information sheet's field for the series a book belongs to, such as the name of a set of novels; VoiceOver reads it as the field's label.
        InterfaceText.line("bookDetails.series", "Series")
    }

    /// The line for the book's number in its series.
    static var seriesNumberField: String {
        // Translators: Name of the book information sheet's field for a book's number in its series, such as 2 for the second book; VoiceOver reads it as the field's label.
        InterfaceText.line("bookDetails.seriesNumber", "Number in Series")
    }

    /// The line for who reads the book aloud.
    static var narratorField: String {
        // Translators: Name of the book information sheet's field for the person who reads an audiobook aloud; VoiceOver reads it as the field's label.
        InterfaceText.line("bookDetails.narrator", "Narrator")
    }

    // MARK: Spoken

    /// What a spoken summary says of a book in `series`, with its `number`
    /// there when it has one: "Series: Harbour Tales, number 2".
    static func seriesPart(_ series: String, number: String?) -> String {
        guard let number else {
            // Translators: Speak Full Info: the part of a book's summary that names the series it belongs to. %@ is the series' name.
            return InterfaceText.line("bookDetails.seriesPart", "Series: \(series)")
        }
        // Translators: Speak Full Info: the part of a book's summary that names the series it belongs to and its place there. %1$@ is the series' name, %2$@ the book's number in it, as written, such as 2 or 1.5.
        return InterfaceText.line("bookDetails.seriesPart.numbered", "Series: \(series), number \(number)")
    }

    /// Who reads a book aloud, as a summary and an audiobook's row say it:
    /// "Narrated by Ines Vale".
    static func narratedBy(_ narrator: String) -> String {
        // Translators: Names the person who reads an audiobook aloud, in the spoken summary of a book and in its row of the Library list, right after the author. %@ is the narrator's name.
        InterfaceText.line("bookDetails.narratedBy", "Narrated by \(narrator)")
    }

    /// The Library setting that adds the narrator to audiobooks' rows
    /// (FR121).
    static var showsNarratorTitle: String {
        // Translators: A switch in the Library settings. An audiobook's row in the Library list then also says who reads it aloud.
        InterfaceText.line("bookDetails.showsNarratorTitle", "Show the narrator of audiobooks")
    }

    /// What the switch does.
    static var showsNarratorHint: String {
        // Translators: The hint of the switch "Show the narrator of audiobooks" in the Library settings.
        InterfaceText.line("bookDetails.showsNarratorHint", "An audiobook's row in the Library names its narrator, right after the author.")
    }
}
