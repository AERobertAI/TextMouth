import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Right-to-left layout, controls, directions, and bidi isolation tests (Q18).
@MainActor
final class RightToLeftLayoutTests: XCTestCase {
    // MARK: - Helpers

    /// Finds the first descendant view of `root` matching `T`.
    private func firstDescendant<T: NSView>(of type: T.Type, in root: NSView) -> T? {
        var stack: [NSView] = [root]
        while let current = stack.popLast() {
            if let match = current as? T { return match }
            stack.append(contentsOf: current.subviews.reversed())
        }
        return nil
    }

    /// Creates a synthetic keyDown event for the given macOS virtual key code.
    private func keyDownEvent(keyCode: UInt16) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: keyCode
            ),
            "Could not build keyDown event for keyCode \(keyCode)"
        )
    }

    // MARK: - HintedSlider / SteppedSlider

    /// Hosting `HintedSlider` in a right-to-left environment sets the AppKit
    /// slider's `userInterfaceLayoutDirection` to `.rightToLeft`, and keeps
    /// `.leftToRight` in a left-to-right environment.
    func testHintedSliderFollowsLayoutDirection() throws {
        for (direction, expected) in [
            (LayoutDirection.rightToLeft, NSUserInterfaceLayoutDirection.rightToLeft),
            (LayoutDirection.leftToRight, NSUserInterfaceLayoutDirection.leftToRight),
        ] {
            var value = 1.0
            let binding = Binding(get: { value }, set: { value = $0 })
            let view = HintedSlider(
                value: binding,
                range: 0.5...2.0,
                step: 0.1,
                label: "Speed",
                spokenValue: "1.0x",
                hint: "Adjusts speed"
            )
            .environment(\.layoutDirection, direction)

            let controller = NSHostingController(rootView: view)
            _ = controller.sizeThatFits(in: NSSize(width: 240, height: 32))
            controller.view.layoutSubtreeIfNeeded()

            let slider = try XCTUnwrap(
                firstDescendant(of: SteppedSlider.self, in: controller.view),
                "Expected a SteppedSlider inside HintedSlider for \(direction)"
            )
            XCTAssertEqual(slider.userInterfaceLayoutDirection, expected)
        }
    }

    /// In right-to-left layout, Left Arrow moves toward the visual max (increments)
    /// and Right Arrow moves toward the visual min (decrements), while Up still
    /// increments, Down still decrements, and VoiceOver increment/decrement stay unchanged.
    func testSteppedSliderHorizontalArrowKeysMirrorInRTL() throws {
        let rtl = SteppedSlider(value: 1.0, minValue: 0.5, maxValue: 2.0, target: nil, action: nil)
        rtl.step = 0.25
        rtl.userInterfaceLayoutDirection = .rightToLeft

        // Left Arrow (123) increments in RTL.
        rtl.keyDown(with: try keyDownEvent(keyCode: 123))
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        // Right Arrow (124) decrements in RTL.
        rtl.keyDown(with: try keyDownEvent(keyCode: 124))
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)
        // Up Arrow (126) still increments, Down Arrow (125) still decrements.
        rtl.keyDown(with: try keyDownEvent(keyCode: 126))
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        rtl.keyDown(with: try keyDownEvent(keyCode: 125))
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)
        // VoiceOver increment/decrement stay logical (+1 / -1).
        XCTAssertTrue(rtl.accessibilityPerformIncrement())
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        XCTAssertTrue(rtl.accessibilityPerformDecrement())
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)

        // Contrast with LTR: Right Arrow increments, Left Arrow decrements.
        let ltr = SteppedSlider(value: 1.0, minValue: 0.5, maxValue: 2.0, target: nil, action: nil)
        ltr.step = 0.25
        ltr.userInterfaceLayoutDirection = .leftToRight
        ltr.keyDown(with: try keyDownEvent(keyCode: 124))
        XCTAssertEqual(ltr.doubleValue, 1.25, accuracy: 0.0001)
        ltr.keyDown(with: try keyDownEvent(keyCode: 123))
        XCTAssertEqual(ltr.doubleValue, 1.0, accuracy: 0.0001)
    }

    // MARK: - Keyboard Shortcut Text

    /// Shortcut display strings keep neutral modifier and arrow symbols in
    /// left-to-right order inside right-to-left interfaces via LRI/PDI, while
    /// English stays unchanged.
    func testKeyBindingDisplayStringIsolatesChordInRTL() {
        let arrow = KeyBinding(key: "rightArrow", command: true)
        let bracket = KeyBinding(key: "[", command: true)
        let full = KeyBinding(key: "b", command: true, option: true, shift: true, control: true)
        let doublePress = KeyBinding(key: "i", command: true, isDoublePress: true)

        XCTAssertEqual(arrow.displayString, "\u{2318}\u{2192}")
        XCTAssertEqual(bracket.displayString, "\u{2318}[")
        XCTAssertEqual(full.displayString, "\u{2303}\u{2325}\u{21E7}\u{2318}B")
        XCTAssertEqual(doublePress.displayString, "\u{2318}I twice")

        for language in ["ar", "he", "fa", "ur"] {
            InterfaceLanguage.$scopedLanguage.withValue(language) {
                XCTAssertEqual(arrow.displayString, "\u{2066}\u{2318}\u{2192}\u{2069}", language)
                XCTAssertEqual(bracket.displayString, "\u{2066}\u{2318}[\u{2069}", language)
                XCTAssertEqual(full.displayString, "\u{2066}\u{2303}\u{2325}\u{21E7}\u{2318}B\u{2069}", language)
                XCTAssertTrue(doublePress.displayString.contains("\u{2066}\u{2318}I\u{2069}"), "\(language): \(doublePress.displayString)")
            }
        }
    }

    // MARK: - Directional SF Symbols

    /// Breadcrumb separator, substitution arrow, and paragraph skip icons use
    /// logical SF Symbol names that mirror in RTL instead of fixed .left/.right.
    func testDirectionalSymbolsUseLogicalNames() {
        XCTAssertEqual(BreadcrumbBar.separatorSymbol, "chevron.forward")
        XCTAssertEqual(SubstitutionRuleRow.replacementArrowSymbol, "arrow.forward")
        XCTAssertEqual(SkipUnit.paragraph.iconName(forward: false), "text.justify.leading")
        XCTAssertEqual(SkipUnit.paragraph.iconName(forward: true), "text.justify.trailing")
        for symbol in [
            BreadcrumbBar.separatorSymbol,
            SubstitutionRuleRow.replacementArrowSymbol,
            SkipUnit.paragraph.iconName(forward: false),
            SkipUnit.paragraph.iconName(forward: true),
        ] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "Missing SF Symbol: \(symbol)")
        }
    }

    // MARK: - Formatted Text Document Direction

    /// An Arabic or Hebrew book (declared by language or untagged RTL text)
    /// sets `dir="rtl"` on `<html>` so lists, blockquotes, tables, and figures
    /// inherit RTL, while English UI chrome (part buttons, page breaks) keeps
    /// `dir="ltr"`. An English book in an Arabic UI keeps `<html>` LTR and
    /// gives Arabic chrome `dir="rtl"`.
    func testFormattedChapterWriterSetsDocumentAndChromeDirection() {
        let englishLabels = FormattedChapterWriter.Labels(
            contentName: "Book content",
            pageBreak: "page break",
            pageName: { "Page \($0)" },
            previousPart: "Previous part",
            nextPart: "Next part",
            language: "en",
            goesOnBefore: true,
            goesOnAfter: true
        )
        let arabicLabels = FormattedChapterWriter.Labels(
            contentName: "محتوى الكتاب",
            pageBreak: "فاصل صفحة",
            pageName: { "صفحة \($0)" },
            previousPart: "الجزء السابق",
            nextPart: "الجزء التالي",
            language: "ar",
            goesOnBefore: true,
            goesOnAfter: true
        )

        // Tagged Hebrew book in English UI.
        let hebrewChapter = Chapter(
            title: "פרק א",
            text: "שלום עולם.",
            pages: [PageBreak(label: "1", characterOffset: 0)]
        )
        let hebrewInEnglish = FormattedChapterWriter.write(hebrewChapter, language: "he", labels: englishLabels, styleSheet: "").html
        XCTAssertTrue(hebrewInEnglish.hasPrefix("<!DOCTYPE html><html dir=\"rtl\" aria-label=\"Book content\">"), hebrewInEnglish)
        XCTAssertTrue(hebrewInEnglish.contains("<button id=\"tm-previous-part\" type=\"button\" lang=\"en\" dir=\"ltr\">"), hebrewInEnglish)
        XCTAssertTrue(hebrewInEnglish.contains("<span id=\"pg0\" lang=\"en\" dir=\"ltr\" role=\"doc-pagebreak\""), hebrewInEnglish)

        // Untagged Arabic book in English UI still gets dir="rtl" on <html>.
        let untaggedArabic = Chapter(title: "الفصل ١", text: "مرحبا بالعالم.")
        let untaggedHTML = FormattedChapterWriter.write(untaggedArabic, language: nil, labels: englishLabels, styleSheet: "").html
        XCTAssertTrue(untaggedHTML.hasPrefix("<!DOCTYPE html><html dir=\"rtl\" aria-label=\"Book content\">"), untaggedHTML)

        // English book in Arabic UI stays LTR on <html>, with dir="rtl" on Arabic chrome.
        let englishChapter = Chapter(
            title: "Chapter 1",
            text: "Hello world.",
            pages: [PageBreak(label: "1", characterOffset: 0)]
        )
        let englishInArabic = FormattedChapterWriter.write(englishChapter, language: "en", labels: arabicLabels, styleSheet: "").html
        XCTAssertTrue(englishInArabic.hasPrefix("<!DOCTYPE html><html aria-label=\"محتوى الكتاب\">"), englishInArabic)
        XCTAssertTrue(englishInArabic.contains("<button id=\"tm-previous-part\" type=\"button\" lang=\"ar\" dir=\"rtl\">"), englishInArabic)
        XCTAssertTrue(englishInArabic.contains("<span id=\"pg0\" lang=\"ar\" dir=\"rtl\" role=\"doc-pagebreak\""), englishInArabic)

        // English book in English UI keeps its original markup without extra dir attributes.
        let englishInEnglish = FormattedChapterWriter.write(englishChapter, language: nil, labels: englishLabels, styleSheet: "").html
        XCTAssertTrue(englishInEnglish.hasPrefix("<!DOCTYPE html><html aria-label=\"Book content\">"), englishInEnglish)
        XCTAssertTrue(englishInEnglish.contains("<button id=\"tm-previous-part\" type=\"button\">"), englishInEnglish)
        XCTAssertTrue(englishInEnglish.contains("<span id=\"pg0\" role=\"doc-pagebreak\""), englishInEnglish)
    }

    // MARK: - Plain Text and ReadOnlyTextArea Direction

    /// Mac plain text follows the book's reading direction (Arabic/Hebrew -> RTL,
    /// English -> LTR) regardless of the interface language.
    func testReaderTextAreaBookLayoutDirectionFollowsBookLanguageAndText() {
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "ar", text: "1. Chapter"), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "he", text: "1. Chapter"), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, text: "مرحبا بالعالم."), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, text: "שלום עולם."), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "en", text: "مرحبا"), .leftToRight)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, text: "Hello world."), .leftToRight)
    }

    /// Hosting `ReadOnlyTextArea` in RTL propagates layout direction to both
    /// `NSScrollView` and `NSTextView` while keeping natural paragraph direction.
    func testReadOnlyTextAreaFollowsLayoutDirectionWithNaturalParagraphs() throws {
        let view = ReadOnlyTextArea(text: "Hello\nمرحبا", label: "Description")
            .environment(\.layoutDirection, .rightToLeft)
        let controller = NSHostingController(rootView: view)
        _ = controller.sizeThatFits(in: NSSize(width: 300, height: 120))
        controller.view.layoutSubtreeIfNeeded()

        let scrollView = try XCTUnwrap(firstDescendant(of: NSScrollView.self, in: controller.view))
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        XCTAssertEqual(scrollView.userInterfaceLayoutDirection, .rightToLeft)
        XCTAssertEqual(textView.userInterfaceLayoutDirection, .rightToLeft)
        XCTAssertEqual(textView.alignment, .natural)
        XCTAssertEqual(textView.baseWritingDirection, .natural)
    }

    // MARK: - Go to Page with Arabic/Persian Digits and Bidi Controls

    /// Go to Page accepts Arabic-Indic and Persian digits for ASCII pages,
    /// ASCII digits for Arabic-Indic pages, and pasted labels wrapped in
    /// invisible direction controls.
    func testGoToPageMatchesArabicDigitsAndDirectionControls() {
        let asciiPages = BookPages(breaks: [
            PageBreak(label: "i", characterOffset: 0),
            PageBreak(label: "12", characterOffset: 100),
            PageBreak(label: "25", characterOffset: 200),
        ])
        XCTAssertEqual(JumpInputValidator.page("١٢", in: asciiPages, currentIndex: 0), .page(1))
        XCTAssertEqual(JumpInputValidator.page("۲۵", in: asciiPages, currentIndex: 0), .page(2))
        XCTAssertEqual(JumpInputValidator.page("\u{2068}12\u{2069}", in: asciiPages, currentIndex: 0), .page(1))
        XCTAssertEqual(JumpInputValidator.page("\u{200F}١٢\u{200F}", in: asciiPages, currentIndex: 0), .page(1))

        let arabicPages = BookPages(breaks: [
            PageBreak(label: "١", characterOffset: 0),
            PageBreak(label: "١٢", characterOffset: 100),
        ])
        XCTAssertEqual(JumpInputValidator.page("12", in: arabicPages, currentIndex: 0), .page(1))
        XCTAssertEqual(JumpInputValidator.page("١٢", in: arabicPages, currentIndex: 0), .page(1))
    }
}
