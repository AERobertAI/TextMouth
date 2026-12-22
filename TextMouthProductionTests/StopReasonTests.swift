import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Why TextMouth stopped work on a file (`StopReason`), as the listener reads it and as the debug log keeps it (B150). Until
/// December 21, 2026 a translated sentence ended in the log's English: "Das Umwandeln von a.wma wurde gestoppt: it ran longer
/// than 62 seconds." Shared with the iPhone's unit bundle.
final class StopReasonTests: XCTestCase {
    /// Every reason, with the English that the listener reads and the log writes.
    private static let reasons: [(reason: StopReason, english: String)] = [
        (.tookTooLong(seconds: 61.2), "it ran longer than 62 seconds"),
        (.tookTooLong(seconds: 0.4), "it ran longer than 1 second"),
        (.usedTooMuchMemory(bytes: 1 << 30), "it held more than 1024 MB of memory"),
        (.madeNoProgress(seconds: 20), "its output did not grow for 20 seconds"),
        (.usedTooMuchProcessorTime(seconds: 240), "it used more than 240 seconds of processor time"),
        (.wroteTooMuch(bytes: 120 << 20), "its output passed 120 MB"),
        (.neededTooMuchMemory, "it needed more memory than it may use"),
        (.memoryGrew(bytes: 1_700 << 20), "the app's memory grew by more than 1700 MB while it ran"),
        (.beganShortOfMemory(freeBytes: 400 << 20),
         "the iPhone had only 400 MB of memory free when it began, and TextMouth keeps half of that free"),
    ]

    /// In English a reason reads as it always has, and the log's words are the same ones.
    func testTheEnglishIsTheLogsEnglish() {
        for (reason, english) in Self.reasons {
            XCTAssertEqual(reason.clause, english)
            XCTAssertEqual(reason.words, english)
        }
    }

    /// In another language the listener reads the reason in that language, its numbers in the region's form, and the log
    /// keeps its English.
    func testTheListenerReadsTheirOwnLanguageAndTheLogStaysEnglish() {
        for (language, region) in [("ar", "EG"), ("de", "DE"), ("fr", "FR"), ("ja", "JP"), ("ru", "RU"), ("zh-Hans", "CN")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                for (reason, english) in Self.reasons {
                    XCTAssertNotEqual(reason.clause, english, "\(language): the listener reads English")
                    XCTAssertEqual(reason.words, english, "\(language): the log lost its English")
                }
            }
        }
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual(StopReason.tookTooLong(seconds: 1).clause, "es länger als 1 Sekunde dauerte")
            XCTAssertEqual(StopReason.tookTooLong(seconds: 3_600).clause, "es länger als 3.600 Sekunden dauerte")
        }
        InterfaceLanguage.withScope(language: "ar", region: "EG") {
            let clause = InterfaceLanguagePickerWording.withoutIsolates(StopReason.wroteTooMuch(bytes: 120 << 20).clause)
            XCTAssertEqual(clause, "حجم الملف الناتج تجاوز ١٢٠ ميغابايت")
        }
    }

    /// Each failure that tells why work was stopped is one sentence in the interface's language, and one in English for the
    /// log.
    func testEveryFailureSaysItsReasonInTheInterfaceLanguage() {
        let conversion = ImportAudioConverter.Failure.killed(fileName: "a.wma", reason: .madeNoProgress(seconds: 20))
        let document = TextutilConverter.Failure.stopped(reason: .tookTooLong(seconds: 31))
        let braille = BrailleTranslation.Failure.stopped(reason: .wroteTooMuch(bytes: 9 << 20))
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual(
                conversion.errorDescription, "Das Umwandeln von a.wma wurde gestoppt, weil die Ausgabe 20 Sekunden lang nicht wuchs."
            )
            XCTAssertEqual(
                document.errorDescription,
                "TextMouth hat das Lesen dieses Dokuments abgebrochen, weil es länger als 31 Sekunden dauerte."
            )
            XCTAssertEqual(
                braille.errorDescription, "TextMouth hat die Braille-Übersetzung gestoppt, weil die Ausgabe größer als 9 MB wurde."
            )
            XCTAssertEqual(
                MacBrailleTableCheck.Refusal.helperStopped(because: .tookTooLong(seconds: 10)).reason,
                "der Braille-Helfer wurde gestoppt, weil es länger als 10 Sekunden dauerte"
            )
            XCTAssertEqual(conversion.logDescription, "Converting a.wma was stopped because its output did not grow for 20 seconds.")
            XCTAssertEqual(document.logDescription, "TextMouth stopped reading this document because it ran longer than 31 seconds.")
            XCTAssertEqual(braille.logDescription, "TextMouth stopped the braille translation because its output passed 9 MB.")
        }
    }
}
