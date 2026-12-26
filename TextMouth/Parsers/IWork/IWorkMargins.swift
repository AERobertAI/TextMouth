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
        while let next = sections.first, next.index <= paragraph.start {
            sections.removeFirst()
            guard let section = texts.store.message(next.object, of: IWorkType.section) else { continue }
            // `inherit_previous_header_footer` (17) is set in the first
            // section too, which has its own.
            if !section.flag(17) || !hasBegun { tracker.begin(margins(ofSection: section)) }
            hasBegun = true
        }
        let hasWords = paragraph.text.unicodeScalars.contains(where: TextutilPageBreaks.isCounted)
        return hasWords || !paragraph.attachments.isEmpty ? tracker.take(page: nil) : []
    }

    /// The headers and footers on the pages of `section`
    /// (`TP.SectionArchive`): those of its odd pages (25), which are every
    /// page's unless the even ones (24) are different (19), after those of a
    /// first page (23) that is different (18) and doesn't hide them (28).
    private func margins(ofSection section: IWorkMessage) -> [MarginText] {
        let shown = [
            section.flag(18) && !section.flag(28) ? section.reference(23) : nil,
            section.reference(25),
            section.flag(19) ? section.reference(24) : nil
        ]
        let pages = shown.compactMap { texts.store.message($0, of: IWorkType.pageMaster) }
        // Each has the texts at the left, in the middle, and at the right:
        // three headers (1) and three footers (2).
        return MarginText.Kind.allCases.flatMap { kind in
            pages.map { page in
                MarginText(kind, lines: page.references(kind == .header ? 1 : 2).flatMap(marginLines(ofStorage:)))
            }
        }
    }

    /// The paragraphs of the header or footer `identifier` names.
    private func marginLines(ofStorage identifier: UInt64) -> [String] {
        guard let storage = texts.store.message(identifier, of: IWorkType.storage) else { return [] }
        return texts.paragraphs(of: storage, showing: number).map(\.text)
    }

    /// What the page's number, or the count of the pages, reads as in a
    /// header, as the file last showed it (`TSWP.NumberAttachmentArchive`: its
    /// `string_value`, 3, or the `string_equivalent`, 1, of its `super`, 1,
    /// whose `kind`, 2, says which it is); nil for any other attachment.
    private func number(_ identifier: UInt64) -> String? {
        guard let attachment = texts.store.message(identifier, of: IWorkType.numberAttachment) else { return nil }
        let base = attachment.message(1)
        let shown = attachment.string(3) ?? base?.string(1) ?? ""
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
        for highlight in highlights.sorted(by: { $0.index < $1.index }) where comments.count < texts.limits.drawables {
            while let deletion = deletions.first, deletion.upperBound <= highlight.index { deletions.removeFirst() }
            guard deletions.first?.contains(highlight.index) != true,
                  let comment = texts.store.message(highlight.object, of: IWorkType.highlight)?.reference(1) else { continue }
            comments.append(comment)
        }
    }

    /// The paragraphs the comments read as, each once with the answers to it
    /// after it, and forgets them. A highlight without a comment has one
    /// without words.
    mutating func takeComments() -> [String] {
        var paragraphs: [String] = []
        var read: Set<UInt64> = []
        for comment in comments { read(comment, into: &paragraphs, read: &read) }
        comments = []
        return paragraphs
    }

    /// Adds what the comment `identifier` (`TSD.CommentStorageArchive`) reads
    /// as to `paragraphs`: its words (1) after the name (1) of its author (3),
    /// then the answers to it (4), which have none of their own.
    private func read(_ identifier: UInt64, into paragraphs: inout [String], read: inout Set<UInt64>, isAnswer: Bool = false) {
        guard read.insert(identifier).inserted,
              let comment = texts.store.message(identifier, of: IWorkType.commentStorage) else { return }
        let words = (comment.string(1) ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = words.first {
            let author = texts.store.message(comment.reference(3), of: IWorkType.annotationAuthor)?.string(1) ?? ""
            paragraphs.append(MarginWording.comment(by: author) + " " + first)
            paragraphs += words.dropFirst()
        }
        guard !isAnswer else { return }
        for answer in comment.references(4) { self.read(answer, into: &paragraphs, read: &read, isAnswer: true) }
    }
}
