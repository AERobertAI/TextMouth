import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Every decimal and percent the interface shows or speaks is written as its language and region write one (B94, R15): the
/// decimal mark, the digits, and the side the percent sign stands on; so is every time, on a clock and in words (B151), and
/// every size and date (B152). English in the United States reads as it always has. Pure: no window, no audio.
final class InterfaceNumberTests: XCTestCase {

    // MARK: - The Shared Formatter

    /// How a region writes the numbers these tests ask for.
    private struct Form {
        let language: String
        let region: String
        /// 47.5 with one decimal place.
        let decimal: String
        /// 1.25 within one or two decimal places.
        let hundredths: String
        /// 47 as a percent with one decimal place, as `plain(_:)` leaves it.
        let percent: String

        init(_ language: String, _ region: String, _ decimal: String, _ hundredths: String, _ percent: String) {
            self.language = language
            self.region = region
            self.decimal = decimal
            self.hundredths = hundredths
            self.percent = percent
        }

        /// The language and region, for a failure's message.
        var name: String { "\(language)_\(region)" }
    }

    /// A point, a comma, and the Arabic mark; Latin, Arabic-Indic, and Persian digits; and the percent sign after the
    /// number, after a space, and before it. The region decides the mark, not the language: English in Germany, Spanish in
    /// Mexico, Arabic in the Emirates.
    private static let forms = [
        Form("en", "US", "47.5", "1.25", "47.0%"),
        Form("en", "DE", "47,5", "1,25", "47,0 %"),
        Form("de", "DE", "47,5", "1,25", "47,0 %"),
        Form("fr", "FR", "47,5", "1,25", "47,0 %"),
        Form("es", "MX", "47.5", "1.25", "47.0%"),
        Form("tr", "TR", "47,5", "1,25", "%47,0"),
        Form("ja", "JP", "47.5", "1.25", "47.0%"),
        Form("ar", "EG", "٤٧٫٥", "١٫٢٥", "٤٧٫٠٪"),
        Form("ar", "AE", "47.5", "1.25", "47.0%"),
        Form("fa", "IR", "۴۷٫۵", "۱٫۲۵", "۴۷٫۰٪")
    ]

    /// `text` with its no-break spaces, beside a percent sign or a unit, made plain, since their width differs between
    /// systems, and without the invisible controls that only set the direction of Arabic's numbers.
    private func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !$0.properties.isBidiControl }))
            .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// Runs `body` for each region of `forms`, its language and region in use.
    private func inEachRegion(_ body: (Form) -> Void) {
        for form in Self.forms {
            InterfaceLanguage.withScope(language: form.language, region: form.region) { body(form) }
        }
    }

    /// One formatter writes a decimal with as many places as asked, and a percent with its sign, for each region.
    func testDecimalsAndPercentsAreWrittenForTheRegion() {
        inEachRegion { form in
            XCTAssertEqual(47.5.interfaceFormatted(fractionDigits: 1), form.decimal, form.name)
            XCTAssertEqual(1.25.interfaceFormatted(fractionDigits: 1...2), form.hundredths, form.name)
            XCTAssertEqual(1.25.interfaceFormatted(fractionDigits: 2), form.hundredths, form.name)
            XCTAssertEqual(plain(47.0.interfacePercent(fractionDigits: 1)), form.percent, form.name)
        }
        // A range writes only the places a number needs, and at least its least.
        XCTAssertEqual([1, 1.3, 1.25].map { $0.interfaceFormatted(fractionDigits: 1...2) }, ["1.0", "1.3", "1.25"])
        XCTAssertEqual([4, 4.2, 4.256].map { $0.interfaceFormatted(fractionDigits: 0...2) }, ["4", "4.2", "4.26"])
        XCTAssertEqual([0, 42, 100].map { $0.interfacePercent(fractionDigits: 0) }, ["0%", "42%", "100%"])
    }

    /// A field of a whole number shows it as the interface writes it, and reads back what it shows as well as plain digits,
    /// after a switch of language too: the system's `.number` keeps the language TextMouth was opened in.
    func testNumberFieldsFollowTheInterface() throws {
        for (language, region, shown) in [("en", "US", "1,234"), ("de", "DE", "1.234"), ("ar", "EG", "١٬٢٣٤"), ("fa", "IR", "۱٬۲۳۴")] {
            try InterfaceLanguage.withScope(language: language, region: region) {
                XCTAssertEqual(1_234.formatted(.interfaceNumber), shown, "\(language)_\(region)")
                XCTAssertEqual(try Int(shown, format: .interfaceNumber), 1_234, "\(language)_\(region)")
                XCTAssertEqual(try Int("1234", format: .interfaceNumber), 1_234, "\(language)_\(region)")
            }
        }
    }

    /// The wordings that wrote their decimals by hand write them through the formatter: a length to the tenth, the audio
    /// editor's lengths, and a time limit with a fraction, which kept the launch's language after a switch.
    func testLengthsInWordsHaveTheRegionsDecimals() {
        let limit = AsyncBridge.TimeLimitExceeded(limit: .milliseconds(200))
        InterfaceLanguage.withScope(language: "en", region: "DE") {
            XCTAssertEqual(CountWording.secondsToTheTenth(0.5), "0,5 seconds")
            XCTAssertEqual(AudioEditWording.duration(724.3), "12 minutes, 4,3 seconds")
            XCTAssertEqual(AudioEditWording.duration(0.04), "0,04 seconds")
            XCTAssertEqual(limit.errorDescription, "Reading the audio took longer than 0,2 seconds; TextMouth stopped waiting.")
        }
        XCTAssertEqual(CountWording.secondsToTheTenth(0.5), "0.5 seconds")
        XCTAssertEqual(AudioEditWording.duration(724.3), "12 minutes, 4.3 seconds")
        XCTAssertEqual(AudioEditWording.duration(0.04), "0.04 seconds")
        XCTAssertEqual(limit.errorDescription, "Reading the audio took longer than 0.2 seconds; TextMouth stopped waiting.")
    }

    // MARK: - Percents Through a Book

    /// A place's percent is shown with the region's mark, digits, and sign, and said with the same number and the
    /// language's own word: to a tenth in the status row and Headings, and whole in a library row.
    func testAPlacesPercentIsShownAndSaidInTheRegionsForm() {
        let row = book(readTo: 420, of: 1_000)
        let cases: [(language: String, region: String, tenths: (String, String), whole: (String, String))] = [
            ("en", "US", ("47.0%", "47.0 percent"), ("42%", "42 percent")),
            ("en", "DE", ("47,0 %", "47,0 percent"), ("42 %", "42 percent")),
            ("de", "DE", ("47,0 %", "47,0 Prozent"), ("42 %", "42 Prozent")),
            ("es", "MX", ("47.0%", "47.0 por ciento"), ("42%", "42 por ciento")),
            ("tr", "TR", ("%47,0", "yüzde 47,0"), ("%42", "yüzde 42")),
            ("ar", "EG", ("٤٧٫٠٪", "٤٧٫٠ بالمئة"), ("٤٢٪", "٤٢ بالمئة"))
        ]
        for expected in cases {
            let name = "\(expected.language)_\(expected.region)"
            InterfaceLanguage.withScope(language: expected.language, region: expected.region) {
                XCTAssertEqual(plain(ReaderTimeWording.shownPercent(47.04, fractionDigits: 1)), expected.tenths.0, name)
                XCTAssertEqual(plain(ReaderTimeWording.spokenPercent(47.04, fractionDigits: 1)), expected.tenths.1, name)
                let progress = BookRow.progressText(for: row)
                XCTAssertEqual(progress.map { plain($0.visible) }, expected.whole.0, name)
                XCTAssertEqual(progress.map { plain($0.spoken) }, expected.whole.1, name)
            }
        }
    }

    /// In English in the United States every percent reads to the digit as `String(format:)` wrote it before the percents
    /// followed the region. Two thousand characters put a place on every twentieth of a percent, so each half of a tenth
    /// is among them, where the system's formats alone would round another way (12.35 to 12.4, not 12.3).
    func testEnglishPercentsReadAsTheyDid() {
        for total in [7, 400, 2_000, 4_096] {
            for offset in 0...total {
                let percent = Double(offset) / Double(total) * 100
                let tenths = String(format: "%.1f", percent)
                XCTAssertEqual(ReaderTimeWording.shownPercent(percent, fractionDigits: 1), tenths + "%")
                XCTAssertEqual(ReaderTimeWording.spokenPercent(percent, fractionDigits: 1), tenths + " percent")
                let whole = String(format: "%.0f", percent)
                XCTAssertEqual(ReaderTimeWording.shownPercent(percent, fractionDigits: 0), whole + "%")
                XCTAssertEqual(ReaderTimeWording.spokenPercent(percent, fractionDigits: 0), whole + " percent")
            }
        }
        XCTAssertEqual(ReaderTimeWording.shownPercent(247.0 / 2_000 * 100, fractionDigits: 1), "12.3%")
    }

    // MARK: - Times

    /// The reader, the library, Book Settings, and the audio editor show a time with the region's digits, and with a colon
    /// between its parts in every language, where Go to Time takes it apart again. Indonesian's own clock has points there.
    func testClockTimesHaveTheRegionsDigits() {
        let cases: [(language: String, region: String, short: String, long: String, tenths: String)] = [
            ("en", "US", "0:54", "2:13:05", "12:04.3"),
            ("de", "DE", "0:54", "2:13:05", "12:04,3"),
            ("id", "ID", "0:54", "2:13:05", "12:04,3"),
            ("ar", "EG", "٠:٥٤", "٢:١٣:٠٥", "١٢:٠٤٫٣"),
            ("ar", "AE", "0:54", "2:13:05", "12:04.3"),
            ("fa", "IR", "۰:۵۴", "۲:۱۳:۰۵", "۱۲:۰۴٫۳")
        ]
        for expected in cases {
            let name = "\(expected.language)_\(expected.region)"
            InterfaceLanguage.withScope(language: expected.language, region: expected.region) {
                XCTAssertEqual(TimeFormatting.format(54.9), expected.short, name)
                XCTAssertEqual(TimeFormatting.format(7_985), expected.long, name)
                XCTAssertEqual(AudioPlaybackService.durationString(7_985), expected.long, name)
                XCTAssertEqual(AudioEditorWording.clock(724.3), expected.tenths, name)
                XCTAssertEqual(TimeEntry.reading(expected.long), .seconds(7_985), name)
            }
        }
    }

    /// In English in the United States every clock time reads as `String(format:)` wrote it, and no length is too long for one.
    func testEnglishClockTimesReadAsTheyDid() {
        for seconds in Array(0...130) + [599, 600, 3_599, 3_600, 3_661, 35_999, 36_000, 3_600_000, 1_000_000_000_000] {
            let ending = String(format: "%02d", seconds % 60)
            let expected = seconds < 3_600
                ? "\(seconds / 60):\(ending)" : "\(seconds / 3_600):" + String(format: "%02d", seconds / 60 % 60) + ":\(ending)"
            XCTAssertEqual(TimeFormatting.format(TimeInterval(seconds)), expected)
        }
    }

    /// A length in words is the one the system writes for the language, whose parts Arabic, Japanese, and Chinese never divide
    /// with an English comma. English reads as it did in every region: "1 hour, 3 minutes, 45 seconds", also in Canada and
    /// India, where a list in English has "and" before its last part.
    func testLengthsInWordsHaveTheLanguagesOwnPunctuation() {
        let regions = Set(Locale.availableIdentifiers.compactMap { identifier in
            identifier.hasPrefix("en") ? Locale(identifier: identifier).region?.identifier : nil
        })
        XCTAssertTrue(regions.isSuperset(of: ["US", "GB", "CA", "IN", "DE"]), "\(regions)")
        for region in regions {
            InterfaceLanguage.withScope(language: "en", region: region) {
                XCTAssertEqual(TimeFormatting.spoken(3_825), "1 hour, 3 minutes, 45 seconds", region)
                XCTAssertEqual(TimeFormatting.spoken(7_201), "2 hours, 1 second", region)
                XCTAssertEqual(TimeFormatting.spoken(60), "1 minute", region)
                XCTAssertEqual(TimeFormatting.spoken(0.9), "0 seconds", region)
                XCTAssertEqual(AudioEditWording.duration(3_825), "1 hour, 3 minutes, 45 seconds", region)
            }
        }
        for (language, region, parts) in [
            ("ar", "EG", ["٣ دقائق", "٤٥ ثانية"]), ("ja", "JP", ["1時間", "3分", "45秒"]), ("zh-Hans", "CN", ["1小时", "3分钟", "45秒"])
        ] {
            let spoken = InterfaceLanguage.withScope(language: language, region: region) { TimeFormatting.spoken(3_825) }
            for part in parts { XCTAssertTrue(spoken.contains(part), "\(spoken) lacks \(part)") }
            XCTAssertFalse(spoken.contains(","), spoken)
        }
    }

    /// The reader and the audio editor say one length in the same words in every language, and join two units as the language
    /// does, also when the seconds have a tenth. The editor listed the catalog's counts, so in 15 languages a length was
    /// said in two ways: "1 heure et 2 minutes" in the reader and "1 heure, 2 minutes" in the editor.
    func testTheReaderAndTheAudioEditorSayALengthAlike() {
        for language in PluralRules.categories.keys {
            for region in ["US", "CA", "DE", "EG", "IN"] {
                InterfaceLanguage.withScope(language: language, region: region) {
                    for seconds in [0, 1, 45, 60, 125, 3_600, 3_720, 3_825, 7_201] as [TimeInterval] {
                        XCTAssertEqual(AudioEditWording.duration(seconds), TimeFormatting.spoken(seconds), "\(language)_\(region)")
                    }
                }
            }
        }
        let cases: [(language: String, region: String, whole: String, tenth: String)] = [
            ("en", "US", "1 hour, 2 minutes", "1 minute, 4.2 seconds"),
            ("en", "CA", "1 hour, 2 minutes", "1 minute, 4.2 seconds"),
            ("de", "DE", "1 Stunde und 2 Minuten", "1 Minute und 4,2 Sekunden"),
            ("es", "ES", "1 hora y 2 minutos", "1 minuto y 4,2 segundos"),
            ("fr", "FR", "1 heure et 2 minutes", "1 minute et 4,2 secondes"),
            ("pt-BR", "BR", "1 hora e 2 minutos", "1 minuto e 4,2 segundos")
        ]
        for expected in cases {
            let name = "\(expected.language)_\(expected.region)"
            InterfaceLanguage.withScope(language: expected.language, region: expected.region) {
                XCTAssertEqual(plain(TimeFormatting.spoken(3_720)), expected.whole, name)
                XCTAssertEqual(plain(AudioEditWording.duration(64.2)), expected.tenth, name)
            }
        }
    }

    // MARK: - Sizes and Dates

    /// English writes a size as `ByteCountFormatter` did, which had no locale to set: "Zero KB", 999 bytes in bytes, "KB" with
    /// a capital, and an exact half sent up, "3 KB" for 2,500 bytes.
    func testEnglishSizesReadAsTheyDid() {
        let inFigures = ByteCountFormatter()
        inFigures.countStyle = .file
        inFigures.allowsNonnumericFormatting = false
        let sizes: [Int64] = [
            0, 1, 2, 512, 999, 1_000, 1_499, 1_500, 2_499, 2_500, 12_345, 999_400, 999_500, 1_000_000, 1_249_999, 1_250_000,
            61_234_567, 999_950_000, 5_124_999_999, 5_125_000_000, 1_234_567_890_123
        ]
        for bytes in sizes {
            XCTAssertEqual(bytes.interfaceFileSize(), ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            XCTAssertEqual(bytes.interfaceFileSize(spellsOutZero: false), inFigures.string(fromByteCount: bytes))
        }
        XCTAssertEqual(
            [0, 999, 2_500, 12_345, 1_250_000].map { $0.interfaceFileSize() }, ["Zero KB", "999 bytes", "3 KB", "12 KB", "1.3 MB"]
        )
        XCTAssertEqual(0.interfaceFileSize(spellsOutZero: false), "0 bytes")
    }

    /// Every message that gives a size gives it in the interface's language, "61,2 Mo" in France, where it kept the language
    /// TextMouth was opened in. The debug log has the bytes themselves.
    func testSizesAreInTheInterfaceLanguage() {
        let bytes: Int64 = 61_234_567
        InterfaceLanguage.withScope(language: "fr", region: "FR") {
            let messages: [String?] = [
                ArchiveFigures.size(bytes),
                StorageWording.size(bytes),
                ImportProgressWording.size(bytes),
                WebSourceWording.noRoom(bytes: bytes),
                PhoneFileEditorWording.tooLarge(bytes: Int(bytes), limit: 8_000_000),
                PhoneFileEditorWording.tooLarge(bytes: 90_000_000, limit: Int(bytes)),
                FeedDownloadWait.room(bytes: bytes).reason(isPhone: true),
                FeedDownloadWait.room(bytes: bytes).reason(isPhone: false),
                FeedDownloadError.notEnoughSpace(bytes: bytes).message(about: "Tide Tables", isPhone: true),
                FeedDownloadError.notEnoughSpace(bytes: bytes).message(about: "Tide Tables", isPhone: false),
                SpeechExportError.notEnoughSpace(needed: bytes).errorDescription,
                BookExportWording.choiceLabel(
                    kind: .audio, bookCount: 1, availableItemCount: 1, fileCount: 12, byteCount: bytes, inCloudCount: 0
                )
            ]
            for message in messages {
                XCTAssertEqual(message.map { plain($0).contains("61,2 Mo") }, true, message ?? "nothing")
            }
            XCTAssertEqual(FeedDownloadError.notEnoughSpace(bytes: bytes).logName, "no room for 61234567 bytes")
            XCTAssertEqual(FeedDownloadWait.room(bytes: bytes).logName, "it needs room for 61234567 bytes on this Mac")
        }
    }

    /// A date and a time of day are in the interface's language wherever TextMouth tells one: sync's last run, a copy the sync
    /// service set aside, the day of the clean-up rules, a quit that protected the Mac, and the line under an article's title.
    func testDatesAreInTheInterfaceLanguage() throws {
        // An afternoon in the machine's own time zone: "15:46" is no part of "3:46 PM".
        let afternoon = DateComponents(year: 2026, month: 10, day: 4, hour: 15, minute: 46)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: afternoon))
        /// `date` in German, as the messages have it.
        func german(_ day: Date.FormatStyle.DateStyle, _ time: Date.FormatStyle.TimeStyle) -> String {
            date.formatted(Date.FormatStyle(date: day, time: time, locale: Locale(identifier: "de_DE")))
        }
        let feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/tides.xml")), folderID: UUID(), subscribedDate: date)
        let article = FeedItem(id: "tides", title: "Tides", published: date, firstSeen: date)
        let version = ConflictVersion(computerName: nil, modified: date)
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            let messages = [
                (SyncStatusLine.text(for: SyncStatus(isOn: true, lastSynced: date), isPhone: false), german(.omitted, .shortened)),
                (
                    SyncStatusLine.detailLines(for: SyncStatus(isOn: true, lastHeard: ["Study Mac": date]), isPhone: false).joined(),
                    german(.omitted, .shortened)
                ),
                (
                    ConflictCopyWording.versionSentence(service: "iCloud Drive", subject: .libraryIndex, file: "library.json", version: version),
                    german(.abbreviated, .shortened)
                ),
                (MemoryQuitMarker(date: date, footprint: 1 << 32, bookTitle: nil).announcement(), german(.long, .shortened)),
                (FeedEpisodeImporter.articleHTML(for: article, of: feed, body: ""), german(.long, .omitted))
            ]
            for (message, expected) in messages { XCTAssertTrue(message.contains(expected), "\(message) lacks \(expected)") }
            XCTAssertEqual(TranscriptCleanupRuleSet.dayName("2026-10-04"), "4. Oktober 2026")
        }
    }

    // MARK: - A Date from a Book's File

    /// A date from a file is said in words and as exactly as the file gives it, without a time of day. calibre's date for an
    /// unknown one is none, and text that gives no date stays as it is.
    func testADateInABooksFileIsSaidAsExactlyAsItIsWritten() {
        let dates = [
            "2026-11-07T00:10:27.614674+00:00": "November 7, 2026", "2016-02-05T08:00:00Z": "February 5, 2016",
            "2019-04-02 08:00": "April 2, 2019", "2019-04-02": "April 2, 2019", "2019-04": "April 2019", "2019": "2019",
            "0101-01-01T00:00:00+00:00": "", "": "", "Spring 2019": "Spring 2019", "02.04.2019": "02.04.2019",
            "2019-13-02": "2019-13-02", "2019-02-30": "2019-02-30", "2019-04-021": "2019-04-021"
        ]
        InterfaceLanguage.withScope(language: "en", region: "US") {
            for (written, said) in dates { XCTAssertEqual(written.interfaceDate, said, written) }
        }
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual("2019-04".interfaceDate, "April 2019")
            // The day is the file's own, whatever its time zone.
            XCTAssertEqual("2026-11-07T23:59:59-11:00".interfaceDate, "7. November 2026")
        }
    }

    // MARK: - An Audiobook's Speed and Pitch

    /// An audiobook's speed and pitch are shown and said with one number, in the region's form, and so is the size of a
    /// step in the controls' names and hints.
    func testAnAudiobooksSpeedAndPitchAreInTheRegionsForm() {
        struct Expected {
            let language: String
            let region: String
            let shown: String
            let spokenSpeed: String
            let spokenPitch: String
            let hint: String
        }
        let cases = [
            Expected(
                language: "en", region: "US", shown: "1.25x", spokenSpeed: "1.25 times speed", spokenPitch: "1.25 times pitch",
                hint: "Changes the speed in steps of 0.05 times"
            ),
            Expected(
                language: "de", region: "DE", shown: "1,25x", spokenSpeed: "1,25-fache Geschwindigkeit", spokenPitch: "1,25-fache Tonhöhe",
                hint: "Ändert die Geschwindigkeit in Schritten von 0,05."
            ),
            Expected(
                language: "ja", region: "JP", shown: "1.25x", spokenSpeed: "1.25倍速", spokenPitch: "ピッチ1.25倍",
                hint: "速度を0.05倍ずつ変更します。"
            ),
            Expected(
                language: "ar", region: "EG", shown: "١٫٢٥x", spokenSpeed: "بسرعة ١٫٢٥ ضعف", spokenPitch: "بطبقة صوت ١٫٢٥ ضعف",
                hint: "يغيّر السرعة بخطوات مقدارها ٠٫٠٥ ضعف."
            )
        ]
        for expected in cases {
            let name = "\(expected.language)_\(expected.region)"
            InterfaceLanguage.withScope(language: expected.language, region: expected.region) {
                XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.25), expected.shown, name)
                XCTAssertEqual(AudioPitch.visibleLabel(for: 1.25), expected.shown, name)
                XCTAssertEqual(plain(AudioSpeed.spokenLabel(for: 1.25)), expected.spokenSpeed, name)
                XCTAssertEqual(plain(AudioPitch.spokenLabel(for: 1.25)), expected.spokenPitch, name)
                XCTAssertEqual(plain(AudioSpeed.stepHint(AudioSpeed.fineStep)), expected.hint, name)
            }
        }
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual(AudioSpeed.visibleLabel(for: 1), "1,0x")
            XCTAssertEqual(AudioPitch.stepHint(AudioPitch.step), "Ändert die Tonhöhe in Schritten von 0,05.")
            XCTAssertEqual(AudioSpeed.stepButtonLabel(increasing: true, by: 0.1), "Audiogeschwindigkeit um 0,1 erhöhen")
        }
    }

    /// In English in the United States every speed on the sliders' grid reads as it did: two decimals, less one zero at
    /// the end, so 1.5 has one decimal and 1 keeps its "1.0".
    func testEnglishSpeedsReadAsTheyDid() {
        let gridPoints = 20.0
        for point in Int(AudioSpeed.range.lowerBound * gridPoints)...Int(AudioSpeed.range.upperBound * gridPoints) {
            let speed = AudioSpeed.normalized(Double(point) / gridPoints)
            let twoDecimals = String(format: "%.2f", speed)
            XCTAssertEqual(AudioSpeed.formattedNumber(speed), twoDecimals.hasSuffix("0") ? String(twoDecimals.dropLast()) : twoDecimals)
        }
    }

    // MARK: - Examples in Explanations

    /// The numbers an explanation gives as examples are written as the control beside it writes them, not fixed in the
    /// translation: Spanish shows a comma in Spain and a point in Mexico. English reads as it did.
    func testTheNumbersInExplanationsAreInTheRegionsForm() {
        XCTAssertEqual(
            AudioEditorWording.silenceExplanation, "Length of silence to insert: seconds (2.5) or minutes and seconds (1:30)."
        )
        XCTAssertEqual(SettingsWording.defaultPitchExplanation, "Default pitch for new books. 1.0 is normal. Each book can override this.")
        for (region, normal, speed, silence) in [("ES", "1,0 es", "como 2,0x", "segundos (2,5)"), ("MX", "1.0 es", "como 2.0x", "segundos (2.5)")] {
            InterfaceLanguage.withScope(language: "es", region: region) {
                XCTAssertTrue(SettingsWording.defaultPitchExplanation.contains(normal), SettingsWording.defaultPitchExplanation)
                XCTAssertTrue(SettingsWording.defaultAudioPitchExplanation.contains(normal), SettingsWording.defaultAudioPitchExplanation)
                XCTAssertTrue(ReaderTimeWording.settingHint.contains(speed), ReaderTimeWording.settingHint)
                XCTAssertTrue(ReaderTimeWording.settingHint.contains("no está a 1x, o 500 palabras"), ReaderTimeWording.settingHint)
                XCTAssertTrue(AudioEditorWording.silenceExplanation.contains(silence), AudioEditorWording.silenceExplanation)
            }
        }
    }

    /// A text book opened before and read to `offset` of its `total` characters.
    private func book(readTo offset: Int, of total: Int) -> Book {
        Book(
            title: "Tide Tables", format: .txt, filePath: "tide-tables.txt", md5Hash: "tide-tables",
            lastOpened: Date(timeIntervalSince1970: 1_800_000_000),
            readingPosition: ReadingPosition(chapterIndex: 0, characterOffset: offset, globalCharacterOffset: offset),
            totalCharacterCount: total
        )
    }
}
