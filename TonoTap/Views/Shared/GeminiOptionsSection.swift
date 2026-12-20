import SwiftUI

/// Gemini recorded-audio options as a grouped-form section. Shared by the
/// Providers detail, Transcribe File and the Re-transcribe sheet; each caller
/// decides where the values are stored through the closures.
struct GeminiOptionsSection: View {
    let mode: GeminiMode
    let diarization: Bool
    let timestamps: Bool
    @Binding var vocabularyText: String
    let setMode: (GeminiMode) -> Void
    let setDiarization: (Bool) -> Void
    let setTimestamps: (Bool) -> Void

    var body: some View {
        Section(L10n.t("Gemini options", "خيارات جيميناي")) {
            DeskPicker(selection: Binding(get: { mode }, set: setMode)) {
                Text(L10n.t("Smart", "ذكي")).tag(GeminiMode.smart)
                Text(L10n.t("Verbatim", "حرفي")).tag(GeminiMode.verbatim)
            } label: {
                Text(L10n.t("Style", "الأسلوب"))
                Text(
                    L10n.t(
                        "Smart removes fillers and formats lists and dates. Verbatim keeps every word.",
                        "الذكي يزيل الحشو وينسق القوائم والتواريخ. الحرفي يحفظ كل كلمة."))
            }
            .pickerStyle(.segmented)

            Toggle(isOn: Binding(get: { diarization }, set: setDiarization)) {
                Text(L10n.t("Speaker labels", "تحديد المتحدثين"))
                if mode == .smart { Text(L10n.t("Needs Verbatim", "يتطلب الحرفي")) }
            }
            .disabled(mode == .smart)

            Toggle(isOn: Binding(get: { timestamps }, set: setTimestamps)) {
                Text(L10n.t("Word timestamps", "طوابع زمنية للكلمات"))
                Text(
                    mode == .smart
                        ? L10n.t("Needs Verbatim", "يتطلب الحرفي")
                        : L10n.t(
                            "Needed for SRT and VTT subtitles. May reduce accuracy.",
                            "لازمة لترجمات SRT وVTT. قد تقلل الدقة."))
            }
            .disabled(mode == .smart)

            vocabularyEditor
        }
    }

    private var vocabularyEditor: some View {
        let count = GeminiProviderSettings.parseVocabulary(vocabularyText).count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("Custom vocabulary", "المفردات المخصصة"))
                Spacer()
                Text("\(count) / 1,000")
                    .font(.caption)
                    .foregroundStyle(count > 1000 ? .red : .secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            TextField(
                "", text: $vocabularyText,
                prompt: Text(L10n.t("Comma-separated terms", "مصطلحات مفصولة بفواصل")), axis: .vertical
            )
            .labelsHidden()
            .lineLimit(2...6)
            .textFieldStyle(.roundedBorder)
            if count > 1000 {
                Text(L10n.t("Too many terms: reduce to 1,000 or fewer.", "عدد كبير: قلل إلى 1,000 مصطلح أو أقل."))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}

/// Inline warning/error line used inside forms.
struct FormNotice: View {
    enum Kind { case error, warning }
    let text: String
    var kind: Kind = .warning

    var body: some View {
        Label(text, systemImage: kind == .error ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(kind == .error ? Color.red : Color.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}
