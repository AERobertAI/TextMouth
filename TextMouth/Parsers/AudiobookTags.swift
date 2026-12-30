import Foundation
import TextMouthBase

/// The series and the narrator that an audio file's tags name (FR110,
/// FR114), by one rule for every container and every reader of tags.
///
/// Few formats have a place for either, so audiobook programs share customs:
///
/// - Narrator: iTunes' `©nrt`, or a tag called `NARRATOR`. Without one, the
///   `PERFORMER` of Vorbis comments, "in an audio book … the actor who did
///   the reading" by their specification, and then the composer (ID3's
///   `TCOM`, iTunes' `©wrt`), where many programs put the narrator.
/// - Series: a tag called `SERIES`, with `SERIES-PART` for the number.
///   Without them, the movement's name and number (ID3's `MVNM` and `MVIN`,
///   iTunes' `©mvn` and `©mvi`), where the same programs put the series.
///
/// A piece of music has performers, a composer, and movements of its own, so
/// those count only where the file says that it is an audiobook.
package enum AudiobookTags {
    /// One text tag of a file: the name its format gives it, and its value.
    package typealias Tag = (name: String, value: String)

    /// Names used by both the tag reader and the MP3 transcript check.
    private static let narratorNames = ["narrator", "©nrt", "narratedby", "readby"]
    private static let numberNames = ["seriespart", "seriesindex", "seriesnumber"]

    /// Only these named text fields describe the book unconditionally.
    /// Other custom fields can affect how its audio plays.
    static func namesBookDetail(_ name: String) -> Bool {
        let name = plain(name)
        return name == "series" || narratorNames.contains(name) || numberNames.contains(name)
    }

    /// What `tags` name.
    /// - Parameters:
    ///   - tags: The file's text tags in its order; a name may come twice, as
    ///     for two narrators.
    ///   - author: Who the book is listed under: a performer or a composer of
    ///     that name is the author again, not a narrator.
    ///   - fileExtension: The file's extension, in any case: an .m4b is an
    ///     audiobook whatever its tags say.
    package static func details(of tags: [Tag], author: String, fileExtension: String = "") -> NamedDetails {
        let values = Dictionary(grouping: tags.compactMap { tag -> Tag? in
            let value = tag.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : (plain(tag.name), value)
        }, by: \.name).mapValues { $0.map(\.value) }
        /// The values of the first of `names` that the file has.
        func first(_ names: [String]) -> [String] { names.firstResult { values[$0] } ?? [] }

        var narrators = first(narratorNames)
        var series = values["series"]?.first, number = first(numberNames).first
        let isAudiobook = !narrators.isEmpty || series != nil || fileExtension.lowercased() == "m4b"
            || values["stik"]?.first == "2" || values["itunesmediatype"]?.first?.lowercased() == "audiobook"
            || first(["genre", "©gen"]).contains(where: isAudiobookGenre)

        if isAudiobook {
            if narrators.isEmpty {
                narrators = ["performer", "composer", "©wrt"].lazy
                    .map { (values[$0] ?? []).filter { $0.caseInsensitiveCompare(author) != .orderedSame } }
                    .first { !$0.isEmpty } ?? []
            }
            series = series ?? first(["movementname", "©mvn"]).first
            // "2/5" is the second of five, and 0 is a program's word for none.
            let movement = first(["movement", "©mvi"]).first?.split(separator: "/").first.map(String.init)
            number = number ?? (movement == "0" ? nil : movement)
        }
        return NamedDetails(series: series, number: number, narrators: narrators)
    }

    /// What `tags` name, where a reader keeps one value for each name. They
    /// are taken in the names' order, since a dictionary's own changes from
    /// launch to launch.
    package static func details(of tags: [String: String], author: String, fileExtension: String = "") -> NamedDetails {
        details(of: tags.sortedStably { $0.key < $1.key }.map { ($0.key, $0.value) }, author: author, fileExtension: fileExtension)
    }

    /// `details` as tags with names of their own, for a format that holds any
    /// name, such as ID3's TXXX: the names audiobook programs write, and
    /// `details(of:author:fileExtension:)` reads. A number of any form fits.
    package static func customTags(for details: NamedDetails) -> [Tag] {
        [("NARRATOR", details.narrator), ("SERIES", details.series), ("SERIES-PART", details.seriesNumber)] // l10n: no (the names of tags)
            .filter { !$0.1.isEmpty }
    }

    /// `name` as the lists above write it: in lowercase, without the blanks,
    /// hyphens, and underscores that programs put between its words.
    private static func plain(_ name: String) -> String {
        name.lowercased().filter { !" -_".contains($0) }
    }

    /// Words of the genres that say a file is an audiobook, in lowercase, in
    /// the languages most of them are sold in.
    private static let audiobookGenreWords = [
        "audiobook", "audio book", "spoken", "speech", "hörbuch", "hörspiel", "livre audio", "audiolivre", "audiolibro", // l10n: no (genres that files name)
        "luisterboek", "ljudbok", "lydbok", "lydbog", "äänikirja", "аудиокнига", "オーディオブック", "有声书", "有聲書", "오디오북", // l10n: no (genres that files name)
    ]

    /// Whether `genre` names an audiobook, in a word or by its number in
    /// ID3v1's list: 101 is speech, 183 an audiobook, and 184 audio theatre.
    private static func isAudiobookGenre(_ genre: String) -> Bool {
        let genre = genre.lowercased()
        return ["101", "183", "184"].contains(genre.trimmingCharacters(in: CharacterSet(charactersIn: "()")))
            || audiobookGenreWords.contains(where: genre.contains)
    }
}
