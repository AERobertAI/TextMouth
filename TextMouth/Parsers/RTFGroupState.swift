import Foundation

// MARK: - Destinations

/// Where the text of a group goes (FMT47). A group's destination is set by
/// its first control word (or, after `\*`, the word that follows); a group
/// inside another keeps its parent's.
package enum RTFDestination: Equatable {
    /// The body of the document: text becomes paragraphs.
    case body
    /// Read by nobody: objects, footnote separators, stray field instructions, and
    /// every `\*` destination not known here. Headers, footers and comments
    /// too, unless the reader was asked for them (`MarginReading`).
    case skipped
    /// A field's instruction, which can give what the field shows a link, but
    /// is never run or read as part of the document.
    case fieldInstruction
    /// A picture or file that Cocoa's writer attaches to the text
    /// (`\NeXTGraphic`, `\NeXTPlainFile`): read by nobody, and followed in
    /// the text around it by one character that stands for it.
    case attachment
    /// A drawing shape (`\shp`, `\shpgrp`, `\do`), whose pictures are read
    /// by nobody; its text box (`\shptxt`) is the body of the document set in
    /// a frame, so it is read, and a shape without one is read as its
    /// description (`wzDescription`).
    case shape
    /// A picture in the line (`\pict`, and `\*\shppict`, whose older copy
    /// `\nonshppict` is skipped): its data is read by nobody, and its
    /// description is read.
    case picture
    /// The name of one property of a shape or picture (`\sn`).
    case propertyName
    /// The value of that property (`\sv`).
    case propertyValue
    /// The font table, read for its fonts' character sets.
    case fontTable
    /// The style sheet, whose groups are style definitions.
    case styleSheet
    /// One style definition inside the style sheet.
    case styleEntry
    /// The `\info` group, whose `\title` and `\author` are read.
    case info
    /// The document's `\title`.
    case title
    /// The document's `\author`.
    case author
    /// The list table and the list override table.
    case listTable
    /// The number or bullet a list item shows (`\listtext`, `\pntext`, and
    /// `\tmlisttext` of TextMouth's own export), read only to learn which
    /// kind of list it is and the item's number, and never read aloud.
    case listText
    /// The text of a shape's text box (`\shptxt`, `\dptxbxtext`): the body of the
    /// document set in a frame, read right after the paragraph that holds the
    /// shape's anchor.
    case box
    /// A footnote or an endnote (`\footnote`, with `\ftnalt` for an
    /// endnote): its text is read after the main text, in the order the file
    /// keeps the notes. Its group's text is the body of the document, set
    /// apart. (Started by the interpreter, which knows whether the note's
    /// reference is read; no name leads here.)
    case note
    /// A comment on the document (`\annotation`), read after the notes when
    /// comments are read (DR15), and the name of who wrote it
    /// (`\atnauthor`). Started by the interpreter, as a note is.
    case comment
    case commentAuthor
    /// A header or a footer (`\header` and the rest), when they are read
    /// (DR16); a field in one (`\field`), whose code (`\fldinst`) says
    /// whether it is the page's number, and whose result is the header's own
    /// text. Started by the interpreter, which gathers them (`RTFMargins`).
    case margin
    case marginField
    case marginFieldCode

    /// Whether the text of the destination itself is read by nobody: skipped
    /// groups, attachments, and the data of shapes and pictures, whose text
    /// boxes and descriptions are destinations of their own.
    package var isUnread: Bool {
        self == .skipped || self == .attachment || self == .shape || self == .picture
    }

    /// Whether the text of the destination is the document's own words,
    /// set in paragraphs: the body, a note, a text box, and a comment.
    package var isBody: Bool {
        self == .body || self == .note || self == .box || self == .comment
    }

    /// Whether it is a header or footer that is read, or a field in one.
    var isMargin: Bool {
        self == .margin || self == .marginField || self == .marginFieldCode
    }

    /// The destination the control word `name` starts when it is the first
    /// word of a group (or follows `\*`), or nil for a word that is not a
    /// destination.
    package static func named(_ name: String) -> RTFDestination? {
        known[name]
    }

    /// The destinations this reader knows by name. `\upr` and `\ud` are
    /// deliberately not among them: `{\upr{ANSI}{\*\ud{Unicode}}}` holds the
    /// same words twice, and the reader reads the ANSI branch (the `\upr`
    /// group takes its parent's destination) and skips the `\*\ud` branch as
    /// an unknown starred destination, as textutil's reading does.
    private static let known: [String: RTFDestination] = {
        var table: [String: RTFDestination] = [
            "rtf": .body, "field": .body, "fldrslt": .body,
            "fonttbl": .fontTable, "stylesheet": .styleSheet, "info": .info,
            "listtable": .listTable, "listoverridetable": .listTable,
            "listtext": .listText, "pntext": .listText, "tmlisttext": .listText,
            "NeXTGraphic": .attachment, "NeXTPlainFile": .attachment,
            "shp": .shape, "shpgrp": .shape, "do": .shape,
            "pict": .picture, "shppict": .picture
        ]
        // Destinations that hold nothing a listener should hear, unless the
        // interpreter was asked for headers and footers, or for comments.
        let skippedNames = [
            "colortbl", "object", "header", "headerl", "headerr", "headerf",
            "footer", "footerl", "footerr", "footerf", "fldinst",
            "annotation", "comment", "atnauthor", "atndate", "atnid", "atnref", "atntime",
            "atrfend", "atrfstart", "bkmkstart", "bkmkend", "private",
            "nonshppict", "falt", "panose", "fontemb", "fontfile",
            "filetbl", "generator", "themedata", "colorschememapping", "datastore",
            "latentstyles", "xmlnstbl", "rsidtbl", "revtbl", "protusertbl", "userprops",
            "pgdsctbl", "template", "tc", "tcn", "xe", "txe", "rxe", "ftnsep", "ftnsepc",
            "ftncn", "aftnsep", "aftnsepc", "aftncn", "pn", "pntxta", "pntxtb",
            "nonesttables", "wgrffmtfilter", "mmathPr", "mathPr",
            "listpicture", "stylerestrictions", "sp", "shpinst"
        ]
        for name in skippedNames { table[name] = .skipped }
        return table
    }()
}

// MARK: - Paragraph and Character State

/// The paragraph properties in force, which `\pard` resets and a group's end
/// restores.
package struct RTFParagraphProperties: Equatable {
    /// The paragraph style, `\sN`.
    package var style: Int?
    /// The paragraph's own `\outlinelevelN`, which wins over its style's.
    package var outlineLevel: Int?
    /// The list override the paragraph is in, `\lsN`.
    package var listOverride: Int?
    /// The paragraph's level in its list, `\ilvlN`.
    package var listLevel = 0
    /// How deep in tables the paragraph is, `\itapN`: 0 outside them, 1 in a
    /// cell (`\intbl`), 2 in a cell of a table in a cell.
    package var tableDepth = 0
    /// Whether a line is drawn above or below the paragraph, `\brdrt` and `\brdrb`.
    var hasLine = false
}

/// Everything a group inherits from the group around it and gives back when
/// it ends (FMT47): the destination, the character formatting, and the
/// paragraph properties.
package struct RTFGroupState: Equatable {
    /// Where the group's text goes.
    package var destination = RTFDestination.body
    /// Whether the group is in a field, `\field`, beside what the field shows.
    var isInField = false
    /// Whether the group is in what a field shows, `\fldrslt`.
    package var isInFieldResult = false
    /// The enclosing hyperlink's address, inherited by its result's groups
    /// even across a reset of character formatting.
    var link: String?
    /// Bold, `\b`.
    package var isBold = false
    /// Italic, `\i`.
    package var isItalic = false
    /// Hidden text, `\v`, which is not read.
    package var isHidden = false
    /// Text a tracked change deleted or moved away, `\deleted` and `\mvf`,
    /// which is not read (text a change inserted, `\revised`, is, and moved
    /// text is read where it was moved to, `\mvt`). Microsoft's table lists
    /// `\deleted` with the character formatting properties, so `\plain`
    /// brings the text back, as the group that set it ending, or `\deleted0`,
    /// does.
    package var isDeleted = false
    /// The font size in half points, `\fsN`; 24 (12 points) until set.
    package var fontSize = RTFGroupState.defaultFontSize
    /// The font in force, `\fN`; nil until one is set, when the default
    /// font (`\deffN`) applies.
    package var font: Int?
    /// How many characters follow each `\uN` as its fallback, `\ucN`.
    package var unicodeSkip = 1
    /// The paragraph properties.
    package var paragraph = RTFParagraphProperties()

    /// The font size `\plain` and a new document use: 12 points.
    package static let defaultFontSize = 24

    /// Whether the text now is read by nobody: hidden by `\v`, or deleted
    /// by a tracked change. One place for the rule, so that the words, the
    /// line breaks, the page and section breaks, and the notes referred to
    /// all follow it. (A paragraph mark is not read in any case.)
    package var isUnreadRun: Bool { isHidden || isDeleted }

    /// `\plain`: the character formatting back to its defaults. (The
    /// paragraph's properties and the destination are not character
    /// formatting.)
    package mutating func resetCharacterFormatting() {
        isBold = false
        isItalic = false
        isHidden = false
        isDeleted = false
        fontSize = Self.defaultFontSize
        font = nil
    }
}
