import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The edit timeline (FR04): how each edit rearranges the stretches of sound,
/// to the sample, how times round to samples, which edits are refused and
/// for what reason, and how chapter markers follow the sound through
/// cuts, trims, moves, insertions, punch-ins, and filters. Pure values: no
/// audio is read or written.
final class AudioEditTimelineTests: XCTestCase {

    /// An empty first clip must not become "play the whole file" on
    /// either route back into the reader, even at the very start.
    func testAnEmptySectionKeepsItsHeadingAndPlaysNothing() throws {
        let folder = URL(fileURLWithPath: "/book/audio", isDirectory: true)
        let empty = AudioClip(file: "a.wav", startTime: 0, endTime: 0, empty: true)
        let tail = AudioClip(file: "b.wav", startTime: 1, endTime: 3)
        let sections = try [
            XCTUnwrap(AudioSegment(title: "Part", clips: [empty])),
            XCTUnwrap(AudioSegment(title: "Chapter", clips: [empty, tail]))
        ]
        let encoded = try JSONEncoder().encode(sections)
        let decoded = try JSONDecoder().decode([AudioSegment].self, from: encoded)
        XCTAssertEqual(decoded, sections)
        let index = BookContentIndex.build(
            fromChapters: sections.map { Chapter(title: $0.title, text: " ") },
            format: .audio, audioSegments: decoded
        )
        XCTAssertNil(index.validationFailure(for: .audio, audioBaseURL: nil))
        XCTAssertEqual(index.totalAudioDuration, 2)
        let restored = try XCTUnwrap(index.restoredAudioSegments())
        XCTAssertEqual(restored, sections)
        let first = try XCTUnwrap(restored.first)
        let last = try XCTUnwrap(restored.last)
        XCTAssertNil(AudioClipChain(segment: first, folder: folder).playable)
        let chain = try XCTUnwrap(AudioClipChain(segment: last, folder: folder).playable)
        XCTAssertEqual(chain.clips.map(\.url.lastPathComponent), ["b.wav"])
        XCTAssertEqual(chain.startTimes, [0])
        let open = AudioSegment(title: "Whole", file: "a.wav", startTime: 0, endTime: 0)
        XCTAssertNotNil(AudioClipChain(segment: open, folder: folder).playable)
    }

    /// A cut spans a shared clip, empties another and meets a paste
    /// exactly at a section boundary. Every use of the same sound agrees.
    func testSectionEdgesFollowSamplesAcrossACutAndAPaste() throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.cut(.init(start: 4.004, end: 8.001)))
        try timeline.applyRearranging(.insertSilence(at: 4, duration: 2))
        let clock = try XCTUnwrap(timeline.sectionClock)
        let first = AudioClip(file: "a", startTime: 0, endTime: 6)
        let shared = AudioClip(file: "a", startTime: 3, endTime: 10)
        let gone = AudioClip(file: "a", startTime: 5, endTime: 7)
        let next = AudioClip(file: "a", startTime: 8, endTime: 30.5)
        XCTAssertEqual(try [first, shared, gone, next, shared].map { try clock.clip($0) }, [
            AudioClip(file: "a", startTime: 0, endTime: 4),
            AudioClip(file: "a", startTime: 3, endTime: 8),
            AudioClip(file: "a", startTime: 4, endTime: 4, empty: true),
            AudioClip(file: "a", startTime: 4, endTime: 28),
            AudioClip(file: "a", startTime: 3, endTime: 8)
        ])
        XCTAssertEqual(clock.time(8, .sound), 6)
        let emptied = clock.speech(from: 5, to: 7)
        XCTAssertEqual(emptied.start, 4)
        XCTAssertEqual(emptied.end, 4)
        XCTAssertThrowsError(try clock.clip(AudioClip(file: "a", startTime: 1, endTime: 33)))
    }

    /// Use frame identities as an independent check on the time
    /// arithmetic. For every cut, paste and possible section of this
    /// short file, the inserted frame belongs with the following sound
    /// (or the preceding sound on an append).
    func testEveryCutAndPasteOfSixFramesKeepsExactlyTheExpectedSamples() throws {
        let file = AudioEditTimeline(sampleRate: 100, baseFrames: 6)
        let ranges = (0..<6).flatMap { first in ((first + 1)...6).map { first..<$0 } }
        for cut in ranges where cut.count < 6 {
            let kept = (0..<6).filter { !cut.contains($0) }
            for paste in 0...kept.count {
                var timeline = file
                timeline.sectionClock = .init(duration: file.duration)
                try timeline.applyRearranging(.cut(.init(start: Double(cut.lowerBound) / 100, end: Double(cut.upperBound) / 100)))
                try timeline.applyRearranging(.insertSilence(at: Double(paste) / 100, duration: 0.01))
                let clock = try XCTUnwrap(timeline.sectionClock)
                let beside = try XCTUnwrap(kept.dropFirst(paste).first ?? kept.last)
                let owners = Array(kept.prefix(paste)) + [beside] + Array(kept.dropFirst(paste))
                for original in ranges {
                    let clip = try clock.clip(.init(file: "a", startTime: Double(original.lowerBound) / 100,
                                                    endTime: Double(original.upperBound) / 100))
                    let start = timeline.frame(at: clip.startTime), end = timeline.frame(at: clip.endTime)
                    let expected = owners.enumerated().compactMap { original.contains($0.element) ? $0.offset : nil }
                    let actual = owners.indices.filter { Int64($0) >= start && Int64($0) < end }
                    guard actual == expected, (clip.empty == true) == expected.isEmpty,
                          start >= 0, start <= end, end <= timeline.length else {
                        return XCTFail("Cut \(cut), paste \(paste), section \(original): wanted \(expected), got \(clip).")
                    }
                }
            }
        }
    }

    /// A title learned from the narrator follows the speaker's words.
    /// The section itself also plays the new material at the same edge.
    func testPastingAtTheNameMovesTheSpeechWithoutLosingTheSectionStart() throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.insertSilence(at: 4, duration: 2))
        var section = AudioSegment(title: "Entry", file: "a", startTime: 4, endTime: 10)
        section.nameClip = AudioClip(file: "a", startTime: 4, endTime: 5)
        section.headingsBefore = [.init(title: "Log", level: 1, nameClip: section.nameClip)]
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let mapped = try XCTUnwrap(edit.sections([section], file: "a").first)
        XCTAssertEqual(mapped.startTime, 4)
        XCTAssertEqual(mapped.endTime, 12)
        XCTAssertEqual(mapped.nameClip, AudioClip(file: "a", startTime: 6, endTime: 7))
        XCTAssertEqual(mapped.headingsBefore.first?.nameClip, mapped.nameClip)
    }

    /// A zero end may be a cut or an open clip. A page of the cut clip
    /// must never be read as a position in the following recording.
    func testPageInAnEmptyOpeningClipCanOnlyNameTheJoin() throws {
        let empty = AudioClip(file: "a", startTime: 0, endTime: 0, empty: true)
        let next = AudioClip(file: "b", startTime: 0, endTime: 2)
        var cut = try XCTUnwrap(AudioSegment(title: "Log", clips: [empty, next]))
        cut.pages = [.init(label: "12", clipIndex: 0, startTime: 0), .init(label: "13", clipIndex: 0, startTime: 0.5)]
        var open = AudioSegment(title: cut.title, file: "a", startTime: 0, endTime: 0)
        open.pages = cut.pages
        XCTAssertEqual(cut.pageBreaks(characterCount: 20, duration: 2, limit: 2).map(\.label), ["12", "13"])
        XCTAssertEqual(cut.pageBreaks(characterCount: 20, duration: 2, limit: 2).map(\.characterOffset), [0, 0])
        XCTAssertEqual(open.pageBreaks(characterCount: 20, duration: 2, limit: 2).map(\.label), ["12", "13"])
    }

    /// Closing the end of a section leaves its last page at the last
    /// reachable tenth. Adding an earlier clip can round it to the end.
    func testCutThroughFinalPageOfALaterClipKeepsItsLabel() throws {
        var section = try XCTUnwrap(AudioSegment(title: "Log", clips: [
            AudioClip(file: "b", startTime: 0, endTime: 10),
            AudioClip(file: "a", startTime: 0.5, endTime: 1.5)
        ]))
        section.pages = [.init(label: "24", clipIndex: 1, startTime: 1.25)]
        var timeline = makeTimeline()
        timeline.sectionClock = .init(duration: timeline.duration)
        try timeline.applyRearranging(.cut(.init(start: 1, end: 1.5)))
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let mapped = try XCTUnwrap(edit.sections([section], file: "a").first)
        let breaks = mapped.pageBreaks(characterCount: 105, duration: 10.5, limit: 1)
        XCTAssertEqual(breaks.map(\.label), ["24"])
        XCTAssertEqual(breaks.first?.characterOffset, 104)
    }

    /// Repeated fractional-second cuts leave no tiny playable clip.
    func testACutAtAnEarlierFractionalJoinLeavesNoStrayFrame() throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.cut(.init(start: 0, end: 0.1)))
        try timeline.applyRearranging(.cut(.init(start: 0.2, end: 0.3)))
        let clock = try XCTUnwrap(timeline.sectionClock)
        let clip = try clock.clip(.init(file: "a", startTime: 0.3, endTime: 0.4))
        XCTAssertEqual(clip.empty, true)
        XCTAssertEqual(clip.startTime, 0.2)
        XCTAssertEqual(clip.endTime, 0.2)
    }

    /// A book gives its headings' times in milliseconds, which fall between
    /// two samples at most rates. A cut or a paste at a heading's mark must
    /// not leave half a sample of the section, or put the new sound before it.
    func testAnEditAtAHeadingBetweenTwoSamplesIsAtThatHeading() throws {
        for rate in [11_025.0, 22_050, 44_100] {
            for ms in 4_000..<4_020 {
                let start = Double(ms) / 1000, end = Double(ms + 2_345) / 1000
                let section = AudioClip(file: "a", startTime: start, endTime: end)
                var cut = AudioEditTimeline(sampleRate: rate, baseFrames: Int64(rate) * 30)
                cut.sectionClock = .init(duration: 30)
                var paste = cut
                try cut.applyRearranging(.cut(.init(start: start, end: end)))
                XCTAssertEqual(try cut.sectionClock?.clip(section).empty, true, "\(start) at \(rate) Hz")

                try paste.applyRearranging(.insertSilence(at: start, duration: 1))
                let clock = try XCTUnwrap(paste.sectionClock)
                let before = try clock.clip(.init(file: "a", startTime: 1, endTime: start)), after = try clock.clip(section)
                XCTAssertEqual(before.endTime, start, accuracy: 1 / rate, "\(start) at \(rate) Hz")
                XCTAssertEqual(after.startTime, before.endTime, "\(start) at \(rate) Hz")
                XCTAssertEqual(after.endTime, end + 1, accuracy: 1 / rate, "\(start) at \(rate) Hz")
            }
        }
    }

    /// Trims close to a point even at the end. An append belongs only
    /// to the remaining playing section, never to the silent one.
    func testAppendingAfterATrimExtendsOnlyPlayingSections() throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.trimStart(to: 1))
        try timeline.applyRearranging(.trimEnd(at: 10))
        try timeline.applyRearranging(.insertSilence(at: 10, duration: 1))
        let clock = try XCTUnwrap(timeline.sectionClock)
        XCTAssertEqual(try clock.clip(.init(file: "a", startTime: 0, endTime: 0)).endTime, 11)
        XCTAssertEqual(try clock.clip(.init(file: "a", startTime: 12, endTime: 15)).empty, true)
    }

    /// Words and places travel inside a move. A section describes the
    /// span left behind, like a cut followed by a paste elsewhere.
    func testMovedSoundAndSectionEdgesHaveDifferentDestinations() throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.move(.init(start: 5, end: 8), to: 15))
        let clock = try XCTUnwrap(timeline.sectionClock)
        XCTAssertEqual(clock.time(6, .sound), 13)
        XCTAssertEqual(clock.time(6), 5)
        XCTAssertEqual(clock.time(12, .sound), 9)
        XCTAssertEqual(clock.time(18), 18)
    }

    /// Silence is removed at its actual positions within the filtered
    /// stretch. A processor that only reports a new length is refused.
    func testSilenceGapsMoveOnlyWhatFollowsThem() async throws {
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        let selection = AudioTimeRange(start: 3, end: 13)
        try await timeline.apply(.filter(chain: "silenceremove", range: selection), processor: GapProcessor())
        let clock = try XCTUnwrap(timeline.sectionClock)
        XCTAssertEqual([4.0, 6, 8, 11, 12, 29].map { clock.time($0) }, [4, 5, 6, 8, 9, 26])
        let change = try XCTUnwrap(clock.steps.first)
        XCTAssertEqual(change.inverse.map(9, .sound), 12)
        do {
            try await timeline.apply(.filter(chain: "atempo=2", range: nil), processor: HalvingProcessor())
            XCTFail("An unmeasured speed change was accepted.")
        } catch AudioEditError.invalidEdit(let reason) {
            XCTAssertEqual(reason, AudioEditWording.sectionTiming)
        }
        XCTAssertEqual(timeline.sectionClock, clock)
    }

    /// A device with 0.6.19 gets the edited book by sync. That version
    /// refuses a clip that ends where it starts, and plays a whole file for
    /// one from zero to zero. It finds a millisecond of sound instead.
    func testAnEmptiedSectionIsAMillisecondToAnEarlierVersion() throws {
        /// What every version reads of a section and of a clip.
        struct Earlier: Decodable {
            let file: String
            let startTime, endTime: Double
            let clips: [Earlier]?
        }
        let playing = AudioClip(file: "a.wav", startTime: 2, endTime: 0)
        for join in [0, 0.0004, 1.2345678901234567, 9] {
            let cut = AudioClip(file: "a.wav", startTime: join, endTime: join, empty: true)
            var section = try XCTUnwrap(AudioSegment(title: "Stop", clips: [cut, playing], nameClip: cut))
            section.pages = [.init(label: "7", clipIndex: 0, startTime: join)]
            let bytes = try JSONEncoder().encode(section)
            XCTAssertEqual(try JSONDecoder().decode(AudioSegment.self, from: bytes), section)
            let earlier = try JSONDecoder().decode(Earlier.self, from: bytes)
            for clip in [earlier] + (earlier.clips ?? []).prefix(1) {
                XCTAssertEqual(clip.endTime - clip.startTime, 0.001, accuracy: 1e-9)
                XCTAssertEqual(clip.startTime, max(0, join - 0.001))
            }
            XCTAssertEqual(earlier.clips?.last?.endTime, 0)
        }
        // A manifest of another program can use the word as it likes.
        let other = Data(#"{"file":"a.wav","startTime":1,"endTime":2,"empty":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AudioClip.self, from: other), AudioClip(file: "a.wav", startTime: 1, endTime: 2))
    }

    // MARK: - Stretches of Sound

    /// One Mac divides a chapter, then the other cuts two seconds.
    /// Chapter two on the older row is chapter three now. Neither the
    /// bookmark nor the position has a mark of the file it came from.
    func testOlderPlacesKeepTheirChapterStartAcrossSaves() throws {
        let split = singleEdit(.setChapter(at: 4, title: "Part"), before: 20, after: 20)
        let cut = singleEdit(.cut(.init(start: 11, end: 13)), before: 20, after: 18)
        let first = AudioEditPlaces.Change(
            from: .init(book: "initial"), to: .init(book: "split"), route: split, source: .chapters(starts: [0, 100])
        )
        let next = AudioEditPlaces.Change(from: first.to, to: .init(book: "short"), route: cut)
        let history = try JSONDecoder().decode([AudioEditPlaces.Change].self, from: JSONEncoder().encode([first, next]))
        let before = placeIndex([40, 60, 100]), after = placeIndex([40, 60, 80])
        let bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 50)
        let position = ReadingPosition(chapterIndex: 1, characterOffset: 50, globalCharacterOffset: 150)
        let moved = AudioEditPlaces.follow(
            cut, bookmarks: [bookmark], position: position, track: nil, from: before, to: after,
            edition: .init(book: "short", index: after, changes: history), rowHash: "initial"
        )
        XCTAssertEqual(moved.bookmarks.first?.place, .init(chapter: 2, offset: 30))
        XCTAssertEqual(moved.position?.place, moved.bookmarks.first?.place)
        XCTAssertEqual(moved.position?.globalCharacterOffset, 130)
        XCTAssertEqual(moved.bookmarks.first?.audioPlace?.start, 100)
    }

    /// The folder checksum changes on every save. The first Mac cuts
    /// twice in the second track, changing its extension. The other
    /// saves a change to the first. Follow only the cuts its row lacks.
    func testOlderPlacesFollowTheRightSavesOfEachTrack() throws {
        let first = AudioEditPlaces.Change(
            from: .init(book: "initial", track: "b.mp3"), to: .init(book: "initial", track: "b.m4a", render: "one"),
            route: singleEdit(.cut(.init(start: 0, end: 1)), before: 10, after: 9), source: .tracks(hash: "initial")
        )
        let second = AudioEditPlaces.Change(
            from: first.to, to: .init(book: "initial", track: "b.m4a", render: "two"),
            route: singleEdit(.cut(.init(start: 4, end: 6)), before: 9, after: 7), source: .tracks(hash: "short")
        )
        let third = AudioEditPlaces.Change(
            from: .init(book: "initial", track: "a.wav"), to: .init(book: "initial", track: "a.wav", render: "three"),
            route: singleEdit(.trimStart(to: 1), before: 10, after: 9), source: .tracks(hash: "shorter")
        )
        let names = ["a.wav", "b.m4a"]
        let before = placeIndex([100, 70], tracks: names), after = placeIndex([90, 70], tracks: names)
        let history = try JSONDecoder().decode([AudioEditPlaces.Change].self, from: JSONEncoder().encode([first, second, third]))
        let saved = AudioEditPlaces.Edition(
            book: "initial", index: after, changes: history, renders: ["a.wav": "three", "b.m4a": "two"]
        )
        for (row, old) in [("initial", 80), ("short", 70), ("shorter", 50)] {
            let places = AudioEditPlaces.follow(
                third.route, bookmarks: [Bookmark(number: 1, chapterIndex: 1, characterOffset: old)],
                position: ReadingPosition(chapterIndex: 1, characterOffset: old, globalCharacterOffset: 100 + old),
                track: .init(before: "a.wav", after: "a.wav"), from: before, to: after, edition: saved, rowHash: row
            )
            XCTAssertEqual(places.bookmarks.first?.place, .init(chapter: 1, offset: 50), row)
            XCTAssertEqual(places.position?.globalCharacterOffset, 140, row)
            XCTAssertEqual(places.position?.audioPlace?.file, second.to, row)
        }
    }

    /// One save whose sound moves by a single edit.
    private func singleEdit(_ edit: AudioEdit, before: Double, after: Double) -> AudioEditorTimeMap.Route {
        var route = AudioEditorTimeMap.Route()
        let entry = AudioEditEntry(id: UUID(), madeAt: Date(), edit: edit)
        route.make(.init(entry, before: before, after: after))
        return route
    }

    /// A chapter per length, counted in tenths of a second. Only a
    /// folder of tracks has a separate path for each chapter.
    private func placeIndex(_ lengths: [Int], tracks: [String]? = nil) -> BookContentIndex {
        let folder = URL(fileURLWithPath: "/book/audio", isDirectory: true)
        return BookContentIndex.build(
            fromChapters: lengths.map { Chapter(title: "Part", text: String(repeating: " ", count: $0)) }, format: .audio,
            audioFilePaths: tracks?.map { folder.appendingPathComponent($0).path }, audioBaseURL: folder
        )
    }

    /// A later sync has only the saved route and the listener's old
    /// mark. Within a mixed chapter every occurrence is still distinct.
    func testSavedSectionRouteFollowsEachUseOfATrackAndTheTrackBetween() throws {
        let a = AudioClip(file: "a", startTime: 1, endTime: 5)
        let b = AudioClip(file: "b", startTime: 4, endTime: 6)
        let section = try XCTUnwrap(AudioSegment(title: "One", clips: [a, b, a]))
        /// Count this chapter in the same tenths as playback.
        func index(_ segments: [AudioSegment], ticks: Int) -> BookContentIndex {
            BookContentIndex.build(fromChapters: [Chapter(title: "One", text: String(repeating: " ", count: ticks))],
                                   format: .audio, audioSegments: segments)
        }
        var timeline = makeTimeline()
        timeline.sectionClock = AudioSectionClock(duration: timeline.duration)
        try timeline.applyRearranging(.cut(.init(start: 2, end: 3)))
        let clock = try XCTUnwrap(timeline.sectionClock)
        var edit = AudioSectionEdit(previous: nil, clock: clock)
        let previous = index([section], ticks: 100)
        let current = index(try edit.sections([section], file: "a"), ticks: 80)
        let sections = try AudioEditPlaces.Sections(
            book: "edited", track: .init(before: "a", after: "a"),
            previous: previous, current: current, from: nil, to: clock
        )
        let change = AudioEditPlaces.Change(
            from: .init(book: "initial"), to: .init(book: "edited"), route: .init(), sections: sections
        )
        let bytes = try JSONEncoder().encode([change])
        let history = try JSONDecoder().decode([AudioEditPlaces.Change].self, from: bytes)
        let old = AudioEditPlaces.Edition(book: "initial", index: previous)
        let downloaded = AudioEditPlaces.Edition(book: "edited", index: current, changes: history)
        // The last tick and the saved end of the book travel separately.
        for (was, now) in [(5, 5), (15, 10), (35, 25), (45, 35), (65, 55), (95, 75), (99, 79), (100, 80)] {
            let mark = try XCTUnwrap(old.mark(at: .init(chapter: 0, offset: was)))
            let moved = try XCTUnwrap(downloaded.moved(mark))
            XCTAssertEqual(moved.at, .init(chapter: 0, offset: now))
            XCTAssertEqual(downloaded.moved(moved), moved)
        }
    }

    /// Trimming equal lengths from opposite ends of a silent track can give
    /// the very same bytes. After an undo, the other trim can still be
    /// saved, and a note follows the one that was made last.
    func testAnotherCutToTheSameSoundLeavesANoteInTheBook() throws {
        /// The same one-section book, before or after either trim.
        func index(_ ticks: Int) -> BookContentIndex {
            let chapter = Chapter(title: "Rest", text: String(repeating: " ", count: ticks))
            let section = AudioSegment(title: chapter.title, file: "a", startTime: 0, endTime: Double(ticks) / 10)
            return BookContentIndex.build(fromChapters: [chapter], format: .audio, audioSegments: [section])
        }
        let full = index(20), short = index(15)
        let track = AudioEditPlaces.Track(before: "a", after: "a")
        let original = AudioSectionClock(duration: 2)
        var head = makeTimeline(seconds: 2)
        head.sectionClock = original
        var tail = head
        try head.applyRearranging(.trimStart(to: 0.5))
        try tail.applyRearranging(.trimEnd(at: 1.5))
        let cut = try XCTUnwrap(head.sectionClock)
        let first = try AudioEditPlaces.Sections(
            book: "short", track: track, previous: full, current: short, from: original, to: cut
        )
        let undo = try AudioEditPlaces.Sections(
            book: "full", track: track, previous: short, current: full, from: cut, to: original
        )
        let other = try AudioEditPlaces.Sections(
            book: "short", track: track, previous: full, current: short, from: original, to: XCTUnwrap(tail.sectionClock)
        )
        let save = AudioEditPlaces.Change(from: .init(book: "full"), to: .init(book: "short"), route: .init(), sections: first)
        let restore = AudioEditPlaces.Change(from: save.to, to: save.from, route: .init(), sections: undo)
        let again = AudioEditPlaces.Change(from: save.from, to: save.to, route: .init(), sections: other)
        let note = AudioEditPlaces.Mark(file: save.from, at: .init(chapter: 0, offset: 8))
        for (changes, offset) in [([save], 3), ([save, restore, again], 8)] {
            let edition = AudioEditPlaces.Edition(book: "short", index: short, changes: changes)
            XCTAssertEqual(edition.moved(note)?.at.offset, offset)
        }
    }

    /// A note can predate several saves. Returning from a cut to the
    /// preceding edition must recover its exact offset inside that cut.
    func testUndoingOnlyTheSecondCutRecoversANoteInsideIt() throws {
        /// A recorded section, with its length counted in tenths.
        func index(_ ticks: Int) -> BookContentIndex {
            let chapter = Chapter(title: "Log", text: String(repeating: " ", count: ticks))
            let section = AudioSegment(title: chapter.title, file: "a", startTime: 0, endTime: Double(ticks) / 10)
            return BookContentIndex.build(fromChapters: [chapter], format: .audio, audioSegments: [section])
        }
        let original = index(20), shorter = index(18), shortest = index(14)
        let track = AudioEditPlaces.Track(before: "a", after: "a")
        var timeline = makeTimeline(seconds: 2)
        timeline.sectionClock = .init(duration: 2)
        try timeline.applyRearranging(.cut(.init(start: 0, end: 0.2)))
        let first = try XCTUnwrap(timeline.sectionClock)
        try timeline.applyRearranging(.cut(.init(start: 0.3, end: 0.7)))
        let second = try XCTUnwrap(timeline.sectionClock)
        let a = AudioEditPlaces.File(book: "first")
        let b = AudioEditPlaces.File(book: "second")
        let c = AudioEditPlaces.File(book: "third")
        let steps = try [
            AudioEditPlaces.Change(from: a, to: b, route: .init(), sections: .init(
                book: b.book, track: track, previous: original, current: shorter, from: nil, to: first)),
            AudioEditPlaces.Change(from: b, to: c, route: .init(), sections: .init(
                book: c.book, track: track, previous: shorter, current: shortest, from: first, to: second)),
            AudioEditPlaces.Change(from: c, to: b, route: .init(), sections: .init(
                book: b.book, track: track, previous: shortest, current: shorter, from: second, to: first))
        ]
        let mark = AudioEditPlaces.Mark(file: a, at: .init(chapter: 0, offset: 7))
        let firstSave = AudioEditPlaces.Edition(book: b.book, index: shorter, changes: steps)
        let secondSave = AudioEditPlaces.Edition(book: c.book, index: shortest, changes: steps)
        let moved = try XCTUnwrap(firstSave.moved(mark))
        let cut = try XCTUnwrap(secondSave.moved(moved))
        XCTAssertEqual(moved.at.offset, 5)
        XCTAssertEqual(cut.at.offset, 3)
        XCTAssertEqual(firstSave.moved(cut), moved)
    }

    /// Adding two clip lengths and reading one stored tick can differ
    /// by a fraction of a frame at the very same sound.
    func testBookmarkAtAFractionalJoinFollowsTheSoundAfterAPaste() throws {
        /// A tenth plus two tenths puts the next clip just past tick 3.
        func index(_ ticks: Int) throws -> BookContentIndex {
            let clips = [
                AudioClip(file: "b", startTime: 0, endTime: 0.1),
                AudioClip(file: "c", startTime: 0, endTime: 0.2),
                AudioClip(file: "a", startTime: 0, endTime: Double(ticks) / 10)
            ]
            let section = try XCTUnwrap(AudioSegment(title: "Stops", clips: clips))
            let chapter = Chapter(title: section.title, text: String(repeating: " ", count: ticks + 3))
            return BookContentIndex.build(fromChapters: [chapter], format: .audio, audioSegments: [section])
        }
        var timeline = makeTimeline(seconds: 1)
        timeline.sectionClock = .init(duration: 1)
        try timeline.applyRearranging(.insertSilence(at: 0, duration: 0.1))
        let current = try index(11)
        let sections = try AudioEditPlaces.Sections(
            book: "after", track: .init(before: "a", after: "a"), previous: index(10),
            current: current, from: nil, to: XCTUnwrap(timeline.sectionClock)
        )
        let change = AudioEditPlaces.Change(
            from: .init(book: "before"), to: .init(book: "after"), route: .init(), sections: sections
        )
        let edition = AudioEditPlaces.Edition(book: "after", index: current, changes: [change])
        let note = AudioEditPlaces.Mark(file: change.from, at: .init(chapter: 0, offset: 3))
        XCTAssertEqual(edition.moved(note)?.at.offset, 4)
    }

    /// A move starting right after the phrase leaves it alone, even when an
    /// earlier trim leaves its end a fraction past the same frame. One that
    /// takes a moment of it along leaves the rest where it was.
    func testMoveBesideATrimmedPhraseKeepsItsExactEdge() throws {
        var timeline = makeTimeline(seconds: 2)
        timeline.sectionClock = .init(duration: 2)
        try timeline.applyRearranging(.trimStart(to: 0.1))
        try timeline.applyRearranging(.move(.init(start: 0.3, end: 0.5), to: 1))
        let clock = try XCTUnwrap(timeline.sectionClock)
        for end in [0.4, 0.42] {
            let phrase = clock.speech(from: 0.1, to: end)
            XCTAssertEqual(phrase.start, 0)
            XCTAssertEqual(phrase.end, 0.3)
        }
    }

    /// Save an edit to a, another to b, then undo only a. A mark can
    /// arrive with the second edit or after the undo.
    private func partialUndo(
        first: AudioSectionClock, second: AudioSectionClock,
        original: BookContentIndex, one: BookContentIndex, both: BookContentIndex, final: BookContentIndex
    ) throws -> (both: AudioEditPlaces.Edition, final: AudioEditPlaces.Edition) {
        typealias Places = AudioEditPlaces
        let a = Places.Track(before: "a", after: "a"), b = Places.Track(before: "b", after: "b")
        let changes = try [
            Places.Change(from: .init(book: "original"), to: .init(book: "one"), route: .init(), sections: .init(
                book: "one", track: a, previous: original, current: one, from: nil, to: first)),
            Places.Change(from: .init(book: "one"), to: .init(book: "both"), route: .init(), sections: .init(
                book: "both", track: b, previous: one, current: both, from: nil, to: second)),
            Places.Change(from: .init(book: "both"), to: .init(book: "final"), route: .init(), sections: .init(
                book: "final", track: a, previous: both, current: final, from: first, to: .init(duration: first.duration)))
        ]
        return (.init(book: "both", index: both, changes: changes), .init(book: "final", index: final, changes: changes))
    }

    /// A second track's edit changes the book hash, so undoing the
    /// first cut cannot take a shortcut back to the original edition.
    func testUndoRestoresTheNoteInTheRightUseWhileAnotherTrackStaysCut() throws {
        typealias Places = AudioEditPlaces
        /// The note is in the second use of a, even if both uses vanish.
        func index(_ a: Int, _ b: Int) throws -> BookContentIndex {
            let first = AudioClip(file: "b", startTime: 0, endTime: Double(b) / 10)
            let repeated = AudioClip(file: "a", startTime: 0, endTime: Double(a) / 10, empty: a == 0 ? true : nil)
            let clips = try XCTUnwrap(AudioSegment(title: "Stops", clips: [first, repeated, repeated]))
            let chapter = Chapter(title: clips.title, text: String(repeating: " ", count: b + a * 2))
            return BookContentIndex.build(fromChapters: [chapter], format: .audio, audioSegments: [clips])
        }
        /// Cut into the first second, leaving the rest of the file intact.
        func cut(_ ticks: Int) -> AudioSectionClock {
            .init(duration: 2, steps: [.init(old: .init(start: 0, end: Double(ticks) / 10), new: .init(start: 0, end: 0))])
        }
        let original = try index(10, 10), final = try index(10, 7)
        let note = Places.Mark(file: .init(book: "original"), at: .init(chapter: 0, offset: 24))
        for removed in [6, 10] {
            let one = try index(10 - removed, 10), both = try index(10 - removed, 7)
            let (saved, received) = try partialUndo(
                first: cut(removed), second: cut(3), original: original, one: one, both: both, final: final
            )
            let cutNote = try XCTUnwrap(saved.moved(note))
            XCTAssertEqual(received.moved(cutNote)?.at.offset, 21)
            XCTAssertEqual(received.moved(note)?.at.offset, 21)
        }
    }

    /// A move can cross into a new heading. Undo must recover both the
    /// old heading and which use of the repeated recording held the note.
    func testUndoOfAMoveReturnsToTheRightHeadingAndRepeatedClip() throws {
        typealias Places = AudioEditPlaces
        /// A two-tenths phrase moves to the third heading. A separate
        /// trim of b changes the book's checksum.
        func index(moved: Bool, trimmed: Bool) throws -> BookContentIndex {
            let ticks = moved ? 8 : 10
            let join = Double(ticks) / 10
            let repeated = AudioClip(file: "a", startTime: 0, endTime: join)
            let sections = [
                AudioSegment(title: "Preview", file: "a", startTime: 0, endTime: join),
                try XCTUnwrap(AudioSegment(title: "Repeat", clips: [repeated, repeated])),
                AudioSegment(title: "Later", file: "a", startTime: join, endTime: 2),
                AudioSegment(title: "End", file: "b", startTime: 0, endTime: trimmed ? 0.8 : 1)
            ]
            let lengths = [ticks, 2 * ticks, 20 - ticks, trimmed ? 8 : 10]
            let chapters = zip(sections, lengths).map { Chapter(title: $0.title, text: String(repeating: " ", count: $1)) }
            return BookContentIndex.build(fromChapters: chapters, format: .audio, audioSegments: sections)
        }
        let move = AudioSectionClock(duration: 2, steps: [
            .init(old: .init(start: 0.2, end: 0.4), new: .init(start: 1.3, end: 1.5))
        ])
        let trim = AudioSectionClock(duration: 1, steps: [
            .init(old: .init(start: 0.8, end: 1), new: .init(start: 0.8, end: 0.8))
        ])
        let before = try index(moved: false, trimmed: false), moved = try index(moved: true, trimmed: false)
        let both = try index(moved: true, trimmed: true), final = try index(moved: false, trimmed: true)
        let note = Places.Mark(file: .init(book: "original"), at: .init(chapter: 1, offset: 13))
        let (saved, restored) = try partialUndo(first: move, second: trim, original: before, one: moved, both: both, final: final)
        let carried = try XCTUnwrap(saved.moved(note))
        XCTAssertEqual(carried.at, .init(chapter: 2, offset: 6))
        XCTAssertEqual(restored.moved(carried)?.at, note.at)
        XCTAssertEqual(restored.moved(note)?.at, note.at)
    }

    /// A note in a passage that is cut stays at the join in its own section,
    /// even if that save also undoes a move which had carried it away.
    func testNoteStaysInItsSectionWhenItsMoveIsUndoneAndThePassageCut() throws {
        typealias Places = AudioEditPlaces
        /// Two headings, the second one `join` tenths into the recording.
        func index(_ join: Int, of ticks: Int) -> BookContentIndex {
            let sections = [0..<join, join..<ticks].map {
                AudioSegment(title: "Stop", file: "a", startTime: Double($0.lowerBound) / 10, endTime: Double($0.upperBound) / 10)
            }
            let chapters = [join, ticks - join].map { Chapter(title: "Stop", text: String(repeating: " ", count: $0)) }
            return BookContentIndex.build(fromChapters: chapters, format: .audio, audioSegments: sections)
        }
        /// Two seconds of recording after one edit.
        func clock(_ edit: AudioEdit) throws -> AudioSectionClock {
            var timeline = makeTimeline(seconds: 2)
            timeline.sectionClock = .init(duration: 2)
            try timeline.applyRearranging(edit)
            return try XCTUnwrap(timeline.sectionClock)
        }
        let move = try clock(.move(.init(start: 0, end: 0.5), to: 1.5)), cut = try clock(.cut(.init(start: 0.1, end: 1)))
        let before = index(10, of: 20), moved = index(5, of: 20), after = index(1, of: 11)
        let track = Places.Track(before: "a", after: "a")
        let changes = try [
            Places.Change(from: .init(book: "before"), to: .init(book: "moved"), route: .init(), sections: .init(
                book: "moved", track: track, previous: before, current: moved, from: nil, to: move)),
            Places.Change(from: .init(book: "moved"), to: .init(book: "after"), route: .init(), sections: .init(
                book: "after", track: track, previous: moved, current: after, from: move, to: cut))
        ]
        let note = Places.Mark(file: .init(book: "before"), at: .init(chapter: 0, offset: 2))
        let carried = try XCTUnwrap(Places.Edition(book: "moved", index: moved, changes: changes).moved(note))
        XCTAssertEqual(carried.at, .init(chapter: 1, offset: 7))
        let last = Places.Edition(book: "after", index: after, changes: changes)
        XCTAssertEqual(last.moved(carried)?.at, .init(chapter: 0, offset: 0))
        XCTAssertEqual(last.moved(note)?.at, .init(chapter: 0, offset: 0))
    }

    /// SMIL text and words do not disappear when the whole recording of
    /// their heading goes. The unrecorded passage keeps its clip address.
    func testCutNarrationKeepsItsTextAndMovesUnrecordedPassages() throws {
        let sections = [
            AudioSegment(title: "Part", file: "a", startTime: 0, endTime: 1),
            AudioSegment(title: "Page", file: "a", startTime: 1, endTime: 3)
        ]
        /// Index the same two headings before and after a cut.
        func index(_ segments: [AudioSegment]) -> BookContentIndex {
            BookContentIndex.build(fromChapters: segments.map { Chapter(title: $0.title, text: " ") },
                                   format: .audio, audioSegments: segments)
        }
        var input = TranscriptFixtures.transcript([("a", 3000, [
            TranscriptFixtures.sentence("First words", from: 0, to: 1000),
            TranscriptFixtures.sentence("Next paragraph", from: 1000, to: 3000)
        ])])
        input.source = .daisyNarration
        input.passages = [TranscriptFixtures.passage("Caption", chapter: 1, at: 1800)]
        var timeline = makeTimeline(seconds: 3)
        let original = AudioSectionClock(duration: 3)
        timeline.sectionClock = original
        try timeline.applyRearranging(.trimStart(to: 1))
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let mapped = try edit.sections(sections, file: "a")
        let saved = try edit.transcript(input, over: index(sections), file: "a", renamed: "b",
                                       duration: 2, fingerprint: .ofNoFile)
        XCTAssertEqual(saved.files.first?.sentences.first?.silentChapter, 0)
        XCTAssertEqual(saved.files.first?.sentences.last?.words.last?.startMilliseconds, 1000)
        XCTAssertEqual(saved.passages?.first?.atMilliseconds, 800)
        XCTAssertEqual(saved.passages?.first?.chapter, 1)
        let renamed = mapped.map { section in
            section.mappingClips { clip in
                var copy = clip
                copy.file = "b"
                return copy
            }
        }
        let placed = TranscriptTextBuilder.chapters(of: saved, over: index(renamed), bookFileName: "audio")
        XCTAssertEqual(placed.first?.sentences.first?.text, "First words")
        XCTAssertEqual(placed.last?.sentences.map(\.text), ["Next paragraph", "Caption"])
        var undo = AudioSectionEdit(previous: edit.next, clock: original)
        let before = try undo.transcript(saved, over: index(renamed), file: "b", renamed: "a",
                                         duration: 3, fingerprint: TranscriptFixtures.fingerprint())
        XCTAssertEqual(before, input)
    }

    /// Correcting the words clears their individual times. Undoing an
    /// earlier audio edit must keep that correction and its sentence.
    func testUndoAfterCorrectingATranscriptKeepsTheNewWords() throws {
        let section = AudioSegment(title: "Dock", file: "a", startTime: 0, endTime: 2)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: section.title, text: " ")],
                                           format: .audio, audioSegments: [section])
        let original = TranscriptFixtures.transcript([("a", 2000, [
            TranscriptFixtures.sentence("Next stop.", from: 200, to: 900)
        ])])
        var timeline = makeTimeline(seconds: 2)
        timeline.sectionClock = .init(duration: 2)
        try timeline.applyRearranging(.trimStart(to: 0.1))
        var trim = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        var saved = try trim.transcript(original, over: audio, file: "a", renamed: "a", duration: 1.9, fingerprint: .ofNoFile)
        var file = try XCTUnwrap(saved.files.first)
        var sentence = try XCTUnwrap(file.sentences.first)
        sentence.rewrite(as: "Prochaine escale à Québec.")
        file.sentences = [sentence]
        saved.files = [file]
        var undo = AudioSectionEdit(previous: trim.next, clock: .init(duration: 2))
        let restored = try undo.transcript(saved, over: audio, file: "a", renamed: "a", duration: 2, fingerprint: .ofNoFile)
        let corrected = try XCTUnwrap(restored.files.first?.sentences.first)
        XCTAssertEqual(corrected.text, sentence.text)
        XCTAssertEqual(corrected.startMilliseconds, 200)
        XCTAssertEqual(corrected.endMilliseconds, 900)
        XCTAssertTrue(corrected.words.isEmpty)
    }

    /// A paste at a cut can move the surviving sentence past its first,
    /// now silent word. That word still belongs to the same sentence.
    func testCutWordAtAPasteStaysInItsSentence() throws {
        let segment = AudioSegment(title: "Log", file: "a", startTime: 0, endTime: 1)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: "Log", text: " ")],
                                           format: .audio, audioSegments: [segment])
        let input = TranscriptFixtures.transcript([("a", 1000, [
            TranscriptFixtures.sentence("Two tickets", from: 0, to: 1000)
        ])])
        var timeline = makeTimeline(seconds: 1)
        timeline.sectionClock = .init(duration: 1)
        try timeline.applyRearranging(.cut(.init(start: 0, end: 0.5)))
        try timeline.applyRearranging(.insertSilence(at: 0, duration: 0.25))
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let result = try edit.transcript(input, over: audio, file: "a", renamed: "a", duration: 0.75, fingerprint: .ofNoFile)
        let sentence = try XCTUnwrap(result.files.first?.sentences.first)
        XCTAssertEqual(sentence.text, "Two tickets")
        XCTAssertEqual(sentence.startMilliseconds, 250)
        XCTAssertEqual(sentence.words.map(\.startMilliseconds), [250, 250])
        XCTAssertEqual(sentence.words.map(\.endMilliseconds), [250, 750])
        XCTAssertNil(result.validationFailure())
    }

    /// Newly attached words start on the recording already in the
    /// package. A second edit must not repeat a cut made before them.
    func testLaterTranscriptStartsOnTheRecordingItWasMadeFrom() throws {
        let segment = AudioSegment(title: "Log", file: "a", startTime: 0, endTime: 2)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: "Log", text: " ")],
                                           format: .audio, audioSegments: [segment])
        let input = TranscriptFixtures.transcript([("a", 2000, [
            TranscriptFixtures.sentence("Counter", from: 1000, to: 1500)
        ])])
        var timeline = makeTimeline(seconds: 3)
        timeline.sectionClock = .init(duration: 3)
        try timeline.applyRearranging(.trimStart(to: 1))
        let first = AudioSectionHistory(clock: try XCTUnwrap(timeline.sectionClock))
        try timeline.applyRearranging(.trimStart(to: 0.25))
        var change = AudioSectionEdit(previous: first, clock: try XCTUnwrap(timeline.sectionClock))
        let moved = try change.transcript(input, over: audio, file: "a", renamed: "a", duration: 1.75, fingerprint: .ofNoFile)
        XCTAssertEqual(moved.files.first?.sentences.first?.startMilliseconds, 750)
        var undo = AudioSectionEdit(previous: change.next, clock: first.clock)
        let back = try undo.transcript(moved, over: audio, file: "a", renamed: "a", duration: 2, fingerprint: .ofNoFile)
        XCTAssertEqual(back.files.first?.sentences, input.files.first?.sentences)
        // Undoing the edit older than the words takes them along.
        var original = AudioSectionEdit(previous: change.next, clock: .init(duration: 3))
        let whole = try original.transcript(moved, over: audio, file: "a", renamed: "a", duration: 3, fingerprint: .ofNoFile)
        XCTAssertEqual(whole.files.first?.sentences.first?.startMilliseconds, 2000)
        XCTAssertEqual(whole.files.first?.sentences.first?.endMilliseconds, 2500)
    }

    /// A recognized sentence begins with the pause before it, often still
    /// under the heading before, or between two clips. When its section is
    /// cut, its words stay there, wherever the cut sound was by then. Words
    /// that no section plays stay out of the text.
    func testWordsStayUnderACutHeading() throws {
        let sections = [
            AudioSegment(title: "Tickets", file: "a", startTime: 0, endTime: 1),
            AudioSegment(title: "Harbor", file: "a", startTime: 1, endTime: 2),
            AudioSegment(title: "Fares", file: "a", startTime: 2.4, endTime: 3)
        ]
        /// The index of these sections in the book.
        func index(of sections: [AudioSegment]) -> BookContentIndex {
            BookContentIndex.build(fromChapters: sections.map { Chapter(title: $0.title, text: " ") }, format: .audio, audioSegments: sections)
        }
        let input = TranscriptFixtures.transcript([("a", 3000, [
            TranscriptFixtures.sentence("Tickets.", from: 100, to: 700),
            TranscriptFixtures.sentence("Harbor.", from: 700, to: 1800),
            TranscriptFixtures.sentence("Turn the tape.", from: 2000, to: 2200),
            TranscriptFixtures.sentence("Fares.", from: 2200, to: 2700),
            TranscriptFixtures.sentence("One each.", from: 2700, to: 3000)
        ])])
        let edits: [([AudioEdit], fares: [String])] = [
            ([.cut(.init(start: 2, end: 2.7)), .cut(.init(start: 1, end: 2))], ["Fares.", "One each."]),
            ([.move(.init(start: 2.7, end: 3), to: 0), .trimStart(to: 0.3)], ["One each.", "Fares."])
        ]
        for (list, fares) in edits {
            var timeline = makeTimeline(seconds: 3)
            timeline.sectionClock = .init(duration: 3)
            for edit in list { try timeline.applyRearranging(edit) }
            var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
            let now = index(of: try edit.sections(sections, file: "a"))
            let words = try edit.transcript(input, over: index(of: sections), file: "a", renamed: "a",
                                            duration: timeline.duration, fingerprint: .ofNoFile)
            let shown = TranscriptTextBuilder.chapters(of: words, over: now, bookFileName: "")
            XCTAssertEqual(shown.map { $0.sentences.map(\.text) }, [["Tickets."], ["Harbor."], fares])
        }
    }

    /// Someone who moves a sentence chooses it by ear, from somewhere in the
    /// pause before it to somewhere in the pause after it. Each sentence
    /// keeps its own sound, and they stand in the new order.
    func testASentenceMovedByEarTakesItsWordsAlong() throws {
        let section = AudioSegment(title: "Log", file: "a", startTime: 0, endTime: 10)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: "Log", text: " ")],
                                           format: .audio, audioSegments: [section])
        let input = TranscriptFixtures.transcript([("a", 10_000, [
            TranscriptFixtures.sentence("Barnacles", from: 0, to: 1600),
            TranscriptFixtures.sentence("Coil of rope", from: 1600, to: 3800),
            TranscriptFixtures.sentence("Tar", from: 3800, to: 6500),
            TranscriptFixtures.sentence("Two spare anchors", from: 6500, to: 9500)
        ])])
        var timeline = makeTimeline(seconds: 10)
        timeline.sectionClock = .init(duration: 10)
        try timeline.applyRearranging(.move(.init(start: 2, end: 4.2), to: 7))
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let moved = try edit.transcript(input, over: audio, file: "a", renamed: "a", duration: 10, fingerprint: .ofNoFile)
        let sentences = try XCTUnwrap(moved.files.first).sentences
        XCTAssertEqual(sentences.map(\.text), ["Barnacles", "Tar", "Coil of rope", "Two spare anchors"])
        XCTAssertEqual(sentences.map { [$0.startMilliseconds, $0.endMilliseconds] },
                       [[0, 1600], [2000, 4300], [4800, 6600], [7000, 9500]])
        XCTAssertEqual(sentences.map { $0.words.first?.startMilliseconds }, [0, 2000, 4800, 7000])
        // Heard again after the move, a sentence can cross its new edges.
        let again = TranscriptFixtures.transcript([("a", 10_000, [
            TranscriptFixtures.sentence("Tar", from: 1600, to: 4300),
            TranscriptFixtures.sentence("Coil of rope", from: 4300, to: 6600),
            TranscriptFixtures.sentence("Two spare anchors", from: 6600, to: 9500)
        ])])
        for (words, times) in [(moved, input.files.flatMap(\.sentences).map { [$0.startMilliseconds, $0.endMilliseconds] }),
                               (again, [[2000, 3800], [4200, 6500], [7000, 9500]])] {
            var undo = AudioSectionEdit(previous: edit.next, clock: .init(duration: 10))
            let back = try undo.transcript(words, over: audio, file: "a", renamed: "a", duration: 10, fingerprint: .ofNoFile)
            XCTAssertEqual(back.files.flatMap(\.sentences).map { [$0.startMilliseconds, $0.endMilliseconds] }, times)
        }
    }

    /// Between two saves the listener can delete a sentence, correct one,
    /// or transcribe the audio again. The next save takes today's words.
    func testWordsChangedSinceTheLastSaveFollowTheNextEdit() throws {
        let segment = AudioSegment(title: "Log", file: "a", startTime: 0, endTime: 0)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: "Log", text: " ")],
                                           format: .audio, audioSegments: [segment])
        let input = TranscriptFixtures.transcript([("a", 10_000, [
            TranscriptFixtures.sentence("Barnacles", from: 1000, to: 2000),
            TranscriptFixtures.sentence("Rope", from: 3000, to: 4000),
            TranscriptFixtures.sentence("Tar and pitch", from: 5000, to: 6500)
        ])])
        /// The next save's words, with the edits made so far.
        func save(_ words: Transcript, _ timeline: AudioEditTimeline, after previous: AudioSectionHistory?) throws
            -> (words: Transcript, history: AudioSectionHistory) {
            var edit = AudioSectionEdit(previous: previous, clock: try XCTUnwrap(timeline.sectionClock))
            let words = try edit.transcript(words, over: audio, file: "a", renamed: "a",
                                            duration: timeline.duration, fingerprint: .ofNoFile)
            return (words, edit.next)
        }
        /// The start and end of every sentence.
        func times(_ transcript: Transcript) -> [[Int]] {
            transcript.files.flatMap(\.sentences).map { [$0.startMilliseconds, $0.endMilliseconds] }
        }
        var timeline = makeTimeline(seconds: 10)
        timeline.sectionClock = .init(duration: 10)
        let untouched = timeline
        // Cut the second sentence. It stays, without a sound of its own.
        try timeline.applyRearranging(.cut(.init(start: 3, end: 4)))
        let first = try save(input, timeline, after: nil)
        XCTAssertEqual(times(first.words), [[1000, 2000], [3000, 3000], [4000, 5500]])

        // One deleted and one corrected: the others still know their times.
        var changed = first.words
        for f in changed.files.indices {
            changed.files[f].sentences.removeAll { $0.text == "Barnacles" }
            for i in changed.files[f].sentences.indices where changed.files[f].sentences[i].text == "Tar and pitch" {
                changed.files[f].sentences[i].text = "Tar, pitch"
                changed.files[f].sentences[i].words = []
            }
        }
        try timeline.applyRearranging(.trimStart(to: 1))
        let second = try save(changed, timeline, after: first.history)
        XCTAssertEqual(times(second.words), [[2000, 2000], [3000, 4500]])
        let back = try save(second.words, untouched, after: second.history)
        XCTAssertEqual(times(back.words), [[3000, 4000], [5000, 6500]])
        XCTAssertEqual(back.words.files.flatMap(\.sentences).map(\.text), ["Rope", "Tar, pitch"])

        // Heard again after both edits: nothing known describes these.
        let again = TranscriptFixtures.transcript([("a", 8000, [TranscriptFixtures.sentence("Tar", from: 3100, to: 4400)])])
        try timeline.applyRearranging(.insertSilence(at: 0, duration: 0.5))
        let third = try save(again, timeline, after: second.history)
        XCTAssertEqual(times(third.words), [[3600, 4900]])
        XCTAssertEqual(third.history.textStart, 2)
        XCTAssertEqual(times(try save(third.words, untouched, after: third.history).words), [[5100, 6400]])

        // All three cut together stand at one join. Whichever is deleted,
        // the other two get their own times back (B380).
        var joined = untouched
        try joined.applyRearranging(.cut(.init(start: 0.5, end: 7)))
        let cut = try save(input, joined, after: nil)
        XCTAssertEqual(times(cut.words), [[500, 500], [500, 500], [500, 500]])
        let whole = times(input)
        for deleted in whole.indices {
            var fewer = cut.words, left = whole
            fewer.files[0].sentences.remove(at: deleted)
            left.remove(at: deleted)
            XCTAssertEqual(times(try save(fewer, untouched, after: cut.history).words), left)
        }
        // One given the words of the next still comes before it.
        var alike = cut.words
        alike.files[0].sentences[1].text = "Tar and pitch"
        alike.files[0].sentences[1].words = []
        XCTAssertEqual(times(try save(alike, untouched, after: cut.history).words), whole)
    }

    /// A word cut out of a phrase stays between its neighbors when the
    /// whole phrase moves afterwards.
    func testACutWordMovesWithItsPhrase() throws {
        let segment = AudioSegment(title: "Log", file: "a", startTime: 0, endTime: 0)
        let audio = BookContentIndex.build(fromChapters: [Chapter(title: "Log", text: " ")],
                                           format: .audio, audioSegments: [segment])
        let input = TranscriptFixtures.transcript([("a", 10_000, [
            TranscriptFixtures.sentence("Bring the wet rope", from: 0, to: 4000)
        ])])
        var timeline = makeTimeline(seconds: 10)
        timeline.sectionClock = .init(duration: 10)
        try timeline.applyRearranging(.cut(.init(start: 2, end: 4)))
        try timeline.applyRearranging(.move(.init(start: 0, end: 2), to: 5))
        var edit = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        let moved = try edit.transcript(input, over: audio, file: "a", renamed: "a", duration: 8, fingerprint: .ofNoFile)
        let phrase = try XCTUnwrap(moved.files.first?.sentences.first)
        XCTAssertEqual([phrase.startMilliseconds, phrase.endMilliseconds], [3000, 5000])
        XCTAssertEqual(phrase.words.map(\.startMilliseconds), [3000, 4000, 5000, 5000])
        XCTAssertEqual(phrase.words.map(\.endMilliseconds), [4000, 5000, 5000, 5000])
    }

    /// One file recurs in a section spanning two files. Its two names,
    /// printed page and starts follow a cut. Undo restores the original
    /// clock while preserving an intervening title edit.
    func testSectionHistoryRestoresCollapsedTimesWithoutReplacingTitles() throws {
        let start = AudioClip(file: "a", startTime: 1, endTime: 2)
        let next = AudioClip(file: "a", startTime: 4, endTime: 0)
        let other = AudioClip(file: "b", startTime: 3, endTime: 4)
        let heading = AudioSectionHeading(title: "Part", level: 1, nameClip: next)
        var section = try XCTUnwrap(AudioSegment(
            title: "One", clips: [start, other, next], level: 2, nameClip: start, headingsBefore: [heading]
        ))
        section.pages = [.init(label: "6", clipIndex: 2, startTime: 5)]
        var timeline = makeTimeline()
        let original = AudioSectionClock(duration: timeline.duration)
        timeline.sectionClock = original
        try timeline.applyRearranging(.cut(.init(start: 0, end: 3)))
        var change = AudioSectionEdit(previous: nil, clock: try XCTUnwrap(timeline.sectionClock))
        var saved = try XCTUnwrap(change.sections([section], file: "a").first)
        XCTAssertEqual(change.marks.map(\.time), [1, 4])
        XCTAssertEqual(saved.clips.map(\.file), ["a", "b", "a"])
        XCTAssertEqual(saved.clips.map(\.startTime), [0, 3, 1])
        XCTAssertEqual(saved.nameClip?.empty, true)
        XCTAssertEqual(saved.headingsBefore.first?.nameClip?.startTime, 1)
        XCTAssertEqual(saved.pages.first?.startTime, 2)
        saved.title = "New title"
        section.title = saved.title
        let bytes = try JSONEncoder().encode(change.next)
        let kept = try JSONDecoder().decode(AudioSectionHistory.self, from: bytes)
        var undo = AudioSectionEdit(previous: kept, clock: original)
        XCTAssertEqual(try undo.sections([saved], file: "a"), [section])
        saved.nameClip = next
        var changed = AudioSectionEdit(previous: kept, clock: original)
        XCTAssertThrowsError(try changed.sections([saved], file: "a"))
    }

    /// A cut closes up the audio: what followed it plays right after what
    /// came before it.
    func testACutClosesUpTheAudio() throws {
        var timeline = makeTimeline()
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 5, end: 7)))
        XCTAssertEqual(stretches(of: timeline), ["base 0-5", "base 7-30"])
        XCTAssertEqual(timeline.duration, 28)
    }

    /// Trimming the start and the end keeps the middle; each trim's time is
    /// a time on the audio as the trim before it left it.
    func testTrimsKeepTheMiddle() throws {
        var timeline = makeTimeline()
        try timeline.applyRearranging(.trimStart(to: 2))
        try timeline.applyRearranging(.trimEnd(at: 18))
        XCTAssertEqual(stretches(of: timeline), ["base 2-20"])
    }

    /// Two views of the same kept edits agree on the track and history.
    /// Undo and a new edit on a list taken from one cannot change either.
    func testEditingAListLeavesItsKeptCopyIntact() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        var original = AudioEditList(audioFile: "audio/02.wav")
        original.record(.trimEnd(at: 18), at: date)
        let item = AudioEditSetAside.Item.edits(.init(track: "Two", list: original, isReadable: true))
        let copy = item
        var editing = try XCTUnwrap(copy.edits)
        XCTAssertEqual(editing.undo(at: date)?.edit, .trimEnd(at: 18))
        editing.record(.trimStart(to: 2), at: date)
        XCTAssertNotEqual(editing, original)
        XCTAssertEqual(item.edits, original)
        XCTAssertEqual(copy.edits, original)
        let same = AudioEditSetAside.Item.edits(.init(track: "Two", list: original, isReadable: true))
        XCTAssertEqual(Set([item, copy, same]).count, 1)
    }

    /// A move takes the range out and puts it back at a time on the audio
    /// before the move, earlier or later.
    func testAMoveTakesTheRangeElsewhere() throws {
        var earlier = makeTimeline()
        try earlier.applyRearranging(.move(AudioTimeRange(start: 10, end: 12), to: 2))
        XCTAssertEqual(stretches(of: earlier), ["base 0-2", "base 10-12", "base 2-10", "base 12-30"])

        var later = makeTimeline()
        try later.applyRearranging(.move(AudioTimeRange(start: 2, end: 4), to: 10))
        XCTAssertEqual(stretches(of: later), ["base 0-2", "base 4-10", "base 2-4", "base 10-30"])
        XCTAssertEqual(later.duration, 30)
    }

    /// Inserted silence is a stretch of its own.
    func testSilenceIsInsertedAsItsOwnStretch() throws {
        var timeline = makeTimeline()
        try timeline.applyRearranging(.insertSilence(at: 3, duration: 1))
        XCTAssertEqual(stretches(of: timeline), ["base 0-3", "silence 1", "base 3-30"])
        XCTAssertEqual(timeline.duration, 31)
    }

    /// A punch-in replaces the range with the stretch of its take it uses,
    /// which may be longer or shorter than the range.
    func testAPunchInReplacesTheRangeWithItsTake() throws {
        var timeline = makeTimeline()
        let take = AudioEditTake(file: "audioEdits/takes/A.caf", range: AudioTimeRange(start: 0.5, end: 3.5))
        try timeline.applyRearranging(.replace(AudioTimeRange(start: 4, end: 6), with: take))
        XCTAssertEqual(stretches(of: timeline), ["base 0-4", "take 0.5-3.5", "base 6-30"])
        XCTAssertEqual(timeline.duration, 31)
    }

    /// Stretches that continue one another in their source are joined again,
    /// so moving sound back where it was leaves one stretch.
    func testNeighbouringStretchesOfOneSourceAreJoined() throws {
        var timeline = makeTimeline()
        try timeline.applyRearranging(.move(AudioTimeRange(start: 10, end: 12), to: 2))
        try timeline.applyRearranging(.move(AudioTimeRange(start: 2, end: 4), to: 12))
        XCTAssertEqual(stretches(of: timeline), ["base 0-30"])
        try timeline.applyRearranging(.insertSilence(at: 5, duration: 1))
        try timeline.applyRearranging(.insertSilence(at: 6, duration: 2))
        XCTAssertEqual(stretches(of: timeline), ["base 0-5", "silence 3", "base 5-30"])
    }

    /// Every time rounds to the nearest sample of the audio's own rate, so an
    /// edit lands on the same sample however often the list is applied.
    func testTimesRoundToTheNearestSample() throws {
        var timeline = AudioEditTimeline(sampleRate: 8_000, baseFrames: 80_000)
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 1.000_06, end: 2.000_04)))
        XCTAssertEqual(timeline.segments.map(\.length), [8_000, 64_000])
        XCTAssertEqual(timeline.segments.last?.sourceStart, 16_000)
        XCTAssertEqual(timeline.frame(at: 1.000_07), 8_001)
    }

    /// The stretches still from the audio the edits start from, and the
    /// sound as it was, are told apart: what decides whether samples can be
    /// copied as they are stored.
    func testOnlyRearrangedBaseSoundIsToldApart() throws {
        var timeline = makeTimeline()
        XCTAssertTrue(timeline.isUnchangedBase(baseFrames: 3_000))
        try timeline.applyRearranging(.setChapter(at: 10, title: "Locks"))
        XCTAssertTrue(timeline.isUnchangedBase(baseFrames: 3_000), "a marker leaves the sound as it was")
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 1, end: 2)))
        XCTAssertFalse(timeline.isUnchangedBase(baseFrames: 3_000))
        XCTAssertTrue(timeline.isOnlyBase)
        try timeline.applyRearranging(.insertSilence(at: 1, duration: 1))
        XCTAssertFalse(timeline.isOnlyBase)
    }

    // MARK: - Refusals

    /// An edit that doesn't fit the audio is refused for a reason the debug
    /// log can hold, plain English and plain numbers, and changes nothing.
    /// The listener hears one sentence for them all (B181).
    func testEditsThatDontFitAreRefusedWithAReason() async throws {
        let timeline = makeTimeline(chapters: [(10, "Weir")])
        let refusals: [(AudioEdit, String)] = [
            (.cut(AudioTimeRange(start: 20, end: 31)), "The range ends after the end of the audio, at 30.0 seconds."),
            (.cut(AudioTimeRange(start: 7, end: 5)), "The range has to start before it ends."),
            (.cut(AudioTimeRange(start: 0, end: 30)), "A cut can't remove all of the audio."),
            (.trimStart(to: 0), "Trimming to the very start removes nothing."),
            (.trimStart(to: 30), "A trim can't remove all of the audio."),
            (.trimEnd(at: 30), "Trimming at the very end removes nothing."),
            (.move(AudioTimeRange(start: 2, end: 6), to: 4), "The place to move to is inside the range being moved."),
            (.move(AudioTimeRange(start: 2, end: 6), to: 6), "The audio is already at that place."),
            (.insertSilence(at: 31, duration: 1), "That time is after the end of the audio, at 30.0 seconds."),
            (.insertSilence(at: 3, duration: 0), "Silence must be longer than zero."),
            (.setChapter(at: 30, title: "End"), "A chapter marker can't be at the very end of the audio."),
            (.setChapter(at: 3, title: "  "), "A chapter marker needs a title."),
            (.removeChapter(at: 12), "There's no chapter marker at 12.0 seconds."),
            (.gain(decibels: 120, range: nil), "A volume change must be between -96 and +96 dB."),
        ]
        for (edit, reason) in refusals {
            var copy = timeline
            do {
                try await copy.apply(edit, processor: nil)
                XCTFail("\(edit) was applied")
            } catch {
                XCTAssertEqual(error as? AudioEditError, .editDoesNotFit(reason), "\(edit)")
                XCTAssertEqual(error.localizedDescription, "An edit doesn't fit the audio.", "\(edit)")
            }
            XCTAssertEqual(copy, timeline, "\(edit) changed the timeline")
        }
        var filtered = timeline
        do {
            try await filtered.apply(.filter(chain: "volume=2", range: nil), processor: nil)
            XCTFail("a filter was applied without a processor")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .processingUnavailable)
        }
    }

    /// A filter that leaves nothing, as trimming the silence off a stretch
    /// of silence does, is refused with a sentence of its own, since only
    /// its run can tell, and changes nothing (B181).
    func testAFilterThatLeavesNoSoundIsRefused() async throws {
        let timeline = makeTimeline(chapters: [(10, "Weir")])
        for range in [AudioTimeRange(start: 5, end: 7), nil] {
            var copy = timeline
            do {
                try await copy.apply(.filter(chain: "silenceremove", range: range), processor: SilencingProcessor())
                XCTFail("a filter that left no sound was applied")
            } catch {
                XCTAssertEqual(error as? AudioEditError, .invalidEdit("The filter left no sound at all."))
                XCTAssertEqual(error.localizedDescription, "The filter left no sound at all.")
            }
            XCTAssertEqual(copy, timeline)
        }
    }

    /// What a listener hears of a refused edit is in the interface's
    /// language, and holds no word of the debug log's reason (B181).
    func testRefusalsAreSaidInTheInterfaceLanguage() {
        let misfit = AudioEditError.editDoesNotFit("The range is shorter than one sample.")
        for (language, region, misfitSentence, filterSentence) in [
            ("es", "ES", "Una edición no encaja con el audio.", "El filtro no dejó ningún sonido."),
            ("ja", "JP", "オーディオに合わない編集があります。", "フィルタを適用すると、音がまったく残りません。"),
        ] {
            InterfaceLanguage.withScope(language: language, region: region) {
                XCTAssertEqual(misfit.localizedDescription, misfitSentence)
                XCTAssertEqual(AudioEditWording.filterLeftNoSound, filterSentence)
            }
        }
    }

    // MARK: - Chapter Markers

    /// Markers after a cut move back by its length; those before it stay.
    func testChaptersAfterACutMoveBack() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (20, "Weir"), (40, "Locks")])
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 10, end: 15)))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "15 Weir", "35 Locks"])
    }

    /// Markers inside a cut move to where it was, and the last of them wins:
    /// the sound there now is what followed it.
    func testAChapterInsideACutMovesToTheCutWhereTheLastOneWins() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (10, "Weir"), (12, "Mill"), (30, "Locks")])
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 8, end: 15)))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "8 Mill", "23 Locks"])
    }

    /// A cut across a chapter's end shortens the chapter, and the next one
    /// starts where the cut was.
    func testACutAcrossAChapterShortensIt() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (10, "Weir"), (20, "Locks")])
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 15, end: 25)))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "10 Weir", "15 Locks"])
    }

    /// Trimming the end drops the markers it leaves with no sound.
    func testChaptersAtTheEndAreDropped() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (40, "Weir"), (50, "Locks")])
        try timeline.applyRearranging(.trimEnd(at: 40))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry"])
    }

    /// Trimming the start puts the chapter holding the new start at 0.
    func testTrimmingTheStartKeepsTheChapterThatHoldsIt() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (5, "Weir"), (20, "Locks")])
        try timeline.applyRearranging(.trimStart(to: 8))
        XCTAssertEqual(markers(of: timeline), ["0 Weir", "12 Locks"])
    }

    /// A marker where sound is inserted stays, so the inserted sound belongs
    /// to its chapter; the markers after it move on.
    func testAChapterAtAnInsertionPointKeepsTheInsertedSound() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (10, "Weir"), (20, "Locks")])
        try timeline.applyRearranging(.insertSilence(at: 10, duration: 2))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "10 Weir", "22 Locks"])
    }

    /// Markers inside moved sound travel with it.
    func testMovedChaptersTravelWithTheirSound() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (11, "Weir"), (40, "Locks")])
        try timeline.applyRearranging(.move(AudioTimeRange(start: 10, end: 12), to: 30))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "29 Weir", "40 Locks"])
    }

    /// Moved sound that brings its own marker at its start takes the place,
    /// and the marker there follows its own sound.
    func testMovedSoundWithItsOwnStartingChapterTakesThePlace() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (40, "Locks")])
        try timeline.applyRearranging(.move(AudioTimeRange(start: 40, end: 45), to: 0))
        XCTAssertEqual(markers(of: timeline), ["0 Locks", "5 Ferry"])
    }

    /// Moved sound without a marker of its own joins the chapter at the
    /// place it goes to.
    func testMovedSoundWithoutAChapterJoinsTheChapterAtThePlace() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (40, "Locks")])
        try timeline.applyRearranging(.move(AudioTimeRange(start: 42, end: 45), to: 0))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "43 Locks"])
    }

    /// A punch-in keeps the marker at its start, and those after it move by
    /// the change in length.
    func testAPunchInMovesTheChaptersAfterIt() throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (4, "Weir"), (10, "Locks")])
        let take = AudioEditTake(file: "audioEdits/takes/A.caf", range: AudioTimeRange(start: 0, end: 5))
        try timeline.applyRearranging(.replace(AudioTimeRange(start: 4, end: 6), with: take))
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "4 Weir", "13 Locks"])
    }

    /// A processed range keeps its markers at the same proportion of the
    /// processed sound, and those after it move by the change in length.
    func testAProcessedRangeKeepsItsChaptersInProportion() async throws {
        var timeline = makeTimeline(seconds: 60, chapters: [(0, "Ferry"), (10, "Weir"), (20, "Locks"), (40, "Mill")])
        try await timeline.apply(.filter(chain: "atempo=2", range: AudioTimeRange(start: 0, end: 20)), processor: HalvingProcessor())
        XCTAssertEqual(markers(of: timeline), ["0 Ferry", "5 Weir", "10 Locks", "30 Mill"])
        XCTAssertEqual(stretches(of: timeline), ["processed 0-10", "base 20-60"])
    }

    /// A marker is set with a title, renamed by setting it again, and removed.
    func testChapterMarkersAreSetRenamedAndRemoved() throws {
        var timeline = makeTimeline(seconds: 60)
        try timeline.applyRearranging(.setChapter(at: 30, title: " Part Two "))
        XCTAssertEqual(markers(of: timeline), ["30 Part Two"])
        try timeline.applyRearranging(.setChapter(at: 30, title: "The Crossing"))
        try timeline.applyRearranging(.setChapter(at: 0, title: "Part One"))
        XCTAssertEqual(markers(of: timeline), ["0 Part One", "30 The Crossing"])
        try timeline.applyRearranging(.removeChapter(at: 30))
        XCTAssertEqual(markers(of: timeline), ["0 Part One"])
        XCTAssertEqual(timeline.chapterTimes.map(\.start), [0])
    }

    /// The small reference sorts every level, including ties on either
    /// side of a threshold clamp. Independent runs of quiet windows give
    /// the exact expected pause edges, including a partial final one.
    func testPauseSelectionMatchesSortedLevelsAndEveryRun() throws {
        var random = SeededGenerator(state: 162)
        for count in [1, 9, 10, 11, 99, 100, 101, 510, 5_123, 32_000] {
            var levels: [Float] = []
            for index in 0..<count {
                switch index % 210 {
                case 0: levels.append(AudioEditorLevels.silence)
                case 1...8: levels.append(-75)
                case 9...60: levels.append(Float.random(in: -74 ... -49, using: &random))
                case 61...112: levels.append(-45)
                default: levels.append(Float.random(in: -40 ... 0, using: &random))
                }
            }
            let sorted = levels.map { max($0, -90) }.sortedStably()
            let quiet = try XCTUnwrap(sorted[checked: count / 10])
            let threshold = min(-30, max(-60, quiet + 15))
            let frames = count * 10 - 3
            let measured = AudioEditorLevels(decibels: levels, frames: Int64(frames), sampleRate: 1_000)
            XCTAssertEqual(measured.pauseThreshold, threshold, "\(count) windows")
            XCTAssertEqual(measured.windowCount, count)
            XCTAssertEqual(measured.overview.count, min(AudioEditorLevels.overviewCount, count))

            var expected: [AudioEditorPause] = []
            for run in levels.enumerated().split(whereSeparator: { $0.element >= threshold }) {
                let begin = try XCTUnwrap(run.first).offset * 10
                let end = min(frames, (try XCTUnwrap(run.last).offset + 1) * 10)
                if end - begin >= 400 {
                    expected.append(AudioEditorPause(start: Double(begin) / 1_000, end: Double(end) / 1_000))
                }
            }
            XCTAssertEqual(measured.pauses, expected, "\(count) windows")
        }
    }

    // MARK: - Helpers

    /// A timeline of `seconds` seconds of base sound at 100 frames a second,
    /// which keeps the arithmetic readable, with markers at whole seconds.
    private func makeTimeline(seconds: Int = 30, chapters: [(Int, String)] = []) -> AudioEditTimeline {
        AudioEditTimeline(
            sampleRate: 100,
            baseFrames: Int64(seconds * 100),
            chapters: chapters.map { AudioEditTimeline.Chapter(frame: Int64($0.0 * 100), title: $0.1) }
        )
    }

    /// The timeline's stretches in words: "base 7-30" (seconds of its
    /// source), "silence 1" (seconds long), "take 0.5-3.5", "processed 0-10".
    private func stretches(of timeline: AudioEditTimeline) -> [String] {
        timeline.segments.map { segment in
            let start = seconds(segment.sourceStart, timeline)
            let end = seconds(segment.sourceStart + segment.length, timeline)
            switch segment.source {
            case .base: return "base \(start)-\(end)"
            case .take: return "take \(start)-\(end)"
            case .processed: return "processed \(start)-\(end)"
            case .silence: return "silence \(seconds(segment.length, timeline))"
            }
        }
    }

    /// The markers in words: "15 Weir".
    private func markers(of timeline: AudioEditTimeline) -> [String] {
        timeline.chapters.map { "\(seconds($0.frame, timeline)) \($0.title)" }
    }

    /// `frames` as seconds, without a trailing ".0" for whole ones.
    private func seconds(_ frames: Int64, _ timeline: AudioEditTimeline) -> String {
        let value = timeline.seconds(at: frames)
        return value == value.rounded() ? String(Int(value)) : String(value)
    }
}

/// A processor that stands for a filter that leaves nothing of its stretch,
/// as trimming the silence off a stretch of silence does.
private struct SilencingProcessor: AudioEditProcessing {
    func process(_ stretch: AudioEditTimeline, chain: String) async throws -> AudioEditTimeline.Segment {
        AudioEditTimeline.Segment(source: .processed("nothing.caf"), sourceStart: 0, length: 0)
    }
}

/// A processor that stands for a filter halving its stretch's length, as
/// atempo=2 does, without rendering anything.
private struct HalvingProcessor: AudioEditProcessing {
    func process(_ stretch: AudioEditTimeline, chain: String) async throws -> AudioEditTimeline.Segment {
        AudioEditTimeline.Segment(source: .processed("halved.caf"), sourceStart: 0, length: stretch.length / 2)
    }
}

/// Simulate two measured pauses in the middle of the selected stretch.
private struct GapProcessor: AudioEditProcessing {
    /// At 100 Hz remove seconds 2 to 4 and 7 to 8.
    func process(_ stretch: AudioEditTimeline, chain: String) async throws -> AudioEditTimeline.Segment {
        .init(source: .processed("short.caf"), sourceStart: 0, length: stretch.length - 300,
              silences: [200..<400, 700..<800])
    }
}
