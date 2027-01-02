import SwiftUI
import XCTest
@testable import TextMouth

/// The link by which another program hands TextMouth a web address (FR73),
/// `textmouth://add?url=ADDRESS`: which links give an address, that every
/// other one gives none and says so in the sheet, and that nothing is fetched
/// for either. Any program and any web page can send one, so these tests
/// treat the address as hostile.
@MainActor
final class AddLinkTests: XCTestCase {
    /// The link that hands over `address`, percent-encoded as a sender should.
    private func link(to address: String) throws -> URL {
        var parts = URLComponents()
        parts.scheme = AddLink.scheme
        parts.host = "add"
        // Encoded in full, down to the letters, digits, and four marks that
        // every part of an address may hold as they are.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        parts.percentEncodedQuery = "url=" + (address.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        return try XCTUnwrap(parts.url, address)
    }

    /// The address that the link written as `text` hands over.
    private func address(inLink text: String) throws -> URL? {
        AddLink.address(in: try XCTUnwrap(URL(string: text), text))
    }

    // MARK: - Links That Give an Address

    func testAnEncodedWebAddressIsHandedOverWhole() throws {
        let page = "https://example.com/books/low water.html?part=2&lang=en#tides"
            .replacingOccurrences(of: " ", with: "%20")
        XCTAssertEqual(AddLink.address(in: try link(to: page))?.absoluteString, page)
        XCTAssertEqual(
            AddLink.address(in: try link(to: "http://nas/book.epub"))?.absoluteString, "http://nas/book.epub",
            "a host of the listener's own network, written with its scheme"
        )
    }

    func testTheSchemeAndTheCommandAreReadInAnyCase() throws {
        let found = try address(inLink: "TextMouth://ADD?url=https%3A%2F%2Fexample.com%2Fa")
        XCTAssertEqual(found?.absoluteString, "https://example.com/a")
    }

    func testAnAddressOfTheLongestLengthIsTakenAndOneLongerIsNot() throws {
        let start = "https://example.com/"
        let longest = start + String(repeating: "a", count: AddLink.longestAddress - start.count)
        XCTAssertEqual(AddLink.address(in: try link(to: longest))?.absoluteString, longest)
        XCTAssertNil(AddLink.address(in: try link(to: longest + "a")))
    }

    // MARK: - Links That Give None

    func testWhatIsNoWebAddressIsRefused() throws {
        let refused = [
            "file:///etc/passwd", "/etc/passwd", "ftp://example.com/book.epub", "javascript:alert(1)",
            "textmouth://add?url=https%3A%2F%2Fexample.com", "data:text/html,hello",
            // No scheme written: a pasted "example.com" is read as https, and a link's is not.
            "example.com/book.epub", "nas",
            // A name or a password before the host makes one server look like another.
            "https://example.com@evil.example/book.epub", "https://user:secret@example.com/",
            // Spaces, line breaks, and control characters.
            "https://example.com/a b", "https://example.com/\nHost: evil.example", "https://example.com/\u{0}",
            " https://example.com/", "https://", "https:///book.epub", "",
        ]
        for address in refused {
            XCTAssertNil(AddLink.address(in: try link(to: address)), address)
        }
    }

    func testALinkOfAnotherFormIsRefused() throws {
        let refused = [
            "textmouth://add", "textmouth://add?", "textmouth://add?url", "textmouth://add?url=",
            "textmouth://open?url=https%3A%2F%2Fexample.com", "textmouth:add?url=https%3A%2F%2Fexample.com",
            "textmouth://add/more?url=https%3A%2F%2Fexample.com", "textmouth://add:80?url=https%3A%2F%2Fexample.com",
            "textmouth://name@add?url=https%3A%2F%2Fexample.com",
            // A second value, or two addresses.
            "textmouth://add?url=https%3A%2F%2Fexample.com&folder=Inbox",
            "textmouth://add?url=https%3A%2F%2Fexample.com&url=https%3A%2F%2Fevil.example",
            "textmouth://add?address=https%3A%2F%2Fexample.com",
            // An address that was not encoded ends at its own "&" or "#".
            "textmouth://add?url=https://example.com/a?b=1&c=2", "textmouth://add?url=https://example.com/a#part",
        ]
        for text in refused {
            XCTAssertNil(try address(inLink: text), text)
        }
    }

    /// Nothing long is taken apart: a megabyte of a link is refused by its length.
    func testAnEndlessLinkIsRefused() throws {
        let endless = "textmouth://add?url=https%3A%2F%2Fexample.com%2F" + String(repeating: "a", count: 1_000_000)
        XCTAssertNil(try address(inLink: endless))
    }

    // MARK: - Links among Files

    func testLinksAreToldFromFiles() throws {
        let book = URL(fileURLWithPath: "/tmp/Towpath.epub")
        let first = try link(to: "https://example.com/a")
        let page = try XCTUnwrap(URL(string: "https://example.com/b"))
        let other = try XCTUnwrap(URL(string: "ftp://example.com/c"))
        let sorted = AddLink.sorted([book, first, page, other])
        XCTAssertEqual(sorted.links, [first, page])
        XCTAssertEqual(sorted.files, [book, other])
    }

    /// The Mac is sent a web address as it is by `open -a TextMouth https://…`.
    /// It fills in the sheet by the same checks as one in a link.
    func testAWebAddressSentAsItIsFillsInTheSheetToo() throws {
        let page = try XCTUnwrap(URL(string: "https://example.com/books/low-water.html"))
        XCTAssertEqual(AddLink.address(in: page), page)
        let masked = try XCTUnwrap(URL(string: "https://example.com@evil.example/book.epub"))
        XCTAssertNil(AddLink.address(in: masked))
        let endless = try XCTUnwrap(URL(string: "https://example.com/" + String(repeating: "a", count: AddLink.longestAddress)))
        XCTAssertNil(AddLink.address(in: endless))
    }

    func testBothAppsNameTheLinksScheme() throws {
        let root = AppSourceFile.folder.deletingLastPathComponent()
        for path in ["TextMouth/Resources/Info.plist", "TextMouth/Platform/iOS/Info.plist"] {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any], path)
            let types = try XCTUnwrap(plist["CFBundleURLTypes"] as? [[String: Any]], path)
            XCTAssertEqual(types.compactMap { $0["CFBundleURLSchemes"] as? [String] }, [[AddLink.scheme]], path)
        }
    }

    // MARK: - The Sheet

    /// What the sheet says, as a test hears it.
    private var said: [String] = []

    /// A sheet as a link opens it, which says what it says into `said`.
    private func sheet(for link: URL) -> AddFromURLModel {
        let address = AddLink.address(in: link)
        return AddFromURLModel(
            library: LibraryViewModel(initializeServices: false), folderPath: "", address: address,
            refusal: address == nil ? AddLink.refusal : nil, announce: { [weak self] in self?.said.append($0) }
        )
    }

    /// The link only fills in the field: the sheet waits for Add, with no
    /// fetch under way.
    func testAGoodLinkFillsInTheAddressAndFetchesNothing() async throws {
        let opened = sheet(for: try link(to: "https://example.com/book.epub"))
        XCTAssertEqual(opened.address, "https://example.com/book.epub")
        XCTAssertNil(opened.failureMessage)
        XCTAssertTrue(opened.canAdd)
        XCTAssertFalse(opened.isWorking)
        XCTAssertFalse(opened.isAdded)
        opened.sayRefusalAtOpening { $0() }
        XCTAssertEqual(said, [])
    }

    /// A link that can't be used opens the sheet empty, which shows why and
    /// says it once, in a sentence that holds nothing of the link.
    func testABadLinkOpensAnEmptySheetThatSaysWhyOnce() async throws {
        let opened = sheet(for: try link(to: "https://user:secret@evil.example/"))
        XCTAssertEqual(opened.address, "")
        XCTAssertFalse(opened.canAdd)
        XCTAssertEqual(opened.failureMessage, "That address isn't a web address TextMouth can open.")
        XCTAssertEqual(said, [], "said once VoiceOver has landed in the sheet, not before")
        opened.sayRefusalAtOpening { $0() }
        opened.sayRefusalAtOpening { $0() }
        XCTAssertEqual(said, ["That address isn't a web address TextMouth can open."])
    }

    // MARK: - The Library Window

    /// A link is kept for the Library window that the router chose, which
    /// takes it once. A window opened much later takes nothing. (That the
    /// window hears of it and opens its sheet is `AddLinkMacUITests`': a
    /// notification posted here would reach the windows of the tests' app.)
    func testALinkWaitsForItsWindowOnceAndNotForLong() throws {
        let address = try XCTUnwrap(URL(string: "https://example.com/book.epub"))
        let arrival = Date(timeIntervalSinceReferenceDate: 1_000)

        AddLink.hold(address, at: arrival)
        XCTAssertEqual(AddLink.takeWaiting(at: arrival.addingTimeInterval(1))?.address, address)
        XCTAssertNil(AddLink.takeWaiting(at: arrival.addingTimeInterval(1)), "taken twice")

        AddLink.hold(nil, at: arrival)
        let refused = try XCTUnwrap(AddLink.takeWaiting(at: arrival))
        XCTAssertNil(refused.address)

        AddLink.hold(address, at: arrival)
        XCTAssertNil(AddLink.takeWaiting(at: arrival.addingTimeInterval(AddLink.longestWait + 1)))
        XCTAssertNil(AddLink.takeWaiting(at: arrival), "one that waited too long is dropped")
    }

    /// A window that says that a sheet is up on it, and shows none.
    private final class CoveredWindow: SilentTestWindow {
        private let openSheet = SilentTestWindow()
        override var attachedSheet: NSWindow? { openSheet }
    }

    /// A link never opens over another sheet of its window, which may hold
    /// unsaved text. TextMouth came to the front all the same, so VoiceOver
    /// says what to do.
    func testALinkOverAnotherSheetSaysToCloseThatFirst() throws {
        let window = CoveredWindow()
        window.isReleasedWhenClosed = false
        AddLink.hold(try XCTUnwrap(URL(string: "https://example.com/book.epub")))
        let support = LibraryAddFromURLSupport(
            library: LibraryViewModel(initializeServices: false), hostWindow: window, folderPath: "",
            addsToReadingList: false, takesCommand: { _ in false }
        )
        let heard = recordingAnnouncementsAsHeard { heard in
            withHostedView(Text("Library").modifier(support), until: { $0.window != nil }) { _ in
                _ = waitUntil(timeout: 10) { !heard.announcements.isEmpty }
            }
        }
        XCTAssertEqual(heard.announcements.map(\.message), ["Close this first."])
        XCTAssertNil(AddLink.takeWaiting(), "The link waits for another window")
    }

    // MARK: - The App-Wide Action

    /// A Library window takes the link, and no reader's window: the sheet
    /// belongs to a Library window. Its log line never holds the address.
    func testTheLinksActionNeedsALibraryWindowAndLogsNoAddress() throws {
        let address = try XCTUnwrap(URL(string: "https://private.example/secret-book.epub"))
        for action in [GlobalAction.addFromURL(address), .addFromURL(nil)] {
            XCTAssertNil(action.bookToOpen)
            XCTAssertFalse(action.logDescription.contains("example"), action.logDescription)
            XCTAssertEqual(DataDirectoryMoveWording.refusal(of: action), "Books can't be added while the library is moving.")
            XCTAssertEqual(
                DataDirectoryUnavailableText.refusal(of: action), "Books can't be added while the library isn't available."
            )
        }
    }
}
