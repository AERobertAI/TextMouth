import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// One draft for the publication fields on all three sheets. The row
/// and package record keep their original keys, including nil for a
/// value that was never read.
struct BookPublication: Equatable, Codable, Sendable {
    var publisher = ""
    var publicationDate = ""
    var language = ""
    var isbn = ""

    /// Validate only a change. Some books name a language in words or
    /// have a misprinted ISBN. Preserve either when editing another field.
    func canSave(over previous: String?, isbn previousISBN: String? = nil) -> Bool {
        acceptsLanguage(over: previous) && acceptsISBN(over: previousISBN)
    }

    /// Check the two fields of another draft without re-reading the row.
    func canSave(over previous: BookPublication) -> Bool {
        canSave(over: previous.language, isbn: previous.isbn)
    }

    /// Give a reason beside each field that keeps Save unavailable.
    func acceptsLanguage(over previous: String?) -> Bool {
        language == previous || language.nonBlank == nil || Self.tag(language) != nil
    }

    /// Accept the same forms and check digits as Find Duplicate Books.
    func acceptsISBN(over previous: String?) -> Bool {
        isbn == previous || isbn.nonBlank == nil || ISBN.displayValue(of: isbn) != nil
    }

    /// Follow the same spelling and limits as the export writers.
    /// As on import, an undetermined language is an empty field.
    static func tag(_ language: String) -> String? {
        guard let tag = ExportBookDetails.languageTag(language) else { return nil }
        return tag.lowercased() == "und" ? "" : tag
    }
}

extension Book {
    /// What a simple sheet or an audiobook opens with.
    var publication: BookPublication {
        BookPublication(publisher: epubPublisher ?? "", publicationDate: epubPublicationDate ?? "",
                        language: epubLanguage ?? "", isbn: epubISBN ?? "")
    }
}

extension EPUBMetadata {
    /// An EPUB can also supply values read from the file at opening.
    var publication: BookPublication {
        get { BookPublication(publisher: publisher, publicationDate: publicationDate, language: language, isbn: isbn) }
        set {
            publisher = newValue.publisher
            publicationDate = newValue.publicationDate
            language = newValue.language
            isbn = newValue.isbn
        }
    }
}

/// The details a book of any kind may have beside its title and author
/// (`Book.MetadataField.details`: its series, its number there, and its
/// narrator; FR110, FR114), and which of them the person typed.
///
/// A detail has no value until something names it: the book's import, the
/// launch refresh of a book imported before TextMouth read it
/// (`LibraryViewModel.refreshOutdatedMetadata`), another device, or the
/// person. An empty value is a value: the person cleared the field, and no
/// file fills it in again.
///
/// What the person typed is noted here, beside the values, and not in
/// `Book.HandEdits`. Every TextMouth since 0.5.0 writes back an object it
/// doesn't know exactly as it read it (V04), so one that shares the library
/// keeps the values and the notes together. TextMouth 0.6.9 and earlier
/// leave a field they don't know out of `HandEdits`, and a value typed by
/// hand would then look like one read from the file.
///
/// Kept in the row and the record, and left out of both while it holds
/// nothing. A later TextMouth may add details: this one keeps them too.
struct BookDetails: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// All the names in file order for a multi-author book (B390). The
    /// first stays in the old author field too, for sorting and older apps.
    var authors: [String]?
    /// Multiple readers beside the comma-joined credit older versions use.
    /// An empty array records the removal of a former list, as for authors.
    var narrators: [String]?
    /// The values, by field; a field nothing has named is absent.
    private var values: Book.MetadataValues = [:]
    /// The names of the fields the person typed, a later TextMouth's
    /// included.
    private var typed: Set<String> = []
    /// The keys of the stored details that this TextMouth does not know
    /// (V04), written back as they were.
    var unknownKeys = UnknownKeys()

    /// Details that hold nothing.
    init() {}

    /// The details a book's file names; one it leaves empty has no value.
    init(_ named: NamedDetails) {
        values = named.values
        authors = named.authors
        narrators = named.narrators
    }

    /// These details as a row and a record keep them: nil, which writes
    /// nothing, while they hold nothing.
    var stored: BookDetails? {
        authors == nil && narrators == nil && values.isEmpty && typed.isEmpty && unknownKeys.isEmpty ? nil : self
    }

    /// The value of `field`, or nil when nothing has named it.
    subscript(field: Book.MetadataField) -> String? {
        get { values[field] }
        set {
            values[field] = newValue
            // A legacy edit can replace the whole credit with a single name.
            if field == .narrator, let narrators, narrators.joined(separator: ", ") != newValue {
                self.narrators = []
            }
        }
    }

    // MARK: - Typed by Hand

    /// The details the person typed, of those this TextMouth knows.
    var editedByHand: Set<Book.MetadataField> {
        Set(Book.MetadataField.details.filter { typed.contains($0.rawValue) })
    }

    /// Notes that the person typed `fields`. Nothing removes a note, so a
    /// field typed back to its earlier value stays the person's own.
    mutating func markEditedByHand(_ fields: Set<Book.MetadataField>) {
        typed.formUnion(fields.map(\.rawValue))
    }

    // MARK: - Beside Other Details

    /// These details, with each one that has no value here taken from
    /// `other` with its note: so a row that lost its details never erases
    /// its record's. A number counts in its own series only, so one is not
    /// taken from beside another series.
    func filled(from other: BookDetails?) -> BookDetails {
        guard let other else { return self }
        guard stored != nil else { return other }
        var filled = self
        if filled.authors == nil { filled.authors = other.authors }
        // A recorded single-line edit never borrows a file's boundaries.
        if filled.narrators == nil, !editedByHand.contains(.narrator),
           self[.narrator] == nil || self[.narrator] == other[.narrator] {
            filled.narrators = other.narrators
        }
        for (field, value) in other.values where self[field] == nil {
            if field == .seriesNumber, let series = self[.series], series != other[.series] { continue }
            filled[field] = value
            if other.typed.contains(field.rawValue) { filled.markEditedByHand([field]) }
        }
        return filled
    }

    /// What an editor shows: these details, and for each one that has no
    /// value here what the book's file names, `named`; empty where neither
    /// has one.
    func over(_ named: NamedDetails) -> NamedDetails {
        let all = filled(from: BookDetails(named))
        var shown = NamedDetails()
        shown.authors = all.authors
        shown.series = all[.series] ?? ""
        shown.seriesNumber = all[.seriesNumber] ?? ""
        shown.narrator = all[.narrator] ?? ""
        if let names = all.narrators, names.count > 1, names.joined(separator: ", ") == shown.narrator {
            shown.narrators = names
        }
        // A name or subject is one line by construction. The details
        // dictionary can therefore carry each list as a single text field
        // through older devices without guessing about commas in a name.
        shown.translators = all.lines(.translators)
        shown.editors = all.lines(.editors)
        shown.subjects = all.lines(.subjects)
        shown.contributors = all.lines(.contributors)?.map(NamedDetails.Contributor.init(creditLine:))
        shown.bookDescription = all[.bookDescription]
        return shown
    }

    /// Nil for a field that was never read, [] after a deliberate clear.
    private func lines(_ field: Book.MetadataField) -> [String]? {
        self[field]?.split(separator: "\n").map(String.init)
    }

    // MARK: - Coding

    /// The lists stored beside the individual text fields.
    private static let authorsKey = AnyCodingKey("authors")
    private static let narratorsKey = AnyCodingKey("narrators")
    private static let typedKey = AnyCodingKey("editedByHand")
    /// The names of the stored details that this version knows.
    private static let knownKeyNames = Set(Book.MetadataField.details.map(\.rawValue) + [
        typedKey.stringValue, authorsKey.stringValue, narratorsKey.stringValue,
    ])
    /// What stored details hold, for the scan that says whether a file can
    /// hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(names: knownKeyNames)

    /// Reads stored details, and keeps every key this version does not know
    /// (V04). A value that is not text throws, and the row then keeps the
    /// whole object as it was (`Book.unreadableFields`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        authors = try container.decodeIfPresent([String].self, forKey: Self.authorsKey)
        narrators = try container.decodeIfPresent([String].self, forKey: Self.narratorsKey)
        for field in Book.MetadataField.details {
            values[field] = try container.decodeIfPresent(String.self, forKey: AnyCodingKey(field.rawValue))
        }
        typed = Set(try container.decodeIfPresent([String].self, forKey: Self.typedKey) ?? [])
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the details after the keys this version does not know (V04),
    /// the fields the person typed in one order, so equal details are the
    /// same bytes.
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encodeIfPresent(authors, forKey: Self.authorsKey)
        try container.encodeIfPresent(narrators, forKey: Self.narratorsKey)
        for field in Book.MetadataField.details {
            try container.encodeIfPresent(values[field], forKey: AnyCodingKey(field.rawValue))
        }
        if !typed.isEmpty { try container.encode(typed.sorted(), forKey: Self.typedKey) }
    }
}

// MARK: - What a File Names

extension NamedDetails.Contributor {
    /// A contributor is one row of two single-line fields. Both have
    /// their whitespace collapsed on input, so a tab unambiguously
    /// separates them, even for a name or role containing punctuation.
    var creditLine: String { role.isEmpty ? name : "\(name)\t\(role)" }

    /// Read a row, including a credit for which no role was supplied.
    init(creditLine: String) {
        let parts = creditLine.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(String(parts.first ?? ""), role: String(parts.dropFirst().first ?? ""))
    }
}

extension NamedDetails {
    /// The details named here, by field; one left empty is absent.
    var values: Book.MetadataValues {
        Book.MetadataField.values(in: self).keepingEntries { !$0.value.isEmpty }
    }
}

// MARK: - What a Library Row Shows of Them

/// What the Library's rows show of the details.
enum LibraryRowPreferences {
    /// Whether an audiobook's row shows and says who narrates it (FR121),
    /// the Library setting, off until turned on.
    static let showsNarrator = StoredPreference.flag("showsNarratorInLibraryRows", default: false)
}

// MARK: - What a Row Says of Them

extension Book {
    /// The editor and older devices can change the first name separately.
    /// Use the current spelling and keep the other names intact. A cleared
    /// author must never reveal a list from a previous reading of the file.
    var authorNames: [String] {
        Self.authorNames(first: author, listed: details.authors)
    }

    /// Resolve the same names from a library row or the file's metadata.
    static func authorNames(first author: String, listed: [String]?) -> [String] {
        guard !Self.isUnknownAuthor(author) else { return [] }
        guard let names = listed, names.count > 1 else { return [author] }
        return [author] + names.dropFirst().filter { $0 != author }
    }

    /// `names` without the ones that the line `author` holds already, for sync: TextMouth 0.6.21 has one field for every author,
    /// and who types "Jo Duval, Nadia Sato" there finds Nadia Sato once on a newer device. A single word stays, as it can be a
    /// part of one name ("Smith, John").
    static func furtherAuthors(_ names: [String], beside author: String) -> [String] {
        names.filter { !$0.contains(" ") || !", \(author), ".contains(", \($0), ") }
    }

    /// Use the same localized list for speech, braille and the screen.
    /// Preserve the placeholder until the caller chooses to show or omit it.
    static func authorCredit(first: String, listed: [String]?, full: Bool) -> String {
        guard let listed, listed.count > 1 else { return first }
        let names = authorNames(first: first, listed: listed)
        guard names.count > 1 else { return first }
        return full ? CountWording.list(names) : CountWording.firstNames(names, atMost: 2)
    }

    /// At most two names and the count of the remaining authors (B390).
    var briefAuthor: String {
        Self.authorCredit(first: author, listed: details.authors, full: false)
    }

    /// A search includes every name, even one the row omits. Keep the old
    /// single-author search, including its placeholder for a missing name.
    func matchesAuthor(_ matches: (String) -> Bool) -> Bool {
        if matches(author) { return true }
        guard let names = details.authors, !Self.isUnknownAuthor(author) else { return false }
        return names.dropFirst().contains(where: matches)
    }

    /// The narrator an audiobook's Library row shows and says while rows
    /// show narrators (`shown`, FR121); nil for any other book, for one
    /// that names none, and while they don't, when nothing is looked up.
    func rowNarrator(shown: Bool) -> String? {
        guard shown, format == .audio else { return nil }
        if let names = details.narrators, names.count > 2, names.joined(separator: ", ") == details[.narrator] {
            return CountWording.firstNames(names, atMost: 2)
        }
        return details[.narrator]?.nonBlank
    }

    /// Whether the row holds details that this TextMouth cannot read, as a
    /// later one's may be. They stay as they are until the person changes
    /// one: neither a file read again nor a sync writes over them.
    var hasUnreadableDetails: Bool {
        unreadableFields["details"] != nil
    }

    /// The details the row keeps, as an editor shows and changes them; one
    /// it has no value for is empty.
    var namedDetails: NamedDetails {
        details.over(NamedDetails())
    }

    /// Every metadata field of this book the person typed: those its record
    /// of hand edits names (`handEdits`), and those its details note.
    var fieldsEditedByHand: Set<MetadataField> {
        details.editedByHand.union(handEdits?.fields ?? [])
    }
}
