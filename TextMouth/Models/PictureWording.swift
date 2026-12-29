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
        // Translators: Spoken and shown before a picture's description that the computer wrote, in a book's text. The description follows the colon. Keep "Image" as the word a screen reader user expects for a picture.
        InterfaceText.line("picture.machineMark", "Image, described by the computer:")
    }

    /// The whole line of a described picture nothing could be said of.
    static var noDescription: String {
        // Translators: Spoken and shown at a picture's place in a book's text when the computer found nothing to say about the picture.
        InterfaceText.line("picture.noDescription", "Image, no description.")
    }

    /// The note at a picture its author gave no description, or at `count`
    /// such pictures with nothing between them (FR62).
    static func noDescription(ofPictures count: Int) -> String {
        guard count > 1 else { return noDescription }
        // Translators: Spoken and shown in a book's text where two or more pictures without a description follow each other. The number is how many.
        return InterfaceText.line("picture.noDescriptions", "\(number: count) images, no descriptions.")
    }

    // MARK: - The Count in Book Settings

    /// The name of the row that says how many pictures the book has.
    static var countRow: String {
        // Translators: Name of a row in Book Settings that says how many pictures the book has, and how many of them have no description, as in "Pictures: 12, 3 without a description".
        InterfaceText.line("bookInfo.picturesRow", "Pictures")
    }

    /// The row's value: `all` pictures, `undescribed` of them without a
    /// description; nil without any picture.
    static func count(all: Int, undescribed: Int) -> String? {
        guard all > 0 else { return nil }
        let lacking = undescribed == 0
            // Translators: Second part of the Pictures row's value in Book Settings, after the number of the book's pictures and a comma, when each has a description: "12, none without a description".
            ? InterfaceText.line("bookInfo.pictures.noneWithoutDescription", "none without a description")
            // Translators: Second part of the Pictures row's value in Book Settings, after the number of the book's pictures and a comma. %@ is how many of them have no description: "12, 3 without a description".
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
            // Translators: First sentence of a picture's description when the picture is a chart or a diagram (the computer cannot tell which).
            return InterfaceText.line("picture.kind.figure", "A chart or diagram.")
        case .table:
            // Translators: First sentence of a picture's description when the picture is a table whose cells were read.
            return InterfaceText.line("picture.kind.table", "A table.")
        case .printedPage:
            // Translators: First sentence of a picture's description when the picture shows a printed page.
            return InterfaceText.line("picture.kind.printedPage", "A picture of a printed page.")
        case .screenshot:
            // Translators: First sentence of a picture's description when the picture is a screenshot.
            return InterfaceText.line("picture.kind.screenshot", "A screenshot.")
        case .document:
            // Translators: First sentence of a picture's description when the picture shows a document.
            return InterfaceText.line("picture.kind.document", "A picture of a document.")
        case .code, .text, .picture:
            return nil
        }
    }

    /// The sentence that lists what the picture shows. `labels` are the
    /// classifier's English words, already joined.
    static func shows(_ labels: String) -> String {
        // Translators: A sentence in a picture's description that lists what the picture shows. %@ is a list of English words such as "bicycle, wheel", which stay in English.
        InterfaceText.line("picture.shows", "Shows: \(labels).")
    }

    /// The words before the text read in the picture.
    static func textInImage(_ text: String) -> String {
        // Translators: Part of a picture's description that gives the text read in the picture. %@ is that text, which stays as written.
        InterfaceText.line("picture.textInImage", "Text in the image: \(text)")
    }

    /// The sentence that says not all of the picture's text is given.
    static var textCut: String {
        // Translators: A sentence in a picture's description, after the text read in the picture, when the picture holds more text than a description keeps.
        InterfaceText.line("picture.textCut", "The rest of the text is left out.")
    }

    /// The words before a table's rows. `rows` are the rows, already joined.
    static func tableRows(_ rows: String) -> String {
        // Translators: Part of a picture's description that gives the rows of a table read in the picture. %@ is the rows, each row's cells separated by commas and the rows by semicolons.
        InterfaceText.line("picture.tableRows", "Rows: \(rows)")
    }

    /// The words that give what a QR code holds.
    static func qrCode(_ payload: String) -> String {
        // Translators: Part of a picture's description that gives what a QR code in the picture holds. %@ is its content, often a web address, which stays as written.
        InterfaceText.line("picture.qrCode", "QR code: \(payload)")
    }

    /// The words that give what a barcode holds.
    static func barcode(_ payload: String) -> String {
        // Translators: Part of a picture's description that gives what a barcode in the picture holds. %@ is its content, which stays as written.
        InterfaceText.line("picture.barcode", "Barcode: \(payload)")
    }

    // MARK: - Settings

    /// The title of the Pictures settings.
    static var settingsTitle: String {
        // Translators: Title of the group in Settings about how pictures in books are read.
        InterfaceText.line("pictureSettings.title", "Pictures")
    }

    /// The label of the pop-up that chooses which descriptions are spoken.
    static var readingLabel: String {
        // Translators: Label of the pop-up in Settings that chooses which picture descriptions are spoken. Its choices complete it: "Descriptions, including the computer's", "Author's descriptions only", "Not at all".
        InterfaceText.line("pictureSettings.reading", "Pictures read")
    }

    /// The name of one choice of that pop-up.
    static func title(of reading: PictureReading) -> String {
        switch reading {
        case .all:
            // Translators: A choice of the "Pictures read" pop-up: both the book author's descriptions of pictures and the ones the computer wrote are spoken.
            return InterfaceText.line("pictureReading.all", "Descriptions, including the computer's")
        case .authorOnly:
            // Translators: A choice of the "Pictures read" pop-up: only the descriptions the book's author wrote are spoken, never the computer's.
            return InterfaceText.line("pictureReading.authorOnly", "Author's descriptions only")
        case .none:
            // Translators: A choice of the "Pictures read" pop-up: no description of a picture is spoken.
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
        // Translators: Label of a text field in Settings where the person types extra instructions for the language model that writes a sentence about a picture.
        InterfaceText.line("pictureSettings.instructions", "Description instructions")
    }

    /// What VoiceOver says the field does.
    static var instructionsHint: String {
        // Translators: VoiceOver hint of the "Description instructions" text field in Settings.
        InterfaceText.line("pictureSettings.instructionsHint", "Extra instructions for the language model that describes pictures. A description still says only what was found in the picture.")
    }

    /// How much of the field's room is used, as "Characters: 120 of 500".
    static func instructionsCount(used: Int, limit: Int) -> String {
        // Translators: Shown and spoken under the "Description instructions" text field. The first %@ is how many characters are typed and the second is the most allowed, both as numbers.
        InterfaceText.line("pictureSettings.instructionsCount", "Characters: \(String(used)) of \(String(limit))")
    }

    /// Announced when typing or pasting was stopped at the field's limit:
    /// the count, full, as "Characters: 500 of 500".
    static var instructionsFull: String {
        instructionsCount(used: PictureInstructions.maximumLength, limit: PictureInstructions.maximumLength)
    }

    /// The button that empties the field.
    static var resetInstructions: String {
        // Translators: A button that puts a setting back to the value TextMouth starts with.
        InterfaceText.line("common.resetToDefault", "Reset to Default")
    }

    /// What VoiceOver says the reset button does.
    static var resetInstructionsHint: String {
        // Translators: VoiceOver hint of the Reset to Default button under the "Description instructions" text field.
        InterfaceText.line("pictureSettings.resetHint", "Removes your description instructions.")
    }

    /// The note that says when a sentence is written at all.
    static var modelNote: String {
        // Translators: A note in Settings under the "Description instructions" text field, saying when those instructions are used. "Apple Intelligence" is Apple's name and stays in English.
        InterfaceText.line("pictureSettings.modelNote", "Used only where Apple Intelligence is on. Without it, a description lists what was found: the kind of picture, its text, tables, and codes.")
    }

    // MARK: - Describe Pictures

    /// The command's name.
    static var describeCommand: String {
        // Translators: A menu command and button that has the computer describe the pictures of the open book that have no description from the author.
        InterfaceText.line("describePictures.command", "Describe Pictures…")
    }

    /// The same menu item while the open book is being described.
    static var cancelCommand: String {
        // Translators: Menu command to stop Describe Pictures for the open book. The descriptions already made are saved.
        InterfaceText.line("describePictures.cancel", "Cancel Describing Pictures")
    }

    /// Announced as the work begins.
    static var describing: String {
        // Translators: Announced by VoiceOver when the Describe Pictures command starts working.
        InterfaceText.line("describePictures.describing", "Describing pictures…")
    }

    /// Announced from time to time while a long run goes on
    /// (`PictureProgressPace`), so a listener knows it is still at work.
    static func progress(done: Int, total: Int) -> String {
        // Translators: Announced by VoiceOver about once a minute while the Describe Pictures command works through a long book. The first %@ is how many pictures are done and the second is how many this run describes, both as numbers.
        InterfaceText.line("describePictures.progress", "Describing pictures: \(String(done)) of \(String(total)).")
    }

    /// Announced when the work is done. The count stands after a colon, so
    /// no language has to agree a noun with it.
    static func described(count: Int) -> String {
        // Translators: Announced when the Describe Pictures command has finished. %@ is how many pictures it described, as a number after the colon.
        InterfaceText.line("describePictures.done", "Pictures described: \(String(count)).")
    }

    /// Said after the count of pictures described when the run stopped at
    /// its limit (`PictureDescriber.maximumPicturesPerRun`) with pictures
    /// still undescribed, so the user knows to choose the command again.
    static func leftForAnotherRun(count: Int) -> String {
        // Translators: Announced after "Pictures described: 1000." when the Describe Pictures command stopped at its limit. %@ is how many pictures still have no description, as a number after the colon; choosing the command again describes them.
        InterfaceText.line("describePictures.left", "Pictures left for another run: \(String(count)).")
    }

    /// A missing file or unsupported image cannot be fixed by another
    /// batch. Keep its count separate from the pictures left for later.
    static func unreadable(count: Int) -> String {
        // Translators: Spoken after Describe Pictures. %@ is the number of missing, damaged or unsupported pictures the device could not read.
        InterfaceText.line("describePictures.unreadable", "Pictures that couldn’t be described: \(String(count)).")
    }

    /// First sentence of the result after Cancel or leaving the iPhone app.
    static var stopped: String {
        // Translators: Spoken before the counts of pictures described and left when Describe Pictures was interrupted.
        InterfaceText.line("describePictures.stopped", "Stopped describing pictures.")
    }

    /// Only the file immediately preceding the new one is kept.
    static var previousCopy: String {
        // Translators: Spoken after Describe Pictures has replaced older computer descriptions. The book's folder holds the previous file beside the new one.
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
        // Translators: Said by the Describe Pictures command when every picture of the book already has a description, or the book has no pictures.
        InterfaceText.line("describePictures.none", "This book has no pictures without a description.")
    }

    /// Said for a book whose format's pictures TextMouth cannot find yet.
    static var unsupportedFormat: String {
        // Translators: Spoken when this kind of book has no source of pictures that Describe Pictures can use.
        InterfaceText.line("describePictures.unsupported", "TextMouth can’t describe pictures in this kind of book.")
    }

    /// Said for a book whose text the user changed in Edit Text, which
    /// writing the descriptions into the text would replace.
    static var textEdited: String {
        // Translators: Said by the Describe Pictures command for a book whose text the person edited themselves, which describing its pictures would replace.
        InterfaceText.line("describePictures.textEdited", "This book's text was edited, so its pictures can't be described now.")
    }

    /// The reason given when the book's descriptions were written by a
    /// later TextMouth, whose file this one does not change.
    static var newerVersion: String {
        // Translators: A reason the Describe Pictures command failed: the book's picture descriptions were saved by a later version of TextMouth.
        InterfaceText.line("describePictures.newerVersion", "A newer TextMouth made this book's descriptions. Update TextMouth to change them.")
    }

    /// The reason given when it can't be done just now, as the cloud
    /// refusals end.
    static var tryAgain: String {
        // Translators: Last sentence of why a cloud operation was refused for now: wait and try again.
        InterfaceText.line("common.tryAgainInAMoment", "Try again in a moment.")
    }

    /// Said when the work failed. `reason` is a whole sentence.
    static func failed(_ reason: String) -> String {
        // Translators: Said when the Describe Pictures command failed. %@ is a whole sentence that gives the reason.
        InterfaceText.line("describePictures.failed", "The pictures could not be described. \(reason)")
    }
}
