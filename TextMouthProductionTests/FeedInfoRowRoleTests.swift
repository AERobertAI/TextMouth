import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The rows of Feed Info and of an episode's read-only Book Info (B47): each
/// is one element with a role VoiceOver can name, and says its label then
/// its value once. A combined row given a label of its own was reported with
/// the role AXUnknown on macOS 27, so VoiceOver gave it none (found by the
/// accessibility server's reads on GitHub's macOS 27.0.1); the rows are one
/// static text now, whose words are its value.
@MainActor
final class FeedInfoRowRoleTests: XCTestCase {

    /// What a hosted sheet's row is as the accessibility server reports it.
    private struct Row {
        /// The row's label, as the sheet words it: "Address".
        let label: String
        /// The words VoiceOver says for the row when they are known in full,
        /// "Address, https://…"; nil for a row whose value moves with the
        /// clock, of which only the label is known.
        let words: String?
    }

    /// The elements of `hosting`'s window whose spoken words begin with
    /// `row`'s label and a comma, as VoiceOver reads them.
    private func elements(of row: Row, in hosting: NSView) -> [ClientControl] {
        clientElements(in: hosting).filter { $0.accessibilityLabel()?.hasPrefix("\(row.label), ") == true }
    }

    /// Fails, naming the row and the role found, for each of `rows` that is
    /// not exactly one static text saying its words once; and for any
    /// element of the window that has no role at all.
    private func assertRoles(of rows: [Row], in hosting: NSView, file: StaticString = #filePath, line: UInt = #line) {
        for row in rows {
            let found = elements(of: row, in: hosting)
            XCTAssertEqual(found.count, 1, "\(row.label): expected one element, found \(found.map(\.role))", file: file, line: line)
            guard let element = found.first else { continue }
            XCTAssertEqual(element.role, "AXStaticText", "\(row.label): the role VoiceOver finds is \(element.role)", file: file, line: line)
            XCTAssertEqual(element.spokenTexts.count, 1, "\(row.label): VoiceOver reads its words \(element.spokenTexts.count) times: \(element.spokenTexts)", file: file, line: line)
            if let words = row.words {
                XCTAssertEqual(element.accessibilityLabel(), words, "\(row.label): what VoiceOver says", file: file, line: line)
            }
        }
        let unnamed = clientElements(in: hosting).filter { $0.role == "AXUnknown" }
        XCTAssertTrue(unnamed.isEmpty, "elements with no role: \(unnamed.map { $0.accessibilityLabel() ?? $0.value })", file: file, line: line)
    }

    /// An episode's read-only Book Info says each detail as one static text,
    /// "Duration, 1 hour, 4 minutes", in the order shown.
    func testAnEpisodesBookInfoRowsHaveARole() {
        var episode = Book(
            title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb",
            feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:368")
        )
        episode.dateAdded = Date(timeIntervalSince1970: 1_700_000_000)
        let info = LibraryBookInfo.audio(
            AudioMetadata(title: "Ep. 368", artist: "Ines Varga", album: "Finish It!", genre: "Talk", year: "2024", duration: "1:04:00"),
            isCloudOnly: false
        )
        let details = FeedItemBookInfoWording.details(of: episode, info: info, feedTitle: "Finish It!")
        let rows = details.map { Row(label: $0.label, words: SentenceWording.commaJoined([$0.label, $0.spokenValue ?? $0.value])) }
        XCTAssertGreaterThanOrEqual(rows.count, 8, "the details of the episode: \(rows.map(\.label))")

        let sheet = FeedItemBookInfoSheet(book: episode, info: info, feedTitle: "Finish It!")
        withHostedView(sheet, size: NSSize(width: 500, height: 500), until: { hosting in
            rows.allSatisfy { !self.elements(of: $0, in: hosting).isEmpty }
        }) { hosting in
            assertRoles(of: rows, in: hosting)
            // In the order shown: the server lists the elements top to bottom.
            let spoken = clientElements(in: hosting).compactMap { $0.accessibilityLabel() }
            let order = rows.compactMap { row in spoken.firstIndex { $0.hasPrefix("\(row.label), ") } }
            XCTAssertEqual(order, order.sorted(), "the rows are not in the order shown: \(spoken)")
        }
    }

    /// Feed Info's rows (its address, web site, items, last check, and
    /// subscription date) each have a role and say their words once.
    func testFeedInfoRowsHaveARole() async throws {
        let world = try FeedTestWorld(self, label: "FeedInfoRowRoles")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(title: "City Notes", items: [
            FeedXML.Item(guid: "ep-1", title: "Item one", published: world.day(-1), link: "https://atlas.example/1"),
        ])))
        let feed = try await world.subscribe("/feed.xml")
        let counts = world.center.counts(of: feed.id)
        var rows = [
            Row(label: FeedWording.addressLabelInInfo, words: SentenceWording.commaJoined([FeedWording.addressLabelInInfo, feed.feedURL.absoluteString])),
            Row(label: FeedWording.itemsLabel(counts.noun), words: SentenceWording.commaJoined([FeedWording.itemsLabel(counts.noun), FeedWording.countsPhrase(counts)])),
            // The check's words follow the clock.
            Row(label: FeedWording.lastCheckLabel, words: nil),
            Row(label: FeedWording.subscribedLabel, words: SentenceWording.commaJoined([FeedWording.subscribedLabel, FeedWording.itemDate(feed.subscribedDate)])),
        ]
        if let site = feed.siteLink {
            rows.insert(Row(label: FeedWording.siteLabel, words: SentenceWording.commaJoined([FeedWording.siteLabel, site.absoluteString])), at: 1)
        }

        let model = FeedInfoModel(feedID: feed.id, center: world.center, library: world.library)
        let sheet = FeedInfoSheet(
            model: model, feedFolders: LibraryFeedFolders(center: world.center),
            requestUnsubscribe: { nil }, onUnsubscribe: { _ in }, onDone: {}
        )
        withHostedView(sheet, size: NSSize(width: 560, height: 760), until: { hosting in
            rows.allSatisfy { !self.elements(of: $0, in: hosting).isEmpty }
        }) { hosting in
            assertRoles(of: rows, in: hosting)
        }
    }
}
