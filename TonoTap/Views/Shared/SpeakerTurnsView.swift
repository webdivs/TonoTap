import SwiftUI

/// Diarized transcript: one block per turn with the speaker's name and a bar in
/// the speaker's fixed colour, so it reads who said what.
struct SpeakerTurnsView: View {
    let turns: [SpeakerTurn]
    let names: [String: String]

    private var speakers: [String] { SpeakerTurns.orderedSpeakers(in: turns) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                let index = speakers.firstIndex(of: turn.speaker) ?? 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(AppColors.speaker(index)).frame(width: 7, height: 7)
                        Text(Self.displayName(for: turn.speaker, in: speakers, names: names))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppColors.speaker(index))
                    }
                    Text(turn.text)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(AppColors.speaker(index)).frame(width: 2)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// The name the user gave, else "Speaker N" by order of first appearance.
    static func displayName(for speaker: String, in speakers: [String], names: [String: String]) -> String {
        if let name = names[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let n = (speakers.firstIndex(of: speaker) ?? 0) + 1
        return L10n.t("Speaker \(n)", "المتحدث \(n)")
    }
}

/// Sheet to give each speaker a name; empty keeps "Speaker N".
struct RenameSpeakersSheet: View {
    let speakers: [String]
    @Binding var names: [String: String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.t("Rename Speakers", "تسمية المتحدثين")).font(.headline)
            ForEach(Array(speakers.enumerated()), id: \.offset) { index, speaker in
                HStack(spacing: 10) {
                    Circle().fill(AppColors.speaker(index)).frame(width: 9, height: 9)
                    TextField(
                        L10n.t("Speaker \(index + 1)", "المتحدث \(index + 1)"),
                        text: Binding(get: { names[speaker] ?? "" }, set: { names[speaker] = $0 })
                    )
                    .textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Spacer()
                Button(L10n.t("Done", "تم")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .appProminentButton()
            }
        }
        .padding(20)
        .frame(width: 360)
        .environment(\.layoutDirection, L10n.layoutDirection)
    }
}
