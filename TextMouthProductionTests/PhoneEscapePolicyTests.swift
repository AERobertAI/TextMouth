import XCTest
@testable import TextMouth

/// How the Library and sheets answer the two-finger scrub and Escape.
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

    /// Text typed in New from Text goes only by Discard (B106, Q30): no swipe
    /// closes the screen over it, and Escape and a scrub ask first, as Cancel
    /// does. Nothing both apps share gives the scrub another meaning. Read
    /// from the source, as below.
    func testAScrubAsksBeforeTypedTextGoes() throws {
        let sheet = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneNewFromTextSheet.swift")
        let source = try String(contentsOf: sheet, encoding: .utf8)
        XCTAssertTrue(source.contains(".interactiveDismissDisabled(model.canAdd)"))
        XCTAssertTrue(source.contains(".phoneSheetEscape(perform: cancel)"), "The key and the scrub must ask the same question")
        XCTAssertTrue(source.contains("isAskingToDiscard = model.requestCancel(close: onCancel)"))
        let shared = AppSourceFile.folder.appendingPathComponent("Views/Library/TextInputView.swift")
        XCTAssertFalse(try String(contentsOf: shared, encoding: .utf8).contains(".accessibilityAction(.escape)"))
    }

    /// A sheet that must ask a question or stop work cannot rely on the
    /// system's default dismissal. Its toolbar is outside the form, so the
    /// scrub belongs on the stack that contains both. XCTest cannot place
    /// VoiceOver on a toolbar item and scrub. Check the attachment in source.
    func testScrubCoversTheToolbarAsWellAsTheForm() throws {
        let screens = [
            ("Platform/iOS/Views/Recording/PhoneRecordSheet.swift", "close"),
            ("Platform/iOS/Views/Editor/PhoneFileEditorView.swift", "cancel"),
            ("Platform/iOS/Views/Transcription/PhoneTranscriptCleanupSheet.swift", "leave"),
            ("Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift", "leave"),
            ("Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift", "leave"),
            ("Platform/iOS/Views/Feeds/PhoneOPMLImportSheet.swift", "leave"),
            ("Views/Settings/LibraryViewEditorSheet.swift", "leave")
        ]
        for (path, action) in screens {
            let source = try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
            let lines = source.split(separator: "\n")
            // The closing brace at the stack's own indentation ends its content.
            let stack = try XCTUnwrap(lines.firstIndex { $0.hasSuffix("NavigationStack {") }, path)
            let indent = lines[stack].prefix(while: \.isWhitespace)
            let content = lines[(stack + 1)...]
            let end = try XCTUnwrap(content.firstIndex { $0 == "\(indent)}" }, path)
            XCTAssertTrue(content[..<end].contains { $0.contains(".toolbar") }, path)
            let modifier = lines.dropFirst(end + 1).first.map(String.init)
            XCTAssertEqual(modifier, "\(indent).phoneSheetEscape(perform: \(action))", path)
        }
    }

    /// A focused view used to run its own closure even during the window's
    /// VoiceOver modifier guard. Only a scrub may invoke the action directly.
    func testFocusedContentHasNoSeparateEscapeKeyHandler() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/PhoneSheetButton.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("accessibilityAction(.escape)"))
        XCTAssertTrue(source.contains("{ action() }.phoneSheetKeys(escape: action, save: save)"), "The key and the scrub must do the same")
        XCTAssertFalse(source.contains(".onKeyPress(.escape"), "The window must check every hardware Escape")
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
        XCTAssertTrue(source.contains(".phoneSheetKeys()"), "Space does nothing on the question's buttons")
    }
}
