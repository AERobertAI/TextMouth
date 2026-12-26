import SwiftUI

/// The Library tab's Titles section (TITLE-ARTICLES-RESEARCH-2026-11-13.md):
/// the Leading articles pop-up, which chooses what a title's leading article
/// does in the Library's lists (`LeadingArticles`), and, under it, what the
/// choice in force does and which languages' articles count. Under that, the
/// other choice of what a row shows: an audiobook's narrator (FR121).
///
/// VoiceOver reads the heading, then the pop-up by its label, its choice,
/// and its hint, then the description as text, so a listener who has hints
/// turned off still hears what the choice does, as a braille display shows
/// it. The pop-up changes the setting through the settings model, which
/// saves it to the store and config.json, and every open Library window
/// sorts and shows its titles anew.
struct LeadingArticlesSettingsSection: View {
    /// The settings, which keep the choice.
    @EnvironmentObject private var settingsViewModel: SettingsViewModel

    /// The words, named once.
    private typealias Wording = LeadingArticleWording

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Wording.sectionHeader)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Picker(Wording.pickerLabel, selection: $settingsViewModel.leadingArticles) {
                ForEach(LeadingArticles.allCases, id: \.self) { choice in
                    Text(Wording.name(choice)).tag(choice)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 420)
            .accessibilityHint(Wording.pickerHint)
            .help(Wording.pickerHint)
            Text(Wording.caption(for: settingsViewModel.leadingArticles))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(
                BookDetailsWording.showsNarratorTitle,
                isOn: Binding(
                    get: { settingsViewModel.showsNarratorInLibraryRows },
                    set: { settingsViewModel.showsNarratorInLibraryRows = $0 }
                )
            )
            .accessibilityHint(BookDetailsWording.showsNarratorHint)
            .help(BookDetailsWording.showsNarratorHint)
        }
    }
}
