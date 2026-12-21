import XCTest
@testable import TextMouth

/// `PhoneEscapePolicy`: what the two-finger scrub does on a Library screen,
/// and what it leaves alone.
final class PhoneEscapePolicyTests: XCTestCase {
    /// A search in progress is cleared first, at the top and in a folder.
    func testASearchIsClearedFirst() {
        XCTAssertEqual(PhoneEscapePolicy.libraryOutcome(isSearching: true, isFolderScreen: false), .clearSearch)
        XCTAssertEqual(PhoneEscapePolicy.libraryOutcome(isSearching: true, isFolderScreen: true), .clearSearch)
    }

    /// With no search, a folder goes back to its parent.
    func testAFolderGoesBack() {
        XCTAssertEqual(PhoneEscapePolicy.libraryOutcome(isSearching: false, isFolderScreen: true), .goBack)
    }

    /// With no search, the top of the Library has nowhere to go.
    func testTheTopOfTheLibraryDoesNothing() {
        XCTAssertEqual(PhoneEscapePolicy.libraryOutcome(isSearching: false, isFolderScreen: false), .nothing)
    }

    /// Text typed in New from Text goes only by Cancel (B106): no swipe
    /// closes the screen over it, and a scrub asks first. Nothing both apps
    /// share gives the scrub another meaning. Read from the source, as below.
    func testAScrubAsksBeforeTypedTextGoes() throws {
        let sheet = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneNewFromTextSheet.swift")
        let source = try String(contentsOf: sheet, encoding: .utf8)
        XCTAssertTrue(source.contains(".interactiveDismissDisabled(model.canAdd)"))
        XCTAssertTrue(source.contains(".phoneSheetEscape {"), "The key and the scrub must ask the same question")
        XCTAssertTrue(source.contains("if model.canAdd { isAskingToDiscard = true } else { onCancel() }"))
        let shared = AppSourceFile.folder.appendingPathComponent("Views/Library/TextInputView.swift")
        XCTAssertFalse(try String(contentsOf: shared, encoding: .utf8).contains(".accessibilityAction(.escape)"))
    }

    /// A scrub closes a sheet unless the sheet turned off its interactive
    /// dismissal. The import question did, and gives the scrub nothing of its
    /// own to do: its Cancel discards a duplicate's new copy, so only a press
    /// of it may. Read from the sheet's source, since the Mac's test host
    /// cannot draw an iPhone view.
    func testAScrubLeavesAnImportQuestionOpen() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneImportQuestionSheet.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains(".interactiveDismissDisabled(true)"))
        XCTAssertFalse(source.contains(".accessibilityAction(.escape)"), "A scrub answers the question")
        XCTAssertFalse(source.contains(".phoneSheetEscape"), "A hardware Escape answers the question")
    }
}
