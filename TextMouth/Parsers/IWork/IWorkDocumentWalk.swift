import Foundation

// MARK: - The Three Documents

/// The walk from a document's first object to its text, for each of the
/// three apps (research/IWORK-READING-2026-11-28.md gives every field
/// number named here with its source).
extension IWorkContentReader {

    /// Reads the document whose objects the reader holds.
    /// - Parameter expected: the app the file's name says wrote it, taken
    ///   only when the objects themselves do not say.
    /// - Returns: the app that wrote it, and its blocks in reading order.
    /// - Throws: `IWorkDamage.malformed` for objects that are no document
    ///   of the three apps, `.tooLarge` past a limit, and what
    ///   `checkCancellation` throws.
    package mutating func read(expecting expected: IWorkKind) throws -> (kind: IWorkKind, blocks: [IWorkBlock]) {
        // The document is always the object numbered 1.
        guard let root = store.object(1) else { throw IWorkDamage.malformed }
        let document = root.message
        let kind = try self.kind(of: root, expecting: expected)
        documentKind = kind
        switch kind {
        case .pages: try readPages(document)
        case .keynote: try readKeynote(document)
        case .numbers: try readNumbers(document)
        }
        // A walk that ran out of work found nothing from then on, and may
        // have added no block since: it is refused here.
        try checkWork()
        return (kind, blocks)
    }

    /// Which app wrote the document whose first object is `root`. Pages'
    /// document has a type of its own. Keynote's and Numbers' share the
    /// type 1 and are told apart by what they hold: a show (the reference
    /// in field 2, to an object with a slide tree in field 3), or sheets
    /// (the references of field 1).
    private func kind(of root: IWorkObject, expecting expected: IWorkKind) throws -> IWorkKind {
        if root.type == IWorkType.pagesDocument { return .pages }
        guard root.type == IWorkType.document else { throw IWorkDamage.malformed }
        let document = root.message
        let holdsShow = store.message(document.reference(2), of: IWorkType.showOrSheet)?.message(3) != nil
        let holdsSheets = !document.references(1).isEmpty
        switch (holdsShow, holdsSheets) {
        case (true, false): return .keynote
        case (false, true): return .numbers
        default:
            // Neither, or both: a spreadsheet with no sheet, say. The
            // file's name decides, unless it says Pages, which this is not.
            guard expected != .pages else { throw IWorkDamage.malformed }
            return expected
        }
    }

    // MARK: Pages

    /// Reads a Pages document (`TP.DocumentArchive`): its body text
    /// (`body_storage`, 4) with its headings, tables, and footnotes, then
    /// the text boxes and tables that float on its pages
    /// (`floating_drawables`, 3), which is all the text a page-layout
    /// document has. The headers and footers of the body's sections, and the
    /// comments, are read only when they are asked for (`IWorkMargins`).
    private mutating func readPages(_ document: IWorkMessage) throws {
        try appendText(ofStorage: document.reference(4), headings: true, depth: 0)
        try appendFloatingDrawables(of: document)
        try appendComments()
    }

    /// Adds what floats on a Pages document's pages.
    private mutating func appendFloatingDrawables(of document: IWorkMessage) throws {
        // `page_groups` (1), each with its background, foreground, and
        // plain drawables (2, 3, 4), each entry a `drawable` (1).
        guard let floating = store.object(document.reference(3))?.message else { return }
        var read = 0
        for group in floating.messages(1) {
            for field in [2, 4, 3] {
                for entry in group.messages(field) {
                    guard read < limits.drawables else { return }
                    read += 1
                    try appendDrawable(entry.reference(1), depth: 1, tableNameLevel: nil)
                }
            }
        }
    }

    // MARK: Keynote

    /// Reads a Keynote presentation: each slide that is not skipped gives
    /// its number and title, then what is on it in the order the author
    /// placed it, then its presenter notes; `SlideBookWriter` makes the book
    /// of them, as of any deck. A skipped slide keeps its number, so the
    /// numbers a listener hears are those the presenter sees.
    private mutating func readKeynote(_ document: IWorkMessage) throws {
        // `show` (2) names the `KN.ShowArchive`, whose `slideTree` (3)
        // lists the slide nodes in order in `slides` (2).
        guard let tree = store.message(document.reference(2), of: IWorkType.showOrSheet)?.message(3) else { return }
        var nodes = tree.references(2)
        if nodes.isEmpty, let rootNode = tree.reference(1) {
            // Older files keep a tree under a root node instead.
            var seen: Set<UInt64> = [rootNode]
            nodes = slideNodes(under: rootNode, depth: 0, seen: &seen)
        }
        for (position, identifier) in nodes.prefix(limits.slides).enumerated() {
            let number = position + 1
            // `KN.SlideNodeArchive`: the slide (2), and whether it is
            // skipped in the show (4).
            guard let node = store.message(identifier, of: IWorkType.slideNode), !node.flag(4),
                  let slide = store.message(node.reference(2), of: IWorkType.slide) else { continue }
            try appendSlide(slide, number: number)
        }
    }

    /// The slide nodes under `node` in an older file's tree, each before
    /// its children (`children`, 1). A node already met (`seen`) is not
    /// taken again, so a tree that leads back into itself ends.
    private func slideNodes(under node: UInt64, depth: Int, seen: inout Set<UInt64>) -> [UInt64] {
        guard depth <= limits.nesting, let message = store.message(node, of: IWorkType.slideNode) else { return [] }
        var nodes: [UInt64] = []
        for child in message.references(1) where seen.count <= limits.slides && seen.insert(child).inserted {
            nodes.append(child)
            nodes += slideNodes(under: child, depth: depth + 1, seen: &seen)
        }
        return nodes
    }

    /// Adds one slide (`KN.SlideArchive`), the `number`th of its show.
    ///
    /// What is on a slide is its `owned_drawables` (7). The slide also
    /// names a title placeholder (5) and a body placeholder (6) whether or
    /// not the author kept them: one that was removed is not among the
    /// owned drawables and is not read.
    private mutating func appendSlide(_ slide: IWorkMessage, number: Int) throws {
        let drawables = Array(slide.references(7).prefix(limits.drawables))
        var title = ""
        if let placeholder = slide.reference(5), drawables.contains(placeholder),
           let shape = store.message(placeholder, of: IWorkType.placeholder)?.message(1) {
            title = SheetBookWriter.singleLine(texts.plainText(ofStorage: storage(ofShape: shape)))
            // The title is the heading, and is not read again in its place.
            markRead(placeholder)
        }
        try append(.slide(number: number, title: title))
        for drawable in drawables {
            try appendDrawable(drawable, depth: 1, tableNameLevel: nil)
        }
        // `note` (27) names a `KN.NoteArchive`, whose `containedStorage`
        // (1) is the notes' text.
        let noteStorage = store.message(slide.reference(27), of: IWorkType.note)?.reference(1)
        if let storage = store.message(noteStorage, of: IWorkType.storage) {
            let notes = texts.paragraphs(of: storage).filter { !$0.text.isEmpty }
            if !notes.isEmpty { try append(.speakerNotes) }
            for paragraph in notes { try append(.paragraph(paragraph.text)) }
        }
    }

    // MARK: Numbers

    /// Reads a Numbers spreadsheet (`TN.DocumentArchive`): each sheet
    /// (`sheets`, 1) that is not hidden is a heading, its name, and what
    /// is on it follows in order: each table under a heading of its own,
    /// its name, when the table shows one, and each text box as
    /// paragraphs.
    private mutating func readNumbers(_ document: IWorkMessage) throws {
        for identifier in document.references(1).prefix(limits.sheets) {
            // `TN.SheetArchive`: `name` (1), `drawable_infos` (2), and
            // `is_hidden` (25).
            guard let sheet = store.message(identifier, of: IWorkType.showOrSheet), !sheet.flag(25),
                  let name = sheet.string(1) else { continue }
            let title = SheetBookWriter.singleLine(name)
            if !title.isEmpty { try append(.heading(title, level: 1)) }
            for drawable in sheet.references(2).prefix(limits.drawables) {
                try appendDrawable(drawable, depth: 1, tableNameLevel: 2)
            }
        }
    }
}
