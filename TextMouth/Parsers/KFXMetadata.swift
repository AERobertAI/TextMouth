import Foundation

/// What a KFX book says about itself: its title, author, and language, and
/// the marks that tell a book with no flowing text (KFX-FORMAT-NOTES-2026-11-05.md,
/// parts 6.1 and 10). The marks are read to refuse, never to guess.
package struct KFXMetadata {

    /// The named entries of the book's metadata, by category and key. A key
    /// can repeat (a book with two authors), so each holds a list.
    private var entries: [String: [String: [IonValue]]] = [:]
    /// The flat metadata fragment of older books.
    private var flat: IonStruct?
    /// Whether the document data marks comic panel mode.
    private var hasComicPanels = false
    /// The names of the features the book's content features fragment lists.
    private var featureNames: [String] = []

    // MARK: Category and key names

    private static let titleCategory = "kindle_title_metadata"
    private static let capabilityCategory = "kindle_capability_metadata"
    private static let auditCategory = "kindle_audit_metadata"
    /// The tool whose books spell every creator "Last, First" (Kindle
    /// Previewer flips each name it reads), which is flipped back.
    private static let flippingCreator = "KindlePreviewer"
    /// The capability whose presence, whatever its value, marks a comic (0)
    /// or a children's book (1).
    private static let popupProgression = "continuous_popup_progression"
    /// The keys of the capability category whose presence, with a value that
    /// is not 0 or false, means the book is not flowing text.
    private static let noFlowingTextCapabilities = [
        "yj_fixed_layout", "yj_textbook", "yj_publisher_panels", "yj_facing_page",
        "yj_double_page_spread", "yj_has_text_popups",
        "is_dictionary", "dictionary_lookup",
    ]
    /// The content type of a magazine.
    private static let magazineContentType = "MAGZ"
    /// The key of a periodical's generation.
    private static let periodicalKey = "periodicals_generation_V2"

    // MARK: Reading

    /// The metadata of the book whose fragments are `fragments`.
    package init(_ fragments: KFXFragments) {
        let categories = fragments.singleton(KFXSymbol.bookMetadata)?.structValue?[KFXSymbol.metadataCategories]?.listValue ?? []
        for category in categories {
            guard let members = category.structValue, let name = members[KFXSymbol.categoryName]?.stringValue else { continue }
            for entry in members[KFXSymbol.categoryEntries]?.listValue ?? [] {
                guard let pair = entry.structValue, let key = pair[KFXSymbol.entryKey]?.stringValue,
                      let value = pair[KFXSymbol.entryValue] else { continue }
                entries[name, default: [:]][key, default: []].append(value)
            }
        }
        flat = fragments.singleton(KFXSymbol.flatMetadata)?.structValue
        hasComicPanels = fragments.singleton(KFXSymbol.documentData)?.structValue?[KFXSymbol.comicPanels] != nil
        // The content features fragment lists each feature the book uses.
        for feature in fragments.singleton(KFXSymbol.contentFeatures)?.structValue?[KFXSymbol.featureList]?.listValue ?? [] {
            if let name = feature.structValue?[KFXSymbol.entryKey]?.stringValue { featureNames.append(name) }
        }
    }

    /// Keep a repeated key as separate values, including names with commas.
    private func texts(_ key: String) -> [String] {
        entries[Self.titleCategory]?[key]?.compactMap(\.stringValue) ?? []
    }

    /// The text of the first entry called `key` in the title category.
    private func text(_ key: String) -> String? {
        texts(key).first
    }

    /// The title, authors, and language, as the Kindle reader reports them.
    /// The authors are as the book spells them, joined with commas.
    package var metadata: MOBIBook.Metadata {
        var authors = texts("author")
        if entries[Self.auditCategory]?["file_creator"]?.compactMap(\.stringValue).first == Self.flippingCreator {
            authors = authors.map(Self.unflipped)
        }
        var details = NamedDetails()
        let names = details.setAuthors(authors)
        let author = names.isEmpty ? (flat?[KFXSymbol.flatAuthor]?.stringValue ?? "") : names.joined(separator: ", ")
        details.bookDescription = text("description")?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        details.subjects = NamedDetails.list(texts("subject"))
        // Keep only roles named by the book. A generic contributor need
        // not have translated, edited or narrated anything.
        details.setContributors(texts("contributor").map { .init($0) })
        details.translators = NamedDetails.list(texts("translator"))
        details.editors = NamedDetails.list(texts("editor"))
        return MOBIBook.Metadata(
            title: (text("title") ?? flat?[KFXSymbol.flatTitle]?.stringValue ?? "").whitespaceCollapsed,
            author: author.whitespaceCollapsed,
            language: (text("language") ?? flat?[KFXSymbol.flatLanguage]?.stringValue ?? "").whitespaceCollapsed.nonEmpty,
            details: details, publisher: text("publisher"), publicationDate: text("issue_date"), isbn: text("isbn")
        )
    }

    /// A name written "Last, First" as "First Last": only a name with exactly
    /// one comma and a word on each side is changed. (A name such as
    /// "Vega, Tomas de la Jr." still reads wrongly.)
    private static func unflipped(_ name: String) -> String {
        let parts = name.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return name }
        return parts[1] + " " + parts[0]
    }

    // MARK: Books to refuse

    /// Whether the marks say the book has no flowing text to read: a fixed
    /// layout, a print replica, a comic, a magazine, a children's book with
    /// panels, a dictionary, or a notebook.
    /// - Parameter fragments: The book's fragments, for the notebook mark.
    package func hasNoFlowingText(in fragments: KFXFragments) -> Bool {
        if fragments.holdsNotebookFields || hasComicPanels { return true }
        for key in Self.noFlowingTextCapabilities {
            if let values = entries[Self.capabilityCategory]?[key], values.contains(where: Self.isSet) { return true }
            // A feature the book lists by the name of such a capability counts too.
            if featureNames.contains(key) { return true }
        }
        if entries[Self.capabilityCategory]?[Self.popupProgression] != nil || featureNames.contains(Self.popupProgression) { return true }
        if text("cde_content_type") == Self.magazineContentType { return true }
        return entries.values.contains { $0[Self.periodicalKey] != nil }
    }

    /// Whether a capability's value is set: anything but 0, false, an empty
    /// string, or the strings "0" and "false".
    private static func isSet(_ value: IonValue) -> Bool {
        switch value.unannotated {
        case .int(let number): return number != 0
        case .bool(let flag): return flag
        case .string(let text): return !["", "0", "false"].contains(text.lowercased())
        case .null: return false
        default: return true
        }
    }
}

private extension String {
    /// The string, or nil when it is empty.
    var nonEmpty: String? { isEmpty ? nil : self }
}
