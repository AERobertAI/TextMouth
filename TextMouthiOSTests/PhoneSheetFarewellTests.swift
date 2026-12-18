import UIKit
import XCTest
@testable import TextMouth

/// `PhoneSheetFarewell`: a reader sheet's farewell announces its sentences once
/// through `PhoneAnnouncer`, and waits for VoiceOver to finish that exact
/// joined announcement before starting the book, or starts at the wait limit
/// if VoiceOver never reports it finished (B50).
///
/// Nothing here plays audio, speaks aloud, or requires VoiceOver to run: each
/// test runs `PhoneAnnouncer`'s scheduler immediately (which records under
/// hosted tests), supplies a private `NotificationCenter`, and posts
/// `UIAccessibility.announcementDidFinishNotification` directly.
@MainActor
final class PhoneSheetFarewellTests: XCTestCase {

    // MARK: - Helpers

    /// Runs `body` with `PhoneAnnouncer.schedule` executing immediately and
    /// returns every announcement recorded during `body`.
    private func recordingAnnouncements(during body: () -> Void) -> [VoiceOverAnnouncement] {
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let before = VoiceOverAnnouncer.recordedAnnouncements.count
        body()
        return Array(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before))
    }

    /// Posts VoiceOver's announcement-finished notification for `words` on
    /// `center`.
    private func postFinished(_ words: String, on center: NotificationCenter) {
        center.post(
            name: UIAccessibility.announcementDidFinishNotification,
            object: nil,
            userInfo: [UIAccessibility.announcementStringValueUserInfoKey: words]
        )
    }

    // MARK: - Joined Words

    /// A two-sentence farewell announces the joined words and starts the book
    /// as soon as those joined words finish, not when only the last sentence
    /// finishes and not at the 4-second limit.
    func testTwoSentenceFarewellStartsBookWhenJoinedWordsFinishNotAtLimit() {
        let center = NotificationCenter()
        let sentences = ["Timer set for 15 minutes", "Sleep timer cancelled."]
        let expected = "Timer set for 15 minutes. Sleep timer cancelled."
        var startCount = 0

        let said = recordingAnnouncements {
            PhoneSheetFarewell.say(
                sentences,
                thenRun: { startCount += 1 },
                voiceOverRunning: true,
                atMost: PhoneSleepTimerModel.longestWaitBeforePlaying,
                notificationCenter: center
            )
        }

        XCTAssertEqual(
            said,
            [VoiceOverAnnouncement(message: expected, priority: .low)],
            "Expected one low-priority announcement of the joined words"
        )
        XCTAssertEqual(startCount, 0, "The book started before VoiceOver finished the farewell")

        // Finishing only the last sentence must not satisfy a wait for the
        // joined announcement.
        postFinished("Sleep timer cancelled.", on: center)
        XCTAssertEqual(startCount, 0, "Finishing only the last sentence started the book")

        // Finishing the exact joined announcement starts the book at once.
        postFinished(expected, on: center)
        XCTAssertEqual(startCount, 1, "Finishing the joined announcement did not start the book before the limit")

        // A duplicate finish notification must not start the book a second time.
        postFinished(expected, on: center)
        XCTAssertEqual(startCount, 1, "A second finish notification started the book again")
    }

    // MARK: - One Sentence

    /// A one-sentence farewell still starts the book when its announced words
    /// finish, including when joining trims surrounding spaces or drops a
    /// trailing empty sentence.
    func testOneSentenceFarewellStartsBookWhenItsWordsFinish() {
        let cases: [(name: String, input: [String], unmatched: String, expected: String)] = [
            (
                name: "plain sentence",
                input: ["Timer set for 15 minutes."],
                unmatched: "Something else.",
                expected: "Timer set for 15 minutes."
            ),
            (
                name: "surrounding whitespace",
                input: ["  Timer set for 15 minutes.  "],
                unmatched: "  Timer set for 15 minutes.  ",
                expected: "Timer set for 15 minutes."
            ),
            (
                name: "trailing empty sentence",
                input: ["Timer set for 15 minutes.", ""],
                unmatched: "",
                expected: "Timer set for 15 minutes."
            ),
        ]

        for entry in cases {
            let center = NotificationCenter()
            var startCount = 0

            let said = recordingAnnouncements {
                PhoneSheetFarewell.say(
                    entry.input,
                    thenRun: { startCount += 1 },
                    voiceOverRunning: true,
                    atMost: PhoneSleepTimerModel.longestWaitBeforePlaying,
                    notificationCenter: center
                )
            }

            XCTAssertEqual(
                said,
                [VoiceOverAnnouncement(message: entry.expected, priority: .low)],
                "\(entry.name): expected one low-priority announcement of '\(entry.expected)', got \(said.map(\.message))"
            )
            XCTAssertEqual(startCount, 0, "\(entry.name): started before VoiceOver finished")

            postFinished(entry.unmatched, on: center)
            XCTAssertEqual(startCount, 0, "\(entry.name): started on non-matching words '\(entry.unmatched)'")

            postFinished(entry.expected, on: center)
            XCTAssertEqual(startCount, 1, "\(entry.name): did not start when '\(entry.expected)' finished")
        }
    }

    // MARK: - Wait Limit and Immediate Start

    /// A farewell whose words never finish still starts the book once the wait
    /// limit passes, and ignores any late finish notification after that.
    func testFarewellWhoseWordsNeverFinishStartsBookAtTheLimit() async {
        let center = NotificationCenter()
        let sentences = ["Timer set for 15 minutes", "Previous timer replaced."]
        let expected = "Timer set for 15 minutes. Previous timer replaced."
        let limit: TimeInterval = 0.2
        var startCount = 0
        let started = expectation(description: "the book started at the wait limit")
        started.assertForOverFulfill = false
        let began = ContinuousClock.now

        let said = recordingAnnouncements {
            PhoneSheetFarewell.say(
                sentences,
                thenRun: {
                    startCount += 1
                    started.fulfill()
                },
                voiceOverRunning: true,
                atMost: limit,
                notificationCenter: center
            )
        }

        XCTAssertEqual(said, [VoiceOverAnnouncement(message: expected, priority: .low)])
        XCTAssertEqual(startCount, 0, "The book started before the wait limit passed")

        postFinished("Unrelated announcement.", on: center)
        XCTAssertEqual(startCount, 0, "An unrelated announcement ended the wait early")

        await fulfillment(of: [started], timeout: 10)
        let elapsed = ContinuousClock.now - began

        XCTAssertEqual(startCount, 1, "The book did not start once at the wait limit")
        XCTAssertGreaterThanOrEqual(
            elapsed,
            .milliseconds(150),
            "The book started before the \(limit)s wait limit (\(elapsed))"
        )

        // A finish notice arriving after the limit must not start the book again.
        postFinished(expected, on: center)
        XCTAssertEqual(startCount, 1, "A late finish notice started the book a second time")
    }

    /// A farewell with only blank strings announces nothing and starts the book
    /// immediately rather than waiting until the limit for words never posted.
    func testBlankFarewellStartsBookAtOnceWithoutWaiting() {
        let center = NotificationCenter()
        var startCount = 0

        let said = recordingAnnouncements {
            PhoneSheetFarewell.say(
                ["", "   "],
                thenRun: { startCount += 1 },
                voiceOverRunning: true,
                atMost: PhoneSleepTimerModel.longestWaitBeforePlaying,
                notificationCenter: center
            )
        }

        XCTAssertEqual(said, [], "A blank farewell announced \(said.map(\.message))")
        XCTAssertEqual(startCount, 1, "A blank farewell waited instead of starting the book at once")
    }

    /// With VoiceOver off, a farewell announces its joined words and starts the
    /// book at once without waiting for a finish notification.
    func testFarewellStartsBookAtOnceWhenVoiceOverIsOff() {
        let center = NotificationCenter()
        let sentences = ["Timer set for 15 minutes", "Previous timer replaced."]
        let expected = "Timer set for 15 minutes. Previous timer replaced."
        var startCount = 0

        let said = recordingAnnouncements {
            PhoneSheetFarewell.say(
                sentences,
                thenRun: { startCount += 1 },
                voiceOverRunning: false,
                atMost: PhoneSleepTimerModel.longestWaitBeforePlaying,
                notificationCenter: center
            )
        }

        XCTAssertEqual(said, [VoiceOverAnnouncement(message: expected, priority: .low)])
        XCTAssertEqual(startCount, 1, "With VoiceOver off, the book waited instead of starting at once")
    }
}
