import SwiftUI

/// Shared editor for the Whisper conditioning prompt (Groq + Local Whisper).
/// Shows the built-in Arabic default as placeholder when empty (that is what
/// actually gets sent for Arabic audio) and lets the user load it for editing.
/// Persists on focus loss (not per keystroke) to avoid restarting the pipeline
/// or reloading the local model on every character.
struct InitialPromptEditor: View {
    @Binding var text: String
    /// Writes the editor text into AppSettings in memory (no disk write).
    let onUpdate: () -> Void
    /// Persists settings (called on focus loss and on Restore).
    let onCommit: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("Initial Prompt", "البرومبت التمهيدي"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.secondary)
                Spacer()
                Button(L10n.t("Restore Arabic default", "استعادة الافتراضي العربي")) {
                    text = AppSettings.defaultArabicPrompt
                    onUpdate()
                    onCommit()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(AppColors.brand)
                .help(
                    L10n.t(
                        "Load the built-in Arabic prompt into the editor so you can edit it.",
                        "حمّل البرومبت العربي الافتراضي داخل المحرّر لتعديله."))
            }

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(AppSettings.defaultArabicPrompt)
                        .font(.callout)
                        .foregroundStyle(Color.secondary.opacity(0.55))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.callout)
                    .frame(minHeight: 70)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .focused($focused)
                    .onChange(of: text) { onUpdate() }
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(NSColor.separatorColor)))

            Text(
                L10n.t(
                    "Steers spelling and punctuation. Leave empty to send the built-in Arabic prompt (shown as placeholder) for Arabic audio.",
                    "يوجّه الإملاء وعلامات الترقيم. اتركه فارغاً ليُرسَل البرومبت العربي الافتراضي (الظاهر كنص باهت) مع الصوت العربي.")
            )
            .font(.caption2)
            .foregroundStyle(Color.secondary)
        }
        .onChange(of: focused) {
            if !focused { onCommit() }
        }
    }
}
