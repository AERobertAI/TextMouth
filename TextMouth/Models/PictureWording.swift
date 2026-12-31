import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of picture descriptions: the marks a described picture is read
/// with, the sentences TextMouth's own template says of what was found in a
/// picture, the Pictures settings, and the Describe Pictures command. They
/// live here, as every feature's words live in a wording enum of their own,
/// so the tests can name them.
///
/// The marks and the template's sentences are written into a book's
/// descriptions when they are made (`PictureDescription.mark` and `.text`),
/// so a book keeps the words of the language it was described in.
enum PictureWording {

    // MARK: - How a Described Picture Is Read

    /// The words before a description the computer wrote.
    static var machineMark: String {
        // Translators: Prefix before computer picture description in book text. Keep screen-reader word for "Image".
        InterfaceText.line("picture.machineMark", "Image, described by the computer:")
    }

    /// The whole line of a described picture nothing could be said of.
    static var noDescription: String {
        // Translators: Shown and spoken in book text when a picture has no description.
        InterfaceText.line("picture.noDescription", "Image, no description.")
    }

    /// The note at a picture its author gave no description, or at `count`
    /// such pictures with nothing between them (FR62).
    static func noDescription(ofPictures count: Int) -> String {
        guard count > 1 else { return noDescription }
        // Translators: Shown and spoken in book text for consecutive undescribed pictures. %lld: count (2+).
        return InterfaceText.line("picture.noDescriptions", "\(number: count) images, no descriptions.")
    }

    // MARK: - The Count in Book Settings

    /// The name of the row that says how many pictures the book has.
    static var countRow: String {
        // Translators: Book Settings row label ("Pictures: 12, 3 without a description").
        InterfaceText.line("bookInfo.picturesRow", "Pictures")
    }

    /// The row's value: `all` pictures, `undescribed` of them without a
    /// description; nil without any picture.
    static func count(all: Int, undescribed: Int) -> String? {
        guard all > 0 else { return nil }
        let lacking = undescribed == 0
            // Translators: Book Settings Pictures value after count and comma ("12, none without a description").
            ? InterfaceText.line("bookInfo.pictures.noneWithoutDescription", "none without a description")
            // Translators: Book Settings Pictures value after comma. %@: undescribed count ("12, 3 without…").
            : InterfaceText.line("bookInfo.pictures.withoutDescription", "\(undescribed.interfaceFormatted()) without a description")
        return SentenceWording.commaJoined([all.interfaceFormatted(), lacking])
    }

    // MARK: - The Template's Sentences

    /// The sentence that tells a picture's kind, or nil for a kind the
    /// findings themselves tell: a picture known only by its text, its
    /// codes, or its labels needs no sentence before them.
    static func kindSentence(_ kind: PictureKind) -> String? {
        switch kind {
        case .figure:
            // Translators: First sentence of a picture's description (chart or diagram).
            return InterfaceText.line("picture.kind.figure", "A chart or diagram.")
        case .table:
            // Translators: First sentence of a picture's description (table).
            return InterfaceText.line("picture.kind.table", "A table.")
        case .printedPage:
            // Translators: First sentence of a picture's description (printed page).
            return InterfaceText.line("picture.kind.printedPage", "A picture of a printed page.")
        case .screenshot:
            // Translators: First sentence of a picture's description (screenshot).
            return InterfaceText.line("picture.kind.screenshot", "A screenshot.")
        case .document:
            // Translators: First sentence of a picture's description (document).
            return InterfaceText.line("picture.kind.document", "A picture of a document.")
        case .code, .text, .picture:
            return nil
        }
    }

    /// The sentence that lists what the picture shows. `labels` are the
    /// classifier's English words, already joined.
    static func shows(_ labels: String) -> String {
        // Translators: In a picture's description. %@: list of English words ("bicycle, wheel"), stays in English.
        InterfaceText.line("picture.shows", "Shows: \(labels).")
    }

    /// The words before the text read in the picture.
    static func textInImage(_ text: String) -> String {
        // Translators: In a picture's description. %@: text read in the picture, stays as written.
        InterfaceText.line("picture.textInImage", "Text in the image: \(text)")
    }

    /// The sentence that says not all of the picture's text is given.
    static var textCut: String {
        // Translators: Follows read text in a picture's description when truncated.
        InterfaceText.line("picture.textCut", "The rest of the text is left out.")
    }

    /// The words before a table's rows. `rows` are the rows, already joined.
    static func tableRows(_ rows: String) -> String {
        // Translators: In a picture's description. %@: table rows (cells separated by commas, rows by semicolons).
        InterfaceText.line("picture.tableRows", "Rows: \(rows)")
    }

    /// The words that give what a QR code holds.
    static func qrCode(_ payload: String) -> String {
        // Translators: In a picture's description. %@: QR code content (often a web address), stays as written.
        InterfaceText.line("picture.qrCode", "QR code: \(payload)")
    }

    /// The words that give what a barcode holds.
    static func barcode(_ payload: String) -> String {
        // Translators: In a picture's description. %@: barcode content, stays as written.
        InterfaceText.line("picture.barcode", "Barcode: \(payload)")
    }

    // MARK: - Settings

    /// The title of the Pictures settings.
    static var settingsTitle: String {
        // Translators: Settings group title for how book pictures are read.
        InterfaceText.line("pictureSettings.title", "Pictures")
    }

    /// The label of the pop-up that chooses which descriptions are spoken.
    static var readingLabel: String {
        // Translators: Settings pop-up label for picture descriptions. Choices complete it (such as "Not at all").
        InterfaceText.line("pictureSettings.reading", "Pictures read")
    }

    /// The name of one choice of that pop-up.
    static func title(of reading: PictureReading) -> String {
        switch reading {
        case .all:
            // Translators: Choice of "Pictures read" pop-up: author's and computer's descriptions.
            return InterfaceText.line("pictureReading.all", "Descriptions, including the computer's")
        case .authorOnly:
            // Translators: Choice of "Pictures read" pop-up: author's descriptions only.
            return InterfaceText.line("pictureReading.authorOnly", "Author's descriptions only")
        case .none:
            // Translators: Choice of "Pictures read" pop-up: no descriptions spoken.
            return InterfaceText.line("pictureReading.none", "Not at all")
        }
    }

    /// What VoiceOver says the pop-up does.
    static var readingHint: String {
        // Translators: VoiceOver hint of the "Pictures read" pop-up in Settings.
        InterfaceText.line("pictureSettings.readingHint", "Chooses which picture descriptions are spoken. The computer's are always said to be the computer's.")
    }

    /// The label of the field for the user's own instructions to the
    /// language model.
    static var instructionsLabel: String {
        // Translators: Settings text field label for extra picture-description instructions.
        InterfaceText.line("pictureSettings.instructions", "Description instructions")
    }

    /// What VoiceOver says the field does.
    static var instructionsHint: String {
        // Translators: Hint of "Description instructions" text field in Settings.
        InterfaceText.line("pictureSettings.instructionsHint", "Extra instructions for the language model that describes pictures. A description still says only what was found in the picture.")
    }

    /// How much of the field's room is used, as "Characters: 120 of 500".
    static func instructionsCount(used: Int, limit: Int) -> String {
        // Translators: Counter under "Description instructions". First %@: typed count. Second %@: maximum.
        InterfaceText.line("pictureSettings.instructionsCount", "Characters: \(String(used)) of \(String(limit))")
    }

    /// Announced when typing or pasting was stopped at the field's limit:
    /// the count, full, as "Characters: 500 of 500".
    static var instructionsFull: String {
        instructionsCount(used: PictureInstructions.maximumLength, limit: PictureInstructions.maximumLength)
    }

    /// The button that empties the field.
    static var resetInstructions: String {
        // Translators: Button/action resetting a setting, library location, one shortcut, or Repeated Symbols list.
        InterfaceText.line("common.resetToDefault", "Reset to Default")
    }

    /// What VoiceOver says the reset button does.
    static var resetInstructionsHint: String {
        // Translators: Hint of Reset to Default under "Description instructions".
        InterfaceText.line("pictureSettings.resetHint", "Removes your description instructions.")
    }

    /// The note that says when a sentence is written at all.
    static var modelNote: String {
        // Translators: Note under "Description instructions" in Settings. Keep "Apple Intelligence" in English.
        InterfaceText.line("pictureSettings.modelNote", "Used only where Apple Intelligence is on. Without it, a description lists what was found: the kind of picture, its text, tables, and codes.")
    }

    // MARK: - Describe Pictures

    /// The command's name.
    static var describeCommand: String {
        // Translators: Menu item and button generating descriptions for undescribed pictures.
        InterfaceText.line("describePictures.command", "Describe Pictures…")
    }

    /// The same menu item while the open book is being described.
    static var cancelCommand: String {
        // Translators: Menu item stopping Describe Pictures (completed descriptions stay saved).
        InterfaceText.line("describePictures.cancel", "Cancel Describing Pictures")
    }

    /// Announced as the work begins.
    static var describing: String {
        // Translators: Announced by VoiceOver when Describe Pictures starts.
        InterfaceText.line("describePictures.describing", "Describing pictures…")
    }

    /// Protecting a book and removing its download share this refusal.
    static var waitForDescriptions: String {
        // Translators: Password or download removal refused during captions.
        InterfaceText.line("describePictures.wait", "Wait for TextMouth to finish describing this book’s pictures, then try again.")
    }

    /// Announced from time to time while a long run goes on
    /// (`PictureProgressPace`), so a listener knows it is still at work.
    static func progress(done: Int, total: Int) -> String {
        // Translators: Announced about once a minute during Describe Pictures. First %@: done count. Second %@: total count.
        InterfaceText.line("describePictures.progress", "Describing pictures: \(String(done)) of \(String(total)).")
    }

    /// Announced when the work is done. The count stands after a colon, so
    /// no language has to agree a noun with it.
    static func described(count: Int) -> String {
        // Translators: Announced when Describe Pictures finishes. %@: number of pictures described.
        InterfaceText.line("describePictures.done", "Pictures described: \(String(count)).")
    }

    /// Said after the count of pictures described when the run stopped at
    /// its limit (`PictureDescriber.maximumPicturesPerRun`) with pictures
    /// still undescribed, so the user knows to choose the command again.
    static func leftForAnotherRun(count: Int) -> String {
        // Translators: Announced after "Pictures described: …" at run limit. %@: remaining pictures count.
        InterfaceText.line("describePictures.left", "Pictures left for another run: \(String(count)).")
    }

    /// A missing file or unsupported image cannot be fixed by another
    /// batch. Keep its count separate from the pictures left for later.
    static func unreadable(count: Int) -> String {
        // Translators: Announced after Describe Pictures. %@: number of pictures.
        InterfaceText.line("describePictures.unreadable", "Pictures that couldn’t be described: \(String(count)).")
    }

    /// First sentence of the result after Cancel or leaving the iPhone app.
    static var stopped: String {
        // Translators: Announced before described/left counts when Describe Pictures is interrupted.
        InterfaceText.line("describePictures.stopped", "Stopped describing pictures.")
    }

    /// What a quit of the Mac app waits for while a book is described
    /// (`QuitHoldWording`).
    static var savingAtQuit: String {
        // Translators: Follows "TextMouth is finishing up before it quits:". Lowercase, no full stop.
        InterfaceText.line("describePictures.savingAtQuit", "saving the picture descriptions written so far")
    }

    /// Only the file immediately preceding the new one is kept.
    static var previousCopy: String {
        // Translators: Announced after Describe Pictures replaces older generated descriptions.
        InterfaceText.line("describePictures.previousCopy", "A copy of the previous descriptions is in the book’s folder.")
    }

    /// What a run that reached its end says: how many pictures it
    /// described, then how many it left for another run, when it left any,
    /// and why, when text recognition stopped (B252); or that there was
    /// nothing to describe.
    static func finished(
        described: Int, left: Int, stop: TextRecognitionStop? = nil,
        cancelled: Bool = false, keptPrevious: Bool = false, unreadable: Int = 0
    ) -> String {
        guard described > 0 || left > 0 || unreadable > 0 else { return cancelled ? stopped : nothingToDescribe }
        var said = cancelled ? [stopped] : []
        said.append(self.described(count: described))
        if unreadable > 0 { said.append(self.unreadable(count: unreadable)) }
        if left > 0 { said.append(leftForAnotherRun(count: left)) }
        if keptPrevious { said.append(previousCopy) }
        if let advice = stop?.advice { said.append(advice) }
        return SentenceWording.joined(said)
    }

    /// Said when the book has no picture to describe.
    static var nothingToDescribe: String {
        // Translators: Announced by Describe Pictures when no undescribed pictures exist.
        InterfaceText.line("describePictures.none", "This book has no pictures without a description.")
    }

    /// Said for a book whose format's pictures TextMouth cannot find yet.
    static var unsupportedFormat: String {
        // Translators: Describe Pictures error for a book's format.
        InterfaceText.line("describePictures.unsupported", "TextMouth can’t describe pictures in this kind of book.")
    }

    /// A saved edit is safe to describe once its editor is closed.
    static var textEdited: String {
        // Translators: Describe Pictures error: the book's text is open in Edit Text.
        InterfaceText.line("describePictures.textEdited", "Finish editing this book’s text, then try again.")
    }

    /// The reason given when the book's descriptions were written by a
    /// later TextMouth, whose file this one does not change.
    static var newerVersion: String {
        // Translators: Describe Pictures failure reason (descriptions from newer app version).
        InterfaceText.line("describePictures.newerVersion", "A newer TextMouth made this book's descriptions. Update TextMouth to change them.")
    }

    /// The reason given when it can't be done just now, as the cloud
    /// refusals end.
    static var tryAgain: String {
        // Translators: Last sentence of temporary cloud-operation refusal.
        InterfaceText.line("common.tryAgainInAMoment", "Try again in a moment.")
    }

    /// Said when the work failed. `reason` is a whole sentence.
    static func failed(_ reason: String) -> String {
        // Translators: Announced when Describe Pictures fails. %@: reason sentence.
        InterfaceText.line("describePictures.failed", "The pictures could not be described. \(reason)")
    }
}
