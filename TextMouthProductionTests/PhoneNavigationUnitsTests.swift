import XCTest
@testable import TextMouth

/// `PlaybackSkipUnitPolicy`: what each kind of book offers, the unit in force,
/// and adjusting through the units, by the spec's "Navigation unit".
@MainActor
final class PhoneNavigationUnitsTests: XCTestCase {
    /// Old preferences and one-sided book records work in both directions.
    /// Changing a step leaves the other pair and the other kind alone.
    func testDirectionalDefaultsAndLegacyBooks() {
        let store = makeSandboxedPreferences("DirectionalSteps")
        PhoneDefaults.setTextNavigationUnit(.paragraph, in: store)
        PhoneDefaults.setAudioNavigationUnit(.seconds60, in: store)

        /// Resolve as for a book without pages.
        func pair(audio: Bool = false, second: Bool = false, forward: String? = nil, back: String? = nil) -> PhoneSkipPair {
            PhoneDefaults.skipPair(
                isAudio: audio, offered: PlaybackSkipUnitPolicy.offered(isAudioBook: audio, hasSeveralPages: false),
                in: store, secondary: second, localForward: forward, localBackward: back
            )
        }

        XCTAssertEqual(pair(), PhoneSkipPair(forward: .paragraph, backward: .paragraph))
        XCTAssertEqual(pair(audio: true), PhoneSkipPair(forward: .seconds60, backward: .seconds60))
        PhoneDefaults.setStep(.heading, isAudio: false, forward: true, secondary: false, in: store)
        PhoneDefaults.setStep(.seconds10, isAudio: true, forward: false, secondary: false, in: store)
        XCTAssertEqual(pair(), PhoneSkipPair(forward: .heading, backward: .paragraph))
        XCTAssertEqual(pair(audio: true), PhoneSkipPair(forward: .seconds60, backward: .seconds10))
        XCTAssertEqual(pair(forward: "Sentence"), PhoneSkipPair(forward: .sentence, backward: .sentence))
        XCTAssertEqual(pair(back: "Bookmark"), PhoneSkipPair(forward: .bookmark, backward: .bookmark))
        XCTAssertEqual(pair(forward: "Bookmark", back: "Page"), PhoneSkipPair(forward: .bookmark, backward: .paragraph))
        XCTAssertEqual(pair(audio: true, forward: "Sentence", back: "Heading"), PhoneSkipPair(forward: .seconds60, backward: .heading))
        XCTAssertEqual(pair(forward: "?", back: "Sentence"), PhoneSkipPair(forward: .heading, backward: .sentence))

        PhoneDefaults.setStep(.bookmark, isAudio: false, forward: false, secondary: true, in: store)
        PhoneDefaults.setStep(.seconds60, isAudio: false, forward: true, secondary: true, in: store)
        PhoneDefaults.setStep(.page, isAudio: true, forward: true, secondary: true, in: store)
        XCTAssertEqual(pair(second: true, forward: "Sentence"), PhoneSkipPair(forward: .seconds60, backward: .bookmark))
        XCTAssertEqual(pair(audio: true, second: true), PhoneSkipPair(forward: .seconds30, backward: .seconds30))
        XCTAssertEqual(pair(), PhoneSkipPair(forward: .heading, backward: .paragraph))
    }

    /// A text book with pages offers every unit, in the pickers' order.
    func testATextBookWithPagesOffersEveryUnitInTheMacsOrder() {
        XCTAssertEqual(
            PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: true),
            SkipUnit.allCases
        )
    }

    /// A text book without pages leaves out Page alone.
    func testATextBookWithoutPagesLeavesOutPage() {
        XCTAssertEqual(
            PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: false),
            SkipUnit.allCases.filter { $0 != .page }
        )
    }

    /// An audiobook has no text to stop at, so Sentence and Paragraph aren't
    /// offered; nor Page without pages.
    func testAnAudiobookLeavesOutSentenceParagraphAndPageWithoutPages() {
        XCTAssertEqual(
            PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: false),
            [.seconds10, .seconds15, .seconds30, .seconds60, .heading, .subheading, .bookmark]
        )
        XCTAssertEqual(
            PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: true),
            [.seconds10, .seconds15, .seconds30, .seconds60, .page, .heading, .subheading, .bookmark]
        )
    }

    /// The book's own unit is in force when the book offers it
    /// (`PhoneDefaults.navigationUnit`, which the reader's model asks).
    func testTheBooksOwnUnitIsInForce() {
        let offered = PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: true)
        XCTAssertEqual(unitInForce(own: "Bookmark", isAudio: false, offered: offered), .bookmark)
    }

    /// With no unit of its own, or one naming no unit, the kind's default is
    /// in force: Settings' choice, else Sentence for a text book.
    func testWithoutAUnitOfItsOwnTheKindsDefaultIsInForce() {
        let offered = PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: false)
        XCTAssertEqual(unitInForce(own: nil, isAudio: false, offered: offered), .sentence)
        XCTAssertEqual(unitInForce(own: "Chapter", isAudio: false, offered: offered, textDefault: .heading), .heading)
    }

    /// A saved unit the book doesn't offer, such as an audiobook's Sentence
    /// or Page in a book without pages, falls to the kind's default.
    func testAUnitTheBookDoesntOfferFallsToTheDefault() {
        let audio = PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: false)
        XCTAssertEqual(unitInForce(own: "Sentence", isAudio: true, offered: audio, audioDefault: .seconds30), .seconds30)
        let text = PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: false)
        XCTAssertEqual(unitInForce(own: "Page", isAudio: false, offered: text), .sentence)
    }

    /// A default the book doesn't offer either, such as Page for an
    /// audiobook without pages, falls to the spec's 15 seconds.
    func testADefaultTheBookDoesntOfferFallsToTheSpecsFallback() {
        let audio = PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: false)
        XCTAssertEqual(unitInForce(own: nil, isAudio: true, offered: audio, audioDefault: .page), .seconds15)
    }

    /// An audiobook that keeps Sentence, as one set on another device may,
    /// moves by 15 seconds, and the lock screen and a headset promise the same
    /// (B160).
    func testTheLockScreenPromisesTheSecondsAnAudiobookFallsBackTo() {
        let steps = PhoneDefaults.skipPair(
            isAudio: true, offered: PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: false),
            in: makeSandboxedPreferences("AudiobookSentence"), localForward: "Sentence", localBackward: "Paragraph"
        )
        XCTAssertEqual(steps, PhoneSkipPair(forward: .seconds15, backward: .seconds15))
        let commands = PhoneRemoteCommandPolicy(unitInForce: { steps }, forward: .sentence, backward: .sentence)
        XCTAssertEqual([commands.skipForwardSeconds, commands.skipBackwardSeconds], [15, 15])
    }

    /// Adjusting up gives the next offered unit, and wraps from the last to
    /// the first; adjusting down goes back, and wraps the other way.
    func testAdjustingStepsThroughTheOfferedUnitsAndWraps() {
        let offered = PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: false)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .sentence, up: true, in: offered), .paragraph)
        // Page isn't offered, so Paragraph steps to Heading.
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .paragraph, up: true, in: offered), .heading)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .bookmark, up: true, in: offered), .seconds10)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .seconds10, up: false, in: offered), .bookmark)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .heading, up: false, in: offered), .paragraph)
    }

    /// A unit not offered steps to the offered unit beside where it sits in
    /// the Mac's order, so a step never lands on a unit that does nothing.
    func testAUnitNotOfferedStepsToItsOfferedNeighbor() {
        let audio = PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: false)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .sentence, up: true, in: audio), .heading)
        XCTAssertEqual(PlaybackSkipUnitPolicy.unit(after: .paragraph, up: false, in: audio), .seconds60)
    }

    /// Every step from every unit, both ways, lands on an offered unit, and
    /// a full round up visits each offered unit once.
    func testEveryStepLandsOnAnOfferedUnit() {
        for isAudioBook in [false, true] {
            for hasPages in [false, true] {
                let offered = PlaybackSkipUnitPolicy.offered(isAudioBook: isAudioBook, hasSeveralPages: hasPages)
                for unit in SkipUnit.allCases {
                    for up in [false, true] {
                        XCTAssertTrue(offered.contains(PlaybackSkipUnitPolicy.unit(after: unit, up: up, in: offered)))
                    }
                }
                // No unit offered fails here, never traps below.
                guard let first = offered.first else {
                    XCTFail("No unit offered, audio \(isAudioBook), pages \(hasPages)")
                    continue
                }
                var visited: [SkipUnit] = []
                var unit = first
                for _ in offered {
                    visited.append(unit)
                    unit = PlaybackSkipUnitPolicy.unit(after: unit, up: true, in: offered)
                }
                XCTAssertEqual(visited, offered)
                XCTAssertEqual(unit, first)
            }
        }
    }

    /// Every unit has whole sentences of its own for Play's hint and for a
    /// move that went nowhere, never a unit's name glued into one sentence:
    /// each reads as the English always did, and no two units share one.
    func testEveryUnitHasItsOwnSentences() {
        XCTAssertEqual(PhoneReaderWording.playHint(movingBy: .sentence), "Moves back or forward by sentence.")
        XCTAssertEqual(PhoneReaderWording.playHint(movingBy: .seconds10), "Moves back or forward by 10 seconds.")
        XCTAssertEqual(PhoneReaderWording.playHint(movingBy: .subheading), "Moves back or forward by subheading.")
        XCTAssertEqual(PhoneReaderWording.nothingThatWay(unit: .subheading, forward: true), "No next subheading.")
        XCTAssertEqual(PhoneReaderWording.nothingThatWay(unit: .page, forward: false), "No previous page.")
        XCTAssertEqual(
            Set(SkipUnit.allCases.map { PhoneReaderWording.playHint(movingBy: $0) }).count,
            SkipUnit.allCases.count,
            "each unit's hint is its own sentence"
        )
        let structural = SkipUnit.allCases.filter { !$0.isTimeBased }
        for forward in [true, false] {
            XCTAssertEqual(
                Set(structural.map { PhoneReaderWording.nothingThatWay(unit: $0, forward: forward) }).count,
                structural.count,
                "each structural unit's refusal is its own sentence"
            )
        }
    }

    // MARK: - Helpers

    /// The unit in force for a book whose own unit is `own`, with Settings'
    /// defaults as given, kept in preferences of the test's own.
    @MainActor
    private func unitInForce(
        own: String?,
        isAudio: Bool,
        offered: [SkipUnit],
        textDefault: SkipUnit? = nil,
        audioDefault: SkipUnit? = nil
    ) -> SkipUnit {
        let preferences = makeSandboxedPreferences("PhoneNavigationUnits")
        if let textDefault { PhoneDefaults.setTextNavigationUnit(textDefault, in: preferences) }
        if let audioDefault { PhoneDefaults.setAudioNavigationUnit(audioDefault, in: preferences) }
        return PhoneDefaults.navigationUnit(ownRawValue: own, isAudio: isAudio, offered: offered, in: preferences)
    }
}
