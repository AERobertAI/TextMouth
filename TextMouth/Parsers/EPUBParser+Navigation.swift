import Foundation
import SwiftSoup
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

extension EPUBParser {
    /// Both the direct reader and cache writer consume this same extraction.
    package struct PreparedChapter {
        package var markdown: String
        package var chapter: Chapter
        /// The path, inside the book's archive, of the document the chapter
        /// was read from, which its pictures' sources are relative to
        /// (`EPUBPictures`); empty for a chapter of a book that is no EPUB.
        package var path: String

        /// Give a chapter without a heading at its start a navigation entry.
        /// The annotation goes into the cache without adding any spoken text.
        init(markdown: String, chapter: Chapter, startTitle: String, path: String = "") {
            self.markdown = markdown
            self.chapter = chapter
            self.path = path
            if self.chapter.headings.first?.characterOffset != 0 {
                let heading = MarkdownHeadingAnnotation(level: 1, text: startTitle)
                self.markdown = heading.markdown + "\n\n" + markdown
                self.chapter.headings.insert(Heading(level: heading.level, text: heading.text), at: 0)
            }
            self.chapter.title = self.chapter.headings.first?.text ?? startTitle
        }
    }

    /// An archive-relative destination retains its fragment and hierarchy so
    /// several logical sections in one XHTML file remain independently usable.
    struct NavigationTarget {
        var path: String
        var fragment: String
        var heading: MarkdownHeadingAnnotation
    }

    /// The book's navigation destinations, by the document each lies in,
    /// gathered as the book is read: the navigation documents' first, then
    /// each contents section's in reading order. Each destination (a
    /// fragment of a document, or the document itself) is named once, by
    /// the first name it is given; deduplicating destinations rather than
    /// filenames keeps nested fragment links.
    private struct NavigationTargets {
        private var targetsByPath: [String: [NavigationTarget]] = [:]
        private var seenFragmentsByPath: [String: Set<String>] = [:]
        private let fallbackPaths: [String: String]

        /// Apply the spine's substitutions to both the navigation files
        /// and any linked contents found later in a chapter.
        init(_ targets: [NavigationTarget], fallbackPaths: [String: String]) {
            self.fallbackPaths = fallbackPaths
            add(targets)
        }

        /// Add the destinations `targets` names that are not named already.
        /// A document's own name comes before that of a picture it replaces.
        mutating func add(_ targets: [NavigationTarget]) {
            let own = targets.filter { fallbackPaths[$0.path] == nil }
            for target in own + targets.filter({ fallbackPaths[$0.path] != nil }) {
                let path = fallbackPaths[target.path] ?? target.path
                guard seenFragmentsByPath[path, default: []].insert(target.fragment).inserted else { continue }
                targetsByPath[path, default: []].append(target)
            }
        }

        /// The destinations in the document at `path`, in the order named.
        func targets(in path: String) -> [NavigationTarget] {
            targetsByPath[path] ?? []
        }
    }

    /// One entry of the book's page list (PG05): the page's marker and the
    /// place it names, an archive-relative document and the id of an element
    /// in it (empty for the document's start).
    private struct PageTarget {
        var path: String
        var fragment: String
        var marker: MarkdownPageMarker
        /// The label the entry gave its page, as the list spelled it, before
        /// the marker's normalization took a leading "Page" off it; nil when
        /// the entry gave none (`givenPageLabel`) and the marker has its
        /// ordinal.
        var sourceLabel: String?

        /// Whether the entry gave its page a label, rather than leaving the
        /// marker its ordinal.
        var isLabelled: Bool { sourceLabel != nil }
    }

    /// The page list's entries grouped by the document each names (PG05), and
    /// whether the book has a page list at all, which decides if its
    /// page-break elements are pages.
    private struct PageTargets {
        private var targetsByPath: [String: [PageTarget]]
        let hasPageList: Bool

        /// The page list `targets`, in the publisher's order.
        init(_ targets: [PageTarget], fallbackPaths: [String: String]) {
            targetsByPath = Dictionary(grouping: targets) { fallbackPaths[$0.path] ?? $0.path }
            hasPageList = !targets.isEmpty
        }

        /// What the converter needs to know of the document at `path`: the
        /// pages named at its elements (the first entry for an id takes it),
        /// with their labels as the list spelled them, and whether its
        /// page-break elements are pages.
        func htmlTargets(in path: String) -> HTMLPageTargets {
            var markers: [String: MarkdownPageMarker] = [:]
            var sourceLabels: [String: String] = [:]
            for target in targetsByPath[path] ?? [] where !target.fragment.isEmpty {
                guard markers[target.fragment] == nil else { continue }
                markers[target.fragment] = target.marker
                sourceLabels[target.fragment] = target.sourceLabel
            }
            return HTMLPageTargets(markers: markers, sourceLabels: sourceLabels, pageBreaksArePages: !hasPageList)
        }

        /// The pages that begin the document at `path` itself, in list order.
        func documentMarkers(in path: String) -> [MarkdownPageMarker] {
            (targetsByPath[path] ?? []).filter { $0.fragment.isEmpty }.map(\.marker)
        }
    }

    /// One spine document as it was read, in spine order. Its DOM is gone:
    /// the document was converted to Markdown from the DOM its contents scan
    /// read, so it was parsed once (PERF19). DOMs stay short lived, so no
    /// SwiftSoup selector caches pile up across a book.
    private struct SpineDocument {
        var path: String
        var title: String
        var number: Int
        /// The Markdown converted while the document was read, with the
        /// destinations named in it by then, or the conversion's error.
        var conversion: Result<String, Error>
        /// How many fragment destinations the conversion knew in it.
        var convertedFragmentCount: Int
    }

    /// What reading one spine document produced: the document, or why it
    /// was left out.
    private enum SpineRead {
        case document(SpineDocument)
        case omitted(ExtractionOmission.Reason)
    }

    /// What a spine item is to a reader, judged by its declared media type.
    private enum SpineItemRole {
        /// An HTML or XML document, read as a chapter.
        case document
        /// A resource such as an image or a stylesheet. On its own it
        /// names no chapter, but the book can supply a text alternative.
        case resource
        /// A document of a type that cannot be read as text, such as plain
        /// text or PDF: a chapter that is left out and reported.
        case unsupportedDocument
    }

    /// Recover semantic and TOC headings, then give every retained spine
    /// document a start destination without inserting words into its speech.
    ///
    /// Reading is tolerant, but nothing is left out silently. A spine entry
    /// with no manifest file, a document of a type that cannot be read as
    /// text, a document missing from the archive or unable to be decoded,
    /// and markup that cannot be read are each recorded in the report while
    /// the other chapters are still read. A document that converts to no
    /// text at all, such as a cover page whose image comes from its
    /// stylesheet, is counted as blank and is not a problem. Resources in
    /// the spine, such as images, are not chapters unless the book gives
    /// them a fallback. The report also records the pictures and contents
    /// list a damaged book lost (`addLosses`).
    ///
    /// With `includesPages` the book's pages are written as page markers
    /// (PG05): those its page list names, or else its page-break elements,
    /// whose own text is then not read. Without it the chapters are exactly
    /// what cache format 3.0.7 made.
    ///
    /// A document of the reading order among `encryptedMembers`, the files
    /// the book's encryption list encrypts (`encryptedMembers(of:)`), stops
    /// the whole book (B28) when it holds ciphertext (`holdsCiphertext`):
    /// its text can't be read, and the book is not read in part. One that
    /// holds markup, a chapter the list outlived, and every other file the
    /// list names, being no chapter, are read as they always were.
    /// - Throws: `EPUBParserError.copyProtected` for such a document, and
    ///   `EPUBParserError.noReadableChapters` with the report when no
    ///   chapter holds text, since an empty book is not a reading.
    package static func preparedChapters(
        archive: IndexedArchive,
        opfPath: String,
        opfData: OPFData,
        includesPages: Bool,
        encryptedMembers: Set<String>
    ) throws -> (chapters: [PreparedChapter], report: ExtractionReport) {
        // Prefer EPUB 3 navigation, then the declared NCX, then visible contents.
        let listedTargets = readNavigation(archive: archive, opfPath: opfPath, opfData: opfData)
        var navigation = NavigationTargets(listedTargets, fallbackPaths: opfData.fallbackPaths)
        // The page list is read only when pages are wanted.
        let pageTargets = PageTargets(
            includesPages ? readPageList(archive: archive, opfPath: opfPath, opfData: opfData) : [],
            fallbackPaths: opfData.fallbackPaths
        )
        var documents: [SpineDocument] = []
        var report = ExtractionReport(container: bookNameInMessages)

        for (index, itemRef) in opfData.spineItemRefs.enumerated() where !opfData.repeatedAlternatives.contains(index) {
            let number = index + 1
            guard let item = opfData.manifest[itemRef] else {
                // The reading order names an item the manifest does not list
                // with a file: a chapter that exists only as a name.
                report.chapterCount += 1
                report.omissions.append(ExtractionOmission(chapterNumber: number, member: itemRef, reason: .unlistedItem))
                continue
            }
            let role = spineRole(ofMediaType: item.mediaType)
            // A resource still here despite a declared alternative has
            // exhausted its chain. Report that lost chapter once (B442).
            guard role != .resource || item.fallback != nil else { continue }
            report.chapterCount += 1

            let path = archivePath(of: item.href, opfPath: opfPath)
            guard role == .document else {
                let type = item.mediaType.trimmingCharacters(in: .whitespaces)
                report.omissions.append(
                    ExtractionOmission(chapterNumber: number, member: path, reason: .unsupportedMediaType(type))
                )
                continue
            }
            switch try readSpineDocument(
                archive: archive, path: path, number: number, encryptedMembers: encryptedMembers,
                navigation: &navigation, pages: pageTargets.htmlTargets(in: path), includesPages: includesPages
            ) {
            case .document(let document):
                documents.append(document)
            case .omitted(let reason):
                report.omissions.append(ExtractionOmission(chapterNumber: number, member: path, reason: reason))
            }
        }

        var chapters: [PreparedChapter] = []
        for document in documents {
            do {
                let targets = navigation.targets(in: document.path)
                let markdown = try finishedMarkdown(
                    of: document, targets: targets, archive: archive,
                    pages: pageTargets.htmlTargets(in: document.path), includesPages: includesPages
                )
                guard let chapter = try preparedChapter(
                    from: document, markdown: markdown, targets: targets, bookTitle: opfData.title,
                    startPages: pageTargets.documentMarkers(in: document.path)
                ) else {
                    report.blankChapterCount += 1
                    continue
                }
                chapters.append(chapter)
            } catch {
                report.omissions.append(
                    ExtractionOmission(chapterNumber: document.number, member: document.path, reason: .malformedMarkup)
                )
            }
        }

        // Conversion failures are found after every reading failure, so put
        // the omissions back into reading order.
        report.omissions.sortStably { $0.chapterNumber < $1.chapterNumber }
        guard !chapters.isEmpty else { throw EPUBParserError.noReadableChapters(report) }
        addLosses(
            to: &report, archive: archive, opfPath: opfPath, opfData: opfData, readsContentsList: !listedTargets.isEmpty
        )
        return (chapters, report)
    }

    /// Adds to `report`, which names the chapters left out, what else damage
    /// took from the book (B103): how many of its pictures, and its contents
    /// list, when it has one and none was read.
    ///
    /// A sound book may name a picture or a list that its archive never held.
    /// That is no damage, so nothing is said of it. The book is damaged when
    /// a chapter is gone or cannot be unpacked, when its contents list cannot
    /// be, or when its archive holds a file that could not be listed. Only
    /// then are its pictures unpacked, to find the ones that are damaged: a
    /// sound book costs one more look at its archive's directory.
    /// - Parameter readsContentsList: Whether a contents list the book has
    ///   of its own named any of its places.
    private static func addLosses(
        to report: inout ExtractionReport, archive: IndexedArchive, opfPath: String, opfData: OPFData, readsContentsList: Bool
    ) {
        /// Whether the file at `path` can be unpacked; nil when the archive
        /// lists none there.
        func canBeUnpacked(_ path: String) -> Bool? {
            archive.file(at: path).map { (try? data(of: $0, in: archive.archive)) != nil }
        }

        let contentsLists = readsContentsList
            ? [] : contentsListPaths(opfPath: opfPath, opfData: opfData).map(canBeUnpacked)
        guard report.omissions.contains(where: { [.missingMember, .unreadableMember].contains($0.reason) })
                || contentsLists.contains(false)
                || ZipCentralDirectory.shortfall(
                    ofListing: archive.entries.count, of: archive.archive, lookingPastCount: true
                ) != nil else { return }

        report.lacksContentsList = !contentsLists.isEmpty && !contentsLists.contains(true)
        // A picture on the web is no file of the book, and one that is a
        // chapter itself is among the omissions.
        let pictures = Set(
            opfData.manifest.values
                .filter { essence(ofMediaType: $0.mediaType).hasPrefix("image/") && !EPUBPictures.hasScheme($0.href) }
                .map { archivePath(of: $0.href, opfPath: opfPath) }
        )
        report.missingPictureCount = pictures.subtracting(report.omissions.map(\.member))
            .filter { canBeUnpacked($0) != true }.count
    }

    /// The path, inside the archive, of the file that the package document
    /// at `opfPath` names as `href`.
    private static func archivePath(of href: String, opfPath: String) -> String {
        ParserUtilities.resolvedPackagePath(href, relativeTo: opfPath, preserveFragment: false)
    }

    /// The type `mediaType` names, without its parameters (such as a
    /// charset), which follow a ";", and in lower case, since media types
    /// ignore it.
    private static func essence(ofMediaType mediaType: String) -> String {
        (mediaType.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
    }

    /// The role of a spine item whose declared media type is `mediaType`.
    /// Match HTML and XML by MIME essence or structured syntax suffix
    /// (WHATWG MIME Sniffing, §4.6). An Office ZIP has "openxmlformats" in
    /// its subtype but holds no markup at the top level (B488). Check
    /// "+xml" before the resource families so SVG remains a document.
    ///
    /// Books misspell the type too, as "text/x-html", "application/xhtml-xml"
    /// or "application/xhtml". A subtype made of these words alone is markup,
    /// and so is the type the first EPUBs had from OEB (OPF 2.0.1, §2.4).
    private static func spineRole(ofMediaType mediaType: String) -> SpineItemRole {
        let essence = essence(ofMediaType: mediaType)
        let words = (essence.split(separator: "/").last ?? "").split { !$0.isLetter && !$0.isNumber }.drop { $0 == "x" }
        if essence.hasSuffix("+xml") || essence == "text/x-oeb1-document"
            || (!words.isEmpty && words.allSatisfy(["html", "xhtml", "xml"].contains)) {
            return .document
        }

        let resourceFamilies = ["image/", "audio/", "video/", "font/", "application/font-", "application/x-font"]
        let resourceTypes: Set<String> = [
            "text/css", "text/javascript", "application/javascript", "application/ecmascript",
            "application/vnd.ms-opentype"
        ]
        if resourceFamilies.contains(where: essence.hasPrefix) || resourceTypes.contains(essence) {
            return .resource
        }
        return .unsupportedDocument
    }

    /// Use the first supported document in each manifest fallback chain
    /// (EPUB Reading Systems 3.3, §§5.4–5.5). Replace IDs in place so every
    /// explicit occurrence keeps its number and its own linear flag.
    ///
    /// The pages of a comic can share one text, and the spine can list that
    /// text too. It is read once: at its own place, or else for the first
    /// page (`repeatedAlternatives`). The other pages keep their recordings.
    ///
    /// An ID is visited once for the whole book. Reaching it again either
    /// reuses its known destination or ends a cycle or a dead end. Walking
    /// iteratively bounds the stack even for a long chain, and remembering
    /// shared tails keeps the work linear in the manifest and spine.
    static func resolveSpineFallbacks(in package: inout OPFData, opfPath: String, archive: IndexedArchive) {
        let listed = Set(package.spineItemRefs)
        var chosen = Set<String>()
        var visited = Set<String>()
        var destinations: [String: String] = [:]
        for (index, primary) in package.spineItemRefs.enumerated() {
            guard package.manifest[primary]?.fallback != nil else { continue }
            var id = primary
            var chain: [String] = []
            while visited.insert(id).inserted {
                guard let item = package.manifest[id] else {
                    // Keep the unlisted ID for the usual missing-item report.
                    destinations[id] = id
                    break
                }
                if spineRole(ofMediaType: item.mediaType) == .document,
                   item.fallback == nil || archive.file(at: archivePath(of: item.href, opfPath: opfPath)) != nil {
                    destinations[id] = id
                    break
                }
                guard let next = item.fallback, !next.isEmpty else { break }
                chain.append(id)
                id = next
            }
            // With no supported version, keep the primary for its diagnostic.
            guard let selected = destinations[id] else { continue }
            let target = package.manifest[selected].map { archivePath(of: $0.href, opfPath: opfPath) }
            for alternate in chain {
                destinations[alternate] = selected
                if let target, let original = package.manifest[alternate] {
                    package.fallbackPaths[archivePath(of: original.href, opfPath: opfPath)] = target
                }
            }
            guard selected != primary, let original = package.manifest[primary] else { continue }
            guard !listed.contains(selected) else {
                // The entry itself stays, so its recording plays at its own
                // place, and a chapter missing from the book is reported.
                if spineRole(ofMediaType: original.mediaType) != .document { package.repeatedAlternatives.insert(index) }
                continue
            }
            if !chosen.insert(selected).inserted { package.repeatedAlternatives.insert(index) }
            // A missing chapter's recording can still play. Keep it per
            // occurrence, including when another entry resolved this chain.
            if !original.mediaOverlay.isEmpty { package.originalOverlays[index] = original.mediaOverlay }
            package.spineItemRefs[index] = selected
        }
    }

    /// Read the spine document at `path`, the `number`th in reading order,
    /// adding the destinations of any contents section inside it to
    /// `navigation`, and convert it with every destination `navigation`
    /// then names in it; or say why it cannot be read: it is missing from
    /// the archive, its data cannot be decoded, or its markup cannot be
    /// parsed. `pages` names the pages that begin at its elements.
    /// `encryptedMembers` names the files the book's encryption list
    /// encrypts, by their paths as the archive spells them.
    ///
    /// The conversion reads the DOM the contents scan read, so each document
    /// is parsed once (PERF19); only a contents section later in the reading
    /// order can name a destination in it that the conversion did not know,
    /// and `finishedMarkdown` converts such a document again.
    /// - Throws: `EPUBParserError.copyProtected` when the document is
    ///   encrypted and holds ciphertext (B28), which stops the whole book.
    private static func readSpineDocument(
        archive: IndexedArchive,
        path: String,
        number: Int,
        encryptedMembers: Set<String>,
        navigation: inout NavigationTargets,
        pages: HTMLPageTargets,
        includesPages: Bool
    ) throws -> SpineRead {
        guard let entry = archive.file(at: path) else { return .omitted(.missingMember) }
        guard let bytes = try? data(of: entry, in: archive.archive) else { return .omitted(.unreadableMember) }
        // By the archive's spelling, as the list's files are named, so a
        // reference in another case finds the same file (ST09).
        if encryptedMembers.contains(entry.path), holdsCiphertext(bytes) { throw EPUBParserError.copyProtected }
        let html = TextFileDecoder.markupText(bytes)
        let readingFlow = PublicationSemantics.ReadingFlow(source: html)
        let doc: Document
        let title: String
        do {
            doc = try MarkupGuard.parse(html)
            title = try doc.title()

            // Some converted EPUBs have an incomplete machine TOC but a full
            // linked contents section in the reading order (including Helliconia).
            // Only explicitly identified TOCs contribute labels, never prose links.
            // A contents section must also be rendered: page lists, landmarks,
            // and hidden subtrees are never searched for one. The scan comes
            // first because conversion removes duplicate navigation.
            let body = doc.body() ?? doc
            navigation.add(
                elements(in: body, pruning: readingFlow.excludes)
                    .filter(isContentsContainer)
                    .flatMap { tocTargets(in: $0, relativeTo: path, readingFlow: readingFlow) }
            )
        } catch {
            return .omitted(.malformedMarkup)
        }
        let targets = navigation.targets(in: path)
        let conversion = Result {
            try HTMLToMarkdownConverter.convert(
                document: doc, readingFlow: readingFlow,
                stripDuplicateNavigation: true, headingTargets: headingTargets(among: targets),
                pages: pages, includesPages: includesPages
            )
        }
        return .document(SpineDocument(
            path: path, title: title, number: number,
            conversion: conversion, convertedFragmentCount: fragmentCount(of: targets)
        ))
    }

    /// The Markdown of `document` converted with all of `targets`, every
    /// destination the book names in it: the conversion made as it was read
    /// when that already knew each fragment destination, or else a new one.
    /// A fragment destination named later only adds to the ones known, so
    /// knowing as many means knowing the same. Should the document fail to
    /// read again, the first conversion stands, without those destinations.
    /// - Throws: the conversion's error, when the markup cannot be converted.
    private static func finishedMarkdown(
        of document: SpineDocument,
        targets: [NavigationTarget],
        archive: IndexedArchive,
        pages: HTMLPageTargets,
        includesPages: Bool
    ) throws -> String {
        guard fragmentCount(of: targets) > document.convertedFragmentCount,
              let entry = archive.file(at: document.path),
              let html = try? text(of: entry, in: archive.archive) else {
            return try document.conversion.get()
        }
        return try HTMLToMarkdownConverter.convert(
            html, stripDuplicateNavigation: true, headingTargets: headingTargets(among: targets),
            pages: pages, includesPages: includesPages
        )
    }

    /// The destinations among `targets` that name a fragment of their
    /// document, keyed by fragment, as conversion looks them up.
    private static func headingTargets(among targets: [NavigationTarget]) -> [String: MarkdownHeadingAnnotation] {
        Dictionary(uniqueKeysWithValues: targets.filter { !$0.fragment.isEmpty }.map { ($0.fragment, $0.heading) })
    }

    /// How many of `targets` name a fragment of their document.
    private static func fragmentCount(of targets: [NavigationTarget]) -> Int {
        targets.reduce(0) { $0 + ($1.fragment.isEmpty ? 0 : 1) }
    }

    /// Make one converted spine document a chapter whose headings keep their
    /// navigation labels and targets, or nil when it holds no text at all.
    /// `markdown` is the document converted with `targets`; `bookTitle` is
    /// the package title, which never names a chapter. `startPages` are the
    /// pages the book's page list begins at the document itself (PG05),
    /// written first in its Markdown; a document that holds no text is blank
    /// whatever page markers it holds, and its pages go with it.
    private static func preparedChapter(
        from document: SpineDocument,
        markdown converted: String,
        targets: [NavigationTarget],
        bookTitle: String,
        startPages: [MarkdownPageMarker]
    ) throws -> PreparedChapter? {
        guard !holdsOnlyWhitespaceAndPageMarkers(converted) else { return nil }
        // Each start page is a block of its own at the very start, which names
        // the same place as the block after it (MarkdownMarkerWriter).
        var markdown = ""
        for marker in startPages {
            MarkdownMarkerWriter.write(marker.markdown, inline: false, into: &markdown)
        }
        markdown += converted

        let documentTitle = document.title.whitespaceCollapsed
        let fallbackTitle = targets.first(where: { $0.fragment.isEmpty })?.heading.text
            ?? (!documentTitle.isEmpty && documentTitle != bookTitle.whitespaceCollapsed
                ? documentTitle : "Chapter \(document.number)") // l10n: no (stored id: a chapter title the book keeps as written, question 9)
        let chapter = try MarkdownDocParser.parseChapter(
            markdown: markdown, title: fallbackTitle, includeNavigationHeadings: true, tables: TableExtraction.current?.lines()
        )
        // A broken fragment can name a chapter with no headings. A later
        // section must keep its own target without also naming the start.
        let startTitle = chapter.headings.isEmpty ? (targets.first?.heading.text ?? fallbackTitle) : fallbackTitle
        return PreparedChapter(markdown: markdown, chapter: chapter, startTitle: startTitle, path: document.path)
    }

    /// Spine documents as the archive spells them. A supplementary entry may
    /// have a recorded clip even though the book skips its remaining text.
    static func readingOrderPaths(
        archive: IndexedArchive, opfPath: String, opfData: OPFData
    ) -> [(path: String, linear: Bool)] {
        opfData.spineItemRefs.enumerated().compactMap { index, id in
            guard let item = opfData.manifest[id], spineRole(ofMediaType: item.mediaType) == .document else { return nil }
            let path = ParserUtilities.resolvedPackagePath(item.href, relativeTo: opfPath, preserveFragment: false)
            guard let entry = archive.file(at: path) else { return nil }
            return (entry.path, !opfData.supplementaryItems.contains(index))
        }
    }

    /// Discover the EPUB 3 navigation document via its manifest properties and
    /// the EPUB 2 NCX via the spine's toc attribute. All URLs use their own base.
    /// Only table-of-contents semantics are chapter navigation: the EPUB 3 TOC
    /// nav, the NCX navMap, and the legacy guide's TOC. Page lists (including
    /// the NCX pageList) and landmarks are never read.
    ///
    /// The text's chapters take every name these give a place, the first
    /// first. A narration's headings (FMT46) take only the first of them that
    /// names any (`onlyFirstSource`): an NCX beside the navigation document
    /// may name the same chapters at places a few words apart, and each would
    /// be heard twice.
    static func readNavigation(
        archive: IndexedArchive, opfPath: String, opfData: OPFData, onlyFirstSource: Bool = false
    ) -> [NavigationTarget] {
        var result: [NavigationTarget] = []
        // A guide reference to a navigation document read here would only find
        // the same TOC again, next to that document's page list and landmarks.
        var readPaths: Set<String> = []
        for path in navigationDocumentPaths(opfPath: opfPath, opfData: opfData) {
            guard let html = try? extractString(archive: archive, path: path),
                  let doc = try? MarkupGuard.parse(html) else { continue }
            readPaths.insert(path)
            let readingFlow = PublicationSemantics.ReadingFlow(source: html)
            for toc in tableOfContentsNavigations(in: doc) {
                result += tocTargets(in: toc, relativeTo: path, readingFlow: readingFlow)
            }
        }
        if onlyFirstSource, !result.isEmpty { return result }

        result += withNCX(archive: archive, opfPath: opfPath, opfData: opfData) { (path, doc) -> [NavigationTarget] in
            let maps = XMLElementIndex(doc).elements(named: "navMap")
            return maps.flatMap { ncxTargets(in: $0, relativeTo: path, level: 1) }
        } ?? []
        if onlyFirstSource, !result.isEmpty { return result }

        // Legacy guides can refer to a visible TOC that is not itself in the
        // reading order. Honor its fragment so unrelated page links stay out.
        // The EPUB 3 navigation document was already read above.
        for href in opfData.guideTOCHrefs {
            let path = archivePath(of: href, opfPath: opfPath)
            guard !readPaths.contains(path),
                  let html = try? extractString(archive: archive, path: path),
                  let doc = try? MarkupGuard.parse(html) else { continue }
            let fragment = ParserUtilities.splitFragment(href).fragment
            let readingFlow = PublicationSemantics.ReadingFlow(source: html)
            for container in guideTOCContainers(in: doc.body() ?? doc, fragment: fragment, readingFlow: readingFlow) {
                result += tocTargets(in: container, relativeTo: path, readingFlow: readingFlow)
            }
        }
        return result
    }

    /// The paths, inside the archive, of the EPUB 3 navigation documents the
    /// package declares, in the order of their manifest IDs.
    private static func navigationDocumentPaths(opfPath: String, opfData: OPFData) -> [String] {
        opfData.manifest.sortedStably { $0.key < $1.key }
            .filter { $0.value.properties.split(whereSeparator: \.isWhitespace).contains("nav") }
            .map { archivePath(of: $0.value.href, opfPath: opfPath) }
    }

    /// The path, inside the archive, of the EPUB 2 NCX the package declares
    /// through the spine's `toc` attribute, or else of its first manifest
    /// item of an NCX media type; nil when there is none.
    private static func ncxPath(opfPath: String, opfData: OPFData) -> String? {
        let ncx = opfData.spineTOCID.flatMap { opfData.manifest[$0] }
            ?? opfData.manifest.sortedStably { $0.key < $1.key }.first(where: { $0.value.mediaType.contains("ncx") })?.value
        return ncx.map { archivePath(of: $0.href, opfPath: opfPath) }
    }

    /// The paths, inside the archive, of every contents list the book has of
    /// its own: its navigation documents, its NCX, and the pages its guide
    /// calls its contents.
    private static func contentsListPaths(opfPath: String, opfData: OPFData) -> [String] {
        var paths = navigationDocumentPaths(opfPath: opfPath, opfData: opfData)
        if let ncx = ncxPath(opfPath: opfPath, opfData: opfData) { paths.append(ncx) }
        return paths + opfData.guideTOCHrefs.map { archivePath(of: $0, opfPath: opfPath) }
    }

    /// What `body` makes of the book's NCX (`ncxPath(opfPath:opfData:)`),
    /// given its path inside the archive and its document, read as every XML
    /// file of the book is (`readingXML(_:file:_:)`); nil when there is none
    /// or it cannot be read.
    private static func withNCX<Result>(
        archive: IndexedArchive,
        opfPath: String,
        opfData: OPFData,
        _ body: (_ path: String, _ document: XMLDocument) -> Result
    ) -> Result? {
        guard let path = ncxPath(opfPath: opfPath, opfData: opfData),
              let xml = try? extractString(archive: archive, path: path) else { return nil }
        return try? readingXML(xml, file: path) { body(path, $0) }
    }

    // MARK: - Page Lists

    /// The book's page list (PG05), in the publisher's order: the EPUB 3
    /// navigation document's `page-list` navigation, else the EPUB 2 NCX's
    /// `pageList`. Empty when the book has none, or when none of its entries
    /// names a place (a web link, or an entry with no `href`).
    ///
    /// A list that labels none of its pages (`givenPageLabel`) names no pages
    /// either: a generator with no page numbers can write a list whose one
    /// entry is the id it links to ("pagenum_000000"), and such a list is
    /// passed over, for the NCX's when the navigation document's is the one,
    /// and else for the book's page-break elements, as in a book with no list.
    private static func readPageList(archive: IndexedArchive, opfPath: String, opfData: OPFData) -> [PageTarget] {
        var targets: [PageTarget] = []
        // The entries read so far, which numbers an entry that has no label.
        var entryCount = 0
        for path in navigationDocumentPaths(opfPath: opfPath, opfData: opfData) {
            guard let html = try? extractString(archive: archive, path: path),
                  let doc = try? MarkupGuard.parse(html) else { continue }
            for list in pageListContainers(in: doc) {
                for link in elements(in: list, pruning: isUnread) where link.tagName() == "a" {
                    guard link.hasAttr("href") else { continue }
                    entryCount += 1
                    let href = (try? link.attr("href")) ?? ""
                    let text = HTMLReadingText.label(of: link)
                    if let target = pageTarget(
                        href: href, labels: [text], entryID: link.id(), ordinal: entryCount, relativeTo: path
                    ) {
                        targets.append(target)
                    }
                }
            }
        }
        if targets.contains(where: \.isLabelled) { return targets }

        // No EPUB 3 page list that labels a page: the NCX's pageList, each
        // pageTarget labelled by its navLabel, else its value, and numbered
        // from 1 in list order.
        return withNCX(archive: archive, opfPath: opfPath, opfData: opfData) { (path, doc) -> [PageTarget] in
            let entries = XMLElementIndex(doc).elements(named: "pageTarget", insideParentNamed: "pageList")
            var listed: [PageTarget] = []
            for (index, entry) in entries.enumerated() {
                let text = entry.firstNavLabelText?.stringValue ?? ""
                let value = entry.attribute(forName: "value")?.stringValue ?? ""
                let content = entry.childElements(localName: "content").first
                if let href = content?.attribute(forName: "src")?.stringValue,
                   let target = pageTarget(
                       href: href, labels: [text, value], entryID: entry.attribute(forName: "id")?.stringValue ?? "",
                       ordinal: index + 1, relativeTo: path
                   ) {
                    listed.append(target)
                }
            }
            return listed.contains(where: \.isLabelled) ? listed : []
        } ?? []
    }

    /// The page lists inside `node`, outermost only: a navigation typed
    /// `page-list` is collected whole, so a list nested inside another is
    /// not read twice.
    ///
    /// The walk keeps its own stack of the elements still to visit rather
    /// than calling itself for every element: SwiftSoup reads markup nested
    /// thousands deep, and imports run on a worker thread's 512 KiB stack,
    /// which such a call chain overflowed. Children are pushed last first,
    /// so the lists come out in document order.
    private static func pageListContainers(in node: Node) -> [Element] {
        var lists: [Element] = []
        var stack = childElementsLastFirst(of: node)
        while let element = stack.popLast() {
            guard !isUnread(element) else { continue }
            if PublicationSemantics.isPageList(element) {
                lists.append(element)
            } else {
                stack += childElementsLastFirst(of: element)
            }
        }
        return lists
    }

    /// One page list entry: the place `href` names (resolved as a TOC entry's
    /// is) and a marker labelled by the first of `labels` that labels the
    /// page (`givenPageLabel`), or by the entry's `ordinal`, its 1-based
    /// position in the list, when none does. `entryID` is the id the entry's
    /// own element carries, empty when it has none.
    private static func pageTarget(
        href: String,
        labels: [String],
        entryID: String,
        ordinal: Int,
        relativeTo path: String
    ) -> PageTarget? {
        guard let destination = resolvedDestination(href: href, relativeTo: path) else { return nil }
        let ids = [destination.fragment, entryID].filter { !$0.isEmpty }
        let label = labels.firstResult { givenPageLabel($0, ids: ids) }
        return PageTarget(
            path: destination.path,
            fragment: destination.fragment,
            marker: MarkdownPageMarker(label: label ?? "", ordinal: ordinal),
            sourceLabel: label
        )
    }

    /// The label a page list entry's `text` gives its page (PG05), or nil
    /// when the text labels no page. That is when it is blank or only the
    /// word "Page" (`MarkdownPageMarker.namesNoPage`), or when it is no more
    /// than one of `ids`, the id the entry links to or carries, and no page
    /// number: a generator with no number for a page can write the id in its
    /// place ("pagenum_000000" linking to `#pagenum_000000`). An id that is a
    /// page number itself ("12" linking to `#12`) is the page's label.
    private static func givenPageLabel(_ text: String, ids: [String]) -> String? {
        guard !MarkdownPageMarker.namesNoPage(text) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ids.contains(trimmed), !MarkdownPageMarker.isPageNumber(trimmed) { return nil }
        return text
    }

    /// Whether `markdown` holds nothing but white space and page markers, so
    /// that a document converted to it is blank. It is what removing every
    /// `<!-- page: [^<>]+ -->` with a regular expression, trimming
    /// `whitespacesAndNewlines`, and asking whether anything is left once
    /// answered, which read the whole chapter and built a copy of it (7% of
    /// an EPUB import before the November 14, 2026 speed-up, H5). The text
    /// is read from its start, skipping white space and markers, until the
    /// first other character: for any chapter with words that is its first
    /// few characters.
    ///
    /// A marker is `MarkdownPageMarker.prefix`, then one or more characters
    /// that are neither "<" nor ">", then `MarkdownPageMarker.suffix`. Since
    /// the suffix ends in ">" and the label holds none, the marker ends at
    /// the first ">" after the prefix, which must be preceded by the rest of
    /// the suffix and at least one character before that. A "<" before the
    /// ">" means no marker begins there, and its text is read.
    package static func holdsOnlyWhitespaceAndPageMarkers(_ markdown: String) -> Bool {
        let scalars = markdown.unicodeScalars
        var position = scalars.startIndex
        while position < scalars.endIndex {
            let scalar = scalars[position]
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                position = scalars.index(after: position)
            } else if scalar == "<", let end = endOfPageMarker(beginningAt: position, in: scalars) {
                position = end
            } else {
                // Text that stays.
                return false
            }
        }
        return true
    }

    /// Where the page marker (as `holdsOnlyWhitespaceAndPageMarkers` defines
    /// it) that begins at `start` in `scalars` ends, or nil when none does.
    private static func endOfPageMarker(
        beginningAt start: String.UnicodeScalarView.Index,
        in scalars: String.UnicodeScalarView
    ) -> String.UnicodeScalarView.Index? {
        var position = start
        // The prefix, scalar by scalar.
        for expected in MarkdownPageMarker.prefix.unicodeScalars {
            guard position < scalars.endIndex, scalars[position] == expected else { return nil }
            position = scalars.index(after: position)
        }
        // The label and the rest of the suffix, up to the first ">", with no "<" before it.
        let labelStart = position
        while position < scalars.endIndex, scalars[position] != ">" {
            if scalars[position] == "<" { return nil }
            position = scalars.index(after: position)
        }
        guard position < scalars.endIndex else { return nil }
        // What came before the ">" must end with the suffix up to its ">", after at least one label character.
        let beforeClosing = Array(MarkdownPageMarker.suffix.unicodeScalars.dropLast())
        let between = Array(scalars[labelStart..<position])
        guard between.count > beforeClosing.count, between.suffix(beforeClosing.count) == beforeClosing[...] else { return nil }
        return scalars.index(after: position)
    }

    // MARK: - Tables of Contents

    /// EPUB 3 TOCs are `nav` elements typed `toc` (or given the `doc-toc` role).
    /// They remain navigation data even when hidden from the rendered page
    /// (EPUB 3.3 §7.5). A TOC in a template or media fallback, however,
    /// belongs to neither the book's navigation nor the reading text.
    private static func tableOfContentsNavigations(in node: Node) -> [Element] {
        elements(in: node, pruning: { isUnread($0) || PublicationSemantics.isSupplementaryNavigation($0) }).filter {
            $0.tagName() == "nav" && PublicationSemantics.isTableOfContents($0)
        }
    }

    /// Choose what a guide TOC reference names: the element its fragment
    /// identifies when that element is rendered; otherwise the document's
    /// semantic TOCs; and only for an older contents page that has neither,
    /// its body. `linkedTargets` still filters whichever container is chosen.
    /// `readingFlow` holds the rules of the document `body` belongs to.
    private static func guideTOCContainers(
        in body: Element,
        fragment: String,
        readingFlow: PublicationSemantics.ReadingFlow
    ) -> [Element] {
        if !fragment.isEmpty,
           let target = elements(in: body, pruning: readingFlow.excludes)
            .first(where: { (try? $0.attr("id")) == fragment }) {
            return [target]
        }
        let tocs = tableOfContentsNavigations(in: body)
        return tocs.isEmpty ? [body] : tocs
    }

    /// Collect one TOC container's destinations. A semantic TOC keeps its hidden
    /// branches: EPUB 3.3 (§7.5, example 54) hides them only from the rendered
    /// content flow, never from navigation interfaces such as the headings list.
    /// `readingFlow` holds the rules of the document `container` belongs to.
    private static func tocTargets(
        in container: Element,
        relativeTo path: String,
        readingFlow: PublicationSemantics.ReadingFlow
    ) -> [NavigationTarget] {
        linkedTargets(
            in: container, relativeTo: path,
            insideTOC: PublicationSemantics.isTableOfContents(container), readingFlow: readingFlow
        )
    }

    /// Traverse NCX children directly so labels stay with their own parent and
    /// nested sections keep their source order instead of being flattened:
    /// the `navPoint`s directly inside `node` are at `level`, and each nested
    /// `navPoint` a level below its parent.
    ///
    /// The walk keeps its own stack of the `navPoint`s still to visit, each
    /// with its level, rather than calling itself for every level: XMLDocument
    /// reads an NCX nested thousands deep, and imports run on a worker
    /// thread's 512 KiB stack, which such a call chain overflowed. Children
    /// are pushed last first, so they are visited in document order.
    private static func ncxTargets(in node: XMLNode, relativeTo path: String, level: Int) -> [NavigationTarget] {
        /// The `navPoint` elements among `parent`'s children, last first,
        /// each with `level`, the level they are at.
        func pending(under parent: XMLNode, level: Int) -> [(navPoint: XMLElement, level: Int)] {
            (parent.children ?? []).reversed().compactMap { child in
                guard let element = child as? XMLElement, element.localName == "navPoint" else { return nil }
                return (element, level)
            }
        }
        var result: [NavigationTarget] = []
        var stack = pending(under: node, level: level)
        while let (navPoint, navPointLevel) = stack.popLast() {
            let label = navPoint.firstNavLabelText?.stringValue ?? ""
            let content = navPoint.childElements(localName: "content").first
            if let href = content?.attribute(forName: "src")?.stringValue,
               let target = navigationTarget(href: href, label: label, level: navPointLevel, relativeTo: path) {
                result.append(target)
            }
            stack += pending(under: navPoint, level: navPointLevel + 1)
        }
        return result
    }

    /// Follow a TOC's linked labels in DOM order, retaining nested list levels.
    /// Page lists and landmarks are never entered. Hidden subtrees are skipped
    /// unless they belong to a semantic TOC (see `tocTargets`).
    ///
    /// The walk keeps its own stack of the elements still to visit, each with
    /// the list level and TOC membership its parent passes down, rather than
    /// calling itself for every element: SwiftSoup reads markup nested
    /// thousands deep, and imports run on a worker thread's 512 KiB stack,
    /// which such a call chain overflowed. Children are pushed last first, so
    /// they are visited in document order.
    private static func linkedTargets(
        in node: Node,
        relativeTo path: String,
        level: Int = 0,
        insideTOC: Bool,
        readingFlow: PublicationSemantics.ReadingFlow
    ) -> [NavigationTarget] {
        /// The elements among `parent`'s children, last first, each with the
        /// list level and TOC membership `parent` passes down.
        func pending(under parent: Node, level: Int, insideTOC: Bool) -> [(element: Element, level: Int, insideTOC: Bool)] {
            childElementsLastFirst(of: parent).map { ($0, level, insideTOC) }
        }
        var result: [NavigationTarget] = []
        var stack = pending(under: node, level: level, insideTOC: insideTOC)
        while let (element, listLevel, parentInsideTOC) = stack.popLast() {
            let withinTOC = parentInsideTOC || PublicationSemantics.isTableOfContents(element)
            // A skipped element is skipped together with everything inside it.
            guard !isUnread(element), !PublicationSemantics.isSupplementaryNavigation(element),
                  withinTOC || !readingFlow.isHidden(element) else { continue }
            let tag = element.tagName()
            if tag == "a", let href = try? element.attr("href"),
               let target = navigationTarget(
                   href: href,
                   label: HTMLReadingText.label(of: element),
                   level: max(1, listLevel),
                   relativeTo: path
               ) {
                result.append(target)
            }
            stack += pending(
                under: element,
                level: listLevel + (tag == "ol" || tag == "ul" ? 1 : 0),
                insideTOC: withinTOC
            )
        }
        return result
    }

    /// Resolve one local URL while excluding web/mail links and keeping encoded
    /// filename delimiters distinct from the URL's query and fragment syntax.
    private static func navigationTarget(href: String, label: String, level: Int, relativeTo path: String) -> NavigationTarget? {
        let label = label.whitespaceCollapsed
        guard !label.isEmpty, let destination = resolvedDestination(href: href, relativeTo: path) else { return nil }
        return NavigationTarget(
            path: destination.path,
            fragment: destination.fragment,
            heading: MarkdownHeadingAnnotation(level: min(6, max(1, level)), text: label)
        )
    }

    /// The archive path and fragment (percent-decoded) a local `href` names,
    /// relative to the document at `path`; nil for an empty `href` or a web or
    /// mail link. Shared by TOC entries and page list entries (PG05).
    private static func resolvedDestination(href: String, relativeTo path: String) -> (path: String, fragment: String)? {
        let href = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !href.isEmpty, !href.hasPrefix("//"), URLComponents(string: href)?.scheme == nil else { return nil }
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let file = String(parts[0]).components(separatedBy: "?")[0]
        let fragment = parts.count > 1 ? String(parts[1]) : ""
        return (
            file.isEmpty ? path : ParserUtilities.resolvedPackagePath(file, relativeTo: path, preserveFragment: false),
            fragment.removingPercentEncoding ?? fragment
        )
    }

    /// Recognize semantic TOCs and conventional converted-book containers,
    /// without treating arbitrary lists or links in the prose as navigation.
    /// A page list or landmarks nav is never a contents section, whatever its id.
    private static func isContentsContainer(_ element: Element) -> Bool {
        guard PublicationSemantics.isNavigationContainer(element),
              !PublicationSemantics.isSupplementaryNavigation(element) else { return false }
        if PublicationSemantics.isTableOfContents(element) { return true }
        let id = ((try? element.attr("id")) ?? "").lowercased()
        return ["toc", "contents", "table-of-contents"].contains(id) || id.hasSuffix("-toc")
    }

    /// Fallbacks and pronunciation notes are never navigation, even
    /// where EPUB allows a hidden table of contents or page list.
    private static func isUnread(_ element: Element) -> Bool {
        PublicationSemantics.unreadTags.contains(element.tagName().lowercased())
    }

    /// The elements among `node`'s children, last first: pushed onto a
    /// walk's stack of the elements still to visit, they are visited in
    /// document order.
    private static func childElementsLastFirst(of node: Node) -> [Element] {
        node.getChildNodes().reversed().compactMap { $0 as? Element }
    }

    /// Walk without selector caches, releasing each temporary document after
    /// its metadata is collected. Reversing children preserves source order.
    /// A pruned element is skipped together with everything inside it.
    private static func elements(in node: Node, pruning isPruned: (Element) -> Bool) -> [Element] {
        var pending: [Node] = [node]
        var result: [Element] = []
        while let current = pending.popLast() {
            if let element = current as? Element {
                guard !isPruned(element) else { continue }
                result.append(element)
            }
            pending.append(contentsOf: current.getChildNodes().reversed())
        }
        return result
    }
}
