import Foundation
import SwiftSoup
import TextMouthBase

/// Publication markup semantics shared by EPUB navigation discovery and
/// reading-text extraction, so both agree about which elements form a table of
/// contents and which elements never belong to the rendered reading flow.
///
/// The vocabulary follows EPUB 3.3 §7 (the navigation document, including §7.5
/// on the `hidden` attribute), the EPUB 3 Structural Semantics Vocabulary for
/// `epub:type`, and the DPUB-ARIA `role` values.
package enum PublicationSemantics {
    /// Sectioning elements that can hold a table of contents, a page list, or
    /// landmarks. Checking the tag first keeps attribute scans off the hot path,
    /// because reading-text conversion consults these rules for every element.
    private static let navigationContainerTags: Set<String> = ["nav", "section", "div", "article"]

    /// Whether `element` is a sectioning element that may carry navigation semantics.
    package static func isNavigationContainer(_ element: Element) -> Bool {
        navigationContainerTags.contains(element.tagName().lowercased())
    }

    /// Whether an `epub:type` attribute lists `token`. EPUB lets any prefix bind
    /// the OPS namespace, so this matches the attribute's local name (`*:type`)
    /// instead of assuming the conventional `epub:` prefix.
    ///
    /// `typeNames` are the attribute names of the element's document that end
    /// in ":type" (`typeAttributeNames(in:)`), when the document's markup was
    /// scanned for them: the element is then asked for each by name, which
    /// reads no other attribute and builds no list (the November 14, 2026
    /// speed-up, H6). Nil, as for an element of unknown markup, looks through
    /// all the element's attributes for one whose name ends in ":type".
    package static func hasEPUBType(_ token: String, _ element: Element) -> Bool {
        hasEPUBType(token, element, typeNames: nil)
    }

    /// `hasEPUBType(_:_:)` for an element whose document's names are known.
    package static func hasEPUBType(_ token: String, _ element: Element, typeNames: [String]?) -> Bool {
        if let typeNames {
            return typeNames.contains { containsToken(token, in: (try? element.attr($0)) ?? "") }
        }
        return (element.getAttributes()?.asList() ?? []).contains {
            $0.getKey().hasSuffix(":type") && containsToken(token, in: $0.getValue())
        }
    }

    /// Whether the ARIA `role` attribute lists `token`.
    package static func hasRole(_ token: String, _ element: Element) -> Bool {
        containsToken(token, in: (try? element.attr("role")) ?? "")
    }

    /// A table of contents: EPUB 3 `toc` or DPUB-ARIA `doc-toc` on a sectioning
    /// element. A landmarks link typed `toc` only points at a TOC, so inline
    /// elements never qualify.
    package static func isTableOfContents(_ element: Element) -> Bool {
        isNavigationContainer(element) && !isSupplementaryNavigation(element)
            && (hasEPUBType("toc", element) || hasRole("doc-toc", element))
    }

    /// A page list (PG05): the navigation container EPUB 3 types `page-list`
    /// (or DPUB-ARIA gives the `doc-pagelist` role), whose links name the
    /// places where the print book's pages begin.
    package static func isPageList(_ element: Element) -> Bool {
        isPageList(element, typeNames: nil)
    }

    /// `isPageList(_:)` for an element of a document whose `:type` attribute
    /// names are known (see `hasEPUBType(_:_:typeNames:)`).
    package static func isPageList(_ element: Element, typeNames: [String]?) -> Bool {
        isNavigationContainer(element)
            && (hasEPUBType("page-list", element, typeNames: typeNames) || hasRole("doc-pagelist", element))
    }

    /// A page break (PG05): any element EPUB 3 types `pagebreak` (or DPUB-ARIA
    /// gives the `doc-pagebreak` role) to mark where a print page begins. Its
    /// own text is usually the page's number.
    package static func isPageBreak(_ element: Element) -> Bool {
        isPageBreak(element, typeNames: nil)
    }

    /// `isPageBreak(_:)` for an element of a document whose `:type` attribute
    /// names are known (see `hasEPUBType(_:_:typeNames:)`).
    package static func isPageBreak(_ element: Element, typeNames: [String]?) -> Bool {
        hasEPUBType("pagebreak", element, typeNames: typeNames) || hasRole("doc-pagebreak", element)
    }

    /// A link to a note: one that EPUB 3 types `noteref` (or DPUB-ARIA gives the
    /// `doc-noteref` role), or a raised or bracketed number or sign that goes
    /// to a place in a page, as older books have it, or a raised letter, as the
    /// notes of tables have it. `isNoteLink` in Formatted Text's script finds
    /// more of them, by where they go.
    package static func isNoteLink(_ element: Element, typeNames: [String]?) -> Bool {
        guard element.tagName().lowercased() == "a" else { return false }
        if hasEPUBType("noteref", element, typeNames: typeNames) || hasRole("doc-noteref", element) { return true }
        guard (try? element.attr("href"))?.contains("#") == true else { return false }
        let words = ((try? element.text()) ?? "").trimmingCharacters(in: .whitespaces)
        let mark = words.trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
        let isRaised = element.parent()?.tagName().lowercased() == "sup" || (try? element.select("sup").isEmpty()) == false
        if isRaised && mark.count == 1 { return true }
        return !mark.isEmpty && mark.allSatisfy { $0.isNumber || "*†‡§".contains($0) } && (isRaised || mark != words)
    }

    /// Page lists and landmarks locate print pages and major regions of a book.
    /// They are navigation aids, never chapter headings or words to read aloud.
    /// `doc-landmarks` is not a registered DPUB-ARIA role; it is accepted
    /// defensively alongside the registered `doc-pagelist`.
    package static func isSupplementaryNavigation(_ element: Element) -> Bool {
        isSupplementaryNavigation(element, typeNames: nil)
    }

    /// `isSupplementaryNavigation(_:)` for an element of a document whose
    /// `:type` attribute names are known (see `hasEPUBType(_:_:typeNames:)`).
    package static func isSupplementaryNavigation(_ element: Element, typeNames: [String]?) -> Bool {
        guard isNavigationContainer(element) else { return false }
        return isPageList(element, typeNames: typeNames) || hasEPUBType("landmarks", element, typeNames: typeNames)
            || hasRole("doc-landmarks", element)
    }

    /// The HTML `hidden` attribute, with any value, removes an element from the
    /// rendered content flow. SwiftSoup matches attribute names case-insensitively.
    package static func isHidden(_ element: Element) -> Bool {
        element.hasAttr("hidden")
    }

    /// Subtrees that never contribute words or destinations, including to
    /// the word map of the book's own page in Formatted Text (FU146).
    /// Keep the base of a ruby annotation. Its pronunciation, optional
    /// parentheses and second line of notes would repeat the same word.
    package static let unreadTags: Set<String> = [
        "script", "style", "noscript", "template", "audio", "video", "rt", "rp", "rtc",
    ]

    /// Non-content elements, hidden elements, page lists and landmarks
    /// contribute no words, headings or navigation destinations.
    package static func isExcludedFromReadingFlow(_ element: Element) -> Bool {
        ReadingFlow.unknownSource.excludes(element)
    }

    // MARK: - One Document

    /// The reading-flow rules above, for the elements of one document, with
    /// the `hidden` check skipped wherever the document's markup cannot give
    /// an element that attribute (`mayCarryHiddenAttribute(_:)`). SwiftSoup
    /// answers the check by materializing all of an element's attributes,
    /// which once took nearly half of a typical EPUB's extraction, though
    /// few books hide anything (PERF19). Each answer is exactly the one the
    /// static rules give: the check is skipped only where it must be false.
    package struct ReadingFlow {
        /// Whether an element of the document may carry `hidden`.
        package let mayHideElements: Bool

        /// Whether an element of the document may be a page break (PG05):
        /// the markup spells "pagebreak", as both the `epub:type` and the
        /// `role` vocabulary do, so a document without the word needs no
        /// per-element page-break check.
        package let mayHoldPageBreaks: Bool

        /// Only documents with a possible line break and characters that
        /// join across it need a walk of the inline text. A numeric entity
        /// can spell either, so inspect those after the parser decodes them.
        let mayJoinLines: Bool

        /// The names of the attributes of the document that end in ":type"
        /// (`PublicationSemantics.typeAttributeNames(in:)`), which its
        /// elements are asked for by name; nil when they are not known.
        package let typeNames: [String]?

        /// The rules for a document parsed from the markup `source`.
        package init(source: String) {
            mayHideElements = PublicationSemantics.mayCarryHiddenAttribute(source)
            mayHoldPageBreaks = PublicationSemantics.mayCarryPageBreak(source)
            let hasEntities = source.containsUTF8Byte(38)
            let hasBreak = source.containsUTF8Byte(10) || source.containsUTF8Byte(13) || (hasEntities && source.contains("&NewLine;"))
            mayJoinLines = (hasBreak && Self.containsJoiningScalar(source))
                || (hasEntities && source.contains("&#"))
            typeNames = PublicationSemantics.typeAttributeNames(in: source)
        }

        /// Most chapters have line breaks. Only scalars at or above
        /// WordScript.lowestValue can join across one, so skip one- and
        /// two-byte scalars together with all continuation bytes. Ask the
        /// usual rule about every remaining scalar, even inside a grapheme.
        private static func containsJoiningScalar(_ source: String) -> Bool {
            guard WordScript.lowestValue >= 0x800 else {
                return source.unicodeScalars.contains(where: WordScript.joinsAcrossLines)
            }
            var storage = source
            storage.makeContiguousUTF8()
            let utf8 = storage.utf8
            let scalars = storage.unicodeScalars
            return storage.withUTF8 { bytes in
                var offset = 0
                while offset < bytes.count {
                    // A byte of 0xE0 or more always starts a three- or four-byte scalar.
                    if bytes[offset] >= 0xE0 {
                        let index = utf8.index(utf8.startIndex, offsetBy: offset)
                        if WordScript.joinsAcrossLines(scalars[index]) { return true }
                    }
                    offset += 1
                }
                return false
            }
        }

        /// The rules for elements whose markup is not known, which check
        /// every element.
        package static let unknownSource = ReadingFlow(mayHideElements: true, mayHoldPageBreaks: true, typeNames: nil)

        /// Rules that check `hidden` only when `mayHideElements`, page
        /// breaks only when `mayHoldPageBreaks`, and the types by name when
        /// `typeNames` are known.
        private init(mayHideElements: Bool, mayHoldPageBreaks: Bool, typeNames: [String]?) {
            self.mayHideElements = mayHideElements
            self.mayHoldPageBreaks = mayHoldPageBreaks
            self.mayJoinLines = true
            self.typeNames = typeNames
        }

        /// `PublicationSemantics.isHidden(_:)`, for an element of this document.
        package func isHidden(_ element: Element) -> Bool {
            mayHideElements && PublicationSemantics.isHidden(element)
        }

        /// `PublicationSemantics.isExcludedFromReadingFlow(_:)`, for an
        /// element of this document.
        package func excludes(_ element: Element) -> Bool {
            excludes(element, tag: element.tagName().lowercased())
        }

        /// Reuse the lowercase name the caller already looked up. Only a
        /// navigation container needs the checks for special lists.
        func excludes(_ element: Element, tag: String) -> Bool {
            if unreadTags.contains(tag) || isHidden(element) { return true }
            return navigationContainerTags.contains(tag)
                && PublicationSemantics.isSupplementaryNavigation(element, typeNames: typeNames)
        }

        /// Whether `element` is a film or a recording. Its words, which are
        /// for readers that can't play it, are not read, but the contents
        /// and the page list can name its place (FU146).
        func isMedia(_ element: Element, tag: String) -> Bool {
            (tag == "audio" || tag == "video") && !isHidden(element)
        }

        /// `PublicationSemantics.isPageBreak(_:)`, for an element of this document.
        package func isPageBreak(_ element: Element) -> Bool {
            PublicationSemantics.isPageBreak(element, typeNames: typeNames)
        }

        /// `PublicationSemantics.isNoteLink(_:typeNames:)`, for an element of this document.
        package func isNoteLink(_ element: Element) -> Bool {
            PublicationSemantics.isNoteLink(element, typeNames: typeNames)
        }
    }

    /// The names of the attributes that end in ":type" in markup written as
    /// `source`, lower case, or nil when the markup is not plain enough to
    /// say for certain (then every element is searched, as it always was).
    ///
    /// An attribute's name is spelled out in the markup: the tokenizer reads
    /// it as the characters up to white space, a slash, an equals sign, or
    /// the end of the tag, and folds only ASCII capitals to lower case. So
    /// every attribute whose name ends in ":type" has ":type" in `source`, in
    /// any mix of capitals, right after the rest of its name, and each such
    /// place is read back to the start of its name. A name is taken only when
    /// it is made of ASCII letters, numerals, and ". _ - :", follows white
    /// space, a quote, a slash, or the start, and is followed by white space,
    /// "=", ">", "/", or the end of the markup; ":type" inside a longer name
    /// ("epub:typed") is not a name ending in it. Any other place returns
    /// nil: prose with " :type", a name beyond ASCII, a tag named "x:type",
    /// the "abs:" prefix SwiftSoup reads as a request for an absolute address.
    /// No ":type" at all gives an empty list: no element has such an
    /// attribute, and none need be asked.
    package static func typeAttributeNames(in source: String) -> [String]? {
        var found: [String] = []
        // The source's bytes, in place when it is stored as UTF-8.
        var contiguous = source
        contiguous.makeContiguousUTF8()
        let plain: Bool? = contiguous.utf8.withContiguousStorageIfAvailable { bytes in
            var from = 0
            // Skip the runs between colons without walking a new slice for each one.
            while let colon = ByteSearch.firstIndex(of: UInt8(ascii: ":"), in: bytes, from: from) {
                from = colon + 1
                let end = colon + 5
                guard end <= bytes.count,
                      bytes[colon + 1] | 0x20 == UInt8(ascii: "t"), bytes[colon + 2] | 0x20 == UInt8(ascii: "y"),
                      bytes[colon + 3] | 0x20 == UInt8(ascii: "p"), bytes[colon + 4] | 0x20 == UInt8(ascii: "e") else { continue }
                // What follows decides whether the name ends here.
                if end < bytes.count {
                    // ":type" inside a longer name is not a name ending in it.
                    if isTypeNameByte(bytes[end]) { continue }
                    guard isTypeNameEnd(bytes[end]) else { return false }
                }
                // Read back to the start of the name.
                var start = colon
                while start > 0, isTypeNameByte(bytes[start - 1]) { start -= 1 }
                guard start < colon, start == 0 || isTypeNameStart(bytes[start - 1]) else { return false }
                let name = String(decoding: bytes[start..<end], as: UTF8.self).lowercased()
                guard !name.hasPrefix("abs:") else { return false }
                if !found.contains(name) { found.append(name) }
            }
            return true
        }
        return plain == true ? found : nil
    }

    /// Whether `byte` can be part of an attribute name `typeAttributeNames`
    /// takes: an ASCII letter or numeral, or one of ". _ - :".
    private static func isTypeNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-"), UInt8(ascii: ":"):
            return true
        default:
            return false
        }
    }

    /// Whether `byte`, just after a name, ends it: white space, "=", ">", or "/".
    private static func isTypeNameEnd(_ byte: UInt8) -> Bool {
        isMarkupSpace(byte) || byte == UInt8(ascii: "=") || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/")
    }

    /// Whether `byte`, just before a name, can begin an attribute: white space,
    /// a quote that closed the value before it, or a slash.
    private static func isTypeNameStart(_ byte: UInt8) -> Bool {
        isMarkupSpace(byte) || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") || byte == UInt8(ascii: "/")
    }

    /// Whether `byte` is a space, tab, line feed, form feed, or carriage return
    /// (the HTML tokenizer's white space; vertical tab is not among them, so
    /// it is not taken for white space here either).
    private static func isMarkupSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
    }

    /// Whether markup written as `source` can give any element the `hidden`
    /// attribute: whether it holds the letters "hidden", in any mix of
    /// capitals. An attribute's name is always spelled out in the markup:
    /// the HTML tokenizer decodes no character reference in a name and folds
    /// only ASCII capitals to lower case, and SwiftSoup compares names the
    /// same way, so markup without those letters holds no hidden element.
    package static func mayCarryHiddenAttribute(_ source: String) -> Bool {
        mayContain(source, word: "hidden")
    }

    /// Whether markup written as `source` can hold a page-break element
    /// (PG05): whether it holds the letters "pagebreak", in any mix of
    /// capitals. Both `epub:type="pagebreak"` and `role="doc-pagebreak"`
    /// spell the word out in a token compared without regard to case.
    package static func mayCarryPageBreak(_ source: String) -> Bool {
        mayContain(source, word: "pagebreak")
    }

    /// Whether `source` holds the lowercase ASCII letters `word`, in any mix
    /// of capitals. Most documents lack both words, so walk the bytes in
    /// place and check the rest of the word only where its first letter fits.
    private static func mayContain(_ source: String, word: StaticString) -> Bool {
        var text = source
        return text.withUTF8 { bytes in
            word.withUTF8Buffer { letters in
                guard let first = letters.first else { return true }
                let lastStart = bytes.count - letters.count
                var start = 0
                while start <= lastStart {
                    // Only an ASCII letter or its capital can become that
                    // lowercase letter by setting bit 5.
                    if bytes[start] | 0x20 == first {
                        var offset = 1
                        while offset < letters.count, bytes[start + offset] | 0x20 == letters[offset] {
                            offset += 1
                        }
                        if offset == letters.count { return true }
                    }
                    start += 1
                }
                return false
            }
        }
    }

    /// Match one whitespace-separated token without regard to case. Every
    /// caller passes a lowercase vocabulary term.
    private static func containsToken(_ token: String, in value: String) -> Bool {
        value.lowercased().split(whereSeparator: \.isWhitespace).contains { $0 == token }
    }
}
