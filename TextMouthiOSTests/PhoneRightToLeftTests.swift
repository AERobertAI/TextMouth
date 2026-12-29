import SwiftUI
import TextMouthBase
import TextMouthParsers
import TextMouthSearch
import UIKit
import XCTest
@testable import TextMouth

/// Right-to-left layout, controls, directions, and bidi isolation tests on iOS (Q18).
@MainActor
final class PhoneRightToLeftTests: XCTestCase {
    // MARK: - UITraitCollection RTL Hosting

    /// Hosting `PhoneValueRow` in a right-to-left `UITraitCollection` lays out
    /// cleanly with positive height at both ordinary and accessibility text sizes.
    func testPhoneValueRowMeasuresCleanlyInRightToLeftTraitCollection() {
        let rtlTraits = UITraitCollection(layoutDirection: .rightToLeft)
        XCTAssertEqual(rtlTraits.layoutDirection, .rightToLeft)

        for size in [DynamicTypeSize.large, .accessibility3] {
            let view = PhoneValueRow(name: "لغة الواجهة", value: "العربية")
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.dynamicTypeSize, size)
            let controller = UIHostingController(rootView: view)
            controller.traitOverrides.layoutDirection = .rightToLeft
            let measured = controller.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
            XCTAssertGreaterThan(measured.height, 10, "Empty height in RTL at \(size)")
            XCTAssertLessThanOrEqual(measured.width, 300.5, "Overflowed width in RTL at \(size)")
        }
    }

    // MARK: - Keyboard Shortcut Text, Go to Page, Formatted Text, Bidi Isolation

    /// Shortcut chords isolate left-to-right in RTL interfaces on iOS too.
    func testKeyBindingDisplayStringIsolatesChordInRTL() {
        let arrow = KeyBinding(key: "rightArrow", command: true)
        XCTAssertEqual(arrow.displayString, "\u{2318}\u{2192}")
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            XCTAssertEqual(arrow.displayString, "\u{2066}\u{2318}\u{2192}\u{2069}")
        }
    }

    /// Go to Page accepts Arabic-Indic/Persian digits and strips direction controls on iOS.
    func testGoToPageAcceptsArabicDigitsAndDirectionControls() {
        let pages = BookPages(breaks: [
            PageBreak(label: "1", characterOffset: 0),
            PageBreak(label: "12", characterOffset: 100),
        ])
        XCTAssertEqual(JumpInputValidator.page("١٢", in: pages, currentIndex: 0), .page(1))
        XCTAssertEqual(JumpInputValidator.page("\u{2068}12\u{2069}", in: pages, currentIndex: 0), .page(1))
    }

    /// FormattedChapterWriter sets `dir="rtl"` for RTL books and isolates mismatched UI chrome on iOS.
    func testFormattedChapterWriterSetsRTLDocumentDirection() {
        let labels = FormattedChapterWriter.Labels(
            contentName: "Book content",
            pageBreak: "page break",
            pageName: { "Page \($0)" },
            previousPart: "Previous part",
            nextPart: "Next part",
            language: "en",
            goesOnBefore: true,
            goesOnAfter: false
        )
        let chapter = Chapter(title: "الفصل ١", text: "مرحبا بالعالم.")
        let html = FormattedChapterWriter.write(chapter, language: "ar", labels: labels, styleSheet: "").html
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html><html dir=\"rtl\" aria-label=\"Book content\">"), html)
        XCTAssertTrue(html.contains("<button id=\"tm-previous-part\" type=\"button\" lang=\"en\" dir=\"ltr\">"), html)
    }

    /// FormattedMarkdownWriter keeps `<math>` left to right inside an RTL chapter on iOS.
    func testFormattedMarkdownWriterIsolatesEquationsLeftToRightInRTL() throws {
        let formula = try HTMLToMarkdownConverter.convert("<p><math><msup><mi>x</mi><mn>2</mn></msup></math></p>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: "\(formula) هو مربع العدد.")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(
            parsed.chapter, structure: parsed.structure, language: "ar", styleSheet: ""
        ))
        XCTAssertTrue(page.html.contains("<html dir=\"rtl\""), page.html)
        XCTAssertTrue(page.html.contains("<math xmlns=\"http://www.w3.org/1998/Math/MathML\" dir=\"ltr\""), page.html)
    }

    /// Mixed-script assembled strings and opposite-direction search snippets carry FSI/PDI on iOS.
    func testBidiIsolationInAssembledStringsAndSnippets() {
        XCTAssertEqual(BookTextSearch.displayedSnippet("...مرحبا..."), "\u{2068}...مرحبا...\u{2069}")
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            let joined = SentenceWording.commaJoined(["Moby-Dick", "١٢ صفحة"])
            XCTAssertTrue(joined.contains("\u{2068}Moby-Dick\u{2069}"), joined)
            XCTAssertEqual(BookTextSearch.displayedSnippet("...hello..."), "\u{2068}...hello...\u{2069}")
        }
    }
}
