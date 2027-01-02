import Foundation

/// The details of a book beside its title and author that any kind of file
/// may name (FR110, FR114, B390): the series it belongs to, its number
/// there, who reads it aloud, and the full list of authors when several
/// wrote it. Each format's reader fills in what its files say.
///
/// Where each format keeps them, by its specification or, where that has no
/// place for them, by the custom its programs share:
///
/// - EPUB 3: `belongs-to-collection`, refined by `collection-type` and
///   `group-position` (EPUB 3.3, D.3); a creator or contributor of the role
///   `nrt`, the MARC code for a narrator; and `media:narrator` (D.8.3).
/// - EPUB 2: `calibre:series` and `calibre:series_index`, a custom, and
///   `opf:role="nrt"` (OPF 2.0.1, 2.2.6).
/// - FictionBook: `sequence`, with its name and number.
/// - ComicInfo.xml: `Series` and `Number`.
/// - DAISY 2.02: `ncc:narrator`; DAISY 3: `dtb:narrator`. Neither has a
///   place for a series.
/// - Audio files: see `AudiobookTags`.
package struct NamedDetails: Codable, Equatable, Sendable {
    /// The name of the series, such as "Harbour Tales".
    package var series = ""
    /// The book's number in the series, as text: a file may say "2", "2.5",
    /// or "1-3".
    package var seriesNumber = ""
    /// Who reads the book aloud: one name, or several with a comma between.
    package var narrator = ""
    /// Keep the file's boundaries beside the line older apps know. A comma
    /// can be inside one person's name. Never infer a list by splitting it.
    package var narrators: [String]?
    /// Every author, including the first, in reading order. A single name
    /// already has the book's author field. Older files omit this key.
    package var authors: [String]?
    /// Ordered, separate entries. Older tags contain none of these keys.
    package var translators: [String]?
    package var editors: [String]?
    package var subjects: [String]?
    package var contributors: [Contributor]?
    /// Keep paragraph breaks in the description, unlike a person's name.
    package var bookDescription: String?

    /// Another credited person with the role the file gives them. A person
    /// can have more than one role, and a role can be missing.
    package struct Contributor: Codable, Hashable, Sendable {
        package let name: String
        package let role: String

        /// Both fields are single lines even when an XML file wrapped them.
        package init(_ name: String, role: String = "") {
            self.name = NamedDetails.oneLine(name)
            self.role = NamedDetails.oneLine(role)
        }

        /// Only a three-letter code can take a MARC relators scheme.
        package var isRelatorCode: Bool {
            role.utf8.count == 3 && role.utf8.allSatisfy { (97...122).contains($0) }
        }
    }

    /// File readers group the two principal roles. Keep all other credits
    /// in file order, including two people with the same name but different
    /// roles. The author and narrator have their own reading rules.
    package mutating func setContributors(_ entries: [Contributor]) {
        var seen = Set<Contributor>()
        let credits = entries.filter { !$0.name.isEmpty && seen.insert($0).inserted }
        translators = Self.list(credits.filter { $0.role == "trl" }.map(\.name))
        editors = Self.list(credits.filter { $0.role == "edt" }.map(\.name))
        let other = credits.filter { !["aut", "nrt", "trl", "edt"].contains($0.role) }
        contributors = other.isEmpty ? nil : other
    }

    /// The contributors that Book Settings and a new file name. calibre
    /// notes itself as the producer of every EPUB it makes, and with no role
    /// in its Kindle books: no one's credit, listed in Edit Details alone.
    package var creditedContributors: [Contributor] {
        (contributors ?? []).filter { !["", "bkp"].contains($0.role) || !$0.name.hasPrefix("calibre (") }
    }

    /// An absent list names nothing. Editors supply [] for a deliberate
    /// clear so that it can be told from a field never present in a file.
    package static func list(_ entries: [String]) -> [String]? {
        let names = names(entries)
        return names.isEmpty ? nil : names
    }

    /// A file's description as a listener reads it, nil for none. Kindle
    /// books and calibre's EPUBs keep theirs in HTML, whose tags would be
    /// shown and read out.
    static func description(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).nonBlank else { return nil }
        return FeedTextConverter.looksLikeHTML(text) ? FeedTextConverter.read(html: text)?.plainText : text
    }

    /// The details a file's reader found, each on one line and without the
    /// blanks around it. A number is kept only beside a series, since alone
    /// it says nothing. Without arguments, details that name nothing.
    /// - Parameters:
    ///   - series: The name of the series, if the file names one.
    ///   - number: The book's number in it.
    ///   - narrators: Everyone named as reading the book, in the file's order;
    ///     a name given twice counts once.
    ///   - authors: One entry per author. A comma can be part of a name.
    package init(series: String? = nil, number: String? = nil, narrators: [String] = [], authors: [String] = []) {
        self.series = Self.oneLine(series ?? "")
        if !self.series.isEmpty { seriesNumber = Self.shortNumber(Self.oneLine(number ?? "")) }
        setNarrators(narrators)
        setAuthors(authors)
    }

    /// Use the separate names only while they describe the current credit.
    /// An older editor can have replaced the line without changing the list.
    package var narratorNames: [String] {
        if let narrators, narrators.count > 1, narrators.joined(separator: ", ") == narrator { return narrators }
        return narrator.isEmpty ? [] : [narrator]
    }

    /// Keep a single source of names for the editor and the legacy line.
    package mutating func setNarrators(_ entries: [String]) {
        let names = Self.names(entries)
        narrator = names.joined(separator: ", ")
        narrators = names.count > 1 ? names : nil
    }

    /// Keep only a list of two or more. Return all usable names, even
    /// a single one, for formats that also publish a joined credit (B401).
    @discardableResult
    package mutating func setAuthors(_ entries: [String]) -> [String] {
        let writers = Self.names(entries).filter { !AuthorPlaceholder.isUnknownAuthor($0) }
        authors = writers.count > 1 ? writers : nil
        return writers
    }

    /// Keep the first occurrence of each name, even when a second credit
    /// breaks the name across lines or gives it different indentation.
    package static func names(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        return entries.map(oneLine).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Whether nothing is named.
    package var isEmpty: Bool { self == NamedDetails() }

    /// These details, with every one still empty taken from `other`: the
    /// series and its number together, since a number counts in its own
    /// series only.
    package func filling(from other: NamedDetails) -> NamedDetails {
        var filled = self
        if filled.series.isEmpty {
            filled.series = other.series
            filled.seriesNumber = other.seriesNumber
        }
        if filled.narrator.isEmpty {
            filled.narrator = other.narrator
            filled.narrators = other.narrators
        }
        if filled.authors == nil { filled.authors = other.authors }
        if filled.translators == nil { filled.translators = other.translators }
        if filled.editors == nil { filled.editors = other.editors }
        if filled.subjects == nil { filled.subjects = other.subjects }
        if filled.contributors == nil { filled.contributors = other.contributors }
        if filled.bookDescription == nil { filled.bookDescription = other.bookDescription }
        return filled
    }

    /// `written` without a decimal point that only zeros follow, as some
    /// programs write every number: "2.0" is "2", and "2.5" stays.
    static func shortNumber(_ written: String) -> String {
        let parts = written.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy({ $0 == "0" }) else { return written }
        return String(parts[0])
    }

    /// `number` as EPUB 3's `group-position` holds one (EPUB 3.3, D.3.7):
    /// whole numbers with points between them, such as "2", "1.5" and
    /// "1.2.3". A decimal comma is written as a point, as the Series sort
    /// reads it; nil for a number it can't hold, such as "IV" or "1-3".
    package static func groupPosition(_ number: String) -> String? {
        let pointed = number.wholeMatch(of: /([0-9]+),([0-9]+)/).map { "\($0.1).\($0.2)" } ?? number
        return pointed.wholeMatch(of: /[0-9]+(\.[0-9]+)*/) == nil ? nil : shortNumber(pointed)
    }

    /// `text` with every run of blanks and line breaks made one space, and
    /// none at its ends: a value in an XML file may be broken over lines.
    static func oneLine(_ text: String) -> String {
        text.whitespaceCollapsed
    }
}

/// The Dublin Core fields alongside the title and creators in a DAISY
/// package, a DTBook head, an NCC or a braille book. Only the metadata
/// reader holds these, and only until it makes the library's NamedDetails.
package struct DublinCoreDetails {
    package var publisher = ""
    package var date = ""
    package var language = ""
    package var isbn = ""
    var description = ""
    var subjects: [String] = []
    var credits: [NamedDetails.Contributor] = []

    /// A DAISY file may give a relator in words. Keep the spelling of
    /// every other role, including an empty one.
    static func credit(_ name: String, role: String) -> NamedDetails.Contributor {
        switch role.lowercased() {
        case "translator", "trl": return .init(name, role: "trl")
        case "editor", "edt": return .init(name, role: "edt")
        case "narrator", "nrt": return .init(name, role: "nrt")
        default: return .init(name, role: role)
        }
    }

    /// The first nonempty single value wins. Repeated fields are
    /// deduplicated once, after reading the whole head.
    mutating func record(_ key: String, _ text: String, role: String = "") {
        guard !text.isEmpty else { return }
        switch key.lowercased() {
        case "dc:publisher" where publisher.isEmpty: publisher = text
        case "dc:date" where date.isEmpty: date = text
        case "dc:language" where language.isEmpty: language = text
        case "dc:source" where isbn.isEmpty && text.lowercased().hasPrefix("urn:isbn:"):
            isbn = ISBN.displayValue(of: text) ?? ""
        case "dc:description" where description.isEmpty: description = text
        case "dc:subject": subjects.append(text)
        case "dc:contributor": credits.append(Self.credit(text, role: role))
        case "dtb:narrator": credits.append(.init(text, role: "nrt"))
        default: break
        }
    }

    /// Preserve the order of the book's own narrator fields before
    /// considering a narrator also named among the contributors.
    package func details(authors: [String], narrators: [String] = []) -> NamedDetails {
        let readers = credits.filter { $0.role == "nrt" }.map(\.name)
        var details = NamedDetails(narrators: narrators + readers, authors: authors)
        details.setContributors(credits)
        details.bookDescription = NamedDetails.description(description)
        details.subjects = NamedDetails.list(subjects)
        return details
    }
}

extension DAISYOPFResult {
    /// BARD braille books carry the same package as DAISY 3.
    var publication: DublinCoreDetails {
        DublinCoreDetails(publisher: publisher, date: date, language: language, description: description,
                          subjects: subjects, credits: credits)
    }
}

extension DAISYMetadata {
    /// Gather the same fields for text and narrated imports.
    package var details: NamedDetails {
        publication.details(authors: authors, narrators: narrators)
    }
}
