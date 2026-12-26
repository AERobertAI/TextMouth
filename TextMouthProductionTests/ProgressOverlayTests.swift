import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The progress overlay as VoiceOver meets it (TODO I05): a container
/// labelled with its status, whose message joins the status while the bar
/// has no total, holding a Cancel button named "Cancel Import" that Escape
/// presses too, which in the Library window's import overlay reaches the
/// library's `cancelImports()`. The rendered tests read the overlay as an
/// accessibility client does, as VoiceOver; the wording tests cover every
/// label too.
@MainActor
final class ProgressOverlayTests: XCTestCase {

    // MARK: - Wording

    /// While the bar has a total, VoiceOver reads the title and the items
    /// done of the total, as before; the text cache's message, which only
    /// repeats the count, is left out.
    func testStatusCountsItemsWhileTheBarHasATotal() {
        let overlay = ProgressOverlay(
            title: "Extracting Text",
            current: 3,
            total: 60,
            message: "Updating text cache: 3 of 60...",
            count: TextExtractionProgress.count(done:of:)
        )

        XCTAssertEqual(overlay.spokenStatus, "Extracting Text: 3 of 60 books extracted")
    }

    /// A total of one book is counted as one, on screen and to VoiceOver:
    /// "0 of 1 book extracted", where both said "0 of 1 books extracted"
    /// until October 10, 2026 (REV13).
    func testOneBookIsCountedAsOne() {
        let overlay = ProgressOverlay(
            title: "Extracting Text",
            current: 0,
            total: 1,
            message: "Updating text cache: 0 of 1...",
            count: TextExtractionProgress.count(done:of:)
        )

        XCTAssertEqual(overlay.spokenStatus, "Extracting Text: 0 of 1 book extracted")
    }

    /// An overlay whose caller words what VoiceOver reads, as the import
    /// overlay does with every line it shows (FR10), reads exactly that.
    func testACallersSummaryIsReadInsteadOfTheCount() {
        let overlay = ProgressOverlay(
            title: "Importing Books",
            current: 3,
            total: 10,
            message: "Book 4 of 10: “Rope Splicing.txt”, reading its text",
            count: ImportProgressWording.count(done:of:),
            spokenSummary: "Importing Books: 3 of 10 books processed. Book 4 of 10: “Rope Splicing.txt”, reading its text."
        )

        XCTAssertEqual(
            overlay.spokenStatus,
            "Importing Books: 3 of 10 books processed. Book 4 of 10: “Rope Splicing.txt”, reading its text."
        )
    }

    /// While the bar is indeterminate, the message carries the progress, so
    /// VoiceOver reads it after the title: a ZIP archive's items extracted.
    func testStatusReadsTheMessageWhileTheBarIsIndeterminate() {
        XCTAssertEqual(
            Self.extractingOverlay().spokenStatus,
            "Importing Books: Extracting “Library Export.zip”: 37 of 120 items..."
        )
    }

    /// With neither a total nor a message, the title is read alone, as before.
    func testStatusIsTheTitleAloneWithNothingMoreToTell() {
        let overlay = ProgressOverlay(title: "Extracting Text", current: 0, total: 0, message: "", count: TextExtractionProgress.count(done:of:))

        XCTAssertEqual(overlay.spokenStatus, "Extracting Text")
    }

    /// The Cancel button is named for what it cancels and says what it does;
    /// an overlay given no cancel action has none.
    func testCancelButtonIsNamedForTheImport() {
        XCTAssertEqual(ImportProgressWording.cancelButtonLabel, "Cancel Import")
        // Not "after the current book" since a book of pictures stops before its next page (FMT34).
        XCTAssertEqual(
            ImportProgressWording.cancelButtonHint,
            "Stops the import under way and those waiting. Books already imported stay."
        )
        XCTAssertEqual(ProgressOverlay.cancelButtonLabel, ImportProgressWording.cancelButtonLabel)
        XCTAssertEqual(ProgressOverlay.cancelButtonHint, ImportProgressWording.cancelButtonHint)
        XCTAssertNil(ProgressOverlay(title: "Extracting Text", current: 1, total: 2, message: "", count: TextExtractionProgress.count(done:of:)).onCancel)
    }

    /// The count an overlay shows, and VoiceOver reads after the title, is in the interface's language, as its title is
    /// (B150): the count under the import's title was English whatever the language.
    func testTheOverlaysCountInTheInterfaceLanguage() {
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            let library = LibraryViewModel(initializeServices: false)
            library.importProgress.receive(.importingBook(number: 4, total: 10, book: "Rope Splicing.txt", step: .readingText))
            XCTAssertEqual(LibraryWindowView.importProgressOverlay(for: library).shownCount, "3 von 10 Büchern verarbeitet")

            let extraction = ProgressOverlay(
                title: LibraryWindowWording.extractingTextTitle, current: 3, total: 60, message: "",
                count: TextExtractionProgress.count(done:of:)
            )
            XCTAssertEqual(extraction.spokenStatus, "Text wird extrahiert: 3 von 60 Büchern extrahiert")
        }
    }

    // MARK: - Rendered Overlay

    /// VoiceOver finds the overlay as one container labelled with its status
    /// that holds the Cancel Import button, hint included, as a control of
    /// its own; pressing that button through accessibility cancels once.
    func testContainerHoldsTheCancelButtonForVoiceOver() throws {
        let cancels = CancelCounter()
        let overlay = Self.extractingOverlay(onCancel: cancels.cancel)

        // The spinner is a view of AppKit's, which can come a layout after the button.
        withHostedView(overlay, until: { !self.buttons(in: $0).isEmpty && !self.progressNames(in: $0).isEmpty }) { hostingView in
            let found = buttons(in: hostingView)
            XCTAssertEqual(found.map(\.label), [ProgressOverlay.cancelButtonLabel])
            XCTAssertEqual(found.first?.hint, ProgressOverlay.cancelButtonHint)
            XCTAssertEqual(progressNames(in: hostingView), [overlay.title], "The spinner has no name")

            let containers = accessibilityElements(labelled: overlay.spokenStatus, in: hostingView)
            XCTAssertEqual(containers.count, 1, "One element carries the status")
            XCTAssertEqual(
                containers.first.map { accessibleControls(below: $0).filter { $0.role == .button }.map(\.label) },
                [ProgressOverlay.cancelButtonLabel],
                "The status container holds the Cancel button"
            )

            XCTAssertEqual(found.first?.element.accessibilityPerformPress(), true)
            XCTAssertTrue(waitUntil { cancels.count == 1 }, "The button was pressed \(cancels.count) times")
        }
    }

    /// Without a cancel action the overlay holds no button, as the text
    /// extraction overlay never has.
    func testOverlayWithoutACancelActionHoldsNoButton() throws {
        let overlay = ProgressOverlay(title: "Extracting Text", current: 2, total: 5, message: "", count: TextExtractionProgress.count(done:of:))

        withHostedView(overlay, until: { !self.accessibilityElements(labelled: overlay.spokenStatus, in: $0).isEmpty }) { hostingView in
            XCTAssertFalse(accessibilityElements(labelled: overlay.spokenStatus, in: hostingView).isEmpty, "the overlay was not drawn")
            XCTAssertEqual(buttons(in: hostingView).map(\.label), [])
            XCTAssertEqual(progressNames(in: hostingView), [overlay.title])
        }
    }

    /// The phone draws its own import card, which a Mac host cannot show.
    /// The same name must cover the spinning and the measured indicator.
    func testThePhoneNamesBothKindsOfImportProgress() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneImportProgressCard.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let group = try XCTUnwrap(source.range(of: "Group {"))
        let name = try XCTUnwrap(source.range(of: ".accessibilityLabel(ImportProgressWording.title)"))
        guard group.upperBound < name.lowerBound else { return XCTFail("The label must follow the progress group") }
        let bar = group.upperBound..<name.lowerBound
        XCTAssertNotNil(source.range(of: "ProgressView(value:", range: bar))
        XCTAssertNotNil(source.range(of: "ProgressView()", range: bar))
    }

    /// Escape presses the Cancel button, as the cancel key does in any Mac
    /// dialog, so the import can be stopped without finding the button.
    func testEscapePressesTheCancelButton() throws {
        let cancels = CancelCounter()
        let overlay = Self.extractingOverlay(onCancel: cancels.cancel)

        // SwiftUI may draw this button itself rather than with an AppKit
        // button, so the overlay counts as ready once it has laid out.
        try withHostedView(overlay, until: { $0.fittingSize.height > 0 }) { hostingView in
            guard pressKeyEquivalent(.escape, in: hostingView) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertTrue(waitUntil { cancels.count == 1 }, "Escape pressed the button \(cancels.count) times")
        }
    }

    // MARK: - The Library Window's Import Overlay

    /// Import and conversion can run together. They need separate controls, with the import still first for Escape.
    func testAnImportAndAConversionHaveSeparateButtonsAndOnlyOneEscape() throws {
        let library = LibraryViewModel(initializeServices: false)
        library.isImporting = true
        library.importProgress.receive(.importingBook(number: 1, total: 2, book: "Notes.txt", step: .readingText))
        let progress = library.oggConversion
        progress.beginHold = { _ in {} }
        let bookID = UUID()
        progress.begin(bookID: bookID, title: "Readings", tracks: 2)
        defer { progress.end(bookID: bookID) }

        let size = NSSize(width: 600, height: 640)
        let stack = LibraryWindowView.progressOverlays(for: library).frame(width: size.width, height: size.height)
        try withHostedView(stack, size: size, until: { self.buttons(in: $0).count >= 2 && self.progressNames(in: $0).count >= 2 }) { host in
            let found = buttons(in: host)
            XCTAssertEqual(found.map(\.label), ["Cancel Import", "Cancel Audio Conversion"])
            XCTAssertEqual(progressNames(in: host), ["Importing Books", "Converting Audio"])
            let first = try XCTUnwrap(found.first?.element.frame)
            let second = try XCTUnwrap(found.last?.element.frame)
            XCTAssertFalse(first.isEmpty || second.isEmpty)
            XCTAssertLessThan(first.maxY, second.minY, "The two Cancel buttons are drawn over each other")
            XCTAssertNil(LibraryWindowView.conversionProgressOverlay(for: progress, in: library).cancelShortcut)
            let queued = library.importOperationQueue.currentCancellation
            guard pressKeyEquivalent(.escape, in: host) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertTrue(waitUntil { queued.isCancelled }, "Escape missed Cancel Import")
        }
        library.isImporting = false
        XCTAssertNotNil(LibraryWindowView.conversionProgressOverlay(for: progress, in: library).cancelShortcut)
    }

    /// The overlay the Library window shows while imports run reads the
    /// library's import progress under its own title and noun, and has a
    /// Cancel button.
    func testImportOverlayShowsTheLibrarysProgress() {
        let library = LibraryViewModel(initializeServices: false)
        library.importProgress.receive(.importingBook(number: 4, total: 10, book: "Rope Splicing.txt", step: .readingText))

        let overlay = LibraryWindowView.importProgressOverlay(for: library)

        XCTAssertEqual(overlay.title, "Importing Books")
        XCTAssertEqual(overlay.current, 3)
        XCTAssertEqual(overlay.total, 10)
        XCTAssertEqual(overlay.shownCount, "3 of 10 books processed")
        XCTAssertEqual(
            overlay.spokenStatus,
            "Importing Books: 3 of 10 books processed. Book 4 of 10: “Rope Splicing.txt”, reading its text."
        )
        XCTAssertEqual(overlay.message, "Book 4 of 10: “Rope Splicing.txt”, reading its text")
        XCTAssertNotNil(overlay.onCancel)
    }

    /// The import overlay's Cancel reaches the library's `cancelImports()`:
    /// the imports queued so far are cancelled, and an import queued
    /// afterwards would not be.
    func testImportOverlaysCancelReachesTheLibrary() throws {
        let library = LibraryViewModel(initializeServices: false)
        let queuedBefore = library.importOperationQueue.currentCancellation
        let cancel = try XCTUnwrap(LibraryWindowView.importProgressOverlay(for: library).onCancel)

        cancel()

        XCTAssertTrue(queuedBefore.isCancelled)
        XCTAssertFalse(library.importOperationQueue.currentCancellation.isCancelled)
    }

    // MARK: - Fixtures

    /// An import overlay while a ZIP archive is extracted: the bar has no
    /// total, and the message counts the archive's items. `onCancel`, when
    /// given, is its cancel action.
    private static func extractingOverlay(onCancel: (@MainActor () -> Void)? = nil) -> ProgressOverlay {
        ProgressOverlay(
            title: "Importing Books",
            current: 0,
            total: 0,
            message: "Extracting “Library Export.zip”: 37 of 120 items...",
            count: ImportProgressWording.count(done:of:),
            onCancel: onCancel
        )
    }

    /// The buttons VoiceOver can land on in the window that holds `root`.
    private func buttons(in root: NSView) -> [AccessibleControl] {
        accessibleControls(in: root).filter { $0.role == .button }
    }

    /// Each bar names its operation, even when the Library shows several together.
    private func progressNames(in root: NSView) -> [String] {
        accessibleControls(in: root).filter { $0.role == .progressIndicator }.map(\.label)
    }
}

/// Counts the times an overlay's cancel action runs.
@MainActor
private final class CancelCounter {
    /// How many times `cancel()` has run.
    private(set) var count = 0

    /// The cancel action: counts one more run.
    func cancel() {
        count += 1
    }
}
