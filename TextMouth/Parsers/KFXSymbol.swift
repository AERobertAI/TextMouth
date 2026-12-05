import Foundation

/// The numbers of KFX's shared symbols that the reader uses, named by what
/// they mean here. Each is a field of a struct, a fragment type, or a value,
/// by its number in the shared table `YJ_symbols` (KFX-FORMAT-NOTES-2026-11-05.md,
/// parts 5 to 10); a number that no part of the notes explains is not here.
package enum KFXSymbol {

    // MARK: Fragment types

    /// Document data: the reading orders, among other things.
    package static let documentData = 538
    /// The flat metadata fragment of older books; also holds reading orders.
    package static let flatMetadata = 258
    /// The categorized book metadata (title, author, language, capabilities).
    package static let bookMetadata = 490
    /// A section: a page template list that names a storyline.
    package static let section = 260
    /// A storyline: the tree of nodes that holds a section's text.
    package static let storyline = 259
    /// A content fragment: a list of strings the nodes point into.
    package static let content = 145
    /// A style: the properties a node or run names.
    package static let style = 157
    /// An anchor: a name for a position or a web address.
    package static let anchor = 266
    /// Book navigation: contents, landmarks, page list, headings.
    package static let navigation = 389

    // MARK: Fields of document data and metadata

    /// The reading orders (a list), in document data and in flat metadata.
    package static let readingOrders = 169
    /// A reading order's name.
    package static let readingOrderName = 178
    /// A reading order's section names, in order.
    package static let readingOrderSections = 170
    /// The reading order that is the book's default.
    package static let defaultReadingOrder = 351
    /// The categories of book metadata (a list).
    package static let metadataCategories = 491
    /// A metadata category's name.
    package static let categoryName = 495
    /// A metadata category's entries (a list of key and value structs).
    package static let categoryEntries = 258
    /// An entry's key.
    package static let entryKey = 492
    /// An entry's value.
    package static let entryValue = 307
    /// The flat metadata fragment's title, author, and language fields.
    package static let flatTitle = 153
    package static let flatAuthor = 222
    package static let flatLanguage = 10
    /// Document data's field that marks comic panel mode.
    package static let comicPanels = 665

    // MARK: Fields of sections and storylines

    /// A section's page templates (a list).
    package static let pageTemplates = 141
    /// A page template's (or a node's) storyline name.
    package static let storylineName = 176
    /// A storyline's nodes (a list).
    package static let nodes = 146

    // MARK: Fields of nodes

    /// A node's position id.
    package static let nodeID = 155
    /// A node's type.
    package static let nodeType = 159
    /// A node's style name (and a run's).
    package static let styleName = 157
    /// A node's text: a string, or a pointer into a content fragment.
    package static let text = 145
    /// A node's children (a list), the same number as `nodes`.
    package static let children = 146
    /// A node's style runs (a list).
    package static let runs = 142
    /// A node's heading level (an integer).
    package static let headingLevel = 790
    /// A node's alternative text.
    package static let altText = 584
    /// A node's render mode.
    package static let renderMode = 601
    /// A node's classification (footnote, endnote, and so on).
    package static let classification = 615
    /// A node's list style.
    package static let listStyle = 100
    /// The name field of a content pointer (the system symbol `name`).
    package static let contentName = 4
    /// The index field of a content pointer.
    package static let contentIndex = 403

    // MARK: Fields of runs

    /// A run's first code point.
    package static let runStart = 143
    /// A run's length in code points.
    package static let runLength = 144
    /// A run's link: the name of an anchor.
    package static let runLink = 179
    // MARK: Fields of content fragments, styles, anchors

    /// A content fragment's strings.
    package static let contentStrings = 146
    /// A style's weight.
    package static let fontWeight = 13
    /// A style's slant.
    package static let fontStyle = 12
    /// A style's list of layout hints.
    package static let layoutHints = 761
    /// The layout hint that marks a heading.
    package static let headingHint = 760
    /// An anchor's position (a struct of node id and offset).
    package static let anchorPosition = 183
    /// An anchor's web address.
    package static let anchorURL = 186
    /// A position's node id.
    package static let positionNode = 155
    /// A position's offset in code points.
    package static let positionOffset = 143

    // MARK: Values: node types

    package static let textBlock = 269
    package static let container = 270
    package static let image = 271
    package static let vectorGraphic = 272
    package static let plugin = 274
    package static let list = 276
    package static let listItem = 277
    package static let table = 278
    package static let tableHead = 151
    package static let tableBody = 454
    package static let tableFoot = 455
    package static let tableRow = 279
    package static let rule = 596
    package static let hiddenContent = 439

    // MARK: Values: styles, render modes, classifications

    /// The numbered list styles: decimal (`$343`), upper Roman (`$345`), and
    /// lower alpha (`$346`); `$340` to `$342` are bullets by depth.
    package static let orderedListStyles: Set<Int> = [343, 345, 346]
    /// The content features fragment, and its list of features.
    package static let contentFeatures = 585
    package static let featureList = 590
    /// A page template's layout: fixed, magazine, scale-fit, and spread
    /// layouts are not flowing text.
    package static let templateLayout = 156
    package static let nonFlowingLayouts: Set<Int> = [324, 325, 326, 437]
    /// The field a floated block carries.
    package static let floatMarker = 658
    /// A node's annotations (a list), as math carries its spoken form.
    package static let annotations = 683
    /// An annotation's kind.
    package static let annotationKind = 687
    /// The annotation kind that is a node's accessible name (the same number
    /// as the alt text of a picture).
    package static let accessibleName = 584
    /// The annotation kind that holds a formula's MathML.
    package static let mathML = 690
    /// The classification of a table's caption.
    package static let caption = 453
    /// An inline fragment: a node that a children list names rather than holds.
    package static let inlineFragment = 608
    /// Weights from 700 up: the bold ones of the hundreds `$355` (100) to
    /// `$363` (900), where `$361` is bold.
    package static let boldWeights: Set<Int> = [361, 362, 363]
    /// Slants: italic and oblique.
    package static let italicStyles: Set<Int> = [382, 381]
    /// Inline render mode: the node flows within its line.
    package static let inlineRender = 283
}
