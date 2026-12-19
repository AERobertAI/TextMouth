import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

extension XCTestCase {
    /// Each FeedInfoValue is one static text, in the order shown. Check all
    /// three spoken attributes, since a description or title can repeat the
    /// value even when accessibilityLabel() returns the right words (B47).
    @MainActor
    func assertFeedInfoRows(
        _ rows: [(label: String, value: String)], in elements: [ClientControl],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // The English labels in these fixtures contain no comma. Look up
        // each label once, keeping the server's order and any duplicates.
        let labels = Set(rows.map { $0.label })
        var spoken: [String] = []
        for element in elements {
            guard let words = element.accessibilityLabel(), let comma = words.firstIndex(of: ","),
                  labels.contains(String(words[..<comma])) else { continue }
            spoken.append(words)
            XCTAssertEqual(element.role, "AXStaticText", words, file: file, line: line)
            XCTAssertEqual(element.value, words, "The text of \(words)", file: file, line: line)
            XCTAssertEqual(element.spokenTexts, [words], "Read \(words) once", file: file, line: line)
        }
        let expected = rows.map { SentenceWording.commaJoined([$0.label, $0.value]) }
        XCTAssertEqual(spoken, expected, "One element per row in the order shown", file: file, line: line)
    }
}

/// A combined row with its own label had role AXUnknown on macOS 27.
/// Read the sheets through the accessibility server, as VoiceOver does.
@MainActor
final class FeedInfoRowRoleTests: XCTestCase {

    /// Wait for all the rows, walking the window just once per layout.
    /// Keep the final walk even on timeout so a missing row names itself.
    private func checkRows(
        _ rows: [(label: String, value: String)], in sheet: some View, size: NSSize,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let expected = Set(rows.map { SentenceWording.commaJoined([$0.label, $0.value]) })
        var elements: [ClientControl] = []
        withHostedView(sheet, size: size, until: { hosting in
            elements = self.clientElements(in: hosting)
            return expected.isSubset(of: elements.compactMap { $0.accessibilityLabel() })
        }) { _ in
            assertFeedInfoRows(rows, in: elements, file: file, line: line)
            let unnamed = elements.filter { $0.role == "AXUnknown" }
            XCTAssertTrue(unnamed.isEmpty, "AXUnknown: \(unnamed.map { $0.accessibilityLabel() ?? $0.value })", file: file, line: line)
        }
    }

    /// A measured duration is spoken in words. The clock shown beside
    /// Duration must not be heard too.
    func testAnEpisodesBookInfoRowsHaveARole() {
        var episode = Book(
            title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb",
            feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:368")
        )
        episode.dateAdded = Date(timeIntervalSince1970: 1_700_000_000)
        episode.lastOpened = Date(timeIntervalSince1970: 1_710_000_000)
        episode.audioDuration = 3_840
        let info = LibraryBookInfo.audio(
            AudioMetadata(title: "Ep. 368", artist: "Ines Varga", album: "Finish It!", genre: "Talk", year: "2024",
                          duration: "1:04:00", fileFormat: "M4A"),
            isCloudOnly: false
        )
        let details = FeedItemBookInfoWording.details(of: episode, info: info, feedTitle: "Finish It!")
        XCTAssertEqual(details.count, 10, "the details of the episode: \(details.map(\.label))")
        XCTAssertTrue(details.contains { $0.spokenValue == "1 hour, 4 minutes" })
        let sheet = FeedItemBookInfoSheet(book: episode, info: info, feedTitle: "Finish It!")
        checkRows(details.map { ($0.label, $0.spokenValue ?? $0.value) }, in: sheet, size: NSSize(width: 500, height: 500))
    }

    /// An unsubscribed feed with no previous check makes Last check
    /// independent of the clock and includes every optional detail.
    func testFeedInfoRowsHaveARole() throws {
        let world = try FeedTestWorld(self, label: "FeedInfoRowRoles")
        let address = try XCTUnwrap(URL(string: "http://atlas.example/feed.xml"))
        let site = try XCTUnwrap(URL(string: "https://atlas.example/"))
        let author = "Ines Varga"
        let unsubscribed = world.day(-1)
        var feed = Feed(feedURL: address, folderID: world.bookFolder.id, subscribedDate: world.day(-2))
        feed.siteLink = site
        feed.author = author
        feed.unsubscribedDate = unsubscribed
        world.center.store.add(FeedRecord(feed: feed))
        let counts = world.center.counts(of: feed.id)
        let model = FeedInfoModel(feedID: feed.id, center: world.center, library: world.library)
        let sheet = FeedInfoSheet(
            model: model, feedFolders: LibraryFeedFolders(center: world.center),
            requestUnsubscribe: { nil }, onUnsubscribe: { _ in }, onDone: {}
        )
        checkRows([
            (FeedWording.addressLabelInInfo, address.absoluteString),
            (FeedWording.siteLabel, site.absoluteString),
            (FeedWording.authorLabel, author),
            (FeedWording.itemsLabel(counts.noun), FeedWording.countsPhrase(counts)),
            (FeedWording.lastCheckLabel, "Not checked"),
            (FeedWording.subscribedLabel, FeedWording.itemDate(feed.subscribedDate)),
            (FeedWording.unsubscribedLabel, FeedWording.itemDate(unsubscribed)),
            (FeedWording.securityLabel, FeedWording.insecureNote),
        ], in: sheet, size: NSSize(width: 560, height: 760))
    }
}
