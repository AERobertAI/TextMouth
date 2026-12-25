import Darwin
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The measurements FR78's later choices wait for (how much of a chapter to
/// show, and whether the highlights cost anything): for pages of 20,000 to
/// 10,000,000 characters, the time to write and to load a page, the round
/// trip of a highlight update, the Swift side's time for the ranges, and the
/// memory of the web content process. 3,400,000 is the size of the largest
/// chapter in the user's library, and one, five, and ten million are whole
/// books in one page (FR95); the time VoiceOver takes in those is measured on
/// the iPhone (`FormattedTextVoiceOverUITests`), since a runner's Mac shows no
/// web page's tree.
///
/// It runs on GitHub only, so no page of millions of characters loads on the
/// development Mac. It prints one `FORMATTED_MEASURE` line a size and
/// asserts only that each size loads and its map holds: the numbers are for
/// reading, and a busy runner moves them.
@MainActor
final class FormattedTextMeasurementTests: XCTestCase {
    /// The sizes measured, in characters.
    private static let sizes = [20_000, 200_000, 1_000_000, 3_400_000, 5_000_000, 10_000_000]

    /// A chapter of about `characters` characters: paragraphs of six
    /// sentences, a heading every twenty paragraphs.
    private static func chapter(characters: Int) -> Chapter {
        let paragraph = String(repeating: "The reader walks along the shore and counts the boats again. ", count: 6)
        var text = ""
        var headings: [Heading] = []
        var blocks = 0
        while text.utf16Length < characters {
            if blocks % 20 == 0 {
                let title = "Section \(blocks / 20 + 1)"
                headings.append(Heading(level: 2, text: title, characterOffset: text.utf16Length))
                text += title + "\n\n"
            }
            text += paragraph + "\n\n"
            blocks += 1
        }
        return Chapter(title: "Measured", text: text, headings: headings)
    }

    /// The physical footprint, in KB, of the web content processes that are
    /// not in `before`: what Activity Monitor calls Memory. The processes
    /// are found with `ps`, by their command's name.
    private static func webContentFootprints(notIn before: Set<Int32>) -> (pids: Set<Int32>, footprintsKB: [Int]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return ([], []) }
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        var pids: Set<Int32> = []
        for line in listing.split(separator: "\n") where line.contains("com.apple.WebKit.WebContent") {
            if let pid = line.split(separator: " ").first.flatMap({ Int32($0) }) { pids.insert(pid) }
        }
        let footprints = pids.subtracting(before).map { pid -> Int in
            var info = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return result == 0 ? Int(info.ri_phys_footprint / 1024) : -1
        }
        return (pids, footprints.sorted())
    }

    /// Milliseconds since `start`, to one decimal.
    private static func milliseconds(since start: Date) -> String {
        String(format: "%.1f", Date().timeIntervalSince(start) * 1000)
    }

    /// Each size loads whole, its map holds, and its numbers are printed.
    func testEachSizeLoadsAndPrintsItsMeasurements() async throws {
        try TestMachine.skipUnlessGitHubRunner("It loads pages of up to 10 million characters to measure their time and memory")
        let before = Self.webContentFootprints(notIn: []).pids
        let page = FormattedTextPage(rules: await FormattedTextLockdown.ruleList.value)
        defer { page.takeDown() }

        for size in Self.sizes {
            let chapter = Self.chapter(characters: size)
            let writeStart = Date()
            let written = FormattedChapterWriter.write(chapter)
            let writeTime = Self.milliseconds(since: writeStart)

            // From the load to the script's answer, with the layout forced.
            let loadStart = Date()
            let loaded = await page.load(written.html, seconds: 120)
            XCTAssertTrue(loaded, "\(size) characters did not load")
            guard loaded else { continue }
            let setup = await page.script("const answer = textmouth.setup(map); document.body.offsetHeight; return answer", ["map": written.scriptMap]) as? [String: Any]
            let loadTime = Self.milliseconds(since: loadStart)
            XCTAssertEqual(setup?["ok"] as? Bool, true, "the map of \(size) characters did not hold")

            // 1,000 updates through the page, a word at a time from the middle.
            let length = chapter.text.utf16Length
            var cached: FormattedTextFollowPolicy.Ranges?
            var trips: [Double] = []
            var rangesTime = 0.0
            var offset = length / 2
            for _ in 0..<1_000 {
                let rangesStart = Date()
                let block = written.blockIndex(at: offset).map { written.blocks[$0].range }
                let ranges = FormattedTextFollowPolicy.ranges(in: chapter.text, at: offset, cached: cached, block: block)
                rangesTime += Date().timeIntervalSince(rangesStart)
                cached = ranges
                let tripStart = Date()
                // Unmarked, as the page is painted while the book plays (B58).
                _ = await page.script("return textmouth.show(s0, s1, w0, w1, scroll, mark)", [
                    "s0": ranges.sentence.lowerBound, "s1": ranges.sentence.upperBound,
                    "w0": ranges.word.lowerBound, "w1": ranges.word.upperBound, "scroll": true, "mark": false,
                ])
                trips.append(Date().timeIntervalSince(tripStart) * 1000)
                // On to the next word.
                offset = min(max(ranges.word.upperBound, offset) + 1, length - 1)
            }
            trips.sort()
            let state = await page.script("return textmouth.state(false)") as? [String: Any]
            XCTAssertEqual(state?["otherChanges"] as? Int, 0, "\(size) characters: updates changed the document")
            let median = trips.isEmpty ? 0 : trips[trips.count / 2]
            let high = trips.isEmpty ? 0 : trips[min(trips.count * 95 / 100, trips.count - 1)]
            let footprints = Self.webContentFootprints(notIn: before).footprintsKB
            print(
                "FORMATTED_MEASURE size=\(size) units=\(length) blocks=\(written.blocks.count) html_bytes=\(written.html.utf8.count) "
                    + "write_ms=\(writeTime) load_ms=\(loadTime) "
                    + "update_ms_p50=\(String(format: "%.2f", median)) update_ms_p95=\(String(format: "%.2f", high)) "
                    + "update_ms_max=\(String(format: "%.2f", trips.last ?? 0)) "
                    + "ranges_ms_per_1000=\(String(format: "%.1f", rangesTime * 1000)) "
                    + "web_content_footprint_kb=\(footprints) paints=\(String(describing: setup?["paints"] as? Bool))"
            )
        }
    }
}
