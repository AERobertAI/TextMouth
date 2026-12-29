import Foundation

// MARK: - Slides to a Book

/// Makes a book of a slide deck (FMT33, FMT36): the one place that decides
/// what a listener hears of a deck, whichever reader filled the model
/// (`SlideDeck`). It writes the HTML document `OwnDocumentReaders`
/// describes, through the writer the other own readers use
/// (`RTFHTMLWriter`), so a deck is escaped, listed, and paged exactly as a
/// document is.
///
/// What a listener hears:
/// - each slide that is shown is a heading of level 1 with its title and,
///   by default, its number. A hidden slide is left out, as the show
///   leaves it out;
/// - each slide is a page, labelled with its number in the deck (hidden
///   slides counted), so Go to Page 12 is "slide 12" as the lecturer says
///   it, and the page announcements say where in the deck the reading is;
/// - the slide's text follows in the order its reader gave: paragraphs as
///   paragraphs, list items as list items at their level;
/// - a table is read a row at a time, each row a paragraph of its cells'
///   words joined by ", " (an empty cell is passed over, and a row with no
///   words is left out), as a spreadsheet's rows are read, and each cell
///   after its column's name where the book's tables are read so (FR25);
/// - a picture is read by its description alone, as a paragraph marked as a
///   picture, so that the Pictures setting applies (B257). A picture without
///   one is there as such, and says so once the book is read whole (FR62,
///   `PictureMarkdown.notingUndescribed`); what Office writes there by itself
///   is left out (`PictureMarkdown.words`);
/// - the header and footer, when they are read, follow the text of the slide
///   where they first apply or have changed (`MarginTracker`);
/// - the speaker's notes follow the slide's own text, after the line
///   "Speaker notes:", so that the next heading skips them.
package enum SlideBookWriter {

    /// The HTML document of `deck`.
    /// - Parameter includesPages: whether each slide begins a page. No page
    ///   is written for a deck with more slides than a book may have pages
    ///   (`PageBreakMarkup.maximumPages`).
    package static func html(of deck: SlideDeck, includesPages: Bool) -> String {
        let shown = deck.slides.filter { !$0.isHidden }
        var document = RTFDocument()
        document.title = tidied(deck.title)
        document.author = tidied(deck.author)
        // One page to a slide: the count the writer holds to its limit.
        document.pageBreaks = shown.count
        let numbered = !MarginReading.current.skipsSlideNumbers
        var margins = MarginTracker()
        for (index, slide) in shown.enumerated() {
            // The first slide's page begins the body (`firstPageNumber`);
            // each later slide's begins its heading.
            // A slide number set apart belongs to the heading alone.
            margins.begin(slide.margins, readsSeparatePage: false)
            document.blocks += blocks(
                of: slide, numbered: numbered, margins: margins.take(page: numbered ? String(slide.number) : ""),
                beginsWithPageBreak: index > 0
            )
        }
        return RTFHTMLWriter.html(
            of: document, includesPages: includesPages, firstPageNumber: shown.first?.number ?? 1,
            equations: deck.equations
        )
    }

    // MARK: One Slide

    /// The heading and the text of `slide`, with `margins`, the lines its
    /// header and footer are read as, and its notes after them.
    private static func blocks(of slide: Slide, numbered: Bool, margins: [String], beginsWithPageBreak: Bool) -> [RTFBlock] {
        let title = tidied(slide.title)
        var heading = RTFParagraph()
        if beginsWithPageBreak { heading.inlines.append(.pageBreak(slide.number)) }
        // The page marker above is independent of what the heading says.
        // Never strip numbers the author typed into the title.
        let label = numbered ? SlideWording.heading(number: slide.number, title: title)
            : (title.isEmpty ? SlideWording.untitled : title)
        heading.inlines.append(words(label))

        var result: [RTFBlock] = [.heading(heading, level: 1)]
        result += slide.blocks.flatMap(blocks(of:))
        result += margins.map { .paragraph(RTFParagraph(inlines: [words($0)])) }
        let notes = slide.notes.flatMap(blocks(of:))
        if !notes.isEmpty {
            result.append(.paragraph(RTFParagraph(inlines: [words(SlideWording.speakerNotes)])))
            result += notes
        }
        return result
    }

    /// What is written for one thing a slide holds; nothing for one without
    /// words.
    private static func blocks(of block: SlideBlock) -> [RTFBlock] {
        switch block {
        case .paragraph(let paragraph):
            let text = tidied(paragraph.text)
            guard !text.isEmpty else { return [] }
            let written = RTFParagraph(inlines: [words(text)], listNumber: paragraph.number, numberStyle: paragraph.numberStyle)
            switch paragraph.list {
            case .none: return [.paragraph(written)]
            case .bulleted: return [.listItem(written, level: max(paragraph.level, 0), numbered: false)]
            case .numbered: return [.listItem(written, level: max(paragraph.level, 0), numbered: true)]
            }
        case .table(let rows):
            // A row at a time, its cells apart: "Port, Depth, Berths".
            return rows.compactMap { row -> RTFBlock? in
                let cells = row.map(tidied).filter { !$0.isEmpty }
                guard !cells.isEmpty else { return nil }
                return .paragraph(RTFParagraph(inlines: [words(cells.joined(separator: cellSeparator))]))
            }
        case .row(let cells, let labels):
            return [.paragraph(RTFParagraph(row: cells.map(tidied), labels: labels))]
        case .picture(let description):
            let text = block.isUndescribedPicture ? description : PictureMarkdown.words(description: description)
            return text.isEmpty ? [] : [.paragraph(RTFParagraph(inlines: [.picture(text)]))]
        }
    }

    // MARK: Words

    /// What parts the cells of a table's row, as a spreadsheet's are parted.
    package static let cellSeparator = SheetBookWriter.cellSeparator

    /// Adds `words`, a paragraph of a table's cell, to `cell`, the words of
    /// the cell so far, a space apart; nothing when no cell is open. The
    /// words are appended in place: a new string for each paragraph copies
    /// the whole cell again, and a cell of 200,000 paragraphs then takes
    /// seconds, and one of two million, minutes.
    package static func add(_ words: String, toCell cell: inout String?) {
        guard cell != nil else { return }
        if cell?.isEmpty == false { cell?.append(" ") }
        cell?.append(words)
    }

    /// `text` as plain words of the book: no emphasis and no size.
    private static func words(_ text: String) -> RTFInline {
        .text(text, bold: false, italic: false, size: 0)
    }

    /// What begins each note Office adds, in English, to the alternative
    /// text it writes for a picture by itself: "A dog on a beach Description
    /// automatically generated", at times "… with medium confidence", and,
    /// from Microsoft 365 since 2024, "A dog on a beach AI-generated content
    /// may be incorrect."
    private static let machineNotes = [
        "Description automatically generated", // l10n: no (text Office writes into a file, matched to leave it out)
        "AI-generated content may be incorrect", // l10n: no (text Office writes into a file, matched to leave it out)
    ]

    /// File text, as quoted in Microsoft's PowerPoint accessibility and
    /// Reading Order instructions in each locale. The confidence variants
    /// also occur in Microsoft Learn's Power Apps and Surface image text.
    /// See the source links in imports-slides-sheets.md (FU118).
    private static let localizedMachineNotes = [
        "تم إنشاء الوصف تلقائيا", "الوصف المنشأ تلقائيا", // l10n: no (ar-sa Office metadata)
        "Автоматично генерирано описание", // l10n: no (bg-bg Office metadata)
        "Popis generován automaticky", "automaticky vygenerovaný popis", // l10n: no (cs-cz Office metadata)
        "Beskrivelse genereres automatisk", "beskrivelse, der genereres automatisk", // l10n: no (da-dk Office metadata)
        "Beschreibung automatisch generiert", "automatisch generierte Beschreibung", // l10n: no (de-de Office metadata)
        "Περιγραφή που δημιουργήθηκε αυτόματα", "Περιγραφή που δημιουργείται αυτόματα", // l10n: no (el-gr Office metadata)
        "Descripción generada automáticamente", "Descripción generada automáticamente con confianza media", // l10n: no (es-es Office metadata)
        "Kirjeldus genereeriti automaatselt", // l10n: no (et-ee Office metadata)
        "automaattisesti luotu kuvaus", // l10n: no (fi-fi Office metadata)
        "Description générée automatiquement", "description générée automatiquement avec un niveau de confiance moyen", "Description générée automatiquement avec une confiance moyenne", // l10n: no (fr-fr Office metadata)
        "Opis automatski generiran", "automatski generirani opis", // l10n: no (hr-hr Office metadata)
        "Leírás automatikusan generálva", // l10n: no (hu-hu Office metadata)
        "Deskripsi dibuat secara otomatis", "Deskripsi yang dibuat secara otomatis", // l10n: no (id-id Office metadata)
        "Descrizione generata automaticamente", // l10n: no (it-it Office metadata)
        "自動的に生成された説明", // l10n: no (ja-jp Office metadata)
        "설명이 자동으로 생성됨", "자동으로 생성된 설명", // l10n: no (ko-kr Office metadata)
        "Aprašas automatiškai generuojamas", // l10n: no (lt-lt Office metadata)
        "Apraksts automātiski ģenerēts", // l10n: no (lv-lv Office metadata)
        "Beskrivelse automatisk generert", "Beskrivelse genereres automatisk", // l10n: no (nb-no Office metadata)
        "Beschrijving automatisch gegenereerd", "automatisch gegenereerde beschrijving", // l10n: no (nl-nl Office metadata)
        "Automatycznie wygenerowano opis", "Opis wygenerowany automatycznie", // l10n: no (pl-pl Office metadata)
        "Descrição gerada automaticamente", "Descrição gerada automaticamente com confiança média", // l10n: no (pt-br Office metadata)
        "Descriere generată automat", "Descrierea generată automat", // l10n: no (ro-ro Office metadata)
        "Описание автоматически создается", "автоматически сгенерированное описание", // l10n: no (ru-ru Office metadata)
        "Popis sa automaticky vygeneroval", "automaticky generovaný popis", // l10n: no (sk-sk Office metadata)
        "Opis je samodejno ustvarjen", "samodejno ustvarjen opis", // l10n: no (sl-si Office metadata)
        "Opis je automatski generisan", "opis koji je automatski generisan", // l10n: no (sr-latn-rs Office metadata)
        "Beskrivning genereras automatiskt", // l10n: no (sv-se Office metadata)
        "คําอธิบายที่สร้างขึ้นโดยอัตโนมัติ", "คําอธิบาย ที่สร้างขึ้นโดยอัตโนมัติ", // l10n: no (th-th Office metadata)
        "Açıklama otomatik olarak oluşturuldu", // l10n: no (tr-tr Office metadata)
        "Опис автоматично створюється", "автоматично згенерований опис", // l10n: no (uk-ua Office metadata)
        "Mô tả được tạo tự động", // l10n: no (vi-vn Office metadata)
        "自动生成的说明", "自动生成的描述", "自动生成的描述，具有中等置信度", // l10n: no (zh-cn Office metadata)
        "描述自動生成", "自動產生的描述", // l10n: no (zh-tw Office metadata)
    ]

    /// The start of a whole localized Office note at the end of a picture
    /// description. A similar phrase in the author's sentence leaves every
    /// word intact. A full stop can separate sentences without a space.
    package static func localizedNoteStart(in description: String) -> String.Index? {
        var body = description[...]
        if body.last == "." || body.last == "。" { body = body.dropLast() }
        guard !body.isEmpty else { return nil }
        for note in localizedMachineNotes {
            guard let match = body.range(of: note, options: [.caseInsensitive, .backwards, .anchored]) else { continue }
            if let before = body[..<match.lowerBound].last, !before.isWhitespace, before != "。" { continue }
            return match.lowerBound
        }
        return nil
    }

    /// `description`, tidied, without Office's own note that a machine wrote
    /// it, and whatever follows the note: the listener hears the picture's
    /// description, and not the same sentence after every picture of a deck.
    /// A description that is only the note says nothing.
    package static func withoutMachineNote(_ description: String) -> String {
        // The first note found, whichever it is, ends the description.
        let starts = machineNotes.compactMap { description.range(of: $0, options: .caseInsensitive)?.lowerBound }
        guard let noteStart = starts.min() ?? localizedNoteStart(in: description) else { return description }
        return tidied(String(description[..<noteStart]))
    }

    /// `text` with every run of white space (line breaks, tabs, and the
    /// vertical tab PowerPoint keeps for a line break within a title) made
    /// one space, and none at its ends.
    package static func tidied(_ text: String) -> String {
        text.whitespaceCollapsed
    }
}
