import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The rules by which a talking book's generic chapter names are named from
/// its audio (FMT63, D2): which names are generic, which stretch of audio is
/// heard for each, which of the words heard becomes the name, and how the
/// book's own name is kept in manifest.json beside it. Nothing is
/// transcribed here: the words heard are given as the recognizer's
/// sentences, built from text.
final class ChapterNameRulesTests: XCTestCase {

    // MARK: - Generic Names

    /// Empty names, bare numbers, and labels each with a number are generic,
    /// whatever their punctuation, case, or accents, and wherever a label
    /// stands beside its number: the names a talking book gets when its
    /// producer only numbered the chapters.
    func testNumbersAndNumberedLabelsAreGeneric() {
        let generic = [
            "", "   ", "3", "03", "0007", "(7)", "3.", "Track 03", "track 3.", "Section 3", "Chapter 12",
            "CHAPTER XII", "Part II", "Chapter Three", "Chapter twenty-one", "Chapter twenty one",
            "Chapter one hundred and five", "Track-07", "Book 2", "Disc 1", "No. 5", "Number 9",
            "Part 1, Chapter 3", "CD 1 Track 03", "3 Section", "Section 3.1", "Chapter 3 and 4", "No. 5 and 6"
        ]
        for name in generic {
            XCTAssertTrue(ChapterNameRules.isGeneric(name, language: "en"), "“\(name)” should be generic")
        }
    }

    /// A name that says anything else is a name, and stays: a word with no
    /// number, a number in words alone or after a word that only says
    /// "number", an ordinal, a date, a time, a number with words after it,
    /// two numbers with no label between them, a label without its number.
    func testEveryOtherNameIsAName() {
        let names = [
            "Prologue", "The Storm", "Chapter One: The Storm", "Chapter 3: The Storm", "First", "The Third", "Seven",
            "3 Little Pigs", "Introduction", "Part", "Chapter", "Section", "1999", "2026-12-09", "December 9", "3rd",
            "Mix", "Civil", "Mild", "Did", "Dim", "Chapter 3rd", "Track 5 of 12", "No One", "Number One",
            "Number twenty and one", "12/5", "10:30", "5.12.", "3/4/21", "1.1", "Three Chapter", "And 3"
        ]
        for name in names {
            XCTAssertFalse(ChapterNameRules.isGeneric(name, language: "en"), "“\(name)” should be a name")
        }
    }

    /// A Roman numeral alone is a number only beside the numeral before or
    /// after it among the book's names, so a book numbered I, II, III has
    /// every chapter heard, while a glossary's letters, and a chapter
    /// called "CV" or "Liv", keep their names. A numeral is taken only up
    /// to 399, and only in its usual spelling, so a word made of the same
    /// letters is a word.
    func testARomanNumeralAloneIsANumberOnlyBesideItsNeighbour() {
        let numbered = ["Prologue", "I", "II", "III", "iv.", "(V)", "Epilogue"]
        XCTAssertEqual(ChapterNameRules.genericNames(in: numbered, language: nil), [false, true, true, true, true, true, false])
        let glossary = ["A", "B", "C", "D", "I", "L", "M", "V", "X"]
        XCTAssertEqual(ChapterNameRules.genericNames(in: glossary, language: "en"), Array(repeating: false, count: glossary.count))
        XCTAssertEqual(ChapterNameRules.genericNames(in: ["Contents", "CV", "Interviews"], language: "en"), [false, false, false])
        XCTAssertEqual(ChapterNameRules.genericNames(in: ["Ada", "Liv", "Vi", "Xi"], language: "en"), [false, false, false, false])
        XCTAssertEqual(ChapterNameRules.genericNames(in: ["LIII", "Liv", "LV"], language: nil), [true, true, true])
        XCTAssertEqual(ChapterNameRules.genericNames(in: ["CCCXCVIII", "CCCXCIX"], language: nil), [true, true])
        for word in ["IIII", "VX", "IC", "CD", "D", "M", "MIX", "CCCC", "XXXX", "Civic", "Lil", "Vivid"] {
            XCTAssertEqual(ChapterNameRules.genericNames(in: [word, "III", "II"], language: nil), [false, true, true], word)
        }
        XCTAssertFalse(ChapterNameRules.isGeneric("IV", language: nil), "a numeral judged alone has no neighbour")
    }

    /// The book's own language adds its label words and number words to
    /// English's, which every book knows; a label of one language means
    /// nothing in a book of none.
    func testTheBooksLanguageAddsItsOwnWords() {
        let cases: [(String, String)] = [
            ("Kapitel 4", "de"), ("Kapitel Zwölf", "de-AT"), ("Abschnitt dreissig", "deu"), ("Capítulo 5", "es"),
            ("Capítulo cinco", "pt"), ("Faixa 04", "pt-BR"), ("Chapitre 7", "fr"), ("Chapitre vingt et un", "fre"),
            ("Piste dix-sept", "fra"), ("Capitolo 2", "it"), ("Hoofdstuk drie", "nl"), ("Spoor 12", "dut"),
            ("Chapter 3", "de"), ("Track 3", "fr"), ("1. Kapitel", "de"), ("Nr. 7", "de"), ("Número 3", "es")
        ]
        for (name, language) in cases {
            XCTAssertTrue(ChapterNameRules.isGeneric(name, language: language), "“\(name)” in \(language)")
        }
        for name in ["Kapitel 4", "Capítulo 5", "Chapitre 7", "Hoofdstuk drie"] {
            XCTAssertFalse(ChapterNameRules.isGeneric(name, language: nil), "“\(name)” with no language")
            XCTAssertFalse(ChapterNameRules.isGeneric(name, language: "en"), "“\(name)” in English")
        }
        XCTAssertFalse(ChapterNameRules.isGeneric("Kapitel Der Sturm", language: "de"))
        XCTAssertFalse(ChapterNameRules.isGeneric("Nummer Eins", language: "de"), "a number in words after “number”")
        XCTAssertEqual(ChapterNameRules.coveredLanguages, ["en", "de", "es", "fr", "it", "nl", "pt"])
    }

    /// The placeholder the converter gives a heading named only in audio
    /// is generic in every language the interface speaks, wherever that
    /// language puts the word beside the number ("第 3 节" in Chinese),
    /// since the converter's own words are found by the rules.
    func testTheConvertersPlaceholderIsGenericInEveryInterfaceLanguage() {
        for interfaceLanguage in PluralRules.categories.keys.sorted() {
            InterfaceLanguage.$scopedLanguage.withValue(interfaceLanguage) {
                for placeholder in [1, 2, 17, 128].map(DAISYAudioWording.untitledSection(number:)) {
                    XCTAssertTrue(ChapterNameRules.isGeneric(placeholder, language: nil), "\(interfaceLanguage): \(placeholder)")
                }
            }
        }
        XCTAssertTrue(ChapterNameRules.isGeneric("Section 3", language: "xx"))
    }

    // MARK: - The Window

    /// The stretch heard starts where the name clip starts and lasts as long
    /// as the clip, but at least 3 seconds and at most 10; a clip that
    /// plays to its file's end has no known length, so it is heard the
    /// longest.
    func testTheWindowFollowsTheClipWithinThreeToTenSeconds() {
        let cases: [(AudioClip, TimeInterval, TimeInterval)] = [
            (AudioClip(file: "a.mp3", startTime: 0, endTime: 1.6), 0, 3),
            (AudioClip(file: "a.mp3", startTime: 12, endTime: 12.5), 12, 3),
            (AudioClip(file: "a.mp3", startTime: 5, endTime: 9), 5, 4),
            (AudioClip(file: "a.mp3", startTime: 5, endTime: 8), 5, 3),
            (AudioClip(file: "a.mp3", startTime: 5, endTime: 15), 5, 10),
            (AudioClip(file: "a.mp3", startTime: 5, endTime: 300), 5, 10),
            (AudioClip(file: "a.mp3", startTime: 7, endTime: 0), 7, 10),
            (AudioClip(file: "a.mp3", startTime: 7, endTime: 7), 7, 10)
        ]
        for (clip, start, duration) in cases {
            let window = ChapterNameRules.window(for: clip)
            XCTAssertEqual(window.start, start, "\(clip)")
            XCTAssertEqual(window.duration, duration, "\(clip)")
        }
    }

    // MARK: - The Frames Heard

    /// A stretch's seconds become whole frames within its file, and numbers
    /// that name no frame, from a broken book's clip time ("inf", "nan",
    /// "1e400") or a file's absurd sample rate, give no stretch rather than
    /// stopping the app.
    func testAStretchIsWholeFramesWithinItsFileOrNone() {
        func frames(_ start: Double, _ duration: Double, rate: Double = 100, length: Int64 = 1000) -> [Int64]? {
            ChapterNameFrames.stretch(from: start, lasting: duration, rate: rate, length: length).map { [$0.first, Int64($0.count)] }
        }
        XCTAssertEqual(frames(2, 3), [200, 300])
        XCTAssertEqual(frames(9, 3), [900, 100], "cut at the file's end")
        XCTAssertEqual(frames(-4, 3), [0, 300], "a start before the file's is its start")
        XCTAssertEqual(frames(0.004, 0.001), [0, 1], "part of a frame is a frame")
        XCTAssertEqual(frames(0, 3, rate: 1e30), [0, 1000], "an absurd rate reads to the file's end")
        let none: [(Double, Double, Double, Int64)] = [
            (10, 3, 100, 1000), (.nan, 3, 100, 1000), (.infinity, 3, 100, 1000), (2, 0, 100, 1000),
            (1, 3, 1e30, 1000), (0, 3, .infinity, 1000), (0, 3, .nan, 1000), (2, 3, -100, 1000),
            (0, 3, 1e30, 5_000_000_000)
        ]
        for (start, duration, rate, length) in none {
            XCTAssertNil(frames(start, duration, rate: rate, length: length), "\(start) \(duration) \(rate) \(length)")
        }
        XCTAssertEqual(ChapterNameFrames.convertedCapacity(of: 441_000, from: 44_100, to: 16_000), 161_024)
        for rate in [1e-9, 0, Double.nan, -1] {
            XCTAssertNil(ChapterNameFrames.convertedCapacity(of: 10, from: rate, to: 16_000), "\(rate)")
        }
    }

    // MARK: - The Name Heard

    /// A name is the shortest run of the first sentences that says more
    /// than a number: a heading heard alone is the name, and a number heard
    /// before it stays with it, as the narrator said them.
    func testTheNameIsTheShortestRunThatSaysMoreThanANumber() {
        XCTAssertEqual(heard(["Ferry schedules."]), "Ferry schedules")
        XCTAssertEqual(heard(["Chapter 3.", "The winter fleet.", "Boats were hauled out early."]), "Chapter 3. The winter fleet")
        XCTAssertEqual(heard(["Three.", "Salt pans."]), "Three. Salt pans")
        XCTAssertEqual(heard(["Where is it?"]), "Where is it?")
        XCTAssertEqual(heard(["Wait..."]), "Wait...")
        XCTAssertEqual(heard(["Net mending"]), "Net mending")
    }

    /// Sentences that say no more than a number, in digits, in words, or as
    /// a Roman numeral, leave the book's name where it is.
    func testSentencesThatSayNoMoreThanANumberGiveNoName() {
        for sentences in [[], ["."], ["Chapter three."], ["Three."], ["Track 7."], ["Chapter twenty one."], ["Part IV."],
                          ["Chapter.", "Three."], ["Section 4.", "4."], ["Part one, chapter three."]] {
            XCTAssertNil(heard(sentences), "\(sentences)")
        }
    }

    /// A name is at most 12 words: a longer run is the narrator going on
    /// into the book, so the book's name stays.
    func testANameOfMoreThanTwelveWordsIsNotTaken() {
        let twelve = "Salt pans and the old harbor wall by the east pier lights."
        let thirteen = "Salt pans and the old harbor wall by the east pier lights again."
        XCTAssertEqual(heard([twelve]), String(twelve.dropLast()))
        XCTAssertNil(heard([thirteen]))
        XCTAssertNil(heard(["Chapter three.", "Salt pans and the old harbor wall by the east pier."]), "13 words in all")
        XCTAssertEqual(
            heard(["Chapter three.", "Salt pans and the old harbor wall by the east."]),
            "Chapter three. Salt pans and the old harbor wall by the east"
        )
    }

    /// The words a number is spoken in follow the book's language.
    func testNumbersSpokenInTheBooksLanguageSayNothingMore() {
        XCTAssertNil(heard(["Kapitel zwölf."], language: "de"))
        XCTAssertEqual(heard(["Kapitel zwölf.", "Der Sturm."], language: "de"), "Kapitel zwölf. Der Sturm")
        XCTAssertNil(heard(["Chapitre vingt et un."], language: "fr"))
        XCTAssertEqual(heard(["Capítulo cinco."], language: nil), "Capítulo cinco")
    }

    // MARK: - Languages

    /// A book's language is brought to a language code and a locale,
    /// whether it is spelled with two letters or three, in either case.
    func testLanguagesBecomeCodesAndLocales() {
        let cases: [(String?, String?, String?)] = [
            ("en", "en", "en"), ("en-US", "en", "en-US"), ("EN_gb", "en", "en-GB"), ("eng", "en", "en"),
            ("fre", "fr", "fr"), ("fra-CA", "fr", "fr-CA"), ("ger", "de", "de"), ("de_AT", "de", "de-AT"),
            ("pt-BR", "pt", "pt-BR"), ("zh-Hans-CN", "zh", "zh-CN"), (" es ", "es", "es"),
            ("English", "en", "en"), (" german ", "de", "de"), ("Deutsch", "de", "de"),
            ("", nil, nil), (nil, nil, nil), ("x", nil, nil), ("1234", nil, nil), ("e1", nil, nil), ("Klingon-ish", nil, nil)
        ]
        for (tag, code, locale) in cases {
            XCTAssertEqual(ChapterNameRules.languageCode(of: tag), code, "\(tag ?? "nil")")
            XCTAssertEqual(ChapterNameRules.locale(forLanguage: tag)?.identifier(.bcp47), locale, "\(tag ?? "nil")")
        }
    }

    // MARK: - The Language of a Talking Book

    // The Mac's alone: its books are built by DAISYMultiClipSectionTests,
    // whose audio is written with AVFoundation (`AudioTestFixtures`), which
    // the iPhone's unit bundle does not compile. Every other test here runs
    // on both (FMT63, D4).
    #if os(macOS)
    /// A DAISY 2.02 book's NCC and a DAISY 3 book's OPF give the converter
    /// the language of the audio, as the book writes it, and a book that
    /// writes none gives none.
    func testTheConverterReportsTheBooksLanguage() throws {
        let smil = DAISYMultiClipSectionTests.smil202([("p1", "a.mp3", 0, 4)])
        func ncc(_ meta: String) -> [String: String] {
            ["ncc.html": "<html><head>\(meta)</head><body><h1><a href=\"part.smil#p1\">Intro</a></h1></body></html>",
             "part.smil": smil, "a.mp3": "stand-in audio"]
        }
        for (meta, language) in [(#"<meta name="dc:language" content="en-GB"/>"#, "en-GB"), ("", "")] {
            let conversion = try DAISYAudioConverter.convert(
                from: InMemoryDAISYPackage(ncc(meta)), version: .daisy202, toDirectory: try makeAudioFolder()
            )
            XCTAssertEqual(conversion.language, language)
        }

        var files = DAISYMultiClipSectionTests.daisy3Files(
            headings: [("Intro", "content/part1.smil#p1")],
            smilFiles: ["content/part1.smil": DAISYMultiClipSectionTests.smil([("p1", "a.mp3", 0, 4)])]
        )
        files["book.opf"] = files["book.opf"]?.replacingOccurrences(
            of: "<dc:Creator>", with: "<dc:Language>nl-BE</dc:Language><dc:Creator>"
        )
        let conversion = try DAISYAudioConverter.convert(
            from: InMemoryDAISYPackage(files), version: .daisy3, toDirectory: try makeAudioFolder()
        )
        XCTAssertEqual(conversion.language, "nl-BE")
        XCTAssertEqual(conversion.manifest.segments?.map(\.title), ["Intro"])
    }

    /// A new, empty folder for converted audio, removed when the test ends.
    private func makeAudioFolder() throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
    #endif

    // MARK: - The Book's Own Name in manifest.json

    /// A section named from the audio keeps the book's own name in
    /// `bookTitle`, written to manifest.json and read back, and a section
    /// that was not named writes no such key.
    func testASectionKeepsTheBooksNameInTheManifest() throws {
        var named = try XCTUnwrap(AudioSegment(
            title: "Ferry schedules", clips: [AudioClip(file: "a.mp3", startTime: 0, endTime: 6)]
        ))
        named.bookTitle = "Track 01"
        let plain = AudioSegment(title: "The Winter Fleet", file: "a.mp3", startTime: 6, endTime: 12)
        let manifest = AudioManifest(title: "Harbor Soundings", segments: [named, plain])

        let data = try JSONEncoder().encode(manifest)
        let read = try AudioManifest.decoded(from: data)

        XCTAssertEqual(read.segments?.map(\.title), ["Ferry schedules", "The Winter Fleet"])
        XCTAssertEqual(read.segments?.map(\.bookTitle), ["Track 01", nil])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "bookTitle").count - 1, 1, text)
    }

    /// A manifest written before sections could keep the book's name reads
    /// as it did, with none; and a `bookTitle` of the wrong kind is passed
    /// over rather than failing the manifest.
    func testAManifestWithoutTheBooksNameStillReads() throws {
        let old = #"{"segments":[{"endTime":6,"file":"a.mp3","startTime":0,"title":"Track 01"}],"title":"Harbor Soundings"}"#
        XCTAssertEqual(try AudioManifest.decoded(from: Data(old.utf8)).segments?.map(\.bookTitle), [nil])
        let odd = #"{"segments":[{"bookTitle":7,"endTime":6,"file":"a.mp3","startTime":0,"title":"Ferry"}]}"#
        let read = try AudioManifest.decoded(from: Data(odd.utf8))
        XCTAssertEqual(read.segments?.map(\.title), ["Ferry"])
        XCTAssertEqual(read.segments?.map(\.bookTitle), [nil])
    }

    // MARK: - Fixtures

    /// The name `texts`, said one sentence after another, give a chapter in
    /// a book of `language`.
    private func heard(_ texts: [String], language: String? = "en") -> String? {
        let sentences = texts.enumerated().map { number, text in
            TranscriptFixtures.sentence(text, from: number * 1000, to: number * 1000 + 1000)
        }
        return ChapterNameRules.heardName(from: sentences, language: language)
    }
}
