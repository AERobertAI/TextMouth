import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// TEMPORARY (B47), GitHub only: dumps what the accessibility server says of
/// the rows of Feed Info and of an episode's Book Info, and of candidate
/// rows, so the fix is chosen from what macOS 27 does. Removed once read.
@MainActor
final class FeedInfoRowRoleTests: XCTestCase {

    /// Every element of `hosting`'s window, indented by depth, as VoiceOver's
    /// server gives it.
    private func dump(_ hosting: NSView) -> String {
        var lines: [String] = []
        // The server lists the elements depth first.
        for element in clientElements(in: hosting) {
            lines.append(
                "\(element.role)/\(element.subrole) roleDescription=\(element.roleDescription.debugDescription) "
                    + "description=\(element.text(kAXDescriptionAttribute).debugDescription) "
                    + "title=\(element.text(kAXTitleAttribute).debugDescription) "
                    + "value=\(String(element.value.prefix(60)).debugDescription)"
            )
        }
        return lines.joined(separator: "\n")
    }

    /// The probe of the real sheets and the candidate rows.
    func testProbeTheRows() async throws {
        try TestMachine.skipUnlessGitHubRunner("B47's probe of the accessibility server")
        var report = ""

        // An episode's Book Info.
        var episode = Book(
            title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb",
            feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:368")
        )
        episode.dateAdded = Date(timeIntervalSince1970: 1_700_000_000)
        let sheet = FeedItemBookInfoSheet(
            book: episode,
            info: .audio(AudioMetadata(title: "Ep. 368", artist: "Ines Varga", album: "Finish It!", genre: "Talk", year: "2024", duration: "1:04:00"), isCloudOnly: false),
            feedTitle: "Finish It!"
        )
        withHostedView(sheet, size: NSSize(width: 500, height: 500), until: { self.clientElements(in: $0).count > 12 }) { hosting in
            report += "== EPISODE BOOK INFO\n" + dump(hosting) + "\n"
        }

        // Feed Info.
        let world = try FeedTestWorld(self, label: "FeedInfoRowRoleProbe")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(title: "City Notes", items: [
            FeedXML.Item(guid: "ep-1", title: "Item one", published: world.day(-1), link: "https://atlas.example/1"),
        ])))
        let feed = try await world.subscribe("/feed.xml")
        let model = FeedInfoModel(feedID: feed.id, center: world.center, library: world.library)
        let feedInfo = FeedInfoSheet(
            model: model, feedFolders: LibraryFeedFolders(center: world.center),
            requestUnsubscribe: { nil }, onUnsubscribe: { _ in }, onDone: {}
        )
        withHostedView(feedInfo, size: NSSize(width: 560, height: 760), until: { self.clientElements(in: $0).count > 20 }) { hosting in
            report += "== FEED INFO\n" + dump(hosting) + "\n"
        }

        // Candidate rows.
        withHostedView(CandidateRows(), size: NSSize(width: 500, height: 500), until: { self.clientElements(in: $0).count > 12 }) { hosting in
            report += "== CANDIDATES\n" + dump(hosting) + "\n"
        }
        XCTFail("B47_PROBE\n" + report)
    }
}

/// The current row and the ways it could be given a role, one under each
/// label "Probe Vn".
private struct CandidateRows: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FeedInfoValue(label: "Probe V0 current", value: "1:04:00")
            // V1: the current row plus the static text trait.
            FeedInfoValue(label: "Probe V1 trait", value: "1:04:00").accessibilityAddTraits(.isStaticText)
            // V2: children ignored, one label, static text.
            row("Probe V2 ignore+trait", "1:04:00")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Probe V2 ignore+trait, 1:04:00")
                .accessibilityAddTraits(.isStaticText)
            // V3: children ignored, one label only.
            row("Probe V3 ignore", "1:04:00")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Probe V3 ignore, 1:04:00")
            // V4: represented as one plain text.
            row("Probe V4 representation", "1:04:00")
                .accessibilityRepresentation { Text("Probe V4 representation, 1:04:00") }
            // V5: combine, with no explicit label (the words combined).
            row("Probe V5 combine only", "1:04:00")
                .accessibilityElement(children: .combine)
            // V6: combine with an unselectable value.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Probe V6 plain value").frame(width: 130, alignment: .leading)
                Text("1:04:00")
            }
            .accessibilityElement(children: .combine)
            // V7: combine + label + trait on an unselectable value.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Probe V7 plain+label")
                Text("1:04:00")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Probe V7 plain+label, 1:04:00")
            .accessibilityAddTraits(.isStaticText)
        }
        .padding()
        .frame(width: 500, height: 500, alignment: .topLeading)
    }

    /// A label beside a selectable value, as the real row draws them.
    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
