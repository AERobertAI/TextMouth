import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Where a reader's own moves and its speech go in Chinese, Japanese, and Thai, which put no spaces between their
/// words (B81): to the word named, never back to its paragraph's start. `WordStartTests`, which the iPhone's unit
/// tests share, tests the rule they ask (`String.wordRange(at:within:)`); this file names the reader and the speech
/// service, which a shared file may not.
@MainActor
final class WordStartReaderTests: XCTestCase {
    /// Go to Page lands on the word its page begins in, for each of several pages of one paragraph.
    func testGoToPageLandsOnTheWordItsPageBeginsIn() throws {
        for paragraph in UnspacedParagraph.all {
            let chapter = try paragraph.chapterWithAPageInsideEachWord()
            let reader = makePagedReader(pages: chapter.pages, chapterZeroText: chapter.text)
            for (index, place) in paragraph.words.enumerated().reversed() {
                XCTAssertNil(reader.goToPage(typed: "\(index + 1)"))
                XCTAssertEqual(pagedPlace(of: reader), "0:\(place.range.lowerBound)", place.word)
            }
        }
    }

    /// A skip by time, forward from the paragraph's start or back from its end, lands on the word it reaches. A short
    /// skip forward went back to the start, so a listener could not get past a long paragraph by it.
    func testASkipByTimeLandsOnTheWordItReaches() throws {
        for paragraph in UnspacedParagraph.all {
            let reader = makePagedReader(pages: [], chapterZeroText: paragraph.text)
            let content = try XCTUnwrap(reader.content)
            let secondsPerUnit = content.estimatedReadingTime(wpm: reader.speechService.wordsPerMinute) / Double(content.totalCharacterCount)
            let last = paragraph.text.utf16.count - 1
            for (word, range) in paragraph.words {
                let inside = range.upperBound - 1
                for (start, units) in [(0, inside), (last, inside - last)] {
                    reader.currentCharacterOffset = start
                    // Half a unit more, since a part of a unit is dropped.
                    reader.skipByTime(seconds: (Double(units) + (units < 0 ? -0.5 : 0.5)) * secondsPerUnit)
                    XCTAssertEqual(pagedPlace(of: reader), "0:\(range.lowerBound)", "\(word), from \(start)")
                }
            }
        }
    }

    /// A 30-second skip, forward and back again, passes about as many words as are read in 30 seconds, by the
    /// system's dictionaries. It passed some 100 paragraphs, each of which counted as one word (B95).
    func testASkipByTimePassesTheWordsReadInThatTime() {
        for prose in UnspacedProse.all.prefix(3) {
            let text = Array(repeating: prose.text, count: 20).joined(separator: "\n\n")
            let reader = makePagedReader(pages: [], chapterZeroText: text)
            let words = reader.speechService.wordsPerMinute / 2
            var place = text.utf16Length / 2
            reader.currentCharacterOffset = place
            for seconds in [30.0, -30] {
                reader.skipByTime(seconds: seconds)
                let landed = reader.currentCharacterOffset
                let passed = text[text.index(atUTF16Offset: min(place, landed))..<text.index(atUTF16Offset: max(place, landed))]
                let count = Double(UnspacedProse.dictionaryWords(in: passed))
                XCTAssertEqual(count, words, accuracy: words / 4, "\(prose.language), \(seconds) seconds")
                place = landed
            }
        }
    }

    /// The place speech reached is taken to the start of its word, where speech starts again, and the word speech
    /// says there is that word alone.
    func testThePlaceSpeechReachedIsTakenToItsWordsStart() {
        for paragraph in UnspacedParagraph.all {
            for (word, range) in paragraph.words {
                for place in range {
                    XCTAssertEqual(SpeechService.wordStart(around: place, in: paragraph.text), range.lowerBound, word)
                }
                XCTAssertEqual(SpeechService.wordStarting(at: range.lowerBound, in: paragraph.text), word)
            }
        }
    }

    /// A place saved inside a word opens at the same character: opening a book takes no place to its word's start.
    func testASavedPlaceOpensAtItsOwnCharacter() throws {
        let world = try makeIntegrationWorld("Word Starts")
        let folder = try makeSandboxDirectory("WordStartSources")
        for paragraph in UnspacedParagraph.all {
            let source = folder.appendingPathComponent("\(paragraph.language).txt")
            try Data(paragraph.text.utf8).write(to: source)
            let book = try world.importBook(from: source)
            let inside = try XCTUnwrap(paragraph.words.last).range.lowerBound + 1

            let reader = world.openReader(for: book)
            waitForReaderToLoad(reader)
            reader.currentCharacterOffset = inside
            reader.savePosition()
            reader.close()

            let again = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
            waitForReaderToLoad(again)
            XCTAssertEqual(pagedPlace(of: again), "0:\(inside)", paragraph.language)
        }
    }
}
