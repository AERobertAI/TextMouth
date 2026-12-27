import XCTest
@testable import TextMouth

/// The installed voices as a list offers them (`VoiceOption`): in Book
/// Settings, in the settings of a feed or a folder, and in the iPhone's own.
final class VoiceOptionTests: XCTestCase {
    /// Two English voices and a French one.
    private let samantha = VoiceOption(
        identifier: "com.apple.voice.enhanced.en-US.Samantha", name: "Samantha", qualityLabel: "Enhanced",
        language: "en-US", isPersonalVoice: false
    )
    private let daniel = VoiceOption(
        identifier: "com.apple.voice.compact.en-GB.Daniel", name: "Daniel", qualityLabel: "Standard",
        language: "en-GB", isPersonalVoice: false
    )
    private let thomas = VoiceOption(
        identifier: "com.apple.voice.compact.fr-FR.Thomas", name: "Thomas", qualityLabel: "Standard",
        language: "fr-FR", isPersonalVoice: false
    )

    /// The three, in the order they are listed.
    private var voices: [VoiceOption] { [samantha, daniel, thomas] }

    /// The Language choices are "All", then each language once, by its name.
    func testTheLanguageChoicesStartWithAll() {
        let choices = voices.languageChoices { "Language \($0)" }
        XCTAssertEqual(choices.map(\.id), ["", "en", "fr"])
        XCTAssertEqual(choices.map(\.label), ["All", "Language en", "Language fr"])
    }

    /// The voices listed are the chosen language's, whatever its region, or
    /// all of them.
    func testTheVoicesOfOneLanguageAreListed() {
        XCTAssertEqual(voices.of(language: "en", keeping: nil), [samantha, daniel])
        XCTAssertEqual(voices.of(language: "", keeping: nil), voices)
    }

    /// The voice in use is listed under every language, in its own place, so
    /// that the control that names it never stands on nothing.
    func testTheVoiceInUseIsAlwaysListed() {
        XCTAssertEqual(voices.of(language: "fr", keeping: daniel.identifier), [daniel, thomas])
        XCTAssertEqual(voices.of(language: "fr", keeping: thomas.identifier), [thomas])
    }

    /// A voice is said with its quality, as Settings says it.
    func testAVoiceSaysItsNameAndQuality() {
        XCTAssertEqual(samantha.choiceLabel, "Samantha, Enhanced quality")
        XCTAssertEqual(daniel.choiceLabel, "Daniel, Standard quality")
    }

    /// What stands in place of the voices where none is installed.
    func testWhatIsSaidWithoutAnyVoice() {
        XCTAssertEqual(BookSettingsWording.noVoices, "No voices are installed. Add voices in Settings, Accessibility, Read & Speak.")
    }
}
