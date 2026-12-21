import SwiftUI
import TextMouthBase

/// Book Information of an episode or article while it belongs to its feed
/// (FU62), as the Mac's Library and reader show it (`FeedItemBookInfoSheet`):
/// its details as the feed gave them, none of which can be edited, so no field
/// takes typing, there is no Save, and no switch writes into the book's file.
///
/// A `Form` in a `NavigationStack`, as the phone's own Book Information is,
/// with Done in the toolbar. A line under the title says why nothing can be
/// changed and the way out (Move to Library…). Each detail is one element
/// VoiceOver reads as its label and value ("Title, Ep. 368"; a duration as
/// "Duration, 1 hour, 4 minutes"). Every word is the Mac's
/// (`FeedItemBookInfoWording`), so the iPhone adds no new line to translate.
struct PhoneFeedItemBookInfo: View {
    /// The episode or article.
    let book: Book
    let library: LibraryViewModel
    /// What was read of its file, for an episode's tags, or what the library
    /// keeps while its file is only in the cloud.
    let info: LibraryBookInfo
    /// The title of the feed it belongs to, while the feed's record is here.
    let feedTitle: String?
    /// What the episode's transcript came from, once it has been read; empty
    /// until then, and for an episode or article without a transcript.
    @StateObject private var transcript = TranscriptBookInfoModel()
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // Why nothing here can be changed, read before the details.
                Section {
                    Text(FeedItemBookInfoWording.whyReadOnly(isArticle: !book.format.isAudio))
                        .phonePrimaryText()
                        .phoneWholeWords()
                    if info.isCloudOnly {
                        Label(LibraryBookInfo.cloudOnlyNote, systemImage: "cloud")
                            .phonePrimaryText()
                            .phoneWholeWords()
                    }
                }
                PhoneInfoDetails(book: book, library: library) {
                    ForEach(details, id: \.label) { detail in
                        PhoneValueRow(name: detail.label, value: detail.value)
                            .accessibilityElement(children: .combine)
                            // Where the value is said otherwise than shown (a
                            // duration), the spoken one stands for it.
                            .accessibilityLabel(SentenceWording.commaJoined([detail.label, detail.spokenValue ?? detail.value]))
                    }
                }
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(FeedItemBookInfoWording.heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: FeedItemBookInfoWording.done) { dismiss() }
            }
        }
        // The transcript is read off the main thread, without downloading
        // it; its row appears once it has answered, so the sheet keeps its
        // place.
        .task(id: book.id) {
            await transcript.load(for: book)
        }
    }

    /// The details the Mac's sheet shows, in its order, each left out when it
    /// has no value.
    private var details: [BookInfoDetail] {
        FeedItemBookInfoWording.details(of: book, info: info, feedTitle: feedTitle, transcriptLine: transcript.line)
    }
}
