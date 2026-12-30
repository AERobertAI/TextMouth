import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers
@testable import TextMouthSearch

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

    /// Mac plain text and Formatted Text share the same chapter-direction rule
    /// (`ExportTextDirection.isRightToLeft(language:chapterText:)`) regardless
    /// of the interface language.
    func testReaderTextAreaBookLayoutDirectionFollowsBookLanguageAndText() {
        XCTAssertTrue(ExportTextDirection.isRightToLeft(language: "ar", chapterText: "1. Chapter"))
        XCTAssertFalse(ExportTextDirection.isRightToLeft(language: "en", chapterText: "مرحبا"))
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "ar", chapterText: "1. Chapter"), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "he", chapterText: "1. Chapter"), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, chapterText: "مرحبا بالعالم."), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, chapterText: "שלום עולם."), .rightToLeft)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: "en", chapterText: "مرحبا"), .leftToRight)
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(language: nil, chapterText: "Hello world."), .leftToRight)
    }

    /// An untagged chapter that opens in English stays left-to-right even when
    /// the reader's moving text window begins inside an Arabic quotation.
    func testReaderTextAreaKeepsChapterDirectionWhenWindowOpensWithArabicQuote() {
        let englishLead = "Opening in English.\n\n" + String(repeating: "English paragraph text here.\n\n", count: 800)
        let arabicQuote = String(repeating: "مرحبا بالعالم في هذا الاقتباس.\n\n", count: 800)
        let chapterText = englishLead + arabicQuote
        let reader = ReaderTextFixtures.reader(showing: chapterText)
        defer { reader.close() }

        let offsetInsideArabic = chapterText.utf16.count - 500
        reader.refreshPlaybackUI(chapterIndex: 0, offset: offsetInsideArabic, forceVisibleTextRefresh: true)

        XCTAssertTrue(
            ExportTextDirection.opensFromTheRight(reader.displayVisibleTextWindow),
            "Expected visible window to begin inside the Arabic quotation: \(reader.displayVisibleTextWindow.prefix(60))"
        )
        XCTAssertEqual(ReaderTextArea.bookLayoutDirection(for: reader), .leftToRight)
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

    // MARK: - Bidi Isolates (U+2068 / U+2069) for Assembled Strings and Snippets

    /// Joining mixed numbers, Latin titles, and Arabic words in RTL wraps each
    /// piece in FSI/PDI (U+2068...U+2069), while English output stays unchanged.
    func testAssembledStringsIsolatePiecesInRTL() {
        // English stays byte-for-byte unchanged.
        XCTAssertEqual(SentenceWording.commaJoined(["Moby-Dick", "1984", "42%"]), "Moby-Dick, 1984, 42%")
        XCTAssertEqual(SentenceWording.labelled("1984", "Chapter 1"), "1984: Chapter 1")
        XCTAssertEqual(SentenceWording.semicolonJoined(["12", "Moby-Dick"]), "12; Moby-Dick")
        XCTAssertEqual(CountWording.quotedNames(["a.mp3", "b.mp3"]), "“a.mp3” and “b.mp3”")
        XCTAssertEqual(RecordingWording.folderName("Fiction/Sci-Fi"), "Library / Fiction / Sci-Fi")

        // Arabic isolates every piece including leading Latin titles and numbers.
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            let joined = SentenceWording.commaJoined(["Moby-Dick", "1984", "صفحة ١٢"])
            XCTAssertTrue(joined.contains("\u{2068}Moby-Dick\u{2069}"), joined)
            XCTAssertTrue(joined.contains("\u{2068}1984\u{2069}"), joined)
            XCTAssertTrue(joined.contains("\u{2068}صفحة ١٢\u{2069}"), joined)
            XCTAssertFalse(joined.contains("\u{2068}\u{2068}"), "Should not stack nested isolates across commas: \(joined)")

            let labelled = SentenceWording.labelled("1984", "الفصل ١")
            XCTAssertTrue(labelled.contains("\u{2068}1984\u{2069}"), labelled)
            XCTAssertTrue(labelled.contains("\u{2068}الفصل ١\u{2069}"), labelled)

            let semi = SentenceWording.semicolonJoined(["12", "Moby-Dick"])
            XCTAssertTrue(semi.contains("\u{2068}12\u{2069}"), semi)
            XCTAssertTrue(semi.contains("\u{2068}Moby-Dick\u{2069}"), semi)

            let quoted = CountWording.quotedNames(["a.mp3", "b.mp3"])
            XCTAssertTrue(quoted.contains("\u{2068}“a.mp3”\u{2069}"), quoted)
            XCTAssertTrue(quoted.contains("\u{2068}“b.mp3”\u{2069}"), quoted)

            let folder = RecordingWording.folderName("Fiction/Sci-Fi")
            XCTAssertTrue(folder.contains("\u{2068}Fiction\u{2069} / \u{2068}Sci-Fi\u{2069}"), folder)
        }
    }

    /// `SentenceWording.isolated` leaves a string unchanged only when one
    /// isolate pair spans the whole string; two separate isolates such as
    /// `"a: b"` (`\u{2068}a\u{2069}: \u{2068}b\u{2069}`) still get wrapped.
    func testIsolatedOnlySkipsSingleWholeSpanningIsolate() {
        let twoIsolates = "\u{2068}a\u{2069}: \u{2068}b\u{2069}"
        let wrappedTwo = SentenceWording.isolated(twoIsolates)
        XCTAssertEqual(wrappedTwo, "\u{2068}\(twoIsolates)\u{2069}")
        // Wrapping a second time is idempotent once one outer pair spans the whole string.
        XCTAssertEqual(SentenceWording.isolated(wrappedTwo), wrappedTwo)

        // Single whole-spanning isolates (FSI or LRI) stay unchanged.
        XCTAssertEqual(SentenceWording.isolated("\u{2068}hello\u{2069}"), "\u{2068}hello\u{2069}")
        XCTAssertEqual(SentenceWording.isolated("\u{2066}\u{2318}\u{2192}\u{2069}"), "\u{2066}\u{2318}\u{2192}\u{2069}")
        // Unbalanced opener is not a single complete isolate.
        XCTAssertEqual(SentenceWording.isolated("\u{2068}\u{2068}a\u{2069}"), "\u{2068}\u{2068}\u{2068}a\u{2069}\u{2069}")

        // Real labelled pair in RTL holds two isolates and must be wrapped when nested in another join.
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            let labelled = SentenceWording.labelled("a", "b")
            XCTAssertEqual(SentenceWording.isolated(labelled), "\u{2068}\(labelled)\u{2069}")
        }
    }

    /// `SentenceWording.simplePairSeparator(in:)` extracts the literal separator
    /// from standard two-part templates and rejects reordered or percent-bearing
    /// patterns so those fall back to Foundation's formatter.
    func testSimplePairSeparatorAcceptsStandardPatternsAndRejectsCustomOnes() {
        XCTAssertEqual(SentenceWording.simplePairSeparator(in: "%@, %@"), ", ")
        XCTAssertEqual(SentenceWording.simplePairSeparator(in: "%1$@، %2$@"), "، ")
        XCTAssertEqual(SentenceWording.simplePairSeparator(in: "%1$@、%2$@"), "、")
        XCTAssertEqual(SentenceWording.simplePairSeparator(in: "%1$@%2$@"), "")
        XCTAssertNil(SentenceWording.simplePairSeparator(in: "%2$@, %1$@"))
        XCTAssertNil(SentenceWording.simplePairSeparator(in: "%1$@ %% %2$@"))
        XCTAssertNil(SentenceWording.simplePairSeparator(in: "%1$@ %@"))
        XCTAssertNil(SentenceWording.simplePairSeparator(in: "%@"))
    }

    /// The iPhone's Where Am I?, both apps' heading jump and the line about Recently Deleted put the language's own comma
    /// between their parts, each of which keeps its direction. They had English's comma in every language.
    func testTheListsThatAListenerHearsUseTheLanguagesComma() {
        let place = PhoneWhereAmIParts(
            heading: "The Battle", remainingInHeading: nil, pageLabel: "", timeIntoRecording: nil, percentComplete: 30,
            timeRemaining: 10_800, speed: nil, isFinished: true
        )
        let group = Heading(level: 1, text: "Season One", chapterIndex: 0, characterOffset: 0)
        let track = Heading(level: 2, text: "Elegy", chapterIndex: 0, characterOffset: 0)
        /// What each of the three says now.
        func heard() -> [String] {
            [
                PhoneReaderControls.whereAmIValue(place),
                ReaderViewModel.headingAnnouncement(arrivingAt: track, in: [group, track]),
                RecentlyDeletedBooks().summary,
            ]
        }
        XCTAssertEqual(heard().prefix(2), ["The Battle, Finished", "Heading: Season One, Elegy"])
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            for words in heard() {
                XCTAssertTrue(words.contains("\u{2069}، \u{2068}"), words)
                XCTAssertFalse(words.contains(", "), words)
            }
        }
        InterfaceLanguage.withScope(language: "ja", region: "JP") {
            for words in heard() { XCTAssertTrue(words.contains("、") && !words.contains(", "), words) }
        }
    }

    /// Displayed search snippets isolate their text and ellipses with FSI/PDI
    /// whenever snippet direction differs from interface direction, and leave
    /// same-direction snippets unchanged.
    func testDisplayedSearchSnippetIsolatesOppositeDirection() {
        let english = "...hello world..."
        let arabic = "...مرحبا بالعالم..."
        let hebrew = "...שלום עולם..."

        // In English (LTR) interface: English stays plain, Arabic/Hebrew get FSI/PDI.
        XCTAssertEqual(BookTextSearch.displayedSnippet(english), english)
        XCTAssertEqual(BookTextSearch.displayedSnippet(arabic), "\u{2068}\(arabic)\u{2069}")
        XCTAssertEqual(BookTextSearch.displayedSnippet(hebrew), "\u{2068}\(hebrew)\u{2069}")

        // In Arabic (RTL) interface: Arabic stays plain, English gets FSI/PDI.
        InterfaceLanguage.withScope(language: "ar", region: "US") {
            XCTAssertEqual(BookTextSearch.displayedSnippet(arabic), arabic)
            XCTAssertEqual(BookTextSearch.displayedSnippet(english), "\u{2068}\(english)\u{2069}")
        }
    }
}
