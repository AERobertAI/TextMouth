import Foundation

// MARK: - The Margins of a Pages Document

/// Finds the headers and footers of a Pages document's sections (DR16) and
/// the comments on its texts (DR15) for `IWorkContentReader`, when they are
/// asked for (`MarginReading.current`).
///
/// The objects and fields are those of research/IWORK-READING-2026-11-28.md,
/// "Headers, footers, and comments".
struct IWorkMargins {
    /// The document's texts.
    private let texts: IWorkTexts
    /// What is read of the margins.
    private let reading = MarginReading.current

    /// Which headers and footers are read where.
    private var tracker = MarginTracker()
    /// The sections of the body that have not begun, by where they do.
    private var sections: ArraySlice<(index: Int, object: UInt64?)> = []
    /// Whether a section has begun: the first has none before it.
    private var hasBegun = false
    /// Many consecutive sections can explicitly name the same masters.
    /// Keep one set so those sections share their parsed paragraphs.
    private var lastMasters: [UInt64] = []
    private var lastMargins: [MarginText] = []
    /// The comments met so far, in the order of the words they are on.
    private var comments: [UInt64] = []

    init(texts: IWorkTexts) {
        self.texts = texts
    }

    // MARK: Headers and Footers

    /// The body text `storage` begins: its sections are in its field 17.
    mutating func begin(body storage: IWorkMessage) {
        if reading.readsHeadersAndFooters { sections = texts.attributeEntries(17, of: storage)[...] }
    }

    /// The lines of the headers and footers that are read before `paragraph`
    /// of the body: those of the section it begins, or begins the words of.
    mutating func lines(before paragraph: IWorkTexts.Paragraph) -> [String] {
        guard reading.readsHeadersAndFooters else { return [] }
        while let next = sections.first, next.index <= paragraph.start {
            sections.removeFirst()
            guard let section = texts.store.message(next.object, of: IWorkType.section) else { continue }
            // `inherit_previous_header_footer` (17) is set in the first
            // section too, which has its own.
            if !section.flag(17) || !hasBegun { beginSection(section) }
            hasBegun = true
        }
        let hasWords = paragraph.text.unicodeScalars.contains(where: PageBreakMarkup.isCounted)
        return hasWords || !paragraph.attachments.isEmpty ? tracker.take(page: nil) : []
    }

    /// The headers and footers on the pages of `section`
    /// (`TP.SectionArchive`): those of its odd pages (25), which are every
    /// page's unless the even ones (24) are different (19), after those of a
    /// first page (23) that is different (18) and doesn't hide them (28).
    private mutating func beginSection(_ section: IWorkMessage) {
        let shown = [
            section.flag(18) && !section.flag(28) ? section.reference(23) : nil,
            section.reference(25),
            section.flag(19) ? section.reference(24) : nil
        ].compactMap { $0 }
        if shown != lastMasters {
            lastMasters = shown
            lastMargins = margins(of: shown)
        }
        tracker.begin(lastMargins)
    }

    /// Only the three printed columns of each margin belong to the page.
    private func margins(of masters: [UInt64]) -> [MarginText] {
        let pages = masters.compactMap { texts.store.message($0, of: IWorkType.pageMaster) }
        // Each has the texts at the left, in the middle, and at the right:
        // three headers (1) and three footers (2).
        return MarginText.Kind.allCases.flatMap { kind in
            pages.map { page in
                let columns = page.messages(kind == .header ? 1 : 2, limit: 3).compactMap { $0.integer(1) }
                return MarginText(kind, lines: columns.flatMap(marginLines(ofStorage:)))
            }
        }
    }

    /// The paragraphs of the header or footer `identifier` names.
    private func marginLines(ofStorage identifier: UInt64) -> [String] {
        guard let storage = texts.store.message(identifier, of: IWorkType.storage) else { return [] }
        // Bound the work before constructing the paragraphs of a column.
        var limits = texts.limits
        limits.textUnits = min(limits.textUnits, MarginLines.inputLimit)
        let reader = IWorkTexts(store: texts.store, limits: limits)
        return reader.paragraphs(of: storage, showing: number).map(\.text)
    }

    /// What the page's number, or the count of the pages, reads as in a
    /// header, as the file last showed it (`TSWP.NumberAttachmentArchive`: its
    /// `string_value`, 3, or the `string_equivalent`, 1, of its `super`, 1,
    /// whose `kind`, 2, says which it is); nil for any other attachment.
    private func number(_ identifier: UInt64) -> String? {
        guard let attachment = texts.store.message(identifier, of: IWorkType.numberAttachment) else { return nil }
        let base = attachment.message(1)
        // One number can be referenced at every character position.
        // Even a long Roman numeral takes a fraction of this space.
        let bytes = attachment.bytes(3) ?? base?.bytes(1) ?? []
        guard bytes.count <= 128 else { return nil }
        let shown = String(decoding: bytes, as: UTF8.self)
        return (base?.integer(2) ?? 0) == 0 ? MarginText.pageNumber(shown) : MarginText.cleaned(shown)
    }

    // MARK: Comments

    /// Notes the comments on the words of the text `storage`, but for those a
    /// tracked change deleted. A comment hangs on a highlight, whose table is
    /// field 23, and in current files field 25, where highlights may overlap:
    /// its entries have a range (1), which begins in its field 1.
    mutating func noteComments(on storage: IWorkMessage) {
        guard reading.readsComments else { return }
        let highlights = texts.attributeEntries(23, of: storage) + (storage.message(25)?.messages(1) ?? []).map { entry in
            (index: Int(clamping: entry.message(1)?.integer(1) ?? 0), object: entry.reference(2))
        }
        var deletions = texts.deletedRanges(of: storage, length: .max)[...]
        for highlight in highlights.sortedStably(by: { $0.index < $1.index }) where comments.count < texts.limits.drawables {
            while let deletion = deletions.first, deletion.upperBound <= highlight.index { deletions.removeFirst() }
            guard deletions.first?.contains(highlight.index) != true,
                  let comment = texts.store.message(highlight.object, of: IWorkType.highlight)?.reference(1) else { continue }
            comments.append(comment)
        }
    }

    /// Pass each paragraph straight to the book. An author can be named
    /// by every reply, so their combined text can be much larger than the
    /// file. Stop on the first limit or cancellation from the book.
    func readComments(_ append: (String) throws -> Void) rethrows {
        var seen: Set<UInt64> = []
        for comment in comments { try read(comment, seen: &seen, append: append) }
    }

    /// Read each comment once, its words (1) after its author's name (3),
    /// then its replies (4). A reply has no replies of its own.
    private func read(
        _ identifier: UInt64, seen: inout Set<UInt64>, isAnswer: Bool = false, append: (String) throws -> Void
    ) rethrows {
        guard seen.insert(identifier).inserted,
              let comment = texts.store.message(identifier, of: IWorkType.commentStorage) else { return }
        var words = (comment.string(1) ?? "")[...]
        var first = true
        while !words.isEmpty {
            let line = words.prefix { !$0.isNewline }
            words = words[line.endIndex...].dropFirst()
            let paragraph = line.trimmingCharacters(in: .whitespaces)
            guard !paragraph.isEmpty else { continue }
            if first {
                let author = texts.store.message(comment.reference(3), of: IWorkType.annotationAuthor)?.string(1) ?? ""
                try append(MarginWording.comment(by: author) + " " + paragraph)
                first = false
            } else {
                try append(paragraph)
            }
        }
        guard !isAnswer else { return }
        for answer in comment.references(4) { try read(answer, seen: &seen, isAnswer: true, append: append) }
    }
}
